module Page.Vehicle exposing (Model, Msg, failure, open, overlays, reload, update, view)

{-| One vehicle (plan screen 21): tabs Overview (capacity, range, tail lift, licence needed,
costs), Maintenance (the plans with what they ask for and when the next one is due, read-only until
F26), Work orders (read-only until F27), Use (kilometres per week as a bar chart, the load and the
days in the workshop) and History. "Retire" asks first and is refused by the server while routes
still need the vehicle.
-}

import Api exposing (Failure)
import Api.Customers exposing (TrailEntry)
import Api.Vehicles as Vehicles exposing (Detail, Use)
import Api.WorkOrders as WorkOrders
import Context exposing (Context)
import Copy.Maintenance as PlanWords
import Copy.Vehicles as Words
import Copy.WorkOrders as OrderWords
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Page.Customer.History as History
import Page.PlanDrawer as PlanDrawer
import Ui
import Ui.Detail as Detail


type Tab
    = Overview
    | Maintenance
    | Orders
    | Use
    | History


type alias Model =
    { id : Int
    , detail : Remote Detail
    , use : Remote Use
    , tabs : Tabs.State Tab
    , plans : Table.State Int
    , orders : Table.State Int
    , weeks : Table.State String
    , dialog : ConfirmDialog.State
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    , flash : Maybe String
    , planDrawer : PlanDrawer.Model
    }


type Msg
    = GotDetail (Result Failure Detail)
    | GotUse (Result Failure Use)
    | RetryDetail
    | RetryUse
    | Reload
    | TabsMsg (Tabs.Msg Tab)
    | PlansMsg Table.Msg
    | OrdersMsg Table.Msg
    | WeeksMsg Table.Msg
    | Ask
    | CancelDialog
    | DialogMsg ConfirmDialog.Msg
    | Confirm
    | Retired (Result Failure Detail)
    | NewPlan
    | EditPlan Int
    | PlanMsg PlanDrawer.Msg


open : String -> Maybe String -> Int -> ( Model, Cmd Msg )
open seed flash id =
    ( { id = id
      , detail = Remote.Loading
      , use = Remote.Loading
      , tabs = Tabs.init "vehicle-tabs" Overview
      , plans = Table.init "vehicle-plans"
      , orders = Table.init "vehicle-orders"
      , weeks = Table.init "vehicle-weeks"
      , dialog = ConfirmDialog.init "vehicle-dialog"
      , attempt = Nothing
      , seed = seed
      , counter = 0
      , flash = flash
      , planDrawer = PlanDrawer.init seed
      }
    , Cmd.batch [ load id, loadUse id ]
    )


load : Int -> Cmd Msg
load id =
    Api.get ("/api/vehicles/" ++ String.fromInt id) Vehicles.detailDecoder GotDetail


loadUse : Int -> Cmd Msg
loadUse id =
    Api.get (Vehicles.useUrl id) Vehicles.useDecoder GotUse


