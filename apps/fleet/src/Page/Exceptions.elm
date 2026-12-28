module Page.Exceptions exposing (Config, Model, Msg(..), Out, enter, failure, init, overlays, reload, update, view)

{-| The exception queue (plan screen 15): a `WorkQueue` of the unresolved exceptions, most urgent
first, beside the detail of the chosen one with its clock and its resolutions. The address
`/exceptions/:id` selects an item; choosing one writes it. After a resolution the queue chooses
the next item. `a` acknowledges and `r` resolves the chosen item.

The page owns its toasts; Main gives them to the shell with `overlays` and keeps the open count of
the side navigation, which the page asks it to read again (`Out.countChanged`).

-}

import Api
import Api.Exceptions as Exceptions exposing (Detail, Row)
import Context exposing (Context)
import Copy
import Copy.Exceptions as Words
import Copy.Failure as Failure
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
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
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Toast as Toast
import Klar.WorkQueue as WorkQueue
import Notes
import Page.Exceptions.Facts as Facts exposing (minutesLeft, rowMeta, rowSummary, rowTitle, severityTone)
import Page.Exceptions.Forms as Forms
import Page.Exceptions.Rows as Rows
import Page.Exceptions.Views as Views
import Ui
import Url.Builder


type Scope
    = Mine
    | Depots
    | AllDepots


type Done
    = Acknowledged
    | AcknowledgedByKey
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
    , problem : Maybe Remote.Problem
    , toasts : Toast.State Msg
    , keys : KlarApi.Keys
    , views : Views.Model
    , notes : Notes.Model
    }


type Msg
    = GotRows Int (Result Remote.Problem Exceptions.Page)
    | LoadMore
    | ScopeChanged Scope
    | QueueMsg WorkQueue.Msg
    | GotDetail Int (Result Remote.Problem Detail)
    | FormMsg Forms.Msg
    | Acknowledge Done Int
    | AcknowledgeSelected
    | AcknowledgeAll
    | AcknowledgedMany (KlarApi.Reply ( Int, Int ))
    | ToResolution
    | Focused
    | Resolve
    | Finished Done (KlarApi.Reply Detail)
    | Reload
    | ToastMsg Toast.Msg
    | ViewsMsg Views.Msg
    | NotesMsg Notes.Msg


{-| The message of the page's Refresh button, for the live feed.
-}
reload : Msg
reload =
    Reload


{-| What the page asks of Main: an address to write and whether the open count should be read again.
-}
type alias Out =
    { address : Maybe String, countChanged : Bool }


type alias Config =
    { context : Context, canResolve : Bool, canNote : Bool, canExport : Bool }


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
    , keys = KlarApi.keys seed
    , views = Views.init seed
    , notes = Notes.init "exception" seed
    }


{-| The address was opened (`Just id` for `/exceptions/:id`): the queue is read afresh.
-}
enter : Context -> Bool -> Maybe Int -> Model -> ( Model, Cmd Msg )
enter ctx internal chosen model =
    let
        ( views, load ) =
            Views.load ctx model.views

        ( next, cmd ) =
            enterQueue internal chosen { model | views = views }
    in
    ( next, Cmd.batch [ cmd, Cmd.map ViewsMsg load ] )


enterQueue : Bool -> Maybe Int -> Model -> ( Model, Cmd Msg )
enterQueue internal chosen model =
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


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        GotRows _ (Err f) ->
            Just f

        GotDetail _ (Err f) ->
            Just f

        Finished _ reply ->
            Ui.errorOf (KlarApi.result reply)

        AcknowledgedMany reply ->
            Ui.errorOf (KlarApi.result reply)

        ViewsMsg inner ->
            Views.failure inner

        NotesMsg inner ->
            Notes.failure inner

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


queueParams : Model -> List Url.Builder.QueryParameter
queueParams model =
    Url.Builder.string "status" (Views.statusParam model.views) :: scopeParams model.scope


