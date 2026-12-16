module Page.Exceptions exposing (Config, Model, Msg, Out, enter, failure, init, overlays, update, view)

{-| The exception queue (plan screen 15): a `WorkQueue` of the unresolved exceptions, most urgent
first, beside the detail of the chosen one with its clock and its resolutions. The address
`/exceptions/:id` selects an item; choosing one writes it. After a resolution the queue chooses
the next item. `a` acknowledges and `r` resolves the chosen item.

The page owns its toasts; Main gives them to the shell with `overlays` and keeps the open count of
the side navigation, which the page asks it to read again (`Out.countChanged`).

-}

import Api exposing (Failure)
import Api.Exceptions as Exceptions exposing (Detail, Row)
import Context exposing (Context)
import Copy
import Copy.Exceptions as Words
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Shortcut as Shortcut
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Klar.WorkQueue as WorkQueue
import Page.Exceptions.Forms as Forms
import Time
import Ui
import Url.Builder


type Scope
    = Mine
    | Depots
    | AllDepots


type Done
    = Acknowledged
    | Resolved


type alias Model =
    { queue : WorkQueue.State
    , rows : Remote (List Row)
    , total : Int
    , page : Int
    , loadingMore : Bool
    , generation : Int
    , scope : Scope
    , selected : Maybe Int
    , detail : Remote Detail
    , form : Forms.Model
    , busy : Bool
    , problem : Maybe Failure
    , toasts : Toast.State Msg
    , seed : String
    , counter : Int
    , attempt : Ui.Attempt
    }


type Msg
    = GotRows Int (Result Failure Exceptions.Page)
    | LoadMore
    | ScopeChanged Scope
    | QueueMsg WorkQueue.Msg
    | GotDetail Int (Result Failure Detail)
    | FormMsg Forms.Msg
    | Acknowledge Int
    | AcknowledgeAll
    | AcknowledgedMany (Result Failure ( Int, Int ))
    | Resolve
    | Finished Done (Result Failure Detail)
    | Reload
    | ToastMsg Toast.Msg


{-| What the page asks of Main: an address to write and whether the open count should be read again.
-}
type alias Out =
    { address : Maybe String, countChanged : Bool }


type alias Config =
    { context : Context, canResolve : Bool, canExport : Bool }


ids : Ids.Ids Int
ids =
    Ids.int


init : String -> Model
init seed =
    { queue = WorkQueue.init "exception-queue"
    , rows = Remote.NotAsked
    , total = 0
    , page = 1
    , loadingMore = False
    , generation = 0
    , scope = Depots
    , selected = Nothing
    , detail = Remote.NotAsked
    , form = Forms.init
    , busy = False
    , problem = Nothing
    , toasts = Toast.init "exception-toasts"
    , seed = seed
    , counter = 0
    , attempt = Nothing
    }


{-| The address was opened (`Just id` for `/exceptions/:id`): the queue is read afresh.
-}
enter : Bool -> Maybe Int -> Model -> ( Model, Cmd Msg )
enter internal chosen model =
    if internal then
        -- the address was written by the page itself (a choice, the next item): nothing is read again
        if chosen == model.selected then
            ( model, Cmd.none )

        else
            ( { model | selected = chosen, queue = WorkQueue.setSelected ids chosen model.queue, detail = Maybe.map (\_ -> Remote.Loading) chosen |> Maybe.withDefault Remote.NotAsked }
            , Maybe.map loadDetail chosen |> Maybe.withDefault Cmd.none
            )

    else
        enterFresh chosen model


enterFresh : Maybe Int -> Model -> ( Model, Cmd Msg )
enterFresh chosen model =
    let
        base =
            { model
                | rows = Remote.refresh model.rows
                , page = 1
                , generation = model.generation + 1
                , queue = WorkQueue.setSelected ids chosen model.queue
                , selected = chosen
                , problem = Nothing
            }
    in
    case chosen of
        Just id ->
            ( { base | detail = Remote.Loading }, Cmd.batch [ loadRows base 1, loadDetail id ] )

        Nothing ->
            ( { base | detail = Remote.NotAsked }, loadRows base 1 )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotRows _ (Err f) ->
            Just f

        GotDetail _ (Err f) ->
            Just f

        Finished _ (Err f) ->
            Just f

        _ ->
            Nothing



-- REQUESTS


