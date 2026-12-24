module Page.Import exposing (Model, Msg, Step, enter, init, overlays, update, view)

{-| CSV import (plan screen 6). `/orders/import` takes the shipper and the file and lists the
earlier batches; `/orders/import/:id` is one batch: correct the rows with problems, then import
the valid ones once. The batch lives on the server, so a reload or a link comes back to it.
-}

import Api exposing (Failure)
import Api.Customers as Customers exposing (Hit)
import Api.Import as Import exposing (Batch, Detail, Row)
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Import as Words
import Dict
import File exposing (File)
import Html exposing (Html)
import Http
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DataGrid as Grid
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Stat as Stat
import Klar.Stepper as Stepper
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.UploadQueue as UploadQueue
import Page.Import.Grid as ImportGrid
import Ui


type alias Upload =
    { file : File, key : String, status : UploadQueue.Status }


type alias Model =
    { shipper : Select.State Int
    , hits : Remote (List Hit)
    , picker : UploadQueue.State
    , upload : Maybe Upload
    , batches : Remote (List Batch)
    , history : Table.State Int
    , id : Maybe Int
    , detail : Remote Detail
    , grid : ImportGrid.State
    , table : Table.State Int
    , commit : ConfirmDialog.State
    , discard : ConfirmDialog.State
    , saving : Bool
    , notice : Maybe ( Theme.Tone, String )
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = ShipperMsg (Select.Msg Int)
    | GotHits String (Result Failure (List Hit))
    | RetryHits
    | PickerMsg UploadQueue.Msg
    | Chosen (List File)
    | Send Int
    | Cancel Int
    | Remove Int
    | Progress Http.Progress
    | Uploaded (Result Failure Detail)
    | GotBatches (Result Failure (List Batch))
    | Reload
    | HistoryMsg Table.Msg
    | GotDetail Int (Result Failure Detail)
    | GridMsg Grid.Msg
    | TableMsg Table.Msg
    | Save
    | Saved (Result Failure Detail)
    | AskCommit
    | CommitMsg ConfirmDialog.Msg
    | Commit
    | Committed (Result Failure Detail)
    | AskDiscard
    | DiscardMsg ConfirmDialog.Msg
    | Discard
    | Discarded (Result Failure Detail)
    | NoOp


type alias Step =
    { model : Model, cmd : Cmd Msg, go : Maybe String, dirty : Bool, expired : Maybe Failure }


init : String -> Model
init seed =
    { shipper = Select.init "import-shipper"
    , hits = Remote.NotAsked
    , picker = UploadQueue.init "import-file"
    , upload = Nothing
    , batches = Remote.NotAsked
    , history = Table.init "import-history"
    , id = Nothing
    , detail = Remote.NotAsked
    , grid = ImportGrid.init
    , table = Table.init "import-valid"
    , commit = ConfirmDialog.init "import-commit"
    , discard = ConfirmDialog.init "import-discard"
    , saving = False
    , notice = Nothing
    , attempt = Nothing
    , seed = seed
    , counter = 0
    }


tracker : String
tracker =
    "import-upload"


batchUrl : Int -> String -> String
batchUrl id rest =
    "/api/imports/" ++ String.fromInt id ++ rest


{-| Opening the page: a fresh start page, or the batch of the address.
-}
enter : Context -> String -> Maybe Int -> Model -> Step
enter ctx seed id old =
    let
        fresh =
            init seed

        ready =
            { fresh | id = id, batches = Remote.refresh old.batches, counter = old.counter }
    in
    case id of
        Just batch ->
            step ctx { ready | detail = Remote.Loading } (Api.get (batchUrl batch "") Import.detailDecoder (GotDetail batch))

        Nothing ->
            step ctx { ready | hits = Remote.Loading } (Cmd.batch [ search "", loadBatches ])


loadBatches : Cmd Msg
loadBatches =
    Api.get "/api/imports" Import.batchesDecoder GotBatches


search : String -> Cmd Msg
search text =
    Api.get (Customers.searchUrl text) Customers.hitsDecoder (GotHits text)


step : Context -> Model -> Cmd Msg -> Step
step ctx model cmd =
    { model = model, cmd = cmd, go = Nothing, dirty = not (List.isEmpty (edited ctx model)), expired = Nothing }


failing : Result Failure a -> Step -> Step
failing result next =
    case result of
        Err f ->
            { next | expired = Just f }

        Ok _ ->
            next


problemRows : Detail -> List Row
problemRows detail =
    List.filter (\r -> not (Dict.isEmpty r.problems)) detail.rows


edited : Context -> Model -> List Row
edited ctx model =
    case Remote.toMaybe model.detail of
        Just detail ->
            if detail.batch.status == "parsed" then
                ImportGrid.changes ctx (problemRows detail) model.grid

            else
                []

        Nothing ->
            []


{-| The batch as the server answered it.
-}
land : Context -> Detail -> Model -> Model
land ctx detail model =
    { model | detail = Remote.Loaded detail, grid = ImportGrid.settle ctx (problemRows detail) model.grid, attempt = Nothing, saving = False }


write : String -> String -> String -> E.Value -> (Result Failure Detail -> Msg) -> Model -> ( Model, Cmd Msg )
write purpose method path body toMsg model =
    let
        ( key, remembered ) =
            Ui.attemptKey (model.seed ++ "-" ++ purpose ++ "-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
    in
    ( { model | attempt = remembered, counter = model.counter + 1 }
    , Api.send method path (Just key) (Just body) Import.detailDecoder toMsg
    )


update : Context -> Msg -> Model -> Step
update ctx msg model =
    let
        still next cmd =
            step ctx next cmd

        withBatch act =
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( next, cmd ) =
                            act detail
                    in
                    still next cmd

                Nothing ->
                    still model Cmd.none

        version detail =
            ( "version", E.int detail.batch.version )
    in
    case msg of
        ShipperMsg inner ->
            let
                ( shipper, cmd ) =
                    Select.update inner model.shipper

                asked =
                    if Select.query shipper /= Select.query model.shipper then
                        search (Select.query shipper)

                    else
                        Cmd.none
            in
            still { model | shipper = shipper } (Cmd.batch [ Cmd.map ShipperMsg cmd, asked ])

        GotHits text result ->
            if text /= "" && text /= Select.query model.shipper then
                still model Cmd.none

            else
                still { model | hits = Remote.settle model.hits (Result.mapError Api.failureProblem result) } Cmd.none |> failing result

        RetryHits ->
            still { model | hits = Remote.refresh model.hits } (search (Select.query model.shipper))

        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    UploadQueue.update inner model.picker
            in
            still { model | picker = picker } (Cmd.map PickerMsg cmd)

        Chosen files ->
            case List.head files of
                Just file ->
                    let
                        next =
                            { model | picker = UploadQueue.clear model.picker, counter = model.counter + 1, upload = Just { file = file, key = model.seed ++ "-file-" ++ String.fromInt model.counter, status = UploadQueue.pending } }
                    in
                    send ctx next (Klar.focus "import-file-choose" NoOp)

                Nothing ->
                    still model Cmd.none

        Send _ ->
            send ctx model Cmd.none

        Cancel _ ->
            still { model | upload = Maybe.map (\u -> { u | status = UploadQueue.cancelled }) model.upload } (Http.cancel tracker)

        Remove _ ->
            still { model | upload = Nothing } (Cmd.batch [ Http.cancel tracker, Klar.focus "import-file-choose" NoOp ])

        Progress (Http.Sending sent) ->
            still { model | upload = Maybe.map (\u -> { u | status = UploadQueue.transferring { sent = sent.sent, total = Just sent.size } }) model.upload } Cmd.none

        Progress (Http.Receiving _) ->
            still model Cmd.none

        Uploaded (Ok detail) ->
            let
                next =
                    still { model | upload = Maybe.map (\u -> { u | status = UploadQueue.completed }) model.upload } Cmd.none
            in
            { next | go = Just ("/orders/import/" ++ String.fromInt detail.batch.id) }

        Uploaded (Err f) ->
            still { model | upload = Maybe.map (\u -> { u | status = UploadQueue.failed (uploadProblem f) }) model.upload } Cmd.none |> failing (Err f)

        GotBatches result ->
            still { model | batches = Remote.settle model.batches (Result.mapError Api.failureProblem result) } Cmd.none |> failing result

        Reload ->
            case model.id of
                Just id ->
                    still { model | detail = Remote.refresh model.detail } (Api.get (batchUrl id "") Import.detailDecoder (GotDetail id))

                Nothing ->
                    still { model | batches = Remote.refresh model.batches } loadBatches

        HistoryMsg inner ->
            Table.update inner model.history |> (\( table, cmd ) -> still { model | history = table } (Cmd.map HistoryMsg cmd))

        GotDetail id result ->
            if model.id /= Just id then
                still model Cmd.none

            else
                case result of
                    Ok detail ->
                        still (land ctx detail model) Cmd.none

                    Err f ->
                        still { model | detail = Remote.settle model.detail (Err (Api.failureProblem f)) } Cmd.none |> failing result

        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> still { model | grid = grid } (Cmd.map GridMsg cmd))

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> still { model | table = table } (Cmd.map TableMsg cmd))

        Save ->
            if model.saving then
                still model Cmd.none

            else
                withBatch
                    (\detail ->
                        write "rows"
                            "PUT"
                            (batchUrl detail.batch.id "/rows")
                            (E.object [ version detail, ( "rows", E.list Import.encodeRow (edited ctx model) ) ])
                            Saved
                            { model | saving = True, notice = Nothing }
                    )

        Saved (Ok detail) ->
            still (land ctx detail { model | notice = Just ( Theme.Success, Words.word ctx.locale "saved" ) }) Cmd.none

        Saved (Err f) ->
            still { model | saving = False, attempt = Ui.attemptAnswered (Just f) model.attempt, notice = Just ( Theme.Danger, Failure.text ctx.locale f ) } Cmd.none |> failing (Err f)

        AskCommit ->
            ConfirmDialog.open "import-commit-open" model.commit |> (\( dialog, cmd ) -> still { model | commit = dialog, notice = Nothing } (Cmd.map CommitMsg cmd))

        CommitMsg inner ->
            ConfirmDialog.update inner model.commit |> (\( dialog, cmd ) -> still { model | commit = dialog } (Cmd.map CommitMsg cmd))

        Commit ->
            withBatch (\detail -> write "commit" "POST" (batchUrl detail.batch.id "/commit") (E.object [ version detail ]) Committed { model | commit = ConfirmDialog.setBusy model.commit })

        Committed (Ok detail) ->
            ConfirmDialog.close model.commit |> (\( dialog, cmd ) -> still (land ctx detail { model | commit = dialog }) (Cmd.map CommitMsg cmd))

        Committed (Err f) ->
            still { model | commit = ConfirmDialog.setFailed (Api.failureProblem f) model.commit, attempt = Ui.attemptAnswered (Just f) model.attempt } Cmd.none |> failing (Err f)

        AskDiscard ->
            ConfirmDialog.open "import-discard-open" model.discard |> (\( dialog, cmd ) -> still { model | discard = dialog, notice = Nothing } (Cmd.map DiscardMsg cmd))

        DiscardMsg inner ->
            ConfirmDialog.update inner model.discard |> (\( dialog, cmd ) -> still { model | discard = dialog } (Cmd.map DiscardMsg cmd))

        Discard ->
            withBatch (\detail -> write "discard" "POST" (batchUrl detail.batch.id "/discard") (E.object [ version detail ]) Discarded { model | discard = ConfirmDialog.setBusy model.discard })

        Discarded (Ok detail) ->
            ConfirmDialog.close model.discard |> (\( dialog, cmd ) -> still (land ctx detail { model | discard = dialog }) (Cmd.map DiscardMsg cmd))

        Discarded (Err f) ->
            still { model | discard = ConfirmDialog.setFailed (Api.failureProblem f) model.discard, attempt = Ui.attemptAnswered (Just f) model.attempt } Cmd.none |> failing (Err f)

        NoOp ->
            still model Cmd.none


