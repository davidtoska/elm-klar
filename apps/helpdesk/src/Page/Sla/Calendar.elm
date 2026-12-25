module Page.Sla.Calendar exposing (Msg, State, fill, init, isDirty, update, view)

{-| The editor of one business calendar (`/sla/calendar/:id`): the opening periods of each
weekday with a pair of `TimePicker`s, and the holidays. Picking a day in the three-month
`Calendar` adds it to the holidays or takes it away; the table beside it shows the year in
view, where a holiday gets its name. Everything is saved together, with the version.
-}

import Api
import Api.Sla as Sla exposing (Calendar, Holiday, Period)
import Context exposing (Context, Out(..))
import Copy
import Copy.SlaAdmin as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker


{-| One period as it is typed. `key` keeps the DOM ids stable when another one goes away.
-}
type alias Row =
    { key : Int, weekday : Int, open : TimePicker.State, close : TimePicker.State }


type alias State =
    { base : Maybe Calendar
    , rows : List Row
    , nextKey : Int
    , holidays : List Holiday
    , picker : Calendar.State
    , table : Table.State String
    , fields : Dict String String
    , problem : Maybe String
    , conflict : Maybe Calendar
    , busy : Bool
    , saved : Bool
    , key : Maybe String
    , writes : Int
    }


type Msg
    = Focused
    | OpenMsg Int TimePicker.Msg
    | CloseMsg Int TimePicker.Msg
    | AddPeriod Int
    | RemovePeriod Int
    | PickerMsg Calendar.Msg
    | TableMsg Table.Msg
    | NameHoliday Date String
    | RemoveHoliday Date
    | Save
    | Saved (Result Api.Failure Calendar)
    | TakeTheirs Calendar


init : State
init =
    { base = Nothing
    , rows = []
    , nextKey = 1
    , holidays = []
    , picker = Calendar.init "sla-holidays" |> Calendar.setMonths 3
    , table = Table.init "sla-holiday-table"
    , fields = Dict.empty
    , problem = Nothing
    , conflict = Nothing
    , busy = False
    , saved = False
    , key = Nothing
    , writes = 0
    }


{-| Show a calendar the server sent. Unsaved work on the same calendar is kept.
-}
fill : Settings -> Calendar -> State -> State
fill settings calendar state =
    if Maybe.map .id state.base == Just calendar.id && isDirty state then
        state

    else
        let
            fresh =
                List.foldl (\h -> addRow h.weekday (Just h.open) (Just h.close)) { init | base = Just calendar, holidays = calendar.holidays, writes = state.writes } calendar.hours
        in
        case Settings.now settings of
            Just now ->
                { fresh | picker = Calendar.setToday (Date.fromPosix (Settings.zone settings) now) fresh.picker }

            Nothing ->
                fresh


addRow : Int -> Maybe Int -> Maybe Int -> State -> State
addRow weekday open close state =
    let
        picker name minute =
            TimePicker.init ("sla-hours-" ++ String.fromInt state.nextKey ++ "-" ++ name)
                |> TimePicker.setValue (Maybe.map TimePicker.fromMinutes minute)
    in
    { state | rows = state.rows ++ [ { key = state.nextKey, weekday = weekday, open = picker "open" open, close = picker "close" close } ], nextKey = state.nextKey + 1 }


{-| The periods as they would be saved; nothing while a time is missing.
-}
periods : State -> Maybe (List Period)
periods state =
    let
        one row =
            Maybe.map2
                (\open close ->
                    { weekday = row.weekday
                    , open = TimePicker.toMinutes open
                    , close = closingMinute close
                    }
                )
                (TimePicker.value row.open)
                (TimePicker.value row.close)

        found =
            List.filterMap one state.rows
    in
    if List.length found == List.length state.rows then
        Just (List.sortBy (\p -> ( p.weekday, p.open )) found)

    else
        Nothing


{-| Closing at 00:00 is the end of the day: minute 1440.
-}
closingMinute : TimePicker.Time -> Int
closingMinute closes =
    if TimePicker.toMinutes closes == 0 then
        1440

    else
        TimePicker.toMinutes closes