scopeParams : Scope -> List Url.Builder.QueryParameter
scopeParams scope =
    case scope of
        Mine ->
            [ Url.Builder.string "assigned" "me" ]

        Depots ->
            [ Url.Builder.string "depot" "mine" ]

        AllDepots ->
            []


queueParams : Scope -> List Url.Builder.QueryParameter
queueParams scope =
    Url.Builder.string "status" "open,acknowledged" :: scopeParams scope


loadRows : Model -> Int -> Cmd Msg
loadRows model page =
    Api.get
        (Url.Builder.absolute [ "api", "exceptions" ]
            (queueParams model.scope ++ [ Url.Builder.string "sort" "due", Url.Builder.int "page" page, Url.Builder.int "pageSize" 50 ])
        )
        Exceptions.pageDecoder
        (GotRows model.generation)


loadDetail : Int -> Cmd Msg
loadDetail id =
    Api.get ("/api/exceptions/" ++ String.fromInt id) Exceptions.detailDecoder (GotDetail id)


{-| The URL of the CSV file of the queue as it is cut now.
-}
exportUrl : Model -> String
exportUrl model =
    Url.Builder.absolute [ "api", "exceptions", "export.csv" ] (queueParams model.scope)


{-| The unresolved exceptions as the current scope cuts them, for the count in the navigation.
-}
send : Model -> String -> E.Value -> (Result Failure a -> Msg) -> D.Decoder a -> ( Model, Cmd Msg )
send model path body toMsg decoder =
    let
        ( key, attempt ) =
            Ui.attemptKey (model.seed ++ "-exc-" ++ String.fromInt model.counter) model.attempt (path ++ E.encode 0 body)
    in
    ( { model | busy = True, problem = Nothing, counter = model.counter + 1, attempt = attempt }
    , Api.send "POST" path (Just key) (Just body) decoder toMsg
    )



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    let
        quiet m cmd =
            ( m, cmd, { address = Nothing, countChanged = False } )
    in
    case msg of
        GotRows generation result ->
            if generation /= model.generation then
                quiet model Cmd.none

            else
                case result of
                    Ok page ->
                        let
                            loaded =
                                if model.page > 1 then
                                    Remote.map (\old -> old ++ page.items) model.rows

                                else
                                    Remote.Loaded page.items
                        in
                        quiet { model | rows = loaded, total = page.total, loadingMore = False } Cmd.none

                    Err f ->
                        quiet { model | rows = Remote.settle model.rows (Err (Api.failureProblem f)), loadingMore = False } Cmd.none

        LoadMore ->
            if model.loadingMore then
                quiet model Cmd.none

            else
                quiet { model | loadingMore = True, page = model.page + 1 } (loadRows { model | page = model.page + 1 } (model.page + 1))

        ScopeChanged scope ->
            let
                next =
                    { model | scope = scope, rows = Remote.refresh model.rows, page = 1, generation = model.generation + 1 }
            in
            quiet next (loadRows next 1)

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                now =
                    WorkQueue.selected ids queue

                moved =
                    now /= model.selected && now /= Nothing

                base =
                    { model | queue = queue }
            in
            if moved then
                choose ctx now base
                    |> (\( m, c, out ) -> ( m, Cmd.batch [ Cmd.map QueueMsg cmd, c ], out ))

            else
                quiet base (Cmd.map QueueMsg cmd)

        GotDetail id result ->
            if Just id /= model.selected then
                quiet model Cmd.none

            else
                case result of
                    Ok detail ->
                        quiet { model | detail = Remote.Loaded detail, form = Forms.reset ctx detail } Cmd.none

                    Err f ->
                        quiet { model | detail = Remote.settle model.detail (Err (Api.failureProblem f)) } Cmd.none

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Forms.update inner model.form
            in
            quiet { model | form = form } (Cmd.map FormMsg cmd)

        Acknowledge id ->
            case List.filter (\r -> r.id == id && r.status == "open") (Remote.withDefault [] model.rows) of
                row :: _ ->
                    let
                        ( m, cmd ) =
                            send { model | selected = Just id } ("/api/exceptions/" ++ String.fromInt id ++ "/acknowledge") (E.object [ ( "version", E.int row.version ) ]) (Finished Acknowledged) Exceptions.detailDecoder
                    in
                    quiet m cmd

                [] ->
                    quiet model Cmd.none

        AcknowledgeAll ->
            let
                open =
                    Remote.withDefault [] model.rows |> List.filter (\r -> r.status == "open" && r.severity /= "high") |> List.map .id
            in
            if List.isEmpty open || model.busy then
                quiet model Cmd.none

            else
                let
                    ( m, cmd ) =
                        send model "/api/exceptions/acknowledge" (E.object [ ( "ids", E.list E.int open ) ]) AcknowledgedMany manyDecoder
                in
                quiet m cmd

        AcknowledgedMany result ->
            let
                ( good, text ) =
                    case result of
                        Ok ( done, skipped ) ->
                            ( True, Words.ackAllDone ctx.locale done skipped )

                        Err f ->
                            ( False, f.message )

                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone
                            (if good then
                                Theme.Success

                             else
                                Theme.Danger
                            )
                        , Toast.message text
                        , Toast.settings ctx.settings
                        ]
                        model.toasts

                next =
                    { model | busy = False, toasts = toasts, attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt, rows = Remote.refresh model.rows, generation = model.generation + 1, page = 1 }
            in
            ( next, Cmd.batch [ Cmd.map ToastMsg toastCmd, loadRows next 1 ], { address = Nothing, countChanged = True } )

        Resolve ->
            case ( Remote.toMaybe model.detail, model.busy ) of
                ( Just detail, False ) ->
                    if Forms.ready model.form then
                        let
                            ( m, cmd ) =
                                send model ("/api/exceptions/" ++ String.fromInt detail.row.id ++ "/resolve") (Forms.body detail.row.version model.form) (Finished Resolved) Exceptions.detailDecoder
                        in
                        quiet m cmd

                    else
                        quiet model Cmd.none

                _ ->
                    quiet model Cmd.none

        Finished done result ->
            let
                answered =
                    { model | busy = False, attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok detail ->
                    finished ctx done detail answered

                Err f ->
                    quiet { answered | problem = Just f, form = Forms.setFields f.fields answered.form } Cmd.none

        Reload ->
            let
                next =
                    { model | rows = Remote.refresh model.rows, page = 1, generation = model.generation + 1 }
            in
            ( next, Cmd.batch [ loadRows next 1, Maybe.map loadDetail model.selected |> Maybe.withDefault Cmd.none ], { address = Nothing, countChanged = True } )

        ToastMsg inner ->
            let
                ( toasts, cmd ) =
                    Toast.update inner model.toasts
            in
            quiet { model | toasts = toasts } (Cmd.map ToastMsg cmd)


manyDecoder : D.Decoder ( Int, Int )
manyDecoder =
    D.map2 Tuple.pair (D.field "acknowledged" D.int) (D.field "skipped" (D.map List.length (D.list D.value)))


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


{-| The person chose an item: its detail is read and the address follows.
-}
choose : Context -> Maybe Int -> Model -> ( Model, Cmd Msg, Out )
choose _ chosen model =
    case chosen of
        Just id ->
            ( { model | selected = Just id, detail = Remote.Loading, problem = Nothing }
            , loadDetail id
            , { address = Just ("/exceptions/" ++ String.fromInt id), countChanged = False }
            )

        Nothing ->
            ( model, Cmd.none, { address = Nothing, countChanged = False } )


{-| A write was answered with the exception as it is now: the row follows it, a resolved one
leaves the queue and the queue chooses the next item.
-}
finished : Context -> Done -> Detail -> Model -> ( Model, Cmd Msg, Out )
finished ctx done detail model =
    let
        rows =
            Remote.withDefault [] model.rows

        leaving =
            detail.row.status == "resolved"

        remaining =
            if leaving then
                List.filter (\r -> r.id /= detail.row.id) rows

            else
                List.map
                    (\r ->
                        if r.id == detail.row.id then
                            detail.row

                        else
                            r
                    )
                    rows

        next =
            if leaving then
                nextAfter detail.row.id rows

            else
                Nothing

        words =
            case done of
                Resolved ->
                    Words.resolved ctx.locale detail.row.number

                Acknowledged ->
                    Words.word ctx.locale "acknowledge" ++ ": " ++ detail.row.number

        ( toasts, toastCmd ) =
            Toast.push [ Toast.tone Theme.Success, Toast.message words, Toast.settings ctx.settings ] model.toasts

        base =
            { model
                | rows = Remote.Loaded remaining
                , total =
                    if leaving then
                        max 0 (model.total - 1)

                    else
                        model.total
                , toasts = toasts
            }
    in
    case next of
        Just id ->
            ( { base | selected = Just id, queue = WorkQueue.setSelected ids (Just id) base.queue, detail = Remote.Loading, form = Forms.init }
            , Cmd.batch [ Cmd.map ToastMsg toastCmd, loadDetail id ]
            , { address = Just ("/exceptions/" ++ String.fromInt id), countChanged = True }
            )

        Nothing ->
            if leaving then
                ( { base | selected = Nothing, queue = WorkQueue.setSelected ids Nothing base.queue, detail = Remote.NotAsked, form = Forms.init }
                , Cmd.map ToastMsg toastCmd
                , { address = Just "/exceptions", countChanged = True }
                )

            else
                ( { base | detail = Remote.Loaded detail, form = Forms.reset ctx detail }, Cmd.map ToastMsg toastCmd, { address = Nothing, countChanged = True } )


{-| The item after the one that leaves, or the one before it when it was the last.
-}
nextAfter : Int -> List Row -> Maybe Int
nextAfter gone rows =
    let
        index =
            List.indexedMap Tuple.pair rows |> List.filter (\( _, r ) -> r.id == gone) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

        others =
            List.filter (\r -> r.id /= gone) rows
    in
    case List.drop index others of
        r :: _ ->
            Just r.id

        [] ->
            List.reverse others |> List.head |> Maybe.map .id



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts ]