{-| A refused file says why in the field `file` (or `customerId`); that text is the row's reason.
-}
uploadProblem : Failure -> Remote.Problem
uploadProblem f =
    Api.failureProblem
        (case Dict.values f.fields of
            first :: _ ->
                { f | message = first }

            [] ->
                f
        )


send : Context -> Model -> Cmd Msg -> Step
send ctx model more =
    case ( model.upload, Select.value model.shipper ) of
        ( Just upload, Just customer ) ->
            step ctx
                { model | upload = Just { upload | status = UploadQueue.transferring { sent = 0, total = Just (File.size upload.file) } } }
                (Cmd.batch [ more, Api.upload ("/api/imports?customer=" ++ String.fromInt customer) (upload.key ++ "-" ++ String.fromInt customer) tracker upload.file Import.detailDecoder Uploaded ])

        _ ->
            step ctx model more



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    case Remote.toMaybe model.detail of
        Nothing ->
            []

        Just { batch } ->
            [ ConfirmDialog.view CommitMsg
                [ ConfirmDialog.message (Words.counts ctx.locale { new = batch.newAddresses, left = batch.problems })
                , ConfirmDialog.confirmLabel (Words.commit ctx.locale (batch.rows - batch.problems))
                , ConfirmDialog.onConfirm Commit
                , ConfirmDialog.settings ctx.settings
                ]
                model.commit
                (Words.commitTitle ctx.locale (batch.rows - batch.problems))
            , ConfirmDialog.view DiscardMsg
                [ ConfirmDialog.tone Theme.Danger
                , ConfirmDialog.message (Words.word ctx.locale "discardBody")
                , ConfirmDialog.confirmLabel (Words.word ctx.locale "discard")
                , ConfirmDialog.onConfirm Discard
                , ConfirmDialog.settings ctx.settings
                ]
                model.discard
                (Words.word ctx.locale "discardTitle")
            ]