{-| The live feed named this vehicle, or the page itself asks again.
-}
reload : Msg
reload =
    Reload


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDetail (Err f) ->
            Just f

        GotUse (Err f) ->
            Just f

        Retired (Err f) ->
            if f.status == 401 then
                Just f

            else
                Nothing

        PlanMsg inner ->
            PlanDrawer.failure inner

        _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotUse result ->
            ( { model | use = Remote.settle model.use (Result.mapError Api.failureProblem result) }, Cmd.none )

        RetryDetail ->
            ( { model | detail = Remote.refresh model.detail }, load model.id )

        RetryUse ->
            ( { model | use = Remote.refresh model.use }, loadUse model.id )

        Reload ->
            ( { model | detail = Remote.refresh model.detail, use = Remote.refresh model.use }, Cmd.batch [ load model.id, loadUse model.id ] )

        TabsMsg inner ->
            Tabs.update inner model.tabs |> Tuple.mapBoth (\t -> { model | tabs = t }) (Cmd.map TabsMsg)

        PlansMsg inner ->
            Table.update inner model.plans |> Tuple.mapBoth (\t -> { model | plans = t }) (Cmd.map PlansMsg)

        OrdersMsg inner ->
            Table.update inner model.orders |> Tuple.mapBoth (\t -> { model | orders = t }) (Cmd.map OrdersMsg)

        WeeksMsg inner ->
            Table.update inner model.weeks |> Tuple.mapBoth (\t -> { model | weeks = t }) (Cmd.map WeeksMsg)

        Ask ->
            ConfirmDialog.open "vehicle-retire" model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        CancelDialog ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none )

            else
                ConfirmDialog.close model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\d -> { model | dialog = d }) (Cmd.map DialogMsg)

        Confirm ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        body =
                            E.object [ ( "version", E.int detail.row.version ) ]

                        ( key, attempt ) =
                            Ui.attemptKey (model.seed ++ "-retire-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)
                    in
                    ( { model | counter = model.counter + 1, attempt = attempt, dialog = ConfirmDialog.setBusy model.dialog }
                    , Api.send "POST" ("/api/vehicles/" ++ String.fromInt model.id ++ "/retire") (Just key) (Just body) Vehicles.detailDecoder Retired
                    )

                Nothing ->
                    ( model, Cmd.none )

        Retired (Ok detail) ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | detail = Remote.Loaded detail, dialog = dialog, attempt = Nothing, flash = Just (Words.retired ctx.locale detail.row.plate) }, Cmd.map DialogMsg cmd )

        NewPlan ->
            PlanDrawer.open ctx "plan-new" Nothing model.id model.planDrawer
                |> Tuple.mapBoth (\d -> { model | planDrawer = d }) (Cmd.map PlanMsg)

        EditPlan id ->
            PlanDrawer.open ctx "" (Just id) model.id model.planDrawer
                |> Tuple.mapBoth (\d -> { model | planDrawer = d }) (Cmd.map PlanMsg)

        PlanMsg inner ->
            let
                ( drawer, cmd, outcome ) =
                    PlanDrawer.update ctx inner model.planDrawer
            in
            case outcome of
                PlanDrawer.Stored text ->
                    ( { model | planDrawer = drawer, flash = Just text, detail = Remote.refresh model.detail }, Cmd.batch [ Cmd.map PlanMsg cmd, load model.id ] )

                PlanDrawer.Quiet ->
                    ( { model | planDrawer = drawer }, Cmd.map PlanMsg cmd )

        Retired (Err f) ->
            ( { model | dialog = ConfirmDialog.setFailed (Api.failureProblem f) model.dialog, attempt = Ui.attemptAnswered (Just f) model.attempt }, Cmd.none )


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    let
        plate =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.row.plate) |> Maybe.withDefault ""
    in
    List.map (Overlay.map PlanMsg) (PlanDrawer.overlays ctx model.planDrawer)
        ++ [ ConfirmDialog.view DialogMsg
                [ ConfirmDialog.tone Theme.Danger
                , ConfirmDialog.message plate
                , ConfirmDialog.consequences [ Words.word ctx.locale "retireBody" ]
                , ConfirmDialog.confirmLabel (Words.word ctx.locale "retire")
                , ConfirmDialog.onConfirm Confirm
                , ConfirmDialog.onCancel CancelDialog
                , ConfirmDialog.settings ctx.settings
                ]
                model.dialog
                (Words.word ctx.locale "retireTitle")
           ]



-- VIEW


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        detail =
            Remote.toMaybe model.detail

        canWrite =
            List.member "vehicle.write" permissions

        actions =
            case detail of
                Just d ->
                    let
                        newOrder =
                            if List.member "maintenance.write" permissions && d.row.status /= "retired" then
                                [ Button.view [ Button.secondary, Button.id "workorder-new", Button.icon Icon.plus, Button.href (Link.internal ("/work-orders/new?vehicle=" ++ String.fromInt model.id)), Button.settings ctx.settings ] (OrderWords.word ctx.locale "new") ]

                            else
                                []
                    in
                    if canWrite && d.row.status /= "retired" then
                        newOrder
                            ++ [ Button.view [ Button.secondary, Button.id "vehicle-edit", Button.icon Icon.edit, Button.href (Link.internal ("/vehicles/" ++ String.fromInt model.id ++ "/edit")), Button.settings ctx.settings ] (word "edit")
                               , Button.view [ Button.danger, Button.id "vehicle-retire", Button.onClick Ask, Button.settings ctx.settings ] (word "retire")
                               ]

                    else
                        newOrder

                Nothing ->
                    []

        badges =
            case detail of
                Just d ->
                    [ Badge.view [ Badge.tone (Ui.vehicleTone d.row.status), Badge.settings ctx.settings ] (Words.statusName ctx.locale d.row.status) ]

                Nothing ->
                    []
    in
    Detail.frame
        { back = { href = "/vehicles", label = word "back" }
        , title = detail |> Maybe.map (\d -> d.row.plate) |> Maybe.withDefault (word "title")
        , badges = badges
        , actions = actions
        }
        (List.concat
            [ case model.flash of
                Just text ->
                    [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "vehicle-flash", Alert.settings ctx.settings ] text ]

                Nothing ->
                    []
            , RemoteView.view [ RemoteView.id "vehicle-detail", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ] model.detail (tabsView ctx (List.member "maintenance.write" permissions) model)
            ]
        )


