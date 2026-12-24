module Page.Schedule exposing (Model, Msg, enter, failure, overlays, reload, update, view)

{-| The shift schedule (plan screen 16, 5.3): a `TimeGrid` of one day with the drivers of a depot
as resources (eight to a page), the shifts as events and the absences as locked all-day events.
A move or a resize is drawn `pending` and saved at once; a refusal drops the draft and says the
rule in a toast. A create gesture opens the shift drawer, and only Save stores it. A `Calendar`
picks the day and marks days with unconfirmed shifts; "Confirm shifts" confirms the shown day and
the six after it.
-}

import Api exposing (Depot, Failure, Vehicle)
import Api.Drivers as Drivers
import Api.Schedule as Schedule exposing (Confirmed, Shift)
import Context exposing (Context)
import Copy.Drivers as DriverWords
import Copy.Failure as Failure
import Copy.Schedule as Words
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Pagination as Pagination
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Page.Schedule.Drawer as Drawer
import Page.Schedule.Events as Events exposing (EventId(..), absenceEvent, dayMarkers, eventIds, shiftEvent)
import Time
import Ui


pageSize : Int
pageSize =
    8


type alias Draft =
    { when : TimeGrid.When, driver : Maybe Int }


type alias Moving =
    { shift : Shift, start : Time.Posix, end : Time.Posix, driver : Int }


type alias Model =
    { grid : TimeGrid.State
    , calendar : Calendar.State
    , depots : List Depot
    , depot : Select.State Int
    , drivers : List ( Int, String )
    , vehicles : List ( Int, String )
    , page : Int
    , shifts : Remote (List Shift)
    , absences : List Drivers.Absence
    , markers : Remote (List Shift)
    , moving : Maybe Moving
    , creating : Maybe Draft
    , drawer : Drawer.Model
    , toasts : Toast.State Msg
    , confirming : Bool
    , problem : Maybe Failure
    , seed : String
    , counter : Int
    }


type Msg
    = GotDepots (Result Failure (List Depot))
    | DepotMsg (Select.Msg Int)
    | GotDrivers (Result Failure (List Drivers.Row))
    | GotVehicles (Result Failure (List Vehicle))
    | GotShifts (Result Failure (List Shift))
    | GotAbsences (Result Failure (List Drivers.Absence))
    | GotMarkers (Result Failure (List Shift))
    | GridMsg TimeGrid.Msg
    | CalendarMsg Calendar.Msg
    | PageTo Int
    | Today
    | Previous
    | Next
    | Open EventId
    | Retry
    | Reload
    | Confirm
    | GotConfirmed (Result Failure Confirmed)
    | Moved (Result Failure Shift)
    | DrawerMsg Drawer.Msg
    | ToastMsg Toast.Msg


reload : Msg
reload =
    Reload


failure : Msg -> Maybe Failure
failure msg =
    let
        expired result =
            case result of
                Err f ->
                    if f.status == 401 then
                        Just f

                    else
                        Nothing

                Ok _ ->
                    Nothing
    in
    case msg of
        GotDepots r ->
            expired r

        GotDrivers r ->
            expired r

        GotVehicles r ->
            expired r

        GotShifts r ->
            expired r

        GotAbsences r ->
            expired r

        GotConfirmed r ->
            expired r

        Moved r ->
            expired r

        DrawerMsg inner ->
            Drawer.failure inner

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
    ( { grid = TimeGrid.init "schedule-grid" |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate today
      , calendar = Calendar.init "schedule-calendar" |> Calendar.setToday today |> Calendar.setValue (Just today) |> Calendar.showDate today
      , depots = []
      , depot = Select.init "schedule-depot"
      , drivers = []
      , vehicles = []
      , page = 1
      , shifts = Remote.Loading
      , absences = []
      , markers = Remote.Loading
      , moving = Nothing
      , creating = Nothing
      , drawer = Drawer.init seed
      , toasts = Toast.init "schedule-toasts"
      , confirming = False
      , problem = Nothing
      , seed = seed
      , counter = 0
      }
    , Api.get "/api/depots" Api.depotsDecoder GotDepots
    )



-- REQUESTS


iso : Date -> String
iso =
    Date.toIso


loadDay : Model -> Cmd Msg
loadDay model =
    case Select.value model.depot of
        Just depot ->
            let
                range =
                    TimeGrid.visibleRange model.grid

                query =
                    "&from=" ++ iso range.from ++ "&to=" ++ iso range.to
            in
            Cmd.batch
                [ Api.get (Schedule.shiftsUrl depot (iso range.from) (iso range.to)) Schedule.shiftsDecoder GotShifts
                , Api.get ("/api/absences?depot=" ++ String.fromInt depot ++ query) (D.field "items" (D.list Drivers.absenceDecoder)) GotAbsences
                ]

        Nothing ->
            Cmd.none