loadRows : Model -> Int -> Cmd Msg
loadRows model page =
    Api.get
        (Url.Builder.absolute [ "api", "exceptions" ]
            (queueParams model ++ [ Url.Builder.string "sort" "due", Url.Builder.int "page" page, Url.Builder.int "pageSize" 50 ])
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
    Url.Builder.absolute [ "api", "exceptions", "export.csv" ] (queueParams model)


send : Context -> Model -> String -> E.Value -> (KlarApi.Reply a -> Msg) -> D.Decoder a -> ( Model, Cmd Msg )
send ctx model path body toMsg decoder =
    Api.write ctx.locale { method = "POST", url = path, body = Just body } decoder toMsg model.keys
        |> onItsWay model


onItsWay : Model -> ( KlarApi.Keys, Cmd Msg ) -> ( Model, Cmd Msg )
onItsWay model =
    Tuple.mapFirst (\keys -> { model | busy = True, problem = Nothing, keys = keys })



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
                        quiet { model | rows = Remote.settle model.rows (Err f), loadingMore = False } Cmd.none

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

        NotesMsg inner ->
            let
                ( notes, cmd ) =
                    Notes.update ctx inner model.notes
            in
            quiet { model | notes = notes } (Cmd.map NotesMsg cmd)

        ViewsMsg inner ->
            let
                ( views, cmd, changed ) =
                    Views.update ctx inner model.views

                base =
                    { model | views = views }
            in
            if changed then
                let
                    next =
                        { base | rows = Remote.refresh base.rows, page = 1, generation = base.generation + 1 }
                in
                quiet next (Cmd.batch [ Cmd.map ViewsMsg cmd, loadRows next 1 ])

            else
                quiet base (Cmd.map ViewsMsg cmd)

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
                        let
                            ( notes, ask ) =
                                Notes.open id model.notes
                        in
                        quiet { model | detail = Remote.Loaded detail, form = Forms.reset ctx detail, notes = notes } (Cmd.map NotesMsg ask)

                    Err f ->
                        quiet { model | detail = Remote.settle model.detail (Err f) } Cmd.none

        FormMsg inner ->
            let
                ( form, cmd ) =
                    Forms.update inner model.form
            in
            quiet { model | form = form } (Cmd.map FormMsg cmd)

        AcknowledgeSelected ->
            case WorkQueue.selected ids model.queue of
                Just id ->
                    update ctx (Acknowledge AcknowledgedByKey id) model

                Nothing ->
                    quiet model Cmd.none

        Acknowledge done id ->
            case List.filter (\r -> r.id == id && r.status == "open" && Context.mayChange r.depotId ctx) (Remote.withDefault [] model.rows) of
                row :: _ ->
                    let
                        ( m, cmd ) =
                            send ctx { model | selected = Just id } ("/api/exceptions/" ++ String.fromInt id ++ "/acknowledge") (E.object [ ( "version", E.int row.version ) ]) (Finished done) Exceptions.detailDecoder
                    in
                    quiet m cmd

                [] ->
                    quiet model Cmd.none

        AcknowledgeAll ->
            let
                { low } =
                    Rows.open ctx (Remote.withDefault [] model.rows)

                -- a second press takes the place of the first one's answer
                ( toasts, toastCmd ) =
                    Toast.push [ Toast.key "ack-all", Toast.tone Theme.Info, Toast.message (Words.ackAllNone ctx.locale (List.length (Rows.open ctx (Remote.withDefault [] model.rows)).high)), Toast.settings ctx.settings ] model.toasts
            in
            if model.busy then
                quiet model Cmd.none

            else if List.isEmpty low then
                quiet { model | toasts = toasts } (Cmd.map ToastMsg toastCmd)

            else
                let
                    ( m, cmd ) =
                        -- only those that are still open are acknowledged, so a second time does no harm
                        Api.writeAnew ctx.locale { method = "POST", url = "/api/exceptions/acknowledge", body = Just (E.object [ ( "ids", E.list (.id >> E.int) low ) ]) } manyDecoder AcknowledgedMany model.keys
                            |> onItsWay model
                in
                quiet m cmd

        AcknowledgedMany reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( good, tone, text ) =
                    case result of
                        Ok ( 0, _ ) ->
                            -- somebody else, or an earlier press whose answer was lost, was first
                            ( True, Theme.Info, Words.ackAllGone ctx.locale )

                        Ok ( done, skipped ) ->
                            ( True, Theme.Success, Words.ackAllDone ctx.locale { done = done, high = List.length (Rows.open ctx (Remote.withDefault [] model.rows)).high, gone = skipped } )

                        Err f ->
                            ( False, Theme.Danger, Failure.text ctx.locale f )

                ( toasts, toastCmd ) =
                    Toast.push
                        [ Toast.tone tone
                        , Toast.key "ack-all"
                        , Toast.message text
                        , Toast.settings ctx.settings
                        ]
                        model.toasts

                next =
                    { model | busy = False, toasts = toasts, keys = keys, rows = Remote.refresh (whenGood model.rows), generation = model.generation + 1, page = 1 }

                -- the list is read again; until then the rows say what is done, for a second press
                whenGood =
                    if good then
                        Remote.map (Rows.acknowledged ctx)

                    else
                        identity
            in
            ( next, Cmd.batch [ Cmd.map ToastMsg toastCmd, loadRows next 1 ], { address = Nothing, countChanged = True } )

        ToResolution ->
            -- the key never decides: it only takes the person to the choices
            quiet model (Klar.focus "exception-resolution" Focused)

        Focused ->
            quiet model Cmd.none

        Resolve ->
            case ( Remote.toMaybe model.detail, model.busy ) of
                ( Just detail, False ) ->
                    if Forms.ready model.form then
                        let
                            ( m, cmd ) =
                                send ctx model ("/api/exceptions/" ++ String.fromInt detail.row.id ++ "/resolve") (Forms.body detail.row.version model.form) (Finished Resolved) Exceptions.detailDecoder
                        in
                        quiet m cmd

                    else
                        quiet model Cmd.none

                _ ->
                    quiet model Cmd.none

        Finished done reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                answered =
                    { model | busy = False, keys = keys }
            in
            case result of
                Ok detail ->
                    finished ctx done detail answered

                Err f ->
                    quiet { answered | problem = Just f, form = Forms.setFields (KlarApi.fields f) answered.form } (Forms.focus Focused f)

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
                Rows.nextAfter detail.row.id rows

            else
                Nothing

        words =
            case done of
                Resolved ->
                    Words.resolved ctx.locale detail.row.number

                _ ->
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
                ( { base | detail = Remote.Loaded detail, form = Forms.reset ctx detail }
                , Cmd.batch
                    [ Cmd.map ToastMsg toastCmd
                    , if done == Acknowledged then
                        -- the button is gone, and what is left to do is in the same pane
                        Cmd.map QueueMsg (WorkQueue.focusDetail base.queue)

                      else
                        Cmd.none
                    ]
                , { address = Nothing, countChanged = True }
                )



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
        , Html.map ViewsMsg (Views.view ctx model.views)
        , if config.canExport then
            Ui.exportLink ctx (exportUrl model)

          else
            Html.text ""
        , if config.canResolve then
            Text.muted (Words.word locale "keys")

          else
            Html.text ""
        , WorkQueue.view QueueMsg
            [ WorkQueue.searchable
            , WorkQueue.meta (rowMeta ctx)
            , WorkQueue.totalCount model.total
            , WorkQueue.onLoadMore LoadMore
            , WorkQueue.loadingMore model.loadingMore
            , WorkQueue.onRetry Reload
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
                      , Facts.facts ctx detail
                      ]
                    , case model.problem of
                        Just f ->
                            [ Ui.failureAlert ctx.settings f ]

                        Nothing ->
                            [ Html.text "" ]
                    , actions config model detail
                    , [ Notes.view ctx (config.canNote && Context.mayChange detail.row.depotId ctx) model.notes |> Html.map NotesMsg ]
                    ]
                )

        _ ->
            case model.detail of
                Remote.Failed _ ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] (Words.word locale "refresh")

                _ ->
                    Text.muted (Words.word locale "pickOne")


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

    else if not (Context.mayChange detail.row.depotId ctx) then
        [ Ui.otherDepot ctx detail.row.depotName ]

    else
        [ if detail.row.status == "open" then
            Button.view [ Button.secondary, Button.id "exception-acknowledge", Button.loading model.busy, Button.onClick (Acknowledge Acknowledged detail.row.id), Button.settings settings ] (Words.word locale "acknowledge")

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
