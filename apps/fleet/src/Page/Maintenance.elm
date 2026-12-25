module Page.Maintenance exposing (Model, Msg, failure, init, open, update, view)

{-| The maintenance screen (plan screen 23, the mechanic's landing page): a tile row (overdue,
due soon, vehicles in the workshop, work orders in progress; a click filters the table) and the
Due tab and the Work orders tab (F27; the workshop and in-progress tiles open it filtered). A due plan has a
"Book workshop" link that opens the work order form with the vehicle and the plan filled in.
-}

import Api exposing (Failure)
import Api.Maintenance as Maintenance exposing (Plan, Tiles)
import Api.WorkOrders as WorkOrders
import Context exposing (Context)
import Copy.Maintenance as Words
import Copy.Vehicles as VehicleWords
import Copy.WorkOrders as OrderWords
import Html exposing (Html)
import Json.Decode as D
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.ServerList as ServerList
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Lists
import Page.Maintenance.Calendar as Calendar
import Ui


type Filter
    = All
    | OnlyOverdue
    | OnlyDueSoon


type Tab
    = Due
    | Orders
    | Days


type alias Model =
    { tiles : Remote Tiles
    , plans : Remote (List Plan)
    , filter : Filter
    , orders : ServerList.State Int WorkOrders.Row
    , orderFilter : String
    , tabs : Tabs.State Tab
    , days : Calendar.Model
    , table : Table.State Int
    }


type Msg
    = GotTiles (Result Failure Tiles)
    | GotPlans (Result Failure (List Plan))
    | GotOrders ServerList.Request (Result Failure (Api.Paged WorkOrders.Row))
    | ShowOrders String
    | OrdersMsg (ServerList.Msg WorkOrders.Row)
    | Retry
    | Pick Filter
    | TabsMsg (Tabs.Msg Tab)
    | DaysMsg Calendar.Msg
    | TableMsg Table.Msg


init : Model
init =
    { tiles = Remote.Loading
    , plans = Remote.Loading
    , filter = All
    , orders = (ServerList.init "work-orders" []).state |> ServerList.setParamNames [ "filter" ]
    , orderFilter = "active"
    , tabs = Tabs.init "maintenance-tabs" Due
    , days = Calendar.init
    , table = Table.init "maintenance-due"
    }


open : ( Model, Cmd Msg )
open =
    let
        ( orders, ask ) =
            ordersStep "active" init.orders
    in
    ( { init | orders = orders }, Cmd.batch [ ask, load ] )


{-| The Work orders list takes the filter as its own parameter (and goes back to page 1); the
list is the tab's, so its query is not written to the address.
-}
ordersStep : String -> ServerList.State Int WorkOrders.Row -> ( ServerList.State Int WorkOrders.Row, Cmd Msg )
ordersStep filter list =
    let
        first =
            ServerList.setParams [ ( "filter", filter ) ] list

        next =
            if List.isEmpty first.requests then
                ServerList.refresh first.state

            else
                first
    in
    ( next.state, ordersCmd next )


ordersCmd : ServerList.Step Int WorkOrders.Row -> Cmd Msg
ordersCmd next =
    Cmd.batch
        (Cmd.map OrdersMsg next.cmd
            :: List.map (\request -> Api.get (Api.listUrl "work-orders" request) ordersDecoder (GotOrders request)) next.requests
        )


{-| The work orders answer has no day window: the paged decoder of the orders list is not used.
-}
ordersDecoder : D.Decoder (Api.Paged WorkOrders.Row)
ordersDecoder =
    D.map2 (\items total -> { items = items, total = total, page = 1, pageSize = 25, windowDays = 0, windowFrom = Nothing, failedArea = "" })
        (D.field "items" (D.list WorkOrders.rowDecoder))
        (D.field "total" D.int)