loadMarkers : Model -> Cmd Msg
loadMarkers model =
    case Select.value model.depot of
        Just depot ->
            let
                range =
                    Calendar.visibleRange model.calendar
            in
            Api.get (Schedule.shiftsUrl depot (iso range.from) (iso range.to)) Schedule.shiftsDecoder GotMarkers

        Nothing ->
            Cmd.none


loadDepot : Model -> Cmd Msg
loadDepot model =
    case Select.value model.depot of
        Just depot ->
            let
                id =
                    String.fromInt depot
            in
            Cmd.batch
                [ Api.get ("/api/drivers?depot=" ++ id ++ "&status=active&pageSize=100") (D.field "items" (D.list Drivers.rowDecoder)) GotDrivers
                , Api.get ("/api/vehicles?depot=" ++ id ++ "&status=in_service&pageSize=100") (Api.itemsDecoder Api.vehicleDecoder) GotVehicles
                , loadDay model
                , loadMarkers model
                ]

        Nothing ->
            Cmd.none


reloadAll : Model -> ( Model, Cmd Msg )
reloadAll model =
    ( { model | shifts = Remote.refresh model.shifts, markers = Remote.refresh model.markers }, Cmd.batch [ loadDay model, loadMarkers model ] )


{-| The grid or the calendar may have moved to other days: ask for them and keep the two in step.
-}
shown : Model -> TimeGrid.State -> ( Model, Cmd Msg )
shown model grid =
    let
        range =
            TimeGrid.visibleRange grid

        calendar =
            Calendar.setValue (Just range.from) model.calendar |> Calendar.showDate range.from

        next =
            { model | grid = grid, calendar = calendar, shifts = Remote.refresh model.shifts }

        markers =
            if Calendar.visibleRange calendar /= Calendar.visibleRange model.calendar then
                loadMarkers next

            else
                Cmd.none
    in
    if range /= TimeGrid.visibleRange model.grid then
        ( next, Cmd.batch [ loadDay next, markers ] )

    else
        ( { model | grid = grid }, Cmd.none )


failText : Context -> Failure -> String
failText ctx f =
    Dict.values f.fields |> List.head |> Maybe.withDefault (Failure.text ctx.locale f)


toast : Context -> Theme.Tone -> String -> String -> Model -> ( Model, Cmd Msg )
toast ctx tone title message model =
    let
        ( toasts, cmd ) =
            Toast.push [ Toast.tone tone, Toast.title title, Toast.message message, Toast.settings ctx.settings ] model.toasts
    in
    ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )


put : Model -> Moving -> Cmd Msg
put model m =
    let
        shift =
            m.shift

        body =
            E.object
                [ ( "version", E.int shift.version )
                , ( "driverId", E.int m.driver )
                , ( "vehicleId", Maybe.map E.int shift.vehicleId |> Maybe.withDefault E.null )
                , ( "startsAt", E.int (Time.posixToMillis m.start) )
                , ( "endsAt", E.int (Time.posixToMillis m.end) )
                , ( "kind", E.string shift.kind )
                , ( "breakMin", E.int shift.breakMin )
                , ( "note", E.string shift.note )
                ]
    in
    Api.send "PUT" ("/api/shifts/" ++ String.fromInt shift.id) (Just (model.seed ++ "-move-" ++ String.fromInt model.counter)) (Just body) Schedule.shiftDecoder Moved



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        GotDepots (Ok depots) ->
            let
                depot =
                    List.head depots |> Maybe.map .id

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
            ( { model | drivers = List.map (\r -> ( r.id, r.name )) rows }, Cmd.none )

        GotDrivers (Err f) ->
            ( { model | problem = Just f }, Cmd.none )

        GotVehicles (Ok rows) ->
            ( { model | vehicles = List.map (\v -> ( v.id, v.plate )) rows }, Cmd.none )

        GotVehicles (Err _) ->
            ( model, Cmd.none )

        GotShifts result ->
            ( { model | shifts = Remote.settle model.shifts (Result.mapError Api.failureProblem result) }, Cmd.none )

        GotAbsences (Ok rows) ->
            ( { model | absences = rows }, Cmd.none )

        GotAbsences (Err _) ->
            ( model, Cmd.none )

        GotMarkers result ->
            ( { model | markers = Remote.settle model.markers (Result.mapError Api.failureProblem result) }, Cmd.none )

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
            shown model (TimeGrid.showPrevious model.grid)

        Next ->
            shown model (TimeGrid.showNext model.grid)

        Open (ShiftEvent id) ->
            case Remote.toMaybe model.shifts |> Maybe.andThen (List.filter (\s -> s.id == id) >> List.head) of
                Just shift ->
                    let
                        ( drawer, cmd ) =
                            Drawer.open ctx
                                { drivers = model.drivers, vehicles = model.vehicles }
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
                            (TimeGrid.visibleRange model.grid).from

                        body =
                            E.object [ ( "depotId", E.int depot ), ( "from", E.string (iso from) ), ( "to", E.string (iso (Date.addDays 6 from)) ) ]
                    in
                    ( { model | confirming = True, counter = model.counter + 1 }
                    , Api.send "POST" "/api/shifts/confirm" (Just (model.seed ++ "-confirm-" ++ String.fromInt model.counter)) (Just body) Schedule.confirmedDecoder GotConfirmed
                    )

                _ ->
                    ( model, Cmd.none )

        GotConfirmed (Ok done) ->
            let
                ( next, cmd ) =
                    toast ctx
                        Theme.Success
                        (Words.word ctx.locale "confirmedTitle")
                        (Words.confirmedText ctx.locale done.confirmed (List.length done.skipped)
                            ++ String.concat (List.map (\( _, reason ) -> " (" ++ Words.skippedReason ctx.locale reason ++ ")") (List.take 3 done.skipped))
                        )
                        { model | confirming = False }

                ( after, load ) =
                    reloadAll next
            in
            ( after, Cmd.batch [ cmd, load ] )

        GotConfirmed (Err f) ->
            toast ctx Theme.Danger (Words.word ctx.locale "refusedTitle") (failText ctx f) { model | confirming = False }

        Moved (Ok shift) ->
            ( { model
                | moving = Nothing
                , shifts = Remote.map (List.map (\s -> ifSame shift s)) model.shifts
              }
            , loadMarkers model
            )

        Moved (Err f) ->
            -- the refusal drops the draft: the event springs back
            toast ctx Theme.Danger (Words.word ctx.locale "refusedTitle") (failText ctx f) { model | moving = Nothing }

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


