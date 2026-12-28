module Page.Schedule.State exposing (Mode(..), Model, Msg(..), dayOf, iso, loadDay, loadDepot, loadMarkers, loadMode, move, note, pageSize, put, reloadAll, shiftOf, shown, toast)

{-| The state of the shift schedule and what it asks the server for: the day, the markers of the month,
the people and vehicles of a depot, and the data of the week and vehicle views.
-}

import Api exposing (Depot, Vehicle)
import Api.Drivers as Drivers
import Api.Schedule as Schedule exposing (Confirmed, Shift)
import Context exposing (Context)
import Dict exposing (Dict)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Page.Schedule.Drawer as Drawer
import Page.Schedule.Events as Events exposing (Draft, EventId(..), Moving)
import Page.Schedule.Vehicles as Vehicles
import Page.Schedule.Week as Week
import Time


pageSize : Int
pageSize =
    8


{-| The three ways to look at the schedule (D4). The day of the grid decides the week as well.
-}
type Mode
    = ByDay
    | ByWeek
    | ByVehicle


type alias Model =
    { mode : Mode
    , week : Week.Model
    , byVehicle : Vehicles.Model
    , grid : TimeGrid.State
    , calendar : Calendar.State
    , depots : List Depot
    , depot : Select.State Int
    , drivers : List Drivers.Row
    , vehicles : List ( Int, String )
    , page : Int
    , shifts : Remote (List Shift)

    -- the shifts of the days that were shown before: one held by the keys or the mouse goes past the edge of the day
    , known : Dict Int Shift

    -- the shift that takes the focus when its day has been read again: a refused move sent it back
    , refocus : Maybe Int
    , absences : List Drivers.Absence
    , markers : Remote (List Shift)
    , moving : Maybe Moving
    , creating : Maybe Draft
    , drawer : Drawer.Model
    , toasts : Toast.State Msg
    , confirming : Bool
    , problem : Maybe Remote.Problem
    , keys : KlarApi.Keys
    }


type Msg
    = GotDepots (Result Remote.Problem (List Depot))
    | DepotMsg (Select.Msg Int)
    | GotDrivers (Result Remote.Problem (List Drivers.Row))
    | GotVehicles (Result Remote.Problem (List Vehicle))
    | GotShifts Date (Result Remote.Problem (List Shift))
    | GotAbsences (Result Remote.Problem (List Drivers.Absence))
    | GotMarkers (Result Remote.Problem (List Shift))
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
    | GotConfirmed (KlarApi.Reply Confirmed)
    | Moved (KlarApi.Reply Shift)
    | DrawerMsg Drawer.Msg
    | ToastMsg Toast.Msg
    | ModeTo Mode
    | WeekMsg Week.Msg
    | VehiclesMsg Vehicles.Msg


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
                [ Api.get (Schedule.shiftsUrl depot (iso range.from) (iso range.to)) Schedule.shiftsDecoder (GotShifts range.from)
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

        known =
            Remote.withDefault [] model.shifts |> List.foldl (\s -> Dict.insert s.id s) model.known

        next =
            { model | grid = grid, calendar = calendar, shifts = Remote.refresh model.shifts, known = known }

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


{-| A shift by its id: of the days shown, else as it was when its own day was shown.
-}
shiftOf : Int -> Model -> Maybe Shift
shiftOf id model =
    case Remote.withDefault [] model.shifts |> List.filter (\s -> s.id == id) of
        shift :: _ ->
            Just shift

        [] ->
            Dict.get id model.known


toast : Context -> Theme.Tone -> String -> String -> Model -> ( Model, Cmd Msg )
toast ctx tone title message model =
    let
        ( toasts, cmd ) =
            Toast.push [ Toast.tone tone, Toast.title title, Toast.message message, Toast.settings ctx.settings ] model.toasts
    in
    ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )


{-| A message about the gesture just made; the next one takes its place.
-}
note : Context -> String -> String -> Model -> ( Model, Cmd Msg )
note ctx title message model =
    let
        ( toasts, cmd ) =
            Toast.push [ Toast.key "schedule-note", Toast.tone Theme.Info, Toast.title title, Toast.message message, Toast.settings ctx.settings ] model.toasts
    in
    ( { model | toasts = toasts }, Cmd.map ToastMsg cmd )


{-| The drawn move is saved, as `moving` until the answer is here.
-}
put : Context -> Moving -> Model -> ( Model, Cmd Msg )
put ctx m model =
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
    Api.write ctx.locale { method = "PUT", url = "/api/shifts/" ++ String.fromInt shift.id, body = Just body } Schedule.shiftDecoder Moved model.keys
        |> Tuple.mapFirst (\keys -> { model | moving = Just m, keys = keys })


dayOf : Model -> Date
dayOf model =
    (TimeGrid.visibleRange model.grid).from


loadMode : Model -> ( Model, Cmd Msg )
loadMode model =
    case ( model.mode, Select.value model.depot ) of
        ( ByWeek, Just depot ) ->
            Week.load depot (dayOf model) model.week |> (\( week, cmd ) -> ( { model | week = week }, Cmd.map WeekMsg cmd ))

        ( ByVehicle, Just depot ) ->
            Vehicles.load depot (dayOf model) model.byVehicle |> (\( page, cmd ) -> ( { model | byVehicle = page }, Cmd.map VehiclesMsg cmd ))

        _ ->
            ( model, Cmd.none )


{-| Forward or back: a week in the week view, else a day.
-}
move : Int -> Model -> TimeGrid.State
move steps model =
    TimeGrid.showDate
        (Date.addDays
            (if model.mode == ByWeek then
                7 * steps

             else
                steps
            )
            (dayOf model)
        )
        model.grid