view : Context -> Model -> Html Msg
view ctx model =
    case model.id of
        Nothing ->
            startView ctx model

        Just _ ->
            batchView ctx model


steps : Context -> Int -> String -> Html Msg
steps ctx current last =
    let
        word =
            Words.word ctx.locale
    in
    Stepper.view [ Stepper.current current, Stepper.ariaLabel (word "steps"), Stepper.settings ctx.settings ]
        [ Stepper.step (word "stepFile"), Stepper.step (word "stepCheck"), Stepper.step (word last) ]


startView : Context -> Model -> Html Msg
startView ctx model =
    let
        word =
            Words.word ctx.locale

        settings =
            ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (word "title") ]
        , steps ctx 0 "stepDone"
        , Card.view []
            [ Layout.stack [ Layout.gap 4 ]
                [ Select.view ShipperMsg
                    [ Select.label (word "shipper")
                    , Select.hint (word "shipperHint")
                    , Select.serverSearch
                    , Select.placeholder (word "searchShipper")
                    , Select.searchPlaceholder (word "searchShipper")
                    , Select.remote (Remote.map (List.map (\h -> Select.option h.id (h.name ++ " · " ++ h.number))) model.hits)
                    , Select.onRetry RetryHits
                    , Select.settings settings
                    ]
                    model.shipper
                , Text.muted (word "fileHint")
                , Link.view [ Link.id "import-template", Link.settings settings ] (Link.serverFile { url = "/api/imports/template.csv", fileName = "fleet-import.csv" }) (word "template")
                , if Select.value model.shipper == Nothing then
                    Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (word "chooseShipper")

                  else
                    Html.text ""
                , UploadQueue.view PickerMsg
                    [ UploadQueue.accept [ ".csv" ]
                    , UploadQueue.maxSize 2000000
                    , UploadQueue.maxFiles 1
                    , UploadQueue.addImmediately
                    , UploadQueue.disabled (Select.value model.shipper == Nothing)
                    , UploadQueue.onStart Send
                    , UploadQueue.onRetry Send
                    , UploadQueue.onCancel Cancel
                    , UploadQueue.onRemove Remove
                    , UploadQueue.settings settings
                    ]
                    { label = word "file"
                    , ids = Ids.int
                    , uploads =
                        case model.upload of
                            Just u ->
                                [ UploadQueue.upload { id = 1, file = { name = File.name u.file, size = File.size u.file, mime = File.mime u.file } } |> UploadQueue.withStatus u.status ]

                            Nothing ->
                                []
                    , onAdd = Chosen
                    }
                    model.picker
                ]
            ]
        , Text.heading (word "history")
        , Table.view HistoryMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .filename
            , Table.remote model.batches
            , Table.onRetry Reload
            , Table.columns
                [ Table.link (Table.columnId "file") (word "file") { text = .filename, target = \b -> Link.internal ("/orders/import/" ++ String.fromInt b.id) } [ Table.minWidth 180 ]
                , Table.text (Table.columnId "shipper") (word "shipper") .customerName [ Table.minWidth 160 ]
                , Table.status (Table.columnId "status") (word "status") (\b -> ( tone b.status, Words.status ctx.locale b.status )) []
                , Table.int (Table.columnId "rows") (word "rows") .rows []
                , Table.int (Table.columnId "problems") (word "problems") .problems []
                , Table.int (Table.columnId "orders") (word "orders") .orders []
                , Table.text (Table.columnId "by") (word "by") .createdBy []
                , Table.text (Table.columnId "at") (word "at") (.createdAt >> Ui.dateTimeText settings) []
                ]
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (word "history")
            , Table.emptyState [ EmptyState.title (word "noHistory"), EmptyState.description (word "noHistoryBody") ]
            , Table.settings settings
            ]
            model.history
        ]


