module Page.Receiving exposing (Model, Msg, Out(..), enter, init, isDirty, overlays, update, view)

{-| Screen 16, the receiving desk (H18). Left: the purchases and transfers expected for my
warehouses, late first (`P/receiving`). Right: the chosen purchase's open lines in a `DataGrid`
(received now, damaged, bin), a scan field above it (an EAN-13 or a SKU adds 1 to a line; unknown
codes and codes over the open quantity are reported and counted), a bin for the whole receipt, a
note, evidence files (`UploadQueue`, staged on the purchase at once) and "Post receipt" (one
`receive-lines` command). After posting a toast says so, the list reloads and the next purchase is
selected with focus on it. A row that is not received now leaves the grid with `onRemove`.
-}

import Api exposing (Failure)
import Api.Receiving as Receiving exposing (Item, Posted)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Receiving as T
import Date.Text
import Dict exposing (Dict)
import File exposing (File)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar
import Klar.Alert as Alert
import Klar.Autocomplete as Autocomplete
import Klar.Button as Button
import Klar.DataGrid as Grid
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings exposing (Settings)
import Klar.Splitter as Splitter
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Toast as Toast
import Klar.UploadQueue as UploadQueue
import Page.ReceivingParts exposing (Desk, Row, Up, UpState(..), nextAfter, postedRows, rowsOf, scanNote, successorOf, toUpload)
import Scan


type alias Model =
    { items : Remote (List Item)
    , selected : Maybe String
    , rows : List Row
    , grid : Grid.State String
    , scan : String
    , scanNote : Maybe ( Theme.Tone, String )
    , counts : Scan.Tally
    , split : Splitter.State
    , bin : Autocomplete.State String
    , note : String
    , queue : UploadQueue.State
    , uploads : List Up
    , nextUpload : Int
    , busy : Bool
    , sequence : Int
    , problems : List String
    , notice : Maybe String
    , successor : Maybe String
    , posted : Bool
    , toast : Toast.State Msg
    , desks : Dict String Desk
    }


type Msg
    = Loaded (Result Failure (List Item))
    | Retry
    | Choose String
    | GridMsg Grid.Msg
    | RemoveRow String
    | ScanInput String
    | ScanEnter
    | SplitMsg Splitter.Msg
    | BinMsg (Autocomplete.Msg String)
    | NoteInput String
    | QueueMsg UploadQueue.Msg
    | AddFiles (List File)
    | StagedReply Int (Result Failure Outcome)
    | RemoveUpload Int
    | RetryUpload Int
    | Post
    | PostReply String (Result Failure Outcome)
    | ReceiveTransfer
    | TransferReply String (Result Failure Outcome)
    | ToastMsg Toast.Msg
    | NoOp


type Out
    = Stay
    | SignedOut Failure


init : Model
init =
    { items = Remote.NotAsked
    , selected = Nothing
    , rows = []
    , grid = Grid.init "receiving-grid"
    , scan = ""
    , scanNote = Nothing
    , counts = { unknown = 0, over = 0 }
    , split = Splitter.init "receiving-split" [ Splitter.percent 34, Splitter.percent 66 ]
    , bin = Autocomplete.init "receiving-bin"
    , note = ""
    , queue = UploadQueue.init "receiving-files"
    , uploads = []
    , nextUpload = 1
    , busy = False
    , sequence = 0
    , problems = []
    , notice = Nothing
    , successor = Nothing
    , posted = False
    , toast = Toast.init "receiving-toast"
    , desks = Dict.empty
    }


load : (String -> String) -> Cmd Msg
load scope =
    Api.get (scope "receiving") Receiving.itemsDecoder Loaded


enter : (String -> String) -> Model -> ( Model, Cmd Msg )
enter scope model =
    ( { model | items = Remote.refresh model.items |> loading }, load scope )


loading : Remote a -> Remote a
loading remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


columnReceived : Grid.ColumnId
columnReceived =
    Grid.columnId "received"


columnDamaged : Grid.ColumnId
columnDamaged =
    Grid.columnId "damaged"


