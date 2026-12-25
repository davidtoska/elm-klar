module Page.BankImport exposing (Model, Msg, init, subscriptions, update, view)

{-| The statement import (screen 16), in three steps. (1) The bank account and a CSV file in the
`UploadQueue` (recipe 9): the file goes up as multipart with one Idempotency-Key, and the server
stages its rows. (2) The columns the server guessed, as settings the person corrects; every
change reads the file again and shows the first rows as they are now read, with a problem on
the row that has one. (3) The counts, and the import itself, which writes the new lines.
-}

import Api
import Api.Bank
import Copy.Bank as T
import Copy.Reconcile as Reconcile
import Dict
import File exposing (File)
import Html exposing (Html)
import Http
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Page.BankMapping as Mapping
import Route
import Ui exposing (Effect(..))


type Phase
    = Choose
    | Columns
    | Review
    | Done


type alias Entry =
    { id : Int, file : File, status : UploadQueue.Status, ticket : Int }


type alias Model =
    { keys : Api.Keys
    , accounts : Remote (List Api.Bank.BankAccount)
    , account : Select.State Int
    , queue : UploadQueue.State
    , uploads : List Entry
    , nextId : Int
    , uploadProblem : Maybe Api.Failure
    , staged : Maybe Api.Bank.Import
    , fields : Mapping.Fields
    , phase : Phase
    , ticket : Int
    , busy : Bool
    , writeFailure : Maybe Api.Failure
    , table : Table.State Int
    }


type Msg
    = GotAccounts (Result Api.Failure (List Api.Bank.BankAccount))
    | AccountMsg (Select.Msg Int)
    | QueueMsg UploadQueue.Msg
    | Add (List File)
    | Start Int
    | Progress Int Int Http.Progress
    | Uploaded Int Int (Result Api.Failure Api.Bank.Import)
    | Cancel Int
    | Remove Int
    | FieldMsg String (Select.Msg String)
    | Mapped Int (Result Api.Failure Api.Bank.Import)
    | ToReview
    | ToColumns
    | Commit
    | CommitAccept
    | Committed (Result Api.Failure Api.Bank.Import)
    | Discard
    | Discarded (Result Api.Failure ())
    | Another
    | ReloadAccounts
    | TableMsg Table.Msg
    | NoOp


init : String -> ( Model, Cmd Msg )
init seed =
    ( { keys = Api.initKeys seed
      , accounts = Remote.NotAsked |> Remote.refresh
      , account = Select.init "bank-import-account"
      , queue = UploadQueue.init "bank-upload"
      , uploads = []
      , nextId = 1
      , uploadProblem = Nothing
      , staged = Nothing
      , fields = Mapping.init
      , phase = Choose
      , ticket = 0
      , busy = False
      , writeFailure = Nothing
      , table = Table.init "bank-import-rows"
      }
    , loadAccounts
    )


loadAccounts : Cmd Msg
loadAccounts =
    Ui.get "/api/bank/accounts" Api.Bank.accountsDecoder GotAccounts


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.batch (List.map (\u -> Http.track (tracker u.id) (Progress u.id u.ticket)) model.uploads)


