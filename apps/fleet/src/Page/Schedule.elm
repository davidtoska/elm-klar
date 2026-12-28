module Page.Schedule exposing (dirty, enter, failure, overlays, reload, update, view)

{-| The shift schedule (plan screen 16, 5.3): a `TimeGrid` of one day with the drivers of a depot
as resources (eight to a page), the shifts as events and the absences as locked all-day events.
A move or a resize is drawn `pending` and saved at once; a refusal drops the draft and says the
rule in a toast. A create gesture opens the shift drawer, and only Save stores it. A `Calendar`
picks the day and marks days with unconfirmed shifts; "Confirm shifts" confirms the shown day and
the six after it.
-}

import Api
import Api.Drivers as Drivers
import Api.Schedule as Schedule exposing (Shift)
import Context exposing (Context)
import Copy.Failure as Failure
import Copy.Schedule as Words
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Page.Schedule.Drawer as Drawer
import Page.Schedule.Events as Events exposing (EventId(..), dayMarkers, eventIds)
import Page.Schedule.State exposing (Mode(..), Model, Msg(..), dayOf, iso, loadDay, loadDepot, loadMarkers, loadMode, move, note, pageSize, put, reloadAll, shiftOf, shown, toast)
import Page.Schedule.Vehicles as Vehicles
import Page.Schedule.Week as Week
import Time
import Ui


reload : Msg
reload =
    Reload


{-| A drawer or a dialog of the page holds unsaved changes.
-}
dirty : Model -> Bool
dirty model =
    Drawer.dirty model.drawer


failure : Msg -> Maybe Remote.Problem
failure msg =
    case msg of
        GotDepots r ->
            Ui.errorOf r

        GotDrivers r ->
            Ui.errorOf r

        GotVehicles r ->
            Ui.errorOf r

        GotShifts _ r ->
            Ui.errorOf r

        GotAbsences r ->
            Ui.errorOf r

        GotConfirmed reply ->
            Ui.errorOf (KlarApi.result reply)

        Moved reply ->
            Ui.errorOf (KlarApi.result reply)

        DrawerMsg inner ->
            Drawer.failure inner

        WeekMsg inner ->
            Week.failure inner

        VehiclesMsg inner ->
            Vehicles.failure inner

        _ ->
            Nothing


{-| A fresh visit: today on the grid and the depots asked for.
-}
enter : Context -> String -> ( Model, Cmd Msg )
enter ctx seed =
    let
        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now
    in
    ( { mode = ByDay
      , week = Week.init (KlarApi.keys (seed ++ "-week")) today
      , byVehicle = Vehicles.init (KlarApi.keys (seed ++ "-vehicles")) today
      , grid = TimeGrid.init "schedule-grid" |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate today
      , calendar = Calendar.init "schedule-calendar" |> Calendar.setToday today |> Calendar.setValue (Just today) |> Calendar.showDate today
      , depots = []
      , depot = Select.init "schedule-depot"
      , drivers = []
      , vehicles = []
      , page = 1
      , shifts = Remote.Loading
      , known = Dict.empty
      , refocus = Nothing
      , absences = []
      , markers = Remote.Loading
      , moving = Nothing
      , creating = Nothing
      , drawer = Drawer.init (seed ++ "-shift")
      , toasts = Toast.init "schedule-toasts"
      , confirming = False
      , problem = Nothing
      , keys = KlarApi.keys seed
      }
    , Api.get "/api/depots" Api.depotsDecoder GotDepots
    )



-- UPDATE


{-| Every message, and after it the data of the week or the vehicles when the day, the depot or the
view is another one, or a reload was asked for.
-}
update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        ( next, cmd ) =
            step ctx msg model

        depotChanged =
            Select.value next.depot /= Select.value model.depot

        clean =
            if depotChanged then
                { next | week = Week.init next.week.keys (dayOf next), byVehicle = Vehicles.init next.byVehicle.keys (dayOf next) }

            else
                next
    in
    if next.mode == ByDay && model.mode /= ByDay && dayOf next == dayOf model && not depotChanged then
        -- a route that got another vehicle, or a copied week, has changed the shifts of the day
        ( { clean | shifts = Remote.refresh clean.shifts }, Cmd.batch [ cmd, loadDay clean ] )

    else if depotChanged || next.mode /= model.mode || dayOf next /= dayOf model || msg == Reload || msg == Retry then
        loadMode clean |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

    else
        ( clean, cmd )


