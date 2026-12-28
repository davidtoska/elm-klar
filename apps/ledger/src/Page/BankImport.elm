module Page.BankImport exposing (Model, Msg, init, subscriptions, update, view)

{-| The statement import (screen 16), in three steps. (1) The bank account and a CSV file in the
`UploadQueue` (recipe 9): the file goes up as multipart with one Idempotency-Key, and the server
stages its rows. (2) The columns the server guessed, as settings the person corrects; every
change reads the file again and shows the first rows as they are now read, with a problem on
the row that has one. (3) The counts, and the import itself, which writes the new lines. An import that
was left has an address of its own, `/bank/import/:id`, which opens at step 2.
-}

import Api
import Api.Bank
import Copy
import Copy.Bank as T
import File exposing (File)
import Html exposing (Html)
import Http
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Page.BankImportParts as Parts
import Page.BankMapping as Mapping
import Route
import Ui exposing (Effect(..))


type Phase
    = Choose
    | Columns
    | Review
    | Done


type alias Entry =
    { id : Int, key : String, file : File, status : UploadQueue.Status, ticket : Int }


type alias Model =
    { keys : KlarApi.Keys
    , accounts : Remote (List Api.Bank.BankAccount)
    , account : Select.State Int
    , queue : UploadQueue.State
    , uploads : List Entry
    , nextId : Int
    , uploadProblem : Maybe Remote.Problem
    , resumed : Maybe Int
    , left : Remote Api.Bank.Import
    , staged : Maybe Api.Bank.Import
    , fields : Mapping.Fields
    , phase : Phase
    , ticket : Int
    , busy : Bool
    , writeFailure : Maybe Remote.Problem
    , table : Table.State Int
    }


type Msg
    = GotLeft (Result Remote.Problem Api.Bank.Import)
    | ReloadLeft
    | GotAccounts (Result Remote.Problem (List Api.Bank.BankAccount))
    | AccountMsg (Select.Msg Int)
    | QueueMsg UploadQueue.Msg
    | Add (List File)
    | Start Int
    | Progress Int Int Http.Progress
    | Uploaded Int Int (Result Remote.Problem Api.Bank.Import)
    | Cancel Int
    | Remove Int
    | FieldMsg String (Select.Msg String)
    | Mapped Int (KlarApi.Reply Api.Bank.Import)
    | ToReview
    | ToColumns
    | Commit
    | CommitAccept
    | Committed (KlarApi.Reply Api.Bank.Import)
    | Discard
    | Discarded (KlarApi.Reply ())
    | Another
    | ReloadAccounts
    | TableMsg Table.Msg
    | NoOp


{-| `resumed` is the import of the address, one that was left before it was finished.
-}
init : String -> Maybe Int -> ( Model, Cmd Msg )
init seed resumed =
    ( { keys = KlarApi.keys seed
      , accounts = Remote.NotAsked |> Remote.refresh
      , account = Select.init "bank-import-account"
      , queue = UploadQueue.init "bank-upload"
      , uploads = []
      , nextId = 1
      , uploadProblem = Nothing
      , resumed = resumed
      , left =
            if resumed == Nothing then
                Remote.NotAsked

            else
                Remote.refresh Remote.NotAsked
      , staged = Nothing
      , fields = Mapping.init
      , phase = Choose
      , ticket = 0
      , busy = False
      , writeFailure = Nothing
      , table = Table.init "bank-import-rows"
      }
    , Cmd.batch [ loadAccounts, loadLeft resumed ]
    )