attributes : Context -> (String -> msg) -> Model -> List (Grid.Attribute String Row msg)
attributes ctx remove model =
    let
        locale =
            ctx.locale
    in
    [ Grid.ariaLabel (T.grid locale)
    , Grid.settings ctx.settings
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded model.rows)
    , Grid.onRemove remove
    , Grid.columns
        [ Grid.computed (Grid.columnId "product") { header = T.product locale, get = \r -> r.sku ++ " · " ++ r.title } |> Grid.pinned
        , Grid.computed (Grid.columnId "expected") { header = T.expectedColumn locale, get = .expected >> String.fromInt }
        , Grid.number columnReceived { header = T.received locale, get = .received, set = \v r -> { r | received = v } } |> Grid.whole |> Grid.range 0 1000000 |> Grid.footerSum
        , Grid.number columnDamaged { header = T.damaged locale, get = .damaged, set = \v r -> { r | damaged = v } } |> Grid.whole |> Grid.range 0 1000000 |> Grid.footerSum
        , Grid.text (Grid.columnId "bin") { header = T.bin locale, get = .bin, set = \v r -> { r | bin = v } }
        ]
    ]


{-| The rows with the valid typed values written in.
-}
current : Context -> Model -> List Row
current ctx model =
    let
        changed =
            Grid.changes (attributes ctx RemoveRow model) model.grid |> List.map (\c -> ( c.id, c.after )) |> Dict.fromList
    in
    List.map (\r -> Dict.get r.id changed |> Maybe.withDefault r) model.rows


{-| Something is counted, written or uploaded for a purchase of the list and not posted, also for one that is put aside.
-}
isDirty : Context -> Model -> Bool
isDirty ctx model =
    let
        typed desk =
            (desk.note /= "")
                || (Autocomplete.text desk.bin /= "")
                || not (List.isEmpty desk.uploads)
                || List.any (\r -> Maybe.withDefault 0 r.received /= 0 || Maybe.withDefault 0 r.damaged /= 0 || r.bin /= "") (current ctx { model | rows = desk.rows, grid = desk.grid })

        waiting item =
            if model.selected == Just item.id then
                typed { note = model.note, bin = model.bin, uploads = model.uploads, rows = model.rows, grid = model.grid }

            else
                case Dict.get item.id model.desks of
                    Just desk ->
                        desk.revision == item.revision && typed { note = desk.note, bin = desk.bin, uploads = desk.uploads, rows = desk.rows, grid = desk.grid }

                    Nothing ->
                        False
    in
    List.any waiting (itemsOf model)


itemOf : Model -> Maybe Item
itemOf model =
    model.selected |> Maybe.andThen (\id -> List.filter (\i -> i.id == id) (itemsOf model) |> List.head)


itemsOf : Model -> List Item
itemsOf model =
    Remote.toMaybe model.items |> Maybe.withDefault []


{-| Puts what is typed aside and takes up what was typed for the chosen purchase.
-}
choose : String -> Model -> Model
choose id model =
    if model.selected == Just id then
        model

    else
        let
            kept =
                case itemOf model of
                    Just item ->
                        { model | desks = Dict.insert item.id { revision = item.revision, rows = model.rows, grid = model.grid, counts = model.counts, bin = model.bin, note = model.note, uploads = model.uploads } model.desks }

                    Nothing ->
                        model

            next =
                select id kept
        in
        case ( Dict.get id model.desks, itemOf next ) of
            ( Just desk, Just item ) ->
                if desk.revision == item.revision then
                    { next | rows = desk.rows, grid = desk.grid, counts = desk.counts, bin = desk.bin, note = desk.note, uploads = desk.uploads }

                else
                    next

            _ ->
                next


{-| After a posting nothing typed for that purchase is left.
-}
forget : Model -> Model
forget model =
    { model | desks = model.selected |> Maybe.map (\id -> Dict.remove id model.desks) |> Maybe.withDefault model.desks }