isDirty : State -> Bool
isDirty state =
    case state.base of
        Just base ->
            periods state /= Just base.hours || state.holidays /= base.holidays

        Nothing ->
            False


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state0 =
    let
        l =
            Context.locale context

        -- Any change takes the last answer away.
        state =
            { state0 | saved = False }

        edited next =
            { next | key = Nothing, problem = Nothing }

        onRow key change =
            let
                step row ( rows, cmds ) =
                    if row.key == key then
                        let
                            ( next, cmd ) =
                                change row
                        in
                        ( next :: rows, cmd :: cmds )

                    else
                        ( row :: rows, cmds )

                ( changed, commands ) =
                    List.foldr step ( [], [] ) state.rows
            in
            ( edited { state | rows = changed }, Cmd.batch commands, Nothing )
    in
    case msg of
        Focused ->
            ( state, Cmd.none, Nothing )

        OpenMsg key inner ->
            onRow key (\row -> TimePicker.update inner row.open |> Tuple.mapBoth (\open -> { row | open = open }) (Cmd.map (OpenMsg key)))

        CloseMsg key inner ->
            onRow key (\row -> TimePicker.update inner row.close |> Tuple.mapBoth (\close -> { row | close = close }) (Cmd.map (CloseMsg key)))

        AddPeriod weekday ->
            let
                -- After the last period of the day, else ordinary office hours.
                start =
                    List.filter (\r -> r.weekday == weekday) state.rows
                        |> List.filterMap (.close >> TimePicker.value >> Maybe.map TimePicker.toMinutes)
                        |> List.maximum

                ( open, close ) =
                    case start of
                        Just minute ->
                            ( min 1380 (minute + 60), min 1439 (minute + 180) )

                        Nothing ->
                            ( 480, 1020 )
            in
            ( edited (addRow weekday (Just open) (Just close) state), Cmd.none, Nothing )

        RemovePeriod key ->
            ( edited { state | rows = List.filter (\r -> r.key /= key) state.rows }
            , List.filter (\r -> r.key == key) state.rows
                |> List.map (\r -> Klar.focus ("sla-period-add-" ++ String.fromInt r.weekday) Focused)
                |> Cmd.batch
            , Nothing
            )

        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    Calendar.update inner state.picker
            in
            case Calendar.value picker of
                Just day ->
                    ( edited { state | picker = Calendar.clear picker, holidays = toggle (Copy.p l "Fridag" "Holiday") day state.holidays }, Cmd.map PickerMsg cmd, Nothing )

                Nothing ->
                    ( { state0 | picker = picker }, Cmd.map PickerMsg cmd, Nothing )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner state.table
            in
            ( { state0 | table = table }, Cmd.map TableMsg cmd, Nothing )

        NameHoliday day name ->
            ( edited
                { state
                    | holidays =
                        List.map
                            (\h ->
                                if h.date == day then
                                    { h | name = name }

                                else
                                    h
                            )
                            state.holidays
                    , fields = Dict.remove ("holidays." ++ Date.toIso day) state.fields
                }
            , Cmd.none
            , Nothing
            )

        RemoveHoliday day ->
            ( edited { state | holidays = List.filter (\h -> h.date /= day) state.holidays }
            , Klar.focus (afterHoliday day (shownHolidays state)) Focused
            , Nothing
            )

        Save ->
            save context state

        Saved (Ok calendar) ->
            let
                based =
                    { state | base = Just calendar, busy = False, key = Nothing, fields = Dict.empty, problem = Nothing, conflict = Nothing, saved = True }
            in
            ( { based | holidays = calendar.holidays }, Cmd.none, Nothing )

        Saved (Err error) ->
            if Api.expired error then
                ( { state | busy = False }, Cmd.none, Just SessionEnded )

            else if error.status == 409 then
                ( { state | busy = False, key = Nothing, conflict = Remote.extension "current" Sla.calendar error.problem }, Klar.focus "sla-calendar-theirs" Focused, Nothing )

            else
                ( { state | busy = False, fields = error.fields, problem = Just error.message }, Cmd.none, Nothing )

        TakeTheirs calendar ->
            ( fill context.settings calendar { init | writes = state.writes }, Klar.focus "sla-calendar-save" Focused, Nothing )


{-| Where the focus goes when the row of a holiday goes away: the next row, else the one before,
else the button that saves.
-}
afterHoliday : Date -> List Holiday -> String
afterHoliday day holidays =
    let
        ( before, after ) =
            List.filter (\h -> h.date /= day) holidays
                |> List.partition (\h -> Date.toEpochDay h.date < Date.toEpochDay day)
    in
    List.head (after ++ List.reverse before)
        |> Maybe.map (.date >> holidayRemoveId)
        |> Maybe.withDefault "sla-calendar-save"


holidayRemoveId : Date -> String
holidayRemoveId day =
    "sla-holiday-remove-" ++ Date.toIso day


{-| The holidays of the year the calendar shows.
-}
shownHolidays : State -> List Holiday
shownHolidays state =
    List.filter (\h -> Date.year h.date == (Calendar.visibleMonth state.picker).year) state.holidays