loadLeft : Maybe Int -> Cmd Msg
loadLeft resumed =
    case resumed of
        Just id ->
            Ui.get ("/api/bank/imports/" ++ String.fromInt id) Api.Bank.importDecoder GotLeft

        Nothing ->
            Cmd.none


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

        GotLeft result ->
            let
                ( left, effect ) =
                    Ui.settle model.left result
            in
            case result of
                Ok found ->
                    if found.status == "staged" then
                        ( { model | left = left, staged = Just found, fields = Mapping.sync found.mapping model.fields, phase = Columns }
                        , Klar.focus "bank-import-columns" NoOp
                        , effect
                        )

                    else
                        ( { model | left = left }, Cmd.none, effect )

                Err _ ->
                    ( { model | left = left }, Cmd.none, effect )

        ReloadLeft ->
            ( { model | left = Remote.refresh model.left }, loadLeft model.resumed, NoEffect )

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
                ( keys, entries ) =
                    List.indexedMap Tuple.pair files
                        |> List.foldl
                            (\( i, f ) ( before, made ) ->
                                let
                                    ( after, key ) =
                                        KlarApi.newKey before
                                in
                                ( after, made ++ [ { id = model.nextId + i, key = key, file = f, status = UploadQueue.pending, ticket = 0 } ] )
                            )
                            ( model.keys, [] )

                added =
                    { model
                        | keys = keys
                        , uploads = model.uploads ++ entries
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
                | uploads = mapCurrent id ticket (\u -> { u | status = UploadQueue.failed failure }) model.uploads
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
                                ticket =
                                    model.ticket + 1

                                ( keys, send ) =
                                    Ui.writeAnew locale
                                        { method = "PUT"
                                        , url = "/api/bank/imports/" ++ String.fromInt staged.id ++ "/mapping"
                                        , body = Just (Api.Bank.encodeMapping guess mapping)
                                        }
                                        Api.Bank.importDecoder
                                        (Mapped ticket)
                                        model.keys
                            in
                            ( { base | keys = keys, ticket = ticket, busy = True, writeFailure = Nothing }
                            , Cmd.batch [ Cmd.map (FieldMsg key) cmd, send ]
                            , NoEffect
                            )

                        Nothing ->
                            ( base, Cmd.map (FieldMsg key) cmd, NoEffect )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Mapped ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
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

        Committed reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok staged ->
                    ( { model | keys = keys, busy = False, staged = Just staged, phase = Done }, Klar.focus "bank-import-done" NoOp, NoEffect )

                Err failure ->
                    ( { model | keys = keys, busy = False, writeFailure = Just failure }, Cmd.none, Ui.unauthorized failure )

        Discard ->
            write locale "discard" (Encode.object []) Discarded (Decode.succeed ()) model

        Discarded reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok () ->
                    startOver { model | keys = keys }

                Err failure ->
                    ( { model | keys = keys, busy = False, writeFailure = Just failure }, Cmd.none, Ui.unauthorized failure )

        Another ->
            startOver model

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )


{-| Back to the first step. At the address of one import that is another address.
-}
startOver : Model -> ( Model, Cmd Msg, Effect )
startOver model =
    if model.resumed == Nothing then
        ( reset model, Cmd.batch [ loadAccounts, Klar.focus "bank-upload" NoOp ], NoEffect )

    else
        ( model, Cmd.none, GoTo (Route.href (Route.BankImport Nothing)) )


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
    -> (KlarApi.Reply a -> Msg)
    -> Decode.Decoder a
    -> Model
    -> ( Model, Cmd Msg, Effect )
write locale action body toMsg decoder model =
    case model.staged of
        Just staged ->
            let
                ( keys, send ) =
                    Ui.write locale
                        { method = "POST"
                        , url = "/api/bank/imports/" ++ String.fromInt staged.id ++ "/" ++ action
                        , body = Just body
                        }
                        decoder
                        toMsg
                        model.keys
            in
            ( { model | keys = keys, busy = True, writeFailure = Nothing }, send, NoEffect )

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
                , key = entry.key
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
        , if model.phase == Choose && model.resumed /= Nothing then
            -- on its way, or not waiting any more: there is no step to be at
            Html.text ""

          else
            Stepper.progress
                [ Stepper.current step, Stepper.ariaLabel (T.stepLabel locale), Stepper.settings settings ]
                [ Stepper.step (T.stepFile locale), Stepper.step (T.stepColumns locale), Stepper.step (T.stepReview locale) ]
        , case ( model.phase, model.staged ) of
            ( Columns, Just staged ) ->
                columnsStep settings model staged

            ( Review, Just staged ) ->
                reviewStep settings model staged

            ( Done, Just staged ) ->
                Parts.doneStep settings Another staged

            _ ->
                if model.resumed == Nothing then
                    chooseStep settings model

                else
                    Layout.stack [ Layout.gap 4 ]
                        (RemoteView.view
                            [ RemoteView.onRetry ReloadLeft, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                            model.left
                            (\left -> [ Parts.notWaiting settings left ])
                        )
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
            , Parts.failureAlert settings (T.uploadFailed locale) model.uploadProblem
            , Layout.stack [ Layout.gap 1 ]
                (Text.caption (T.sampleHeading locale) :: List.map sample [ "utf8", "cp1252", "iso" ])
            ]
        ]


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
                , Parts.failureAlert settings (T.saveFailed locale) model.writeFailure
                ]
            ]
        , Parts.problemsAlert settings staged
        , Card.view [ Card.title (T.previewHeading locale), Card.headingLevel 2, Card.id "bank-import-preview" ]
            [ Table.view TableMsg
                [ Table.ariaLabel (T.previewHeading locale)
                , Table.settings settings
                , Table.columns (Parts.previewColumns settings)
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
                , Parts.problemsAlert settings staged
                , Parts.failureAlert settings (T.cannotImport locale) model.writeFailure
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