step : Context -> Msg -> Model -> ( Model, Cmd Msg )
step ctx msg model =
    case msg of
        GotDepots (Ok depots) ->
            let
                -- a dispatcher starts at the own depot, as on the day plan and the board
                own =
                    List.filter (\d -> List.member d.id ctx.depotIds) depots

                depot =
                    List.head (own ++ depots) |> Maybe.map .id

                next =
                    { model | depots = depots, depot = Select.setValue depot model.depot, problem = Nothing }
            in
            ( next, loadDepot next )

        GotDepots (Err f) ->
            ( { model | problem = Just f }, Cmd.none )

        DepotMsg inner ->
            let
                ( depot, cmd ) =
                    Select.update inner model.depot

                changed =
                    Select.value depot /= Select.value model.depot

                next =
                    { model | depot = depot, page = 1, shifts = Remote.Loading }
            in
            if changed then
                ( next, Cmd.batch [ Cmd.map DepotMsg cmd, loadDepot next ] )

            else
                ( { model | depot = depot }, Cmd.map DepotMsg cmd )

        GotDrivers (Ok rows) ->
            ( { model | drivers = rows }, Cmd.none )

        GotDrivers (Err f) ->
            ( { model | problem = Just f }, Cmd.none )

        GotVehicles (Ok rows) ->
            ( { model | vehicles = List.map (\v -> ( v.id, v.plate )) rows }, Cmd.none )

        GotVehicles (Err _) ->
            ( model, Cmd.none )

        GotShifts day result ->
            if day /= dayOf model then
                -- the answer for a day that was left meanwhile
                ( model, Cmd.none )

            else
                ( { model | shifts = Remote.settle model.shifts result, refocus = Nothing }
                , Maybe.map (focusShift model) model.refocus |> Maybe.withDefault Cmd.none
                )

        GotAbsences (Ok rows) ->
            ( { model | absences = rows }, Cmd.none )

        GotAbsences (Err _) ->
            ( model, Cmd.none )

        GotMarkers result ->
            ( { model | markers = Remote.settle model.markers result }, Cmd.none )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                gridCmd =
                    Cmd.map GridMsg cmd
            in
            case TimeGrid.change eventIds model.grid grid of
                Just change ->
                    gesture ctx change { model | grid = grid } gridCmd

                Nothing ->
                    shown model grid |> Tuple.mapSecond (\more -> Cmd.batch [ gridCmd, more ])

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                moved =
                    case Calendar.value calendar of
                        Just day ->
                            if Calendar.value calendar /= Calendar.value model.calendar then
                                shown { model | calendar = calendar } (TimeGrid.showDate day model.grid)

                            else
                                ( { model | calendar = calendar }, Cmd.none )

                        Nothing ->
                            ( { model | calendar = calendar }, Cmd.none )

                ( after, more ) =
                    moved

                markers =
                    if Calendar.visibleRange calendar /= Calendar.visibleRange model.calendar then
                        loadMarkers after

                    else
                        Cmd.none
            in
            ( after, Cmd.batch [ Cmd.map CalendarMsg cmd, more, markers ] )

        PageTo page ->
            ( { model | page = page }, Cmd.none )

        Today ->
            shown model (TimeGrid.showDate (Date.fromPosix (Settings.zone ctx.settings) ctx.now) model.grid)

        Previous ->
            shown model (move -1 model)

        Next ->
            shown model (move 1 model)

        Open (ShiftEvent id) ->
            case shiftOf id model of
                Just shift ->
                    let
                        ( drawer, cmd ) =
                            Drawer.open ctx
                                (choices model)
                                (Just shift)
                                { driver = Just shift.driverId, start = Time.millisToPosix shift.startsAt, end = Time.millisToPosix shift.endsAt }
                                model.drawer
                    in
                    ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd )

                Nothing ->
                    ( model, Cmd.none )

        Open _ ->
            ( model, Cmd.none )

        Retry ->
            reloadAll model

        Reload ->
            reloadAll model

        Confirm ->
            case ( Select.value model.depot, model.confirming ) of
                ( Just depot, False ) ->
                    let
                        from =
                            if model.mode == ByWeek then
                                Date.startOfWeek 1 (dayOf model)

                            else
                                dayOf model

                        body =
                            E.object [ ( "depotId", E.int depot ), ( "from", E.string (iso from) ), ( "to", E.string (iso (Date.addDays 6 from)) ) ]
                    in
                    -- only shifts that are still planned are confirmed, so a second time does no harm
                    Api.writeAnew ctx.locale { method = "POST", url = "/api/shifts/confirm", body = Just body } Schedule.confirmedDecoder GotConfirmed model.keys
                        |> Tuple.mapFirst (\keys -> { model | confirming = True, keys = keys })

                _ ->
                    ( model, Cmd.none )

        GotConfirmed reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok done ) ->
                    let
                        ( next, cmd ) =
                            toast ctx
                                (if done.confirmed == 0 then
                                    Theme.Info

                                 else
                                    Theme.Success
                                )
                                (Words.word ctx.locale
                                    (if done.confirmed == 0 then
                                        "noneConfirmedTitle"

                                     else
                                        "confirmedTitle"
                                    )
                                )
                                (Words.confirmedText ctx.locale done.confirmed (List.length done.skipped)
                                    ++ String.concat (List.map (\( _, reason ) -> " (" ++ Words.skippedReason ctx.locale reason ++ ")") (List.take 3 done.skipped))
                                )
                                { model | confirming = False, keys = keys }

                        ( after, load ) =
                            reloadAll next
                    in
                    ( after, Cmd.batch [ cmd, load ] )

                ( keys, Err f ) ->
                    toast ctx Theme.Danger (Words.word ctx.locale "notConfirmedTitle") (Failure.text ctx.locale f) { model | confirming = False, keys = keys }

        Moved reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok shift ) ->
                    let
                        next =
                            { model
                                | moving = Nothing
                                , keys = keys
                                , shifts = Remote.map (\rows -> shift :: List.filter (\s -> s.id /= shift.id) rows) model.shifts
                                , known = Dict.insert shift.id shift model.known
                            }
                    in
                    ( next, Cmd.batch [ loadMarkers next, loadDay next ] )

                ( keys, Err f ) ->
                    -- the refusal drops the draft: the event springs back, to its own day when it was dropped on another
                    toast ctx Theme.Danger (Words.word ctx.locale "refusedTitle") (Failure.text ctx.locale f) { model | moving = Nothing, keys = keys, grid = TimeGrid.withdraw model.grid }
                        |> springBack ctx model.moving

        DrawerMsg inner ->
            let
                ( drawer, cmd, out ) =
                    Drawer.update ctx inner model.drawer

                base =
                    { model | drawer = drawer }

                mapped =
                    Cmd.map DrawerMsg cmd
            in
            case out of
                Drawer.Quiet ->
                    ( base, mapped )

                Drawer.Closed ->
                    ( { base | creating = Nothing }, mapped )

                Drawer.Stored _ ->
                    let
                        ( next, t ) =
                            toast ctx Theme.Success (Words.word ctx.locale "savedTitle") "" { base | creating = Nothing }

                        ( after, load ) =
                            reloadAll next
                    in
                    ( after, Cmd.batch [ mapped, t, load ] )

                Drawer.Removed ->
                    let
                        ( next, t ) =
                            toast ctx Theme.Success (Words.word ctx.locale "removedTitle") "" base

                        ( after, load ) =
                            reloadAll next
                    in
                    ( after, Cmd.batch [ mapped, t, load ] )

        ToastMsg inner ->
            Toast.update inner model.toasts |> (\( t, c ) -> ( { model | toasts = t }, Cmd.map ToastMsg c ))

        ModeTo mode ->
            ( { model | mode = mode }, Cmd.none )

        WeekMsg inner ->
            case Select.value model.depot of
                Just depot ->
                    let
                        ( week, cmd, out ) =
                            Week.update ctx depot inner model.week

                        ( next, more ) =
                            case out of
                                Week.Quiet ->
                                    ( { model | week = week }, Cmd.none )

                                Week.ShowDay driver day ->
                                    let
                                        before =
                                            List.map .id model.drivers |> List.indexedMap Tuple.pair |> List.filter (\( _, id ) -> id == driver) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0
                                    in
                                    shown { model | week = week, mode = ByDay, page = before // pageSize + 1 } (TimeGrid.showDate day model.grid)

                                Week.Changed ->
                                    let
                                        ( after, load ) =
                                            loadMode { model | week = week }

                                        ( all, again ) =
                                            reloadAll after
                                    in
                                    ( all, Cmd.batch [ load, again ] )
                    in
                    ( next, Cmd.batch [ Cmd.map WeekMsg cmd, more ] )

                Nothing ->
                    ( model, Cmd.none )

        VehiclesMsg inner ->
            case Select.value model.depot of
                Just depot ->
                    let
                        ( page, cmd, out ) =
                            Vehicles.update ctx depot inner model.byVehicle

                        base =
                            { model | byVehicle = page }

                        ( next, more ) =
                            case out of
                                Vehicles.Quiet ->
                                    ( base, Cmd.none )

                                Vehicles.Stays reason ->
                                    explain ctx reason base

                                Vehicles.ShowDay day ->
                                    shown base (TimeGrid.showDate day base.grid)
                    in
                    ( next, Cmd.batch [ Cmd.map VehiclesMsg cmd, more ] )

                Nothing ->
                    ( model, Cmd.none )


focusShift : Model -> Int -> Cmd Msg
focusShift model id =
    Cmd.map GridMsg (TimeGrid.focusEvent eventIds (ShiftEvent id) model.grid)


{-| The shift of a refused move is on its own day again, and has the focus there.
-}
springBack : Context -> Maybe Events.Moving -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
springBack ctx moving ( model, cmd ) =
    case moving of
        Just { shift } ->
            let
                day =
                    Date.fromPosix (Settings.zone ctx.settings) (Time.millisToPosix shift.startsAt)
            in
            if model.mode /= ByDay || day == dayOf model then
                ( model, Cmd.batch [ cmd, focusShift model shift.id ] )

            else
                shown { model | refocus = Just shift.id } (TimeGrid.showDate day model.grid)
                    |> Tuple.mapSecond (\load -> Cmd.batch [ cmd, load ])

        Nothing ->
            ( model, cmd )


{-| Why nothing came of a gesture among the vehicles.
-}
explain : Context -> Vehicles.Reason -> Model -> ( Model, Cmd Msg )
explain ctx reason =
    let
        word =
            Words.word ctx.locale
    in
    case reason of
        Vehicles.NotMadeHere ->
            note ctx (word "routeNotMadeTitle") (word "routeNotMadeText")

        Vehicles.TimeStays ->
            note ctx (word "routeTimeTitle") (word "routeTimeText")

        Vehicles.DayStays day ->
            note ctx (word "routeDayTitle") (word "routeDayText")
                >> (\( model, cmd ) ->
                        shown model (TimeGrid.showDate day model.grid) |> Tuple.mapSecond (\load -> Cmd.batch [ cmd, load ])
                   )


choices : Model -> { drivers : List ( Int, String ), vehicles : List ( Int, String ) }
choices model =
    { drivers = pairs model.drivers, vehicles = model.vehicles }


pairs : List Drivers.Row -> List ( Int, String )
pairs =
    List.map (\r -> ( r.id, r.name ))


{-| A finished gesture: a move or a resize is saved at once, a new one opens the drawer.
-}
gesture : Context -> TimeGrid.Change EventId -> Model -> Cmd Msg -> ( Model, Cmd Msg )
gesture ctx change model gridCmd =
    let
        driver =
            TimeGrid.changeResource Ids.int change
    in
    case ( TimeGrid.changeEvent change, TimeGrid.changeWhen change ) of
        ( Just (ShiftEvent id), TimeGrid.Timed t ) ->
            case shiftOf id model of
                Just shift ->
                    let
                        moving =
                            { shift = shift, start = t.start, end = t.end, driver = Maybe.withDefault shift.driverId driver }
                    in
                    put ctx moving model |> Tuple.mapSecond (\cmd -> Cmd.batch [ gridCmd, cmd ])

                Nothing ->
                    ( model, gridCmd )

        ( Nothing, TimeGrid.Timed t ) ->
            let
                length =
                    Time.posixToMillis t.end - Time.posixToMillis t.start

                end =
                    if length > 2 * 3600000 then
                        t.end

                    else
                        Time.millisToPosix (Time.posixToMillis t.start + 8 * 3600000)

                ( drawer, cmd ) =
                    Drawer.open ctx (choices model) Nothing { driver = driver, start = t.start, end = end } model.drawer
            in
            ( { model | creating = Just { when = TimeGrid.Timed { start = t.start, end = end }, driver = driver }, drawer = drawer }
            , Cmd.batch [ gridCmd, Cmd.map DrawerMsg cmd ]
            )

        _ ->
            ( model, gridCmd )



-- VIEW


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    List.map (Overlay.map DrawerMsg) (Drawer.overlays ctx model.drawer)
        ++ [ Toast.view ToastMsg [ Toast.settings ctx.settings ] model.toasts ]


pageOf : Model -> List ( Int, String )
pageOf model =
    pairs model.drivers |> List.drop ((model.page - 1) * pageSize) |> List.take pageSize


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        depotId =
            Select.value model.depot |> Maybe.withDefault 0

        mine =
            depotId == 0 || Context.mayChange depotId ctx

        canWrite =
            mine && List.member "shift.write" permissions

        named name =
            if model.mode == ByWeek then
                name ++ "Week"

            else
                name

        modes =
            SegmentedControl.option ByDay (word "day")
                :: SegmentedControl.option ByWeek (word "week")
                :: (if List.member "route.read" permissions then
                        [ SegmentedControl.option ByVehicle (word "byVehicle") ]

                    else
                        []
                   )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (word "title")
            , PageHeader.actions
                (Button.view [ Button.secondary, Button.id "schedule-previous", Button.onClick Previous, Button.settings ctx.settings ] (word (named "previous"))
                    :: Button.view [ Button.secondary, Button.id "schedule-today", Button.onClick Today, Button.settings ctx.settings ] (word "today")
                    :: Button.view [ Button.secondary, Button.id "schedule-next", Button.onClick Next, Button.settings ctx.settings ] (word (named "next"))
                    :: (if canWrite && model.mode /= ByVehicle then
                            [ Button.view
                                [ Button.primary, Button.id "schedule-confirm", Button.onClick Confirm, Button.loading model.confirming, Button.settings ctx.settings ]
                                (word "confirm")
                            ]

                        else
                            []
                       )
                )
            ]
        , case model.problem of
            Just f ->
                Ui.failureAlert ctx.settings f

            Nothing ->
                Html.text ""
        , Layout.grid [ Layout.columns 3, Layout.minColumn 240, Layout.gap 4, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.id "schedule-view"
                , SegmentedControl.label (word "viewLabel")
                , SegmentedControl.options modes
                , SegmentedControl.selected model.mode
                , SegmentedControl.onChange ModeTo
                , SegmentedControl.settings ctx.settings
                ]
            , Select.view DepotMsg
                [ Select.label (word "depot")
                , Select.options (List.map (\d -> Select.option d.id d.name) model.depots)
                , Select.settings ctx.settings
                ]
                model.depot
            ]
        , if not mine && List.member "shift.write" permissions then
            Ui.otherDepot ctx (List.filter (\d -> d.id == depotId) model.depots |> List.head |> Maybe.map .name |> Maybe.withDefault "")

          else
            Html.text ""
        , case model.mode of
            ByWeek ->
                Week.view ctx { canWrite = canWrite, drivers = model.drivers } model.week |> Html.map WeekMsg

            ByVehicle ->
                Vehicles.view ctx (mine && List.member "route.plan" permissions) model.byVehicle |> Html.map VehiclesMsg

            ByDay ->
                dayView ctx canWrite model
        ]