tracker : Int -> String
tracker id =
    "bank-upload-" ++ String.fromInt id


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        NoOp ->
            ( model, Cmd.none, NoEffect )

        GotAccounts result ->
            let
                ( accounts, effect ) =
                    Ui.settle model.accounts result

                account =
                    case ( Select.value model.account, Remote.toMaybe accounts ) of
                        ( Nothing, Just (first :: _) ) ->
                            Select.setValue (Just first.id) model.account

                        _ ->
                            model.account
            in
            ( { model | accounts = accounts, account = account }, Cmd.none, effect )

        ReloadAccounts ->
            ( { model | accounts = Remote.refresh model.accounts }, loadAccounts, NoEffect )

        AccountMsg inner ->
            let
                ( account, cmd ) =
                    Select.update inner model.account
            in
            ( { model | account = account }, Cmd.map AccountMsg cmd, NoEffect )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    UploadQueue.update inner model.queue
            in
            ( { model | queue = queue }, Cmd.map QueueMsg cmd, NoEffect )

        Add files ->
            let
                entries =
                    List.indexedMap (\i f -> { id = model.nextId + i, file = f, status = UploadQueue.pending, ticket = 0 }) files

                added =
                    { model
                        | uploads = model.uploads ++ entries
                        , nextId = model.nextId + List.length files
                        , queue = UploadQueue.clear model.queue
                        , uploadProblem = Nothing
                    }

                ( started, cmds ) =
                    List.foldl
                        (\entry ( m, acc ) ->
                            let
                                ( next, cmd ) =
                                    begin locale entry.id m
                            in
                            ( next, cmd :: acc )
                        )
                        ( added, [] )
                        entries
            in
            ( started, Cmd.batch (Klar.focus "bank-upload-choose" NoOp :: cmds), NoEffect )

        Start id ->
            let
                ( next, cmd ) =
                    begin locale id { model | uploadProblem = Nothing }
            in
            ( next, Cmd.batch [ cmd, Klar.focus "bank-upload" NoOp ], NoEffect )

        Progress id ticket (Http.Sending sent) ->
            ( { model | uploads = mapCurrent id ticket (\u -> { u | status = UploadQueue.transferring { sent = sent.sent, total = Just sent.size } }) model.uploads }
            , Cmd.none
            , NoEffect
            )

        Progress _ _ (Http.Receiving _) ->
            ( model, Cmd.none, NoEffect )

        Uploaded id ticket (Ok staged) ->
            if List.any (\u -> u.id == id && u.ticket == ticket) model.uploads then
                ( { model
                    | uploads = []
                    , staged = Just staged
                    , fields = Mapping.sync staged.mapping model.fields
                    , phase = Columns
                    , writeFailure = Nothing
                  }
                , Klar.focus "bank-import-columns" NoOp
                , NoEffect
                )

            else
                -- the person cancelled or restarted this transfer meanwhile
                ( model, Cmd.none, NoEffect )

        Uploaded id ticket (Err failure) ->
            ( { model
                | uploads = mapCurrent id ticket (\u -> { u | status = UploadQueue.failed (Api.toProblem failure) }) model.uploads
                , uploadProblem = Just failure
              }
            , Klar.focus "bank-upload" NoOp
            , Ui.unauthorized failure
            )

        Cancel id ->
            ( { model | uploads = mapEntry id (\u -> { u | status = UploadQueue.cancelled, ticket = u.ticket + 1 }) model.uploads }
            , Cmd.batch [ Http.cancel (tracker id), Klar.focus "bank-upload" NoOp ]
            , NoEffect
            )

        Remove id ->
            ( { model | uploads = List.filter (\u -> u.id /= id) model.uploads, uploadProblem = Nothing }
            , Cmd.batch [ Http.cancel (tracker id), UploadQueue.focusNext model.queue Ids.int (List.map toUpload model.uploads) id NoOp ]
            , NoEffect
            )

        FieldMsg key inner ->
            case model.staged of
                Just staged ->
                    let
                        ( fields, cmd, changed ) =
                            Mapping.update key inner staged.mapping model.fields

                        base =
                            { model | fields = fields }
                    in
                    case changed of
                        Just ( mapping, guess ) ->
                            let
                                ( id, keys ) =
                                    Api.takeKey model.keys

                                ticket =
                                    model.ticket + 1
                            in
                            ( { base | keys = keys, ticket = ticket, busy = True, writeFailure = Nothing }
                            , Cmd.batch
                                [ Cmd.map (FieldMsg key) cmd
                                , Api.requestIn locale
                                    { method = "PUT"
                                    , path = "/api/bank/imports/" ++ String.fromInt staged.id ++ "/mapping"
                                    , key = id
                                    , body = Just (Api.Bank.encodeMapping guess mapping)
                                    , decoder = Api.Bank.importDecoder
                                    , toMsg = Mapped ticket
                                    }
                                ]
                            , NoEffect
                            )

                        Nothing ->
                            ( base, Cmd.map (FieldMsg key) cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Mapped ticket result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            if ticket /= model.ticket then
                ( { model | keys = keys }, Cmd.none, NoEffect )

            else
                case result of
                    Ok staged ->
                        ( { model | keys = keys, busy = False, staged = Just staged, fields = Mapping.sync staged.mapping model.fields }, Cmd.none, NoEffect )

                    Err failure ->
                        ( { model
                            | keys = keys
                            , busy = False
                            , writeFailure = Just failure
                            , fields = model.staged |> Maybe.map (\s -> Mapping.sync s.mapping model.fields) |> Maybe.withDefault model.fields
                          }
                        , Cmd.none
                        , Ui.unauthorized failure
                        )

        ToReview ->
            ( { model | phase = Review }, Klar.focus "bank-import-review" NoOp, NoEffect )

        ToColumns ->
            ( { model | phase = Columns }, Klar.focus "bank-import-columns" NoOp, NoEffect )

        Commit ->
            write locale "commit" (Encode.object []) Committed Api.Bank.importDecoder model

        CommitAccept ->
            write locale "commit" (Encode.object [ ( "acceptExact", Encode.bool True ) ]) Committed Api.Bank.importDecoder model

        Committed result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok staged ->
                    ( { model | keys = keys, busy = False, staged = Just staged, phase = Done }, Klar.focus "bank-import-done" NoOp, NoEffect )

                Err failure ->
                    ( { model | keys = keys, busy = False, writeFailure = Just failure }, Cmd.none, Ui.unauthorized failure )

        Discard ->
            write locale "discard" (Encode.object []) Discarded (Decode.succeed ()) model

        Discarded result ->
            let
                keys =
                    Api.settleKey result model.keys
            in
            case result of
                Ok () ->
                    ( reset { model | keys = keys }, Klar.focus "bank-upload" NoOp, NoEffect )

                Err failure ->
                    ( { model | keys = keys, busy = False, writeFailure = Just failure }, Cmd.none, Ui.unauthorized failure )

        Another ->
            ( reset model, loadAccounts, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )


reset : Model -> Model
reset model =
    { model
        | staged = Nothing
        , fields = Mapping.init
        , phase = Choose
        , busy = False
        , writeFailure = Nothing
        , uploads = []
        , uploadProblem = Nothing
    }


{-| A write on the staged import (`commit` or `discard`), with a key of its own.
-}
write :
    Locale.Locale
    -> String
    -> Encode.Value
    -> (Result Api.Failure a -> Msg)
    -> Decode.Decoder a
    -> Model
    -> ( Model, Cmd Msg, Effect )
write locale action body toMsg decoder model =
    case model.staged of
        Just staged ->
            let
                ( key, keys ) =
                    Api.takeKey model.keys
            in
            ( { model | keys = keys, busy = True, writeFailure = Nothing }
            , Api.requestIn locale
                { method = "POST"
                , path = "/api/bank/imports/" ++ String.fromInt staged.id ++ "/" ++ action
                , key = key
                , body = Just body
                , decoder = decoder
                , toMsg = toMsg
                }
            , NoEffect
            )

        Nothing ->
            ( model, Cmd.none, NoEffect )


{-| Start (or restart) the transfer of one file: a new ticket, and the same key as the first
attempt, so a retry of a file that did arrive is stored once.
-}
begin : Locale.Locale -> Int -> Model -> ( Model, Cmd Msg )
begin locale id model =
    case List.filter (\u -> u.id == id) model.uploads |> List.head of
        Just entry ->
            let
                ticket =
                    entry.ticket + 1

                account =
                    Select.value model.account |> Maybe.withDefault 0
            in
            ( { model
                | uploads =
                    mapEntry id
                        (\u -> { u | ticket = ticket, status = UploadQueue.transferring { sent = 0, total = Just (File.size u.file) } })
                        model.uploads
              }
            , Api.upload locale
                { path = "/api/bank/imports"
                , key = "ledger-" ++ model.keys.seed ++ "-up-" ++ String.fromInt id
                , parts = [ Http.stringPart "bankAccountId" (String.fromInt account), Http.filePart "file" entry.file ]
                , tracker = tracker id
                , decoder = Api.Bank.importDecoder
                , toMsg = Uploaded id ticket
                }
            )

        Nothing ->
            ( model, Cmd.none )


mapEntry : Int -> (Entry -> Entry) -> List Entry -> List Entry
mapEntry id f =
    List.map
        (\u ->
            if u.id == id then
                f u

            else
                u
        )


{-| Only while the ticket is the one the transfer started with: a reply of a cancelled or
restarted transfer changes nothing.
-}
mapCurrent : Int -> Int -> (Entry -> Entry) -> List Entry -> List Entry
mapCurrent id ticket f =
    List.map
        (\u ->
            if u.id == id && u.ticket == ticket then
                f u

            else
                u
        )


toUpload : Entry -> UploadQueue.Upload Int
toUpload u =
    UploadQueue.upload { id = u.id, file = { name = File.name u.file, size = File.size u.file, mime = File.mime u.file } }
        |> UploadQueue.withStatus u.status



-- VIEW


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        step =
            case model.phase of
                Choose ->
                    0

                Columns ->
                    1

                _ ->
                    2
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = T.bankImport locale
            , subtitle = T.importIntro locale
            , back = Just ( Route.href Route.Bank, T.bank locale )
            , actions = []
            , badges = []
            }
        , Stepper.progress
            [ Stepper.current step, Stepper.ariaLabel (T.stepLabel locale), Stepper.settings settings ]
            [ Stepper.step (T.stepFile locale), Stepper.step (T.stepColumns locale), Stepper.step (T.stepReview locale) ]
        , case ( model.phase, model.staged ) of
            ( Columns, Just staged ) ->
                columnsStep settings model staged

            ( Review, Just staged ) ->
                reviewStep settings model staged

            ( Done, Just staged ) ->
                doneStep settings staged

            _ ->
                chooseStep settings model
        ]