view : Config -> Model -> Html Msg
view config model =
    let
        ctx =
            config.context

        locale =
            ctx.locale

        settings =
            ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Words.title locale)
            , PageHeader.actions
                (List.filterMap identity
                    [ if config.canResolve then
                        Just (Button.view [ Button.secondary, Button.id "exceptions-ack-all", Button.icon Icon.check, Button.loading model.busy, Button.onClick AcknowledgeAll, Button.settings settings ] (Words.ackAll locale))

                      else
                        Nothing
                    , Just (Button.view [ Button.ghost, Button.id "exceptions-reload", Button.onClick Reload, Button.settings settings ] (Copy.refresh locale))
                    ]
                )
            ]
        , SegmentedControl.view
            [ SegmentedControl.label (Words.word locale "scope")
            , SegmentedControl.id "exceptions-scope"
            , SegmentedControl.options (List.map (\( scope, name ) -> SegmentedControl.option scope (Words.word locale name)) [ ( Mine, "mine" ), ( Depots, "depots" ), ( AllDepots, "all" ) ])
            , SegmentedControl.selected model.scope
            , SegmentedControl.onChange ScopeChanged
            , SegmentedControl.settings settings
            ]
        , if config.canExport then
            Ui.exportLink ctx (exportUrl model)

          else
            Html.text ""
        , WorkQueue.view QueueMsg
            [ WorkQueue.searchable
            , WorkQueue.meta (rowMeta ctx)
            , WorkQueue.totalCount model.total
            , WorkQueue.onLoadMore LoadMore
            , WorkQueue.loadingMore model.loadingMore
            , WorkQueue.onRetry Reload
            , WorkQueue.onKey
                (if config.canResolve then
                    [ { keys = Shortcut.char 'a', label = Words.word locale "acknowledge", onPress = Acknowledge }
                    , { keys = Shortcut.char 'r', label = Words.word locale "resolve", onPress = \_ -> Resolve }
                    ]

                 else
                    []
                )
            , WorkQueue.settings settings
            ]
            { label = Words.queueLabel locale
            , items = model.rows
            , ids = ids
            , id = .id
            , title = rowTitle locale
            , summary = rowSummary locale
            , detail = \row -> detailView config model row
            }
            model.queue
        ]