select : String -> Model -> Model
select id model =
    case List.filter (\i -> i.id == id) (itemsOf model) of
        item :: _ ->
            { model
                | selected = Just item.id
                , rows = rowsOf item
                , grid = Grid.init "receiving-grid"
                , scan = ""
                , scanNote = Nothing
                , counts = { unknown = 0, over = 0 }
                , note = ""
                , bin = Autocomplete.clear model.bin
                , uploads = []
                , queue = UploadQueue.clear model.queue
                , problems = []
                , notice = Nothing
            }

        [] ->
            { model | selected = Nothing, rows = [] }


itemFocus : String -> Cmd Msg
itemFocus id =
    Klar.focus ("receiving-item-" ++ id) NoOp


{-| For when no purchase is left to choose, or the list did not come: the button that was pressed is
gone, so the focus must have somewhere to go.
-}
listFocus : Cmd Msg
listFocus =
    Klar.focus "receiving-items" NoOp


{-| A refusal stands above the lines, which may be scrolled out of sight: the focus brings it into view.
-}
noticeFocus : Cmd Msg
noticeFocus =
    Klar.focus "receiving-notice" NoOp


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        Loaded result ->
            case result of
                Err failure ->
                    if Api.endsSession failure then
                        ( model, Cmd.none, SignedOut failure )

                    else
                        ( { model | items = Remote.settle model.items (Err (Api.failureProblem failure)) }
                        , if model.posted then
                            listFocus

                          else
                            Cmd.none
                        , Stay
                        )

                Ok items ->
                    let
                        settled =
                            { model | items = Remote.settle model.items (Ok items), successor = Nothing, posted = False }

                        among id =
                            List.filter (\i -> i.id == id) items |> List.head
                    in
                    if model.posted then
                        case nextAfter model.successor items of
                            Just item ->
                                ( choose item.id settled, itemFocus item.id, Stay )

                            Nothing ->
                                ( settled, listFocus, Stay )

                    else
                        ( { settled | selected = model.selected |> Maybe.andThen among |> Maybe.map .id }, Cmd.none, Stay )

        Retry ->
            ( { model | items = Remote.Loading }, load scope, Stay )

        Choose id ->
            ( choose id { model | successor = Nothing, posted = False }, Cmd.none, Stay )

        GridMsg inner ->
            Grid.update inner model.grid |> (\( grid, cmd ) -> ( { model | grid = grid }, Cmd.map GridMsg cmd, Stay ))

        RemoveRow id ->
            let
                before =
                    current ctx model

                next =
                    { model | rows = List.filter (\r -> r.id /= id) before, problems = [] }
            in
            ( { next | grid = Grid.accept (attributes ctx RemoveRow next) model.grid }
            , Cmd.map GridMsg (Grid.focusAfterRemoval Ids.string model.grid (List.map .id before) id)
            , Stay
            )

        ScanInput text ->
            ( { model | scan = text }, Cmd.none, Stay )

        ScanEnter ->
            let
                code =
                    String.trim model.scan

                ( rows, outcome ) =
                    Scan.apply code (current ctx model)

                next =
                    { model | rows = rows, scan = "", counts = Scan.tally outcome model.counts, scanNote = Just (scanNote ctx code rows outcome) }
            in
            ( { next | grid = Grid.accept (attributes ctx RemoveRow next) model.grid }, Klar.focus "receiving-scan" NoOp, Stay )

        SplitMsg inner ->
            Splitter.update inner model.split |> (\( split, cmd ) -> ( { model | split = split }, Cmd.map SplitMsg cmd, Stay ))

        BinMsg inner ->
            Autocomplete.update inner model.bin |> (\( bin, cmd ) -> ( { model | bin = bin }, Cmd.map BinMsg cmd, Stay ))

        NoteInput text ->
            ( { model | note = text }, Cmd.none, Stay )

        QueueMsg inner ->
            UploadQueue.update inner model.queue |> (\( queue, cmd ) -> ( { model | queue = queue }, Cmd.map QueueMsg cmd, Stay ))

        AddFiles files ->
            let
                added =
                    List.indexedMap (\i file -> { id = model.nextUpload + i, file = file, info = { name = File.name file, size = File.size file, mime = File.mime file }, state = Sending }) files
            in
            ( { model | uploads = model.uploads ++ added, nextUpload = model.nextUpload + List.length files, queue = UploadQueue.clear model.queue }
            , Cmd.batch (Klar.focus "receiving-files-choose" NoOp :: List.map (stage ctx scope model) added)
            , Stay
            )

        StagedReply n result ->
            case result of
                Ok outcome ->
                    ( setUpload n (\u -> { u | state = Staged outcome.record }) model, Cmd.none, Stay )

                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, SignedOut failure )

                    else
                        ( setUpload n (\u -> { u | state = UpFailed failure }) model, Cmd.none, Stay )

        RemoveUpload n ->
            ( { model | uploads = List.filter (\u -> u.id /= n) model.uploads }
            , UploadQueue.focusNext model.queue Ids.int (List.map toUpload model.uploads) n NoOp
            , Stay
            )

        RetryUpload n ->
            case List.filter (\u -> u.id == n) model.uploads |> List.head of
                Just up ->
                    ( setUpload n (\u -> { u | state = Sending }) model, stage ctx scope model up, Stay )

                Nothing ->
                    ( model, Cmd.none, Stay )

        Post ->
            post ctx scope model

        PostReply title result ->
            case result of
                Ok _ ->
                    landed ctx scope (T.posted ctx.locale title) model

                Err failure ->
                    failed ctx model failure

        ReceiveTransfer ->
            case itemOf model of
                Just item ->
                    if model.busy then
                        ( model, Cmd.none, Stay )

                    else
                        ( { model | busy = True, sequence = model.sequence + 1, notice = Nothing }
                        , Receiving.receiveTransfer scope (ctx.keySeed ++ "-transfer-" ++ String.fromInt model.sequence) (T.receivedAtDesk ctx.locale) item (TransferReply item.title)
                        , Stay
                        )

                Nothing ->
                    ( model, Cmd.none, Stay )

        TransferReply title result ->
            case result of
                Ok _ ->
                    landed ctx scope (T.transferReceived ctx.locale title) model

                Err failure ->
                    failed ctx model failure

        ToastMsg inner ->
            Toast.update inner model.toast |> (\( toast, cmd ) -> ( { model | toast = toast }, Cmd.map ToastMsg cmd, Stay ))

        NoOp ->
            ( model, Cmd.none, Stay )