chooseStep : Settings -> Model -> Html Msg
chooseStep settings model =
    let
        locale =
            Settings.locale settings

        accountOptions =
            Remote.map
                (List.map (\a -> Select.option a.id (Locale.pick locale { nb = a.nameNb, en = a.name } ++ " (" ++ a.accountCode ++ ")")))
                model.accounts

        sample variant =
            Link.view [ Link.settings settings ]
                (Link.serverFile { url = Api.Bank.sampleUrl variant, fileName = "ledger-statement-" ++ variant ++ ".csv" })
                (T.sampleName locale variant)
    in
    Card.view [ Card.title (T.stepFile locale), Card.headingLevel 2, Card.id "bank-import-choose" ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Select.view AccountMsg
                [ Select.label (T.bankAccountLabel locale)
                , Select.remote accountOptions
                , Select.onRetry ReloadAccounts
                , Select.required
                , Select.settings settings
                ]
                model.account
            , UploadQueue.view QueueMsg
                [ UploadQueue.accept [ ".csv", ".txt", "text/csv", "text/plain" ]
                , UploadQueue.maxSize 5242880
                , UploadQueue.maxFiles 1
                , UploadQueue.addImmediately
                , UploadQueue.onStart Start
                , UploadQueue.onRetry Start
                , UploadQueue.onCancel Cancel
                , UploadQueue.onRemove Remove
                , UploadQueue.settings settings
                ]
                { label = T.uploadLabel locale, ids = Ids.int, uploads = List.map toUpload model.uploads, onAdd = Add }
                model.queue
            , Text.caption (T.fileHelp locale)
            , failureAlert settings (T.uploadFailed locale) model.uploadProblem
            , Layout.stack [ Layout.gap 1 ]
                (Text.caption (T.sampleHeading locale) :: List.map sample [ "utf8", "cp1252", "iso" ])
            ]
        ]