toggle : String -> Date -> List Holiday -> List Holiday
toggle name day holidays =
    if List.any (\h -> h.date == day) holidays then
        List.filter (\h -> h.date /= day) holidays

    else
        List.sortBy (.date >> Date.toEpochDay) ({ date = day, name = name } :: holidays)


save : Context -> State -> ( State, Cmd Msg, Maybe Out )
save context state =
    case ( state.busy, state.base, periods state ) of
        ( False, Just base, Just hours ) ->
            let
                ( key, writes ) =
                    case state.key of
                        Just existing ->
                            ( existing, state.writes )

                        Nothing ->
                            ( context.keySeed ++ "-calendar-" ++ String.fromInt (state.writes + 1), state.writes + 1 )
            in
            ( { state | busy = True, key = Just key, writes = writes, fields = Dict.empty, problem = Nothing }
            , Api.write (Context.locale context)
                "PUT"
                key
                ("/api/calendars/" ++ String.fromInt base.id)
                (Sla.encodeCalendar { hours = hours, holidays = state.holidays, version = base.version })
                Sla.calendar
                Saved
            , Nothing
            )

        ( False, Just _, Nothing ) ->
            ( { state | fields = Dict.singleton "hours" (Copy.p (Context.locale context) "Fyll inn alle klokkeslettene." "Fill in every time.") }, Cmd.none, Nothing )

        _ ->
            ( state, Cmd.none, Nothing )



-- VIEW


view : Settings -> State -> List (Html Msg)
view settings state =
    let
        l =
            Settings.locale settings
    in
    [ case state.conflict of
        Just theirs ->
            Alert.view
                [ Alert.tone Theme.Warning
                , Alert.id "sla-calendar-conflict"
                , Alert.title (Copy.changedMeanwhile l)
                , Alert.actions [ Button.view [ Button.primary, Button.small, Button.id "sla-calendar-theirs", Button.onClick (TakeTheirs theirs), Button.settings settings ] (Copy.p l "Hent deres versjon" "Load their version") ]
                , Alert.settings settings
                ]
                (Copy.p l "Ingenting ble lagret. Hent deres versjon og gjør endringene dine på nytt." "Nothing was saved. Load their version and make your changes again.")

        Nothing ->
            Html.text ""
    , Card.view [ Card.title (Copy.p l "Åpningstider" "Weekly hours"), Card.subtitle (Copy.p l "Klokkene går bare i disse periodene. Stenger 00:00 betyr midnatt." "The clocks run only in these periods. Closing at 00:00 means midnight."), Card.headingLevel 2, Card.id "sla-hours" ]
        [ Layout.stack [ Layout.gap 3 ] (List.map (dayView settings state) (List.range 1 7)) ]
    , Card.view [ Card.title (Copy.p l "Fridager" "Holidays"), Card.subtitle (Copy.p l "Velg en dag i kalenderen for å legge den til eller ta den bort." "Pick a day in the calendar to add it or take it away."), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ Calendar.view PickerMsg
                [ Calendar.settings settings
                , Calendar.todayButton
                , Calendar.ariaLabel (Copy.p l "Fridager" "Holidays")
                , Calendar.markers (List.map (\h -> Calendar.dot h.date Theme.Danger h.name) state.holidays)
                ]
                state.picker
            , holidayTable settings state
            ]
        ]
    , saveBar settings state
    ]


dayView : Settings -> State -> Int -> Html Msg
dayView settings state weekday =
    let
        l =
            Settings.locale settings

        name =
            Copy.weekday l weekday

        rows =
            List.filter (\r -> r.weekday == weekday) state.rows

        problem =
            Dict.get ("hours." ++ String.fromInt weekday) state.fields

        periodView row =
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Layout.stack [ Layout.width 120 ] [ TimePicker.view (OpenMsg row.key) [ TimePicker.label (name ++ Copy.p l " åpner" " opens"), TimePicker.labelHidden, TimePicker.required, TimePicker.settings settings ] row.open ]
                , Text.text "–"
                , Layout.stack [ Layout.width 120 ] [ TimePicker.view (CloseMsg row.key) [ TimePicker.label (name ++ Copy.p l " stenger" " closes"), TimePicker.labelHidden, TimePicker.required, TimePicker.settings settings ] row.close ]
                , Button.iconOnly [ Button.ghost, Button.small, Button.id ("sla-period-remove-" ++ String.fromInt row.key), Button.onClick (RemovePeriod row.key), Button.settings settings ] Icon.trash (Copy.p l "Fjern perioden på " "Remove the period on " ++ name)
                ]
    in
    Layout.row [ Layout.gap 3, Layout.alignStart, Layout.wrap, Layout.id ("sla-day-" ++ String.fromInt weekday) ]
        [ Layout.stack [ Layout.width 100 ] [ Text.strong name ]
        , Layout.stack [ Layout.gap 2 ]
            ((if List.isEmpty rows then
                [ Text.muted (Copy.p l "Stengt" "Closed") ]

              else
                List.map periodView rows
             )
                ++ (problem |> Maybe.map (\text -> [ Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] text ]) |> Maybe.withDefault [])
            )
        , Button.view [ Button.secondary, Button.small, Button.icon Icon.plus, Button.id ("sla-period-add-" ++ String.fromInt weekday), Button.ariaLabel (Copy.p l "Legg til periode på " "Add a period on " ++ name), Button.onClick (AddPeriod weekday), Button.settings settings ] (Copy.p l "Legg til" "Add")
        ]