tabsView : Context -> Bool -> Model -> Detail -> List (Html Msg)
tabsView ctx canPlan model d =
    let
        word =
            Words.word ctx.locale

        panel name key content =
            Tabs.tab name (word key)
                |> Tabs.withPanel (\() -> Layout.stack [ Layout.gap 4 ] content)

        count n tab =
            if n > 0 then
                Tabs.withCount n tab

            else
                tab
    in
    [ Tabs.view TabsMsg
        [ Tabs.ariaLabel (word "title" ++ " " ++ d.row.plate)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ panel Overview "tabOverview" (overview ctx d)
            , panel Maintenance "tabMaintenance" [ plansPart ctx canPlan model d ] |> count (List.length d.plans)
            , panel Orders "tabOrders" [ ordersTable ctx model d ] |> count (List.length d.workOrders)
            , panel Use "tabUse" (usePart ctx model)
            , panel History "tabHistory" [ History.view ctx (translated ctx d.trail) ]
            ]
        ]
        model.tabs
    ]


{-| The names of the fields an edit changed, in the language of the page.
-}
translated : Context -> List TrailEntry -> List TrailEntry
translated ctx trail =
    List.map (\e -> { e | changes = List.map (\c -> { c | field = Words.word ctx.locale c.field }) e.changes }) trail


overview : Context -> Detail -> List (Html Msg)
overview ctx d =
    let
        word =
            Words.word ctx.locale

        r =
            d.row

        text key value =
            DescriptionList.text (word key)
                (if value == "" then
                    Detail.none ctx

                 else
                    value
                )
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ Stat.row
            [ Stat.view [ Stat.label (word "odometer"), Stat.id "tile-odometer", Stat.value (Format.int ctx.locale r.odometerKm), Stat.unit "km", Stat.settings ctx.settings ]
            , Stat.view [ Stat.label (word "capacityKg"), Stat.id "tile-capacity", Stat.value (Format.int ctx.locale (Ui.kilos r.capacityG)), Stat.unit "kg", Stat.settings ctx.settings ]
            , Stat.view [ Stat.label (word "nextService"), Stat.id "tile-service", Stat.value (r.nextDueOn |> Maybe.map (Ui.dateText ctx.settings) |> Maybe.withDefault "-"), Stat.settings ctx.settings ]
            ]
        , Detail.card ctx
            (word "detailsSection")
            [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
                [ text "plate" r.plate
                , text "depot" r.depotName
                , text "kind" (Words.kindName ctx.locale r.kind)
                , text "model" r.model
                , text "capacityKg" (Format.int ctx.locale (Ui.kilos r.capacityG))
                , text "capacityL" (Format.int ctx.locale r.capacityL)
                , text "minLicence" r.minLicence
                , text "range" (r.rangeKm |> Maybe.map (Ui.km ctx.settings) |> Maybe.withDefault "")
                , text "cooled" (Detail.yesNo ctx r.cooled)
                , text "tailLift" (Detail.yesNo ctx r.tailLift)
                , text "regulated" (Detail.yesNo ctx r.regulated)
                , text "kmCost" (Detail.money ctx d.kmMinor)
                , text "dayCost" (Detail.money ctx d.dayMinor)
                , text "registeredOn"
                    (if d.registeredOn == "" then
                        ""

                     else
                        Ui.dateText ctx.settings d.registeredOn
                    )
                ]
            ]
        ]
    ]


plansPart : Context -> Bool -> Model -> Detail -> Html Msg
plansPart ctx canPlan model d =
    Layout.stack [ Layout.gap 3 ]
        (if canPlan then
            [ Layout.row [ Layout.justifyEnd ]
                [ Button.view [ Button.secondary, Button.id "plan-new", Button.icon Icon.plus, Button.onClick NewPlan, Button.settings ctx.settings ] (PlanWords.word ctx.locale "addPlan") ]
            , plansTable ctx canPlan model d
            ]

         else
            [ plansTable ctx canPlan model d ]
        )