dayView : Context -> Bool -> Model -> Html Msg
dayView ctx canWrite model =
    let
        word =
            Words.word ctx.locale

        columns =
            pageOf model

        range =
            TimeGrid.visibleRange model.grid
    in
    Layout.grid [ Layout.columns 3, Layout.minColumn 300, Layout.gap 4, Layout.alignStart ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Calendar.view CalendarMsg
                [ Calendar.ariaLabel (word "calendarLabel")
                , Calendar.remote (Remote.map (dayMarkers ctx) model.markers)
                , Calendar.onRetry Retry
                , Calendar.settings ctx.settings
                ]
                model.calendar
            ]
        , Layout.stack [ Layout.gap 3, Layout.columnSpan 2 ]
            [ if List.isEmpty model.drivers && not (List.isEmpty model.depots) then
                Text.muted (word "noDrivers")

              else
                Html.text ""
            , TimeGrid.view GridMsg
                [ TimeGrid.ariaLabel (word "gridLabel")
                , TimeGrid.settings ctx.settings
                , TimeGrid.remote eventIds range (Remote.map (Events.all ctx model) model.shifts)
                , TimeGrid.resources Ids.int (List.map (\( id, name ) -> { id = id, label = name }) columns)
                , TimeGrid.hours { from = 5, to = 23 }
                , TimeGrid.slotMinutes 30
                , TimeGrid.onOpen Open
                , TimeGrid.onRetry Retry
                , TimeGrid.readOnly (not canWrite)
                ]
                model.grid
            , Pagination.view
                [ Pagination.id "schedule-pages"
                , Pagination.ariaLabel (word "driversPages")
                , Pagination.compact
                , Pagination.onPage PageTo
                , Pagination.settings ctx.settings
                ]
                { page = model.page, pageSize = pageSize, total = List.length model.drivers }
            ]
        ]