{-| Goods are booked in: the list is read again, and `Loaded` takes the focus on from there.
-}
landed : Context -> (String -> String) -> String -> Model -> ( Model, Cmd Msg, Out )
landed ctx scope message model =
    let
        forgotten =
            forget model

        ( toast, toastCmd ) =
            Toast.push [ Toast.message message, Toast.tone Theme.Success, Toast.settings ctx.settings ] model.toast
    in
    ( { forgotten | busy = False, toast = toast, items = Remote.refresh model.items, successor = model.selected |> Maybe.andThen (\id -> successorOf id (itemsOf model)), posted = True, selected = Nothing, rows = [] }
    , Cmd.batch [ Cmd.map ToastMsg toastCmd, load scope ]
    , Stay
    )


failed : Context -> Model -> Failure -> ( Model, Cmd Msg, Out )
failed ctx model failure =
    if failure.status == 401 then
        ( { model | busy = False }, Cmd.none, SignedOut failure )

    else
        let
            notice =
                Api.message ctx.locale failure

            posted =
                postedRows (current ctx model)

            line key message =
                case String.split "." key of
                    [ "lines", n, field ] ->
                        T.problemLine ctx.locale (String.toInt n |> Maybe.withDefault 0) field message

                    _ ->
                        message
        in
        ( { model
            | busy = False
            , notice = Just notice
            , problems = List.map (\( k, v ) -> line k v) (Dict.toList failure.fields) |> List.filter (\problem -> problem /= notice && not (List.isEmpty posted))
          }
        , noticeFocus
        , Stay
        )