tone : String -> Theme.Tone
tone status =
    case status of
        "committed" ->
            Theme.Success

        "parsed" ->
            Theme.Warning

        _ ->
            Theme.Neutral


batchView : Context -> Model -> Html Msg
batchView ctx model =
    let
        word =
            Words.word ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view [ PageHeader.title (Remote.toMaybe model.detail |> Maybe.map (.batch >> .filename) |> Maybe.withDefault (word "title")) ]
            :: RemoteView.view [ RemoteView.id "import-load", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ] model.detail (batchBody ctx model)
        )


batchBody : Context -> Model -> Detail -> List (Html Msg)
batchBody ctx model detail =
    let
        word =
            Words.word ctx.locale

        settings =
            ctx.settings

        batch =
            detail.batch

        ready =
            batch.rows - batch.problems

        open =
            batch.status == "parsed"

        dirty =
            not (List.isEmpty (edited ctx model))

        stat label n =
            Stat.view [ Stat.label (word label), Stat.int n, Stat.settings settings ]

        rows =
            problemRows detail

        download =
            Link.view [ Link.id "import-problems", Link.settings settings ] (Link.serverFile { url = batchUrl batch.id "/problems.csv", fileName = "fleet-import-problems.csv" }) (word "download")
    in
    List.filterMap identity
        [ Just
            (case batch.status of
                "committed" ->
                    steps ctx 2 "stepDone"

                "discarded" ->
                    steps ctx 2 "stepDiscarded"

                _ ->
                    steps ctx 1 "stepDone"
            )
        , Just (Text.muted (word "shipper" ++ ": " ++ batch.customerName ++ " · " ++ batch.createdBy ++ " · " ++ Ui.dateTimeText settings batch.createdAt))
        , case batch.status of
            "committed" ->
                Just
                    (Alert.view
                        [ Alert.tone Theme.Success
                        , Alert.polite
                        , Alert.id "import-done"
                        , Alert.settings settings
                        ]
                        (Words.done ctx.locale batch.orders)
                    )

            "discarded" ->
                Just (Alert.view [ Alert.tone Theme.Info, Alert.id "import-discarded", Alert.settings settings ] (word "discarded"))

            _ ->
                Nothing
        , if open then
            Nothing

          else
            Just
                (Layout.row [ Layout.gap 3, Layout.wrap ]
                    ((if batch.orders > 0 then
                        [ Button.view [ Button.primary, Button.id "import-orders", Button.href (Link.internal ("/orders?import=" ++ String.fromInt batch.id)), Button.settings settings ] (word "showOrders") ]

                      else
                        []
                     )
                        ++ [ Button.view [ Button.secondary, Button.id "import-another", Button.href (Link.internal "/orders/import"), Button.settings settings ] (word "another") ]
                    )
                )
        , model.notice |> Maybe.map (\( noticeTone, text ) -> Alert.view [ Alert.tone noticeTone, Alert.polite, Alert.id "import-notice", Alert.settings settings ] text)
        , Just (Stat.row [ stat "rows" batch.rows, stat "valid" ready, stat "problems" batch.problems, stat "newAddresses" batch.newAddresses ])
        , if open then
            Just
                (Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
                    ([ Button.view [ Button.primary, Button.id "import-commit-open", Button.disabled (ready == 0 || dirty || model.saving), Button.onClick AskCommit, Button.settings settings ] (Words.commit ctx.locale ready)
                     , Button.view [ Button.secondary, Button.id "import-discard-open", Button.disabled model.saving, Button.onClick AskDiscard, Button.settings settings ] (word "discard")
                     ]
                        ++ (if dirty then
                                [ Text.muted (word "unsaved") ]

                            else
                                []
                           )
                    )
                )

          else
            Nothing
        , if List.isEmpty rows then
            Nothing

          else
            Just
                (Card.view
                    [ Card.title
                        (word
                            (if open then
                                "problemRows"

                             else
                                "problemsLeft"
                            )
                        )
                    , Card.headingLevel 2
                    ]
                    [ Layout.stack [ Layout.gap 3 ]
                        (if open then
                            [ Text.muted (word "problemHint")
                            , problemList ctx rows
                            , Grid.view GridMsg (ImportGrid.attributes ctx rows) model.grid
                            , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter ]
                                [ Button.view [ Button.secondary, Button.id "import-save", Button.loading model.saving, Button.onClick Save, Button.settings settings ] (word "save"), download ]
                            ]

                         else
                            [ download ]
                        )
                    ]
                )
        , Just
            (Text.heading
                (word
                    (if batch.status == "committed" then
                        "importedRows"

                     else
                        "validRows"
                    )
                )
            )
        , Just (validTable ctx model (List.filter (\r -> Dict.isEmpty r.problems) detail.rows))
        ]