rowTitle : Locale -> Row -> String
rowTitle locale row =
    Words.severity locale row.severity ++ " - " ++ Words.kind locale row.kind ++ " - " ++ subject row


subject : Row -> String
subject row =
    case ( row.orderNumber, row.routeCode ) of
        ( Just order, _ ) ->
            order

        ( Nothing, Just route ) ->
            route

        _ ->
            row.number


rowSummary : Locale -> Row -> String
rowSummary _ row =
    String.join " · " (List.filterMap identity [ row.customer, row.routeCode, Just row.depotName ])


minutesLeft : Context -> Row -> Int
minutesLeft ctx row =
    (Time.posixToMillis row.dueAt - Time.posixToMillis ctx.now) // 60000


rowMeta : Context -> Row -> List { text : String, tone : Maybe Theme.Tone }
rowMeta ctx row =
    let
        left =
            minutesLeft ctx row

        tone =
            if left < 0 then
                Just Theme.Danger

            else if left < 30 then
                Just Theme.Warning

            else
                Nothing
    in
    [ { text = Words.clock ctx.locale left, tone = tone }
    , { text = Words.status ctx.locale row.status, tone = Nothing }
    ]


detailView : Config -> Model -> Row -> Html Msg
detailView config model row =
    let
        ctx =
            config.context

        locale =
            ctx.locale
    in
    case ( Remote.toMaybe model.detail, model.selected == Just row.id ) of
        ( Just detail, True ) ->
            Layout.stack [ Layout.gap 3 ]
                (List.concat
                    [ [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                            [ Text.heading (Words.kind locale row.kind)
                            , Badge.status (severityTone row.severity) (Words.severity locale row.severity)
                            , Badge.status (Ui.exceptionTone row.status) (Words.status locale row.status)
                            ]
                      , Text.strong (Words.clock locale (minutesLeft ctx detail.row))
                      , facts ctx detail
                      ]
                    , case model.problem of
                        Just f ->
                            [ Ui.failureAlert ctx.settings f ]

                        Nothing ->
                            []
                    , actions config model detail
                    ]
                )

        _ ->
            case model.detail of
                Remote.Failed _ ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (Words.word locale "refresh")

                _ ->
                    Text.muted (Words.word locale "pickOne")