setUpload : Int -> (Up -> Up) -> Model -> Model
setUpload n change model =
    let
        changed =
            List.map
                (\u ->
                    if u.id == n then
                        change u

                    else
                        u
                )
    in
    { model | uploads = changed model.uploads, desks = Dict.map (\_ desk -> { desk | uploads = changed desk.uploads }) model.desks }


stage : Context -> (String -> String) -> Model -> Up -> Cmd Msg
stage ctx scope model up =
    case itemOf model of
        Just item ->
            Api.upload (scope ("files/" ++ item.id ++ "/stage")) (ctx.keySeed ++ "-receipt-file-" ++ String.fromInt up.id) item.revision up.file Api.Records.outcomeDecoder (StagedReply up.id)

        Nothing ->
            Cmd.none


post : Context -> (String -> String) -> Model -> ( Model, Cmd Msg, Out )
post ctx scope model =
    case itemOf model of
        Just item ->
            let
                rows =
                    postedRows (current ctx model)

                staged =
                    List.filterMap
                        (\u ->
                            case u.state of
                                Staged id ->
                                    Just id

                                _ ->
                                    Nothing
                        )
                        model.uploads
            in
            if model.busy || not (Grid.canSave (attributes ctx RemoveRow model) model.grid) || List.any (\u -> u.state == Sending) model.uploads then
                ( model, Cmd.none, Stay )

            else if List.isEmpty rows then
                ( { model | notice = Just (T.noQuantity ctx.locale), problems = [] }, noticeFocus, Stay )

            else
                ( { model | busy = True, sequence = model.sequence + 1, notice = Nothing, problems = [] }
                , Receiving.receive scope (ctx.keySeed ++ "-receive-" ++ String.fromInt model.sequence) item { rows = rows, evidence = staged, bin = Autocomplete.text model.bin, note = model.note } (PostReply item.title)
                , Stay
                )

        Nothing ->
            ( model, Cmd.none, Stay )


overlays : Context -> (Msg -> msg) -> Model -> List (Overlay.Overlay msg)
overlays ctx toMsg model =
    [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toast |> Overlay.map toMsg ]


view : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
view ctx config model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.listTitle locale), PageHeader.subtitle (T.intro locale) ]
        , Splitter.view (SplitMsg >> config.toMsg)
            [ Splitter.height 720, Splitter.stackBelow 800, Splitter.stackedAsContent, Splitter.settings ctx.settings ]
            model.split
            [ Splitter.pane "receiving-list-pane" (listPane ctx config model)
            , Splitter.pane "receiving-work-pane" (workPane ctx config model)
            ]
        ]


listPane : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
listPane ctx config model =
    let
        locale =
            ctx.locale

        row item =
            ListItem.view
                [ ListItem.id ("receiving-item-" ++ item.id)
                , ListItem.secondary (item.supplier ++ " · " ++ item.warehouseTitle ++ " · " ++ Date.Text.short locale item.due)
                , ListItem.meta (T.expectedNow locale item.open)
                , ListItem.selected (model.selected == Just item.id)
                , ListItem.onClick (config.toMsg (Choose item.id))
                , ListItem.accent
                    (if item.bucket == "late" then
                        Theme.Danger

                     else
                        Theme.Neutral
                    )
                ]
                item.title

        group items name =
            case List.filter (\i -> i.bucket == name) items of
                [] ->
                    []

                some ->
                    ListItem.heading
                        (T.bucket locale name
                            ++ (if name == "late" then
                                    " (" ++ String.fromInt (List.length some) ++ ")"

                                else
                                    ""
                               )
                        )
                        :: List.map row some
    in
    Layout.stack [ Layout.gap 2 ]
        (RemoteView.view
            [ RemoteView.id "receiving-items"
            , RemoteView.onRetry (config.toMsg Retry)
            , RemoteView.emptyState [ EmptyState.title (T.nothingExpected locale), EmptyState.description (T.nothingExpectedHint locale) ]
            , RemoteView.settings ctx.settings
            ]
            model.items
            (\items ->
                [ ListItem.list [ ListItem.ariaLabel (T.expectedList locale) ]
                    (List.concatMap (group items) [ "late", "today", "week" ])
                ]
            )
        )