holidayTable : Settings -> State -> Html Msg
holidayTable settings state =
    let
        l =
            Settings.locale settings

        year =
            (Calendar.visibleMonth state.picker).year
    in
    Layout.stack [ Layout.gap 2, Layout.id "sla-holiday-list" ]
        [ Text.subheading (Copy.p l "Fridager i " "Holidays in " ++ String.fromInt year)
        , Table.view TableMsg
            [ Table.settings settings
            , Table.ariaLabel (Copy.p l "Fridager" "Holidays")
            , Table.rowId Ids.string (.date >> Date.toIso)
            , Table.remote (Remote.Loaded (shownHolidays state))
            , Table.emptyState [ EmptyState.title (Copy.p l "Ingen fridager dette året" "No holidays this year"), EmptyState.settings settings ]
            , Table.columns
                [ Table.text (Table.columnId "date") (Copy.p l "Dato" "Date") (.date >> Format.dateLong l) [ Table.minWidth 200 ]
                , Table.custom (Table.columnId "name")
                    (Copy.p l "Navn" "Name")
                    (\h ->
                        TextInput.view
                            [ TextInput.id ("sla-holiday-" ++ Date.toIso h.date)
                            , TextInput.label (Copy.p l "Navn på fridagen " "Name of the holiday on " ++ Format.dateLong l h.date)
                            , TextInput.labelHidden
                            , TextInput.value h.name
                            , TextInput.onInput (NameHoliday h.date)
                            , TextInput.errorMaybe (Dict.get ("holidays." ++ Date.toIso h.date) state.fields)
                            , TextInput.settings settings
                            ]
                    )
                    [ Table.minWidth 220 ]
                , Table.actions (Table.columnId "remove")
                    (Copy.p l "Fjern" "Remove")
                    (\h -> [ Button.iconOnly [ Button.ghost, Button.small, Button.id (holidayRemoveId h.date), Button.onClick (RemoveHoliday h.date), Button.settings settings ] Icon.trash (Copy.p l "Fjern " "Remove " ++ Format.dateLong l h.date) ])
                    []
                ]
            ]
            state.table
        ]


saveBar : Settings -> State -> Html Msg
saveBar settings state =
    let
        l =
            Settings.locale settings

        general =
            List.filterMap (\key -> Dict.get key state.fields) [ "hours", "holidays" ]

        message =
            if not (List.isEmpty general) then
                Just (String.join " " general)

            else if not (Dict.isEmpty state.fields) then
                Just (Copy.p l "Rett det som er merket over." "Correct what is marked above.")

            else
                state.problem
    in
    Layout.stack [ Layout.gap 3 ]
        [ message |> Maybe.map (Alert.view [ Alert.tone Theme.Danger, Alert.id "sla-calendar-problem", Alert.title (Copy.p l "Ikke lagret" "Not saved"), Alert.settings settings ]) |> Maybe.withDefault (Html.text "")
        , if state.saved then
            Alert.view [ Alert.tone Theme.Success, Alert.id "sla-calendar-saved", Alert.settings settings ] (Copy.saved l)

          else
            Html.text ""
        , Layout.row [ Layout.gap 3, Layout.alignCenter ]
            [ Button.view [ Button.primary, Button.id "sla-calendar-save", Button.onClick Save, Button.loading state.busy, Button.disabled (state.conflict /= Nothing), Button.settings settings ] (Copy.p l "Lagre kalenderen" "Save calendar")
            , if isDirty state then
                Text.muted (Copy.p l "Endringer som ikke er lagret" "Unsaved changes")

              else
                Html.text ""
            ]
        ]