{-| What the server said went wrong: its message and the text of each field.
-}
failureAlert : Settings -> String -> Maybe Api.Failure -> Html Msg
failureAlert settings title failure =
    case failure of
        Nothing ->
            Html.text ""

        Just f ->
            let
                reasons =
                    Dict.values f.fields
            in
            Alert.view
                [ Alert.tone Theme.Danger, Alert.title title, Alert.id "bank-import-failure", Alert.settings settings ]
                (if List.isEmpty reasons then
                    f.message

                 else
                    String.join " " reasons
                )


columnsStep : Settings -> Model -> Api.Bank.Import -> Html Msg
columnsStep settings model staged =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view
            [ Card.title (T.stepColumns locale)
            , Card.headingLevel 2
            , Card.id "bank-import-columns"
            , Card.subtitle (staged.filename ++ " - " ++ Locale.pick locale { nb = staged.bankAccountNameNb, en = staged.bankAccountName })
            ]
            [ Layout.stack [ Layout.gap 3 ]
                [ Mapping.view settings model.busy FieldMsg staged.mapping model.fields
                , if model.busy then
                    Text.caption (T.readingAgain locale)

                  else
                    Html.text ""
                , failureAlert settings (T.saveFailed locale) model.writeFailure
                ]
            ]
        , problemsAlert settings staged
        , Card.view [ Card.title (T.previewHeading locale), Card.headingLevel 2, Card.id "bank-import-preview" ]
            [ Table.view TableMsg
                [ Table.ariaLabel (T.previewHeading locale)
                , Table.settings settings
                , Table.columns (previewColumns settings)
                , Table.rowId Ids.int .rowNo
                , Table.remote (Remote.Loaded staged.rows)
                , Table.rowTone
                    (\r ->
                        if String.isEmpty r.problem then
                            Nothing

                        else
                            Just Theme.Danger
                    )
                ]
                model.table
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ Button.view
                [ Button.primary, Button.id "bank-import-continue", Button.ariaDisabled model.busy, Button.onClick (guard model ToReview), Button.settings settings ]
                (T.continueToReview locale)
            , Button.view
                [ Button.secondary, Button.id "bank-import-discard", Button.ariaDisabled model.busy, Button.onClick (guard model Discard), Button.settings settings ]
                (T.discard locale)
            ]
        ]