workPane : Context -> { toMsg : Msg -> msg } -> Model -> Html msg
workPane ctx config model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings
    in
    case itemOf model of
        Nothing ->
            EmptyState.view [ EmptyState.title (T.pickOne locale), EmptyState.compact, EmptyState.settings settings ]

        Just item ->
            if item.kind == "transfers" then
                Layout.stack [ Layout.gap 3, Layout.id "receiving-transfer" ]
                    [ Html.h2 [] [ Html.text item.title ]
                    , errorAlert settings model
                    , Button.view
                        [ Button.id "receiving-receive-transfer"
                        , Button.primary
                        , Button.loading model.busy
                        , Button.disabled (not (ctx.can "transfers.receive"))
                        , Button.onClick (config.toMsg ReceiveTransfer)
                        , Button.settings settings
                        ]
                        (T.receiveTransfer locale)
                    ]

            else
                purchasePane ctx config model item


errorAlert : Settings -> Model -> Html msg
errorAlert settings model =
    case model.notice of
        Just notice ->
            Alert.view [ Alert.tone Theme.Danger, Alert.id "receiving-notice", Alert.settings settings ]
                (String.join " " (notice :: model.problems))

        Nothing ->
            Html.text ""


purchasePane : Context -> { toMsg : Msg -> msg } -> Model -> Item -> Html msg
purchasePane ctx config model item =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        attrs =
            attributes ctx (RemoveRow >> config.toMsg) model

        canPost =
            ctx.can "purchases.receive-lines"
    in
    Layout.stack [ Layout.gap 3, Layout.id "receiving-purchase" ]
        [ Html.h2 [ Attr.id "receiving-title" ] [ Html.text item.title ]
        , errorAlert settings model
        , TextInput.view
            [ TextInput.id "receiving-scan"
            , TextInput.label (T.scanLabel locale)
            , TextInput.hint (T.scanHint locale)
            , TextInput.value model.scan
            , TextInput.onInput (ScanInput >> config.toMsg)
            , TextInput.onEnter (config.toMsg ScanEnter)
            , TextInput.verbatim
            , TextInput.settings settings
            ]
        , case model.scanNote of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.id "receiving-scan-result", Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , if model.counts.unknown + model.counts.over > 0 then
            Html.p [ Attr.id "receiving-tally" ] [ Html.text (T.overQuantity locale ++ ": " ++ T.tally locale model.counts.unknown model.counts.over) ]

          else
            Html.text ""
        , Grid.view (GridMsg >> config.toMsg) attrs model.grid
        , Autocomplete.view (BinMsg >> config.toMsg)
            [ Autocomplete.label (T.binForReceipt locale)
            , Autocomplete.hint (T.binHint locale)
            , Autocomplete.options (List.map (\b -> Select.option b b) [ "Receiving", "A-01", "A-02", "B-01", "B-02" ])
            , Autocomplete.settings settings
            ]
            model.bin
        , TextInput.view
            [ TextInput.id "receiving-note"
            , TextInput.label (T.note locale)
            , TextInput.hint (T.noteHint locale)
            , TextInput.value model.note
            , TextInput.onInput (NoteInput >> config.toMsg)
            , TextInput.settings settings
            ]
        , Html.p [] [ Html.text (T.evidence locale ++ ". " ++ T.evidenceHint locale) ]
        , UploadQueue.view (QueueMsg >> config.toMsg)
            [ UploadQueue.addImmediately
            , UploadQueue.onRetry (RetryUpload >> config.toMsg)
            , UploadQueue.onRemove (RemoveUpload >> config.toMsg)
            , UploadQueue.settings settings
            ]
            { label = T.evidence locale, ids = Ids.int, uploads = List.map toUpload model.uploads, onAdd = AddFiles >> config.toMsg }
            model.queue
        , Button.view
            [ Button.id "receiving-post"
            , Button.primary
            , Button.loading model.busy
            , Button.disabled (not canPost || List.any (\u -> u.state == Sending) model.uploads)
            , Button.onClick (config.toMsg Post)
            , Button.settings settings
            ]
            (T.post locale)
        ]