severityTone : String -> Theme.Tone
severityTone severity =
    case severity of
        "high" ->
            Theme.Danger

        "medium" ->
            Theme.Warning

        _ ->
            Theme.Neutral


facts : Context -> Detail -> Html Msg
facts ctx detail =
    let
        locale =
            ctx.locale

        row =
            detail.row

        orderItems =
            case detail.order of
                Just order ->
                    [ DescriptionList.html (Words.word locale "order")
                        (Link.view [ Link.id "exception-order", Link.settings ctx.settings ] (Link.internal ("/orders/" ++ orderId detail)) (order.number ++ " (" ++ Copy.status locale order.status ++ ")"))
                    , DescriptionList.text (Words.word locale "recipient") (order.customer ++ ", " ++ order.street ++ ", " ++ order.city)
                    , DescriptionList.text "" (order.recipientName ++ " " ++ order.recipientPhone ++ " · " ++ Ui.windowMinutes order.windowFromMin order.windowToMin)
                    , DescriptionList.text (Words.word locale "attempts") (String.fromInt order.failedStops ++ " / " ++ String.fromInt order.maxAttempts)
                    ]

                Nothing ->
                    []
    in
    DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
        (orderItems
            ++ [ DescriptionList.maybe (Words.word locale "route") row.routeCode
               , DescriptionList.text (Words.word locale "depot") row.depotName
               , DescriptionList.text (Words.word locale "assigned") (Maybe.withDefault (Words.word locale "nobody") row.assignedName)
               ]
            ++ (if row.status == "resolved" then
                    [ DescriptionList.text (Words.word locale "resolution") (Words.resolutionName locale row.resolution) ]

                else
                    []
               )
            ++ (if String.isEmpty row.note then
                    []

                else
                    [ DescriptionList.text (Words.word locale "note") row.note ]
               )
        )


orderId : Detail -> String
orderId detail =
    Maybe.map (.id >> String.fromInt) detail.order |> Maybe.withDefault ""


actions : Config -> Model -> Detail -> List (Html Msg)
actions config model detail =
    let
        ctx =
            config.context

        locale =
            ctx.locale

        settings =
            ctx.settings
    in
    if detail.row.status == "resolved" then
        []

    else if not config.canResolve then
        [ Text.muted (Words.word locale "noPermission") ]

    else
        [ if detail.row.status == "open" then
            Button.view [ Button.secondary, Button.id "exception-acknowledge", Button.loading model.busy, Button.onClick (Acknowledge detail.row.id), Button.settings settings ] (Words.word locale "acknowledge")

          else
            Html.text ""
        , if List.isEmpty detail.resolutions then
            Text.muted (Words.word locale "nothingChosen")

          else
            Html.text ""
        , Html.map FormMsg (Forms.view ctx detail model.form)
        , Button.view
            [ Button.primary
            , Button.id "exception-resolve"
            , Button.loading model.busy
            , Button.ariaDisabled (not (Forms.ready model.form))
            , Button.onClick Resolve
            , Button.settings settings
            ]
            (Words.word locale "resolve")
        ]