{-| A press while the file is being read again does nothing.
-}
guard : Model -> Msg -> Msg
guard model msg =
    if model.busy then
        NoOp

    else
        msg


problemsAlert : Settings -> Api.Bank.Import -> Html Msg
problemsAlert settings staged =
    if staged.errorCount == 0 then
        Html.text ""

    else
        Alert.viewWith [ Alert.tone Theme.Warning, Alert.id "bank-import-problems", Alert.settings settings ]
            [ Text.paragraph (T.problemsAlert (Settings.locale settings) staged.errorCount)
            , Layout.stack [ Layout.gap 1 ]
                (List.map (\r -> Text.caption (T.colRow (Settings.locale settings) ++ " " ++ String.fromInt r.rowNo ++ ": " ++ r.problem)) staged.problems)
            ]


previewColumns : Settings -> List (Table.Column Api.Bank.ImportRow Msg)
previewColumns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.int (Table.columnId "rowNo") (T.colRow locale) .rowNo [ Table.alignRight, Table.width 70, Table.unsortable ]
    , Table.text (Table.columnId "date") (T.colDate locale) (\r -> Ui.date settings r.date) [ Table.width 120, Table.unsortable ]
    , Table.text (Table.columnId "text") (T.colText locale) .text [ Table.minWidth 200, Table.unsortable ]
    , Table.money (Table.columnId "amount") (T.colAmount locale) .amount [ Table.unsortable ]
    , Table.text (Table.columnId "reference") (T.colReference locale) .reference [ Table.unsortable ]
    , Table.text (Table.columnId "kid") "KID" .kid [ Table.unsortable ]
    , Table.text (Table.columnId "counterparty") (T.colCounterparty locale) .counterparty [ Table.unsortable, Table.minWidth 160 ]
    , Table.badge (Table.columnId "status")
        (T.colStatus locale)
        (\r ->
            if not (String.isEmpty r.problem) then
                ( Theme.Danger, r.problem )

            else if r.duplicate then
                ( Theme.Neutral, T.rowDuplicate locale )

            else
                ( Theme.Success, T.rowNew locale )
        )
        [ Table.minWidth 200, Table.unsortable ]
    ]