plansTable : Context -> Bool -> Model -> Detail -> Html Msg
plansTable ctx canPlan model d =
    let
        word =
            Words.word ctx.locale

        date =
            Maybe.map (Ui.dateText ctx.settings) >> Maybe.withDefault ""
    in
    Table.view PlansMsg
        [ Table.remote (Remote.Loaded d.plans)
        , Table.rowId Ids.int .id
        , Table.rowLabel .title
        , Table.columns
            ([ Table.text (Table.columnId "title") (word "planTitle") .title [ Table.minWidth 180 ]
             , Table.text (Table.columnId "nextDueOn") (word "nextDueOn") (.nextDueOn >> date) [ Table.width 125 ]
             , Table.text (Table.columnId "nextDueKm") (word "nextDueKm") (\p -> p.nextDueKm |> Maybe.map (Format.int ctx.locale) |> Maybe.withDefault "") [ Table.width 130, Table.alignRight ]
             ]
                ++ (if canPlan then
                        [ Table.link (Table.columnId "book")
                            (OrderWords.word ctx.locale "bookWorkshop")
                            { text = \_ -> OrderWords.word ctx.locale "bookWorkshop", target = \p -> Link.internal (WorkOrders.bookHref d.row.id p.id p.title) }
                            [ Table.width 150 ]
                        ]

                    else
                        []
                   )
                ++ [ Table.text (Table.columnId "kind") (word "planKind") (\p -> Words.planKind ctx.locale p.kind) [ Table.width 130 ]
                   , Table.text (Table.columnId "reason") (word "planReason") (Words.reason ctx.locale) [ Table.width 230 ]
                   ]
            )
        , Table.ariaLabel (word "plans")
        , if canPlan then
            Table.onRowClick (\p -> EditPlan p.id)

          else
            Table.rowLabel .title
        , Table.emptyState [ EmptyState.title (word "noPlans") ]
        , Table.settings ctx.settings
        ]
        model.plans


ordersTable : Context -> Model -> Detail -> Html Msg
ordersTable ctx model d =
    let
        word =
            Words.word ctx.locale

        days o =
            case ( o.fromOn, o.toOn ) of
                ( Just from, Just to ) ->
                    Ui.dateText ctx.settings from ++ " - " ++ Ui.dateText ctx.settings to

                ( Just from, Nothing ) ->
                    Ui.dateText ctx.settings from

                _ ->
                    ""

        tone status =
            case status of
                "done" ->
                    Theme.Success

                "cancelled" ->
                    Theme.Neutral

                "in_progress" ->
                    Theme.Warning

                _ ->
                    Theme.Info
    in
    Table.view OrdersMsg
        [ Table.remote (Remote.Loaded d.workOrders)
        , Table.rowId Ids.int .id
        , Table.rowLabel .number
        , Table.columns
            [ Table.link (Table.columnId "number") (word "number") { text = .number, target = \o -> Link.internal ("/work-orders/" ++ String.fromInt o.id) } [ Table.width 120 ]
            , Table.status (Table.columnId "status") (word "status") (\o -> ( tone o.status, Words.orderStatus ctx.locale o.status )) []
            , Table.text (Table.columnId "title") (word "planTitle") .title [ Table.minWidth 180 ]
            , Table.text (Table.columnId "dueOn") (word "dueOn") (\o -> Ui.dateText ctx.settings o.dueOn) [ Table.width 125 ]
            , Table.text (Table.columnId "inWorkshop") (word "inWorkshop") days [ Table.width 200 ]
            , Table.text (Table.columnId "kind") (word "kind") (\o -> Words.orderKind ctx.locale o.kind) [ Table.width 120 ]
            ]
        , Table.ariaLabel (word "tabOrders")
        , Table.emptyState [ EmptyState.title (word "noOrders") ]
        , Table.settings ctx.settings
        ]
        model.orders


usePart : Context -> Model -> List (Html Msg)
usePart ctx model =
    let
        word =
            Words.word ctx.locale

        data use =
            Chart.byCategory (List.map (.weekStart >> Ui.dateText ctx.settings) use.weeks)
                [ Chart.series (word "kmPerWeek") (List.map (.km >> toFloat) use.weeks) ]
    in
    [ Layout.stack [ Layout.gap 4 ]
        [ Chart.barRemote
            [ Chart.ariaLabel (word "useChart")
            , Chart.id "chart-use"
            , Chart.unit "km"
            , Chart.emptyText (word "noUse")
            , Chart.onRetry RetryUse
            , Chart.settings ctx.settings
            ]
            (Remote.map data model.use)
        , Table.view WeeksMsg
            [ Table.remote (Remote.map .weeks model.use)
            , Table.rowId Ids.string .weekStart
            , Table.rowLabel .weekStart
            , Table.columns
                [ Table.text (Table.columnId "week") (word "week") (\w -> Ui.dateText ctx.settings w.weekStart) []
                , Table.int (Table.columnId "km") (word "kmPerWeek") .km [ Table.alignRight ]
                , Table.int (Table.columnId "load") (word "loadPerWeek") .loadPct [ Table.alignRight ]
                , Table.int (Table.columnId "workshop") (word "workshopDays") .workshopDays [ Table.alignRight ]
                ]
            , Table.ariaLabel (word "tabUse")
            , Table.emptyState [ EmptyState.title (word "noUse") ]
            , Table.onRetry RetryUse
            , Table.settings ctx.settings
            ]
            model.weeks
        ]
    ]