{-| What is wrong, row by row, in full; past twenty rows the file of problems has the rest.
-}
problemList : Context -> List Row -> Html Msg
problemList ctx rows =
    let
        shown =
            List.take 20 rows
    in
    Layout.stack [ Layout.gap 1 ]
        (List.map Text.paragraph <|
            List.map
                (\row ->
                    Words.word ctx.locale "line"
                        ++ " "
                        ++ String.fromInt row.line
                        ++ ": "
                        ++ (Dict.toList row.problems |> List.map (\( field, text ) -> Words.word ctx.locale field ++ ": " ++ text) |> String.join " ")
                )
                shown
                ++ (if List.length rows > 20 then
                        [ Words.more ctx.locale (List.length rows - 20) ]

                    else
                        []
                   )
        )


validTable : Context -> Model -> List Row -> Html Msg
validTable ctx model rows =
    let
        word =
            Words.word ctx.locale

        col name get attributes =
            Table.text (Table.columnId name) (word name) get attributes
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .line
        , Table.rowLabel .recipientName
        , Table.remote (Remote.Loaded rows)
        , Table.columns
            [ Table.int (Table.columnId "line") (word "line") .line []
            , col "recipientName" .recipientName [ Table.minWidth 150 ]
            , col "address"
                (\r ->
                    r.street
                        ++ ", "
                        ++ r.postalCode
                        ++ (if r.newAddress then
                                " (" ++ word "new" ++ ")"

                            else
                                ""
                           )
                )
                [ Table.minWidth 220 ]
            , col "dueOn" .dueOn []
            , col "window" (\r -> r.windowFrom ++ " – " ++ r.windowTo) []
            , col "weight" .weight []
            , col "parcels" .parcels []
            , col "reference" .reference []
            ]
        , Table.searchable
        , Table.searchPlaceholder (word "searchRows")
        , Table.pageSizes [ 25, 50, 100 ]
        , Table.ariaLabel (word "validRows")
        , Table.emptyState [ EmptyState.title (word "noValid"), EmptyState.description (word "noValidBody") ]
        , Table.noMatchState [ EmptyState.title (word "noValid") ]
        , Table.settings ctx.settings
        ]
        model.table