reviewStep : Settings -> Model -> Api.Bank.Import -> Html Msg
reviewStep settings model staged =
    let
        locale =
            Settings.locale settings

        period =
            if String.isEmpty staged.fromDate then
                "-"

            else
                Ui.date settings staged.fromDate ++ " - " ++ Ui.date settings staged.toDate
    in
    Layout.stack [ Layout.gap 4 ]
        [ Card.view
            [ Card.title (T.reviewHeading locale)
            , Card.headingLevel 2
            , Card.id "bank-import-review"
            , Card.subtitle (staged.filename ++ " - " ++ Locale.pick locale { nb = staged.bankAccountNameNb, en = staged.bankAccountName })
            ]
            [ Layout.stack [ Layout.gap 3 ]
                [ Stat.row
                    [ Stat.view [ Stat.label (T.newLines locale), Stat.int staged.newCount, Stat.id "bank-import-new", Stat.settings settings ]
                    , Stat.view [ Stat.label (T.duplicateLines locale), Stat.int staged.duplicateCount, Stat.settings settings ]
                    , Stat.view [ Stat.label (T.withProblems locale), Stat.int staged.errorCount, Stat.settings settings ]
                    , Stat.view [ Stat.label (T.exactLabel locale), Stat.int staged.exactCount, Stat.caption (T.exactOf locale staged.exactCount staged.newCount), Stat.settings settings ]
                    , Stat.view [ Stat.label (T.colPeriod locale), Stat.value period, Stat.settings settings ]
                    ]
                , problemsAlert settings staged
                , failureAlert settings (T.cannotImport locale) model.writeFailure
                ]
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ Button.view
                [ Button.primary
                , Button.id "bank-import-commit"
                , Button.loading model.busy
                , Button.onClick Commit
                , Button.settings settings
                ]
                (T.importButton locale ++ " (" ++ String.fromInt staged.newCount ++ ")")
            , acceptButton settings model staged
            , Button.view [ Button.secondary, Button.id "bank-import-back", Button.ariaDisabled model.busy, Button.onClick (guard model ToColumns), Button.settings settings ] (T.back locale)
            , Button.view [ Button.ghost, Button.id "bank-import-discard", Button.ariaDisabled model.busy, Button.onClick (guard model Discard), Button.settings settings ] (T.discard locale)
            ]
        ]


acceptButton : Settings -> Model -> Api.Bank.Import -> Html Msg
acceptButton settings model staged =
    if staged.exactCount > 0 then
        Button.view
            [ Button.secondary
            , Button.id "bank-import-accept-exact"
            , Button.loading model.busy
            , Button.onClick CommitAccept
            , Button.settings settings
            ]
            (T.importAccept (Settings.locale settings) staged.exactCount)

    else
        Html.text ""


doneStep : Settings -> Api.Bank.Import -> Html Msg
doneStep settings staged =
    let
        locale =
            Settings.locale settings
    in
    Card.view [ Card.title (T.doneTitle locale), Card.headingLevel 2, Card.id "bank-import-done" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Alert.view
                [ Alert.tone Theme.Success, Alert.id "bank-import-result", Alert.settings settings ]
                (T.doneText locale staged.newCount staged.duplicateCount (Locale.pick locale { nb = staged.bankAccountNameNb, en = staged.bankAccountName })
                    ++ T.postedText locale staged.acceptedCount staged.rulesCount
                )
            , Layout.row [ Layout.gap 3, Layout.wrap ]
                [ Button.view
                    [ Button.primary, Button.id "bank-import-to-bank", Button.href (Link.internal (Route.href Route.Bank)), Button.settings settings ]
                    (T.goToBank locale)
                , Button.view
                    [ Button.secondary, Button.id "bank-import-reconcile", Button.href (Link.internal (Route.href (Route.Reconcile staged.bankAccountId))), Button.settings settings ]
                    (Reconcile.reconcileLink locale)
                , Button.view [ Button.secondary, Button.id "bank-import-another", Button.onClick Another, Button.settings settings ] (T.importAnother locale)
                ]
            ]
        ]