load : Cmd Msg
load =
    Cmd.batch
        [ Api.get "/api/maintenance/tiles" Maintenance.tilesDecoder GotTiles
        , Api.get "/api/maintenance/due" (D.list Maintenance.planDecoder) GotPlans
        ]


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotTiles (Err f) ->
            Just f

        GotPlans (Err f) ->
            Just f

        GotOrders _ (Err f) ->
            if f.status == 401 then
                Just f

            else
                Nothing

        DaysMsg inner ->
            Calendar.failure inner

        _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotTiles result ->
            ( { model | tiles = Remote.settle model.tiles (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotPlans result ->
            ( { model | plans = Remote.settle model.plans (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotOrders request result ->
            case Lists.answer request result of
                Ok inner ->
                    ordersFollow (ServerList.update inner model.orders) model

                Err _ ->
                    ( model, Cmd.none )

        ShowOrders filter ->
            let
                ( orders, cmd ) =
                    ordersStep filter model.orders
            in
            ( { model | orderFilter = filter, orders = orders, tabs = Tabs.setActive Orders model.tabs }, cmd )

        OrdersMsg inner ->
            ordersFollow (ServerList.update inner model.orders) model

        Retry ->
            let
                ( orders, cmd ) =
                    ordersStep model.orderFilter model.orders

                ( days, ask ) =
                    Calendar.reload model.days
            in
            ( { model | tiles = Remote.Loading, plans = Remote.Loading, orders = orders, days = days }, Cmd.batch [ cmd, load, Cmd.map DaysMsg ask ] )

        Pick filter ->
            ( { model | filter = filter }, Cmd.none )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                ( days, ask ) =
                    if Tabs.active tabs == Days then
                        Calendar.open ctx model.days

                    else
                        ( model.days, Cmd.none )
            in
            ( { model | tabs = tabs, days = days }, Cmd.batch [ Cmd.map TabsMsg cmd, Cmd.map DaysMsg ask ] )

        DaysMsg inner ->
            Calendar.update inner model.days |> Tuple.mapBoth (\d -> { model | days = d }) (Cmd.map DaysMsg)

        TableMsg inner ->
            Table.update inner model.table |> Tuple.mapBoth (\t -> { model | table = t }) (Cmd.map TableMsg)


ordersFollow : ServerList.Step Int WorkOrders.Row -> Model -> ( Model, Cmd Msg )
ordersFollow next model =
    ( { model | orders = next.state }, ordersCmd next )


view : Context -> Bool -> Model -> Html Msg
view ctx canWrite model =
    let
        word =
            Words.word ctx.locale

        tile id label pick_ extra =
            Stat.view
                (List.filterMap identity
                    [ Just (Stat.label (word label))
                    , Just (Stat.id id)
                    , Just (Stat.settings ctx.settings)
                    , Just (Stat.onRetry Retry)
                    , Maybe.map Stat.onClick pick_
                    , Just (Stat.remote model.tiles extra)
                    ]
                )
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (word "title")
            , PageHeader.subtitle (word "subtitle")
            , PageHeader.actions
                (if canWrite then
                    [ Button.view [ Button.primary, Button.id "workorder-new", Button.icon Icon.plus, Button.href (Link.internal "/work-orders/new"), Button.settings ctx.settings ] (OrderWords.word ctx.locale "new") ]

                 else
                    []
                )
            ]
        , Stat.row
            [ tile "tile-overdue" "overdue" (Just (Pick OnlyOverdue)) (\t -> [ Stat.int t.overdue ])
            , tile "tile-soon" "dueSoon" (Just (Pick OnlyDueSoon)) (\t -> [ Stat.int t.dueSoon ])
            , tile "tile-workshop" "inWorkshop" (Just (ShowOrders "workshop")) (\t -> [ Stat.int t.inWorkshop ])
            , tile "tile-progress" "inProgress" (Just (ShowOrders "inProgress")) (\t -> [ Stat.int t.inProgress ])
            ]
        , if model.filter == All then
            Html.text ""

          else
            Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.secondary, Button.small, Button.id "maintenance-show-all", Button.onClick (Pick All), Button.settings ctx.settings ] (word "showAllPlans") ]
        , Tabs.view TabsMsg
            [ Tabs.ariaLabel (word "title")
            , Tabs.settings ctx.settings
            , Tabs.tabs
                [ Tabs.tab Due (word "tabDue") |> Tabs.withPanel (\() -> dueTable ctx canWrite model)
                , Tabs.tab Orders (OrderWords.word ctx.locale "tabWorkOrders") |> Tabs.withPanel (\() -> ordersTable ctx model)
                , Tabs.tab Days (word "tabCalendar") |> Tabs.withPanel (\() -> Calendar.view ctx model.days |> Html.map DaysMsg)
                ]
            ]
            model.tabs
        ]


dueTable : Context -> Bool -> Model -> Html Msg
dueTable ctx canWrite model =
    let
        word =
            Words.word ctx.locale

        shown =
            Remote.map
                (List.filter
                    (\p ->
                        case model.filter of
                            All ->
                                True

                            OnlyOverdue ->
                                p.overdue

                            OnlyDueSoon ->
                                not p.overdue
                    )
                )
                model.plans

        date =
            Maybe.map (Ui.dateText ctx.settings) >> Maybe.withDefault ""

        reason p =
            VehicleWords.planKind ctx.locale p.kind
    in
    Table.view TableMsg
        [ Table.remote shown
        , Table.rowId Ids.int .id
        , Table.rowLabel (\p -> p.plate ++ " " ++ p.title)
        , Table.columns
            ([ Table.text (Table.columnId "plate") (word "vehicle") .plate [ Table.width 115 ]
             , Table.text (Table.columnId "title") (word "plan") (\p -> p.title ++ " (" ++ reason p ++ ")") [ Table.minWidth 200 ]
             , Table.text (Table.columnId "due") (word "dueText") (Words.due ctx.locale) [ Table.width 190 ]
             ]
                ++ (if canWrite then
                        [ Table.link (Table.columnId "book")
                            (OrderWords.word ctx.locale "bookWorkshop")
                            { text = \_ -> OrderWords.word ctx.locale "bookWorkshop", target = bookTarget }
                            [ Table.width 150 ]
                        ]

                    else
                        []
                   )
                ++ [ Table.text (Table.columnId "nextDueOn") (word "nextDueOn") (.nextDueOn >> date) [ Table.width 125 ]
                   , Table.text (Table.columnId "kmLeft") (word "kmLeft") (\p -> p.kmLeft |> Maybe.map (Format.int ctx.locale) |> Maybe.withDefault "") [ Table.width 110, Table.alignRight ]
                   ]
            )
        , Table.ariaLabel (word "tabDue")
        , Table.emptyState [ EmptyState.title (word "emptyDue") ]
        , Table.settings ctx.settings
        ]
        model.table


{-| "Book workshop" from a due plan: the form with the vehicle, the plan and the plan's title filled in.
-}
bookTarget : Plan -> Link.Target
bookTarget p =
    Link.internal (WorkOrders.bookHref p.vehicleId p.id p.title)


orderTone : String -> Theme.Tone
orderTone status =
    case status of
        "done" ->
            Theme.Success

        "in_progress" ->
            Theme.Info

        "scheduled" ->
            Theme.Warning

        _ ->
            Theme.Neutral


ordersTable : Context -> Model -> Html Msg
ordersTable ctx model =
    let
        word =
            OrderWords.word ctx.locale

        date =
            Ui.dateText ctx.settings

        days o =
            case ( o.fromOn, o.toOn ) of
                ( Just a, Just b ) ->
                    date a ++ " - " ++ date b

                _ ->
                    ""

        choose name key =
            Button.view
                ((if model.orderFilter == name then
                    Button.primary

                  else
                    Button.secondary
                 )
                    :: [ Button.small, Button.id ("orders-filter-" ++ name), Button.onClick (ShowOrders name), Button.settings ctx.settings ]
                )
                (word key)
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 2, Layout.wrap ]
            [ choose "active" "showActive"
            , choose "workshop" "showWorkshop"
            , choose "inProgress" "showInProgress"
            , choose "all" "showAllOrders"
            ]
        , ServerList.viewTable OrdersMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .number
            , Table.columns
                [ Table.link (Table.columnId "number") (word "number") { text = .number, target = \o -> Link.internal ("/work-orders/" ++ String.fromInt o.id) } [ Table.width 120 ]
                , Table.text (Table.columnId "plate") (word "vehicle") .plate [ Table.width 115 ]
                , Table.status (Table.columnId "status") (word "status") (\o -> ( orderTone o.status, OrderWords.statusName ctx.locale o.status )) []
                , Table.text (Table.columnId "title") (word "workOrderTitle") .title [ Table.minWidth 200 ]
                , Table.text (Table.columnId "due") (word "dueOn") (\o -> date o.dueOn) [ Table.width 125 ]
                , Table.text (Table.columnId "days") (word "scheduleSection") days [ Table.width 200, Table.unsortable ]
                , Table.text (Table.columnId "kind") (word "kind") (\o -> OrderWords.kindName ctx.locale o.kind) [ Table.width 120 ]
                ]
            , Table.ariaLabel (word "tabWorkOrders")
            , Table.emptyState [ EmptyState.title (word "noOrders") ]
            , Table.searchable
            , Table.onRetry Retry
            , Table.settings ctx.settings
            ]
            model.orders
        ]