ifSame : Shift -> Shift -> Shift
ifSame fresh old =
    if fresh.id == old.id then
        fresh

    else
        old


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
            case Remote.toMaybe model.shifts |> Maybe.andThen (List.filter (\s -> s.id == id) >> List.head) of
                Just shift ->
                    let
                        moving =
                            { shift = shift, start = t.start, end = t.end, driver = Maybe.withDefault shift.driverId driver }
                    in
                    ( { model | moving = Just moving, counter = model.counter + 1 }, Cmd.batch [ gridCmd, put model moving ] )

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
                    Drawer.open ctx { drivers = model.drivers, vehicles = model.vehicles } Nothing { driver = driver, start = t.start, end = end } model.drawer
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
    model.drivers |> List.drop ((model.page - 1) * pageSize) |> List.take pageSize


events : Context -> Model -> List Shift -> List (TimeGrid.Event EventId)
events ctx model shifts =
    let
        drawn s =
            if Maybe.map (\m -> m.shift.id == s.id) model.moving == Just True then
                Nothing

            else
                Just (shiftEvent ctx s)

        moving =
            case model.moving of
                Just m ->
                    [ TimeGrid.event (ShiftEvent m.shift.id)
                        { title = DriverWords.shiftKind ctx.locale m.shift.kind, when = TimeGrid.Timed { start = m.start, end = m.end } }
                        [ TimeGrid.resource Ids.int m.driver, TimeGrid.pending ]
                    ]

                Nothing ->
                    []

        creating =
            case model.creating of
                Just d ->
                    [ TimeGrid.event DraftEvent
                        { title = Words.word ctx.locale "newShift", when = d.when }
                        (TimeGrid.pending :: (Maybe.map (\id -> [ TimeGrid.resource Ids.int id ]) d.driver |> Maybe.withDefault []))
                    ]

                Nothing ->
                    []
    in
    (List.filter (\s -> s.status /= "cancelled") shifts |> List.filterMap drawn)
        ++ moving
        ++ List.filterMap (absenceEvent ctx) model.absences
        ++ creating


view : Context -> List String -> Model -> Html Msg
view ctx permissions model =
    let
        word =
            Words.word ctx.locale

        canWrite =
            List.member "shift.write" permissions

        columns =
            pageOf model

        range =
            TimeGrid.visibleRange model.grid
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (word "title")
            , PageHeader.actions
                (Button.view [ Button.secondary, Button.id "schedule-previous", Button.onClick Previous, Button.settings ctx.settings ] (word "previous")
                    :: Button.view [ Button.secondary, Button.id "schedule-today", Button.onClick Today, Button.settings ctx.settings ] (word "today")
                    :: Button.view [ Button.secondary, Button.id "schedule-next", Button.onClick Next, Button.settings ctx.settings ] (word "next")
                    :: (if canWrite then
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
        , Layout.grid [ Layout.columns 3, Layout.minColumn 300, Layout.gap 4, Layout.alignStart ]
            [ Layout.stack [ Layout.gap 3 ]
                [ Select.view DepotMsg
                    [ Select.label (word "depot")
                    , Select.options (List.map (\d -> Select.option d.id d.name) model.depots)
                    , Select.settings ctx.settings
                    ]
                    model.depot
                , Calendar.view CalendarMsg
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
                    , TimeGrid.remote eventIds range (Remote.map (events ctx model) model.shifts)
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
        ]
