module Page.Timetable exposing (Model, Msg, enter, init, overlays, stepKey, update, view)

{-| Screen 12, the timetable, "Day by room" (S8): the lessons of one day in the rooms of one
building on a `TimeGrid`, a `Calendar` that chooses the day and marks the days without school,
and a read-only drawer for one lesson. The day, the building and the page of rooms are in the
address (`/timetable?date=2026-12-14&building=B&rooms=2`). Nothing is changed here (S10).
-}

import Api
import Api.Catalogue exposing (Room)
import Api.Timetable exposing (CalendarAnswer, Lesson)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TimeGrid as TimeGrid
import Page.ListKit as ListKit
import Page.TimetableChange as Change
import Page.TimetableDay as Day
import Page.TimetableGesture as Gesture
import Page.TimetableLesson as Lesson exposing (text)
import Page.TimetableWeek as Week
import Route
import Timetable
import Ui exposing (Effect(..))
import Url.Builder


roomsPerPage : Int
roomsPerPage =
    10


type alias Model =
    { grid : TimeGrid.State
    , calendar : Calendar.State
    , buildings : Select.State String
    , date : String
    , building : String
    , roomPage : Int
    , rooms : Remote (List Room)
    , lessons : Remote (List Lesson)
    , lessonsFor : Maybe String
    , marks : Remote CalendarAnswer
    , marksFor : Maybe ( String, String )
    , opened : Maybe Int
    , shown : Maybe Lesson
    , drawer : Drawer.State
    , mode : String
    , kind : String
    , who : String
    , week : Week.Model
    , change : Change.Model
    , gesture : Gesture.Model
    }


type Msg
    = GotRooms (Result Api.Failure (List Room))
    | GotLessons String (Result Api.Failure (List Lesson))
    | GotMarks ( String, String ) (Result Api.Failure CalendarAnswer)
    | GridMsg TimeGrid.Msg
    | CalendarMsg Calendar.Msg
    | BuildingMsg (Select.Msg String)
    | OpenLesson Int
    | CloseLesson
    | DrawerMsg Drawer.Msg
    | RetryRooms
    | RetryLessons
    | RetryMarks
    | WeekMsg Week.Msg
    | ModeChosen String
    | Step Int
    | ChangeMsg Change.Msg
    | GestureMsg Gesture.Msg


{-| `t` (0), `[` (-1) and `]` (1): today, and the day or week before and after.
-}
stepKey : Int -> Msg
stepKey =
    Step


init : String -> Model
init seed =
    { grid = TimeGrid.init "timetable" |> TimeGrid.setSpan TimeGrid.day
    , calendar = Calendar.init "timetable-date"
    , buildings = Select.init "timetable-building"
    , date = ""
    , building = ""
    , roomPage = 1
    , rooms = Remote.Loading
    , lessons = Remote.Loading
    , lessonsFor = Nothing
    , marks = Remote.Loading
    , marksFor = Nothing
    , opened = Nothing
    , shown = Nothing
    , drawer = Drawer.init "timetable-drawer"
    , mode = "day"
    , kind = "teacher"
    , who = ""
    , week = Week.init
    , change = Change.init seed
    , gesture = Gesture.init seed
    }


todayIso : Context -> String
todayIso context =
    Settings.today context.settings |> Maybe.map Date.toIso |> Maybe.withDefault "2000-01-03"


{-| Open the screen on the address: the day, the building and the page of rooms come from it.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        wanted =
            Lesson.fromQuery (todayIso context) query

        date =
            Date.fromIso wanted.date |> Maybe.withDefault (Date.fromEpochDay 0)

        shown =
            { model
                | date = wanted.date
                , building = wanted.building
                , roomPage = wanted.page
                , mode = wanted.mode
                , kind = wanted.kind
                , who = wanted.who
                , grid = TimeGrid.showDate date model.grid
                , calendar =
                    model.calendar
                        |> Calendar.setToday (Settings.today context.settings |> Maybe.withDefault date)
                        |> Calendar.setValue (Just date)
                        |> (if model.date /= wanted.date then
                                Calendar.showDate date

                            else
                                identity
                           )
                , buildings = Select.setValue (nonEmpty (effectiveBuilding model.rooms wanted.building)) model.buildings
                , opened = Nothing
                , shown = Nothing
            }

        askLessons =
            wanted.mode == "day" && model.lessonsFor /= Just wanted.date

        ( weekModel, weekCmd ) =
            if wanted.mode == "week" then
                Week.sync context model.rooms { date = wanted.date, kind = wanted.kind, who = wanted.who } model.week

            else
                ( model.week, Cmd.none )

        withLessons =
            if askLessons then
                { shown | lessons = Remote.Loading, lessonsFor = Just wanted.date }

            else
                shown

        range =
            Calendar.visibleRange withLessons.calendar

        marksKey =
            ( Date.toIso range.from, Date.toIso range.to )

        askMarks =
            model.marksFor /= Just marksKey

        ( gestureModel, gestureCmd ) =
            if Context.can context "timetable.write" then
                Gesture.loadPeriods context model.gesture

            else
                ( model.gesture, Cmd.none )
    in
    ( if askMarks then
        { withLessons | marks = Remote.Loading, marksFor = Just marksKey, week = weekModel, gesture = gestureModel }

      else
        { withLessons | week = weekModel, gesture = gestureModel }
    , Cmd.batch
        [ Cmd.map WeekMsg weekCmd
        , Cmd.map GestureMsg gestureCmd
        , if askLessons then
            loadLessons context wanted.date

          else
            Cmd.none
        , if askMarks then
            loadMarks context marksKey

          else
            Cmd.none
        , if Remote.toMaybe model.rooms == Nothing then
            loadRooms context

          else
            Cmd.none
        ]
    , NoEffect
    )


nonEmpty : String -> Maybe String
nonEmpty value =
    if String.isEmpty value then
        Nothing

    else
        Just value


loadRooms : Context -> Cmd Msg
loadRooms context =
    Ui.get context.settings "/api/rooms" Api.Catalogue.roomsDecoder GotRooms


loadLessons : Context -> String -> Cmd Msg
loadLessons context date =
    Ui.get context.settings ("/api/timetable?from=" ++ date ++ "&to=" ++ date) Api.Timetable.lessonsDecoder (GotLessons date)


loadMarks : Context -> ( String, String ) -> Cmd Msg
loadMarks context ( from, to ) =
    Ui.get context.settings ("/api/calendar?from=" ++ from ++ "&to=" ++ to) Api.Timetable.calendarDecoder (GotMarks ( from, to ))


{-| The buildings of the active rooms, in order.
-}
buildingsOf : Remote (List Room) -> List String
buildingsOf rooms =
    rooms
        |> Remote.toMaybe
        |> Maybe.withDefault []
        |> List.filter .active
        |> List.map .building
        |> List.foldr
            (\b acc ->
                if List.member b acc then
                    acc

                else
                    b :: acc
            )
            []


{-| The building asked for, else B (the demo's), else the first one.
-}
effectiveBuilding : Remote (List Room) -> String -> String
effectiveBuilding rooms wanted =
    let
        all =
            buildingsOf rooms
    in
    if List.member wanted all then
        wanted

    else if List.member "B" all then
        "B"

    else
        List.head all |> Maybe.withDefault ""


roomsOfBuilding : Model -> List Room
roomsOfBuilding model =
    let
        building =
            effectiveBuilding model.rooms model.building
    in
    model.rooms
        |> Remote.toMaybe
        |> Maybe.withDefault []
        |> List.filter (\r -> r.active && r.building == building)
        |> List.sortBy .code


lastPage : List Room -> Int
lastPage rooms =
    max 1 (ceiling (toFloat (List.length rooms) / toFloat roomsPerPage))


shownRooms : Model -> List Room
shownRooms model =
    let
        all =
            roomsOfBuilding model

        page =
            min model.roomPage (lastPage all)
    in
    all |> List.drop ((page - 1) * roomsPerPage) |> List.take roomsPerPage


address : Model -> String
address model =
    Route.href Route.Timetable
        ++ Url.Builder.toQuery
            (List.filterMap identity
                [ Just (Url.Builder.string "date" model.date)
                , nonEmpty model.building |> Maybe.map (Url.Builder.string "building")
                , if model.roomPage > 1 && model.mode == "day" then
                    Just (Url.Builder.int "rooms" model.roomPage)

                  else
                    Nothing
                , if model.mode == "week" then
                    Just (Url.Builder.string "view" "week")

                  else
                    Nothing
                , if model.mode == "week" && model.kind /= "" then
                    Just (Url.Builder.string "kind" model.kind)

                  else
                    Nothing
                , if model.mode == "week" && model.who /= "" then
                    Just (Url.Builder.string "who" model.who)

                  else
                    Nothing
                ]
            )


weekAddress : Model -> String -> String -> String
weekAddress model kind who =
    address { model | kind = kind, who = who }


{-| The day view steps a school day, the week view a week.
-}
dayStep : Model -> Int
dayStep model =
    if model.mode == "week" then
        7

    else
        1


withDate : String -> Model -> String
withDate date model =
    address { model | date = date }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotRooms result ->
            let
                ( rooms, effect ) =
                    Ui.settle model.rooms result

                next =
                    { model | rooms = rooms }
            in
            if model.mode == "week" then
                let
                    ( week, weekCmd ) =
                        Week.sync context rooms { date = model.date, kind = model.kind, who = model.who } model.week
                in
                ( { next | week = week, buildings = Select.setValue (nonEmpty (effectiveBuilding rooms model.building)) model.buildings }
                , Cmd.map WeekMsg weekCmd
                , effect
                )

            else
                ( { next | buildings = Select.setValue (nonEmpty (effectiveBuilding rooms model.building)) model.buildings }, Cmd.none, effect )

        RetryRooms ->
            ( { model | rooms = Remote.refresh model.rooms }, loadRooms context, NoEffect )

        GotLessons date result ->
            if Just date /= model.lessonsFor then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( lessons, effect ) =
                        Ui.settle model.lessons result
                in
                ( { model | lessons = lessons }, Cmd.none, effect )

        RetryLessons ->
            ( { model | lessons = Remote.refresh model.lessons }, loadLessons context model.date, NoEffect )

        GotMarks key result ->
            if Just key /= model.marksFor then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( marks, effect ) =
                        Ui.settle model.marks result
                in
                ( { model | marks = marks }, Cmd.none, effect )

        RetryMarks ->
            ( { model | marks = Remote.refresh model.marks }
            , model.marksFor |> Maybe.map (loadMarks context) |> Maybe.withDefault Cmd.none
            , NoEffect
            )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                shownFrom =
                    Date.toIso (TimeGrid.visibleRange grid).from
            in
            if shownFrom /= model.date && TimeGrid.visibleRange grid /= TimeGrid.visibleRange model.grid then
                -- Page Up and Page Down in the grid move the day: the address says which
                ( { model | grid = grid }, Cmd.map GridMsg cmd, GoTo (withDate shownFrom model) )

            else
                case TimeGrid.change Timetable.lessonIds model.grid grid of
                    Just change ->
                        let
                            moved =
                                { model | grid = grid }

                            lesson =
                                TimeGrid.changeEvent change
                                    |> Maybe.andThen (\id -> model.lessons |> Remote.toMaybe |> Maybe.andThen (List.filter (\l -> l.id == id) >> List.head))
                        in
                        gestureBegan context (Cmd.map GridMsg cmd) "timetable-event-" "timetable" lesson change moved

                    Nothing ->
                        ( { model | grid = grid }, Cmd.map GridMsg cmd, NoEffect )

        CalendarMsg inner ->
            let
                ( calendar, cmd ) =
                    Calendar.update inner model.calendar

                chosen =
                    Calendar.value calendar |> Maybe.map Date.toIso

                range =
                    Calendar.visibleRange calendar

                key =
                    ( Date.toIso range.from, Date.toIso range.to )

                moved =
                    { model | calendar = calendar }
            in
            case chosen of
                Just date ->
                    if date /= model.date then
                        ( moved, Cmd.map CalendarMsg cmd, GoTo (withDate date model) )

                    else
                        askMarksFor context key moved (Cmd.map CalendarMsg cmd)

                Nothing ->
                    askMarksFor context key moved (Cmd.map CalendarMsg cmd)

        BuildingMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.buildings

                building =
                    Select.value select |> Maybe.withDefault ""
            in
            if building /= "" && building /= effectiveBuilding model.rooms model.building then
                ( { model | buildings = select }, Cmd.map BuildingMsg cmd, GoTo (address { model | building = building, roomPage = 1 }) )

            else
                ( { model | buildings = select }, Cmd.map BuildingMsg cmd, NoEffect )

        OpenLesson id ->
            let
                ( drawer, cmd ) =
                    Drawer.open ("timetable-event-" ++ String.fromInt id) model.drawer

                shownLesson =
                    model.lessons |> Remote.toMaybe |> Maybe.andThen (List.filter (\l -> l.id == id) >> List.head)
            in
            ( { model | opened = Just id, shown = shownLesson, change = Change.show shownLesson model.change, drawer = drawer }
            , Cmd.map DrawerMsg cmd
            , NoEffect
            )

        WeekMsg inner ->
            let
                out =
                    Week.update context model.rooms (weekAddress model) model.date inner model.week
            in
            case ( out.changed, out.opened ) of
                ( Just change, _ ) ->
                    let
                        lesson =
                            TimeGrid.changeEvent change
                                |> Maybe.andThen (\id -> Week.lessonOf id out.model)
                    in
                    gestureBegan context (Cmd.map WeekMsg out.cmd) "timetable-week-event-" "timetable-week" lesson change { model | week = out.model }

                ( Nothing, Just lesson ) ->
                    let
                        ( drawer, cmd ) =
                            Drawer.open ("timetable-week-event-" ++ String.fromInt lesson.id) model.drawer
                    in
                    ( { model | week = out.model, opened = Just lesson.id, shown = Just lesson, change = Change.show (Just lesson) model.change, drawer = drawer }
                    , Cmd.batch [ Cmd.map WeekMsg out.cmd, Cmd.map DrawerMsg cmd ]
                    , out.effect
                    )

                ( Nothing, Nothing ) ->
                    ( { model | week = out.model }, Cmd.map WeekMsg out.cmd, out.effect )

        ModeChosen mode ->
            ( model, Cmd.none, GoTo (address { model | mode = mode }) )

        Step 0 ->
            ( model, Cmd.none, GoTo (withDate (todayIso context) model) )

        Step direction ->
            ( model, Cmd.none, GoTo (withDate (Lesson.schoolDayFrom (direction * dayStep model) model.date) model) )

        ChangeMsg inner ->
            let
                ( change, cmd, saved ) =
                    Change.update context inner model.change

                ( week, weekCmd ) =
                    if saved /= Nothing && model.mode == "week" then
                        Week.reload context model.week

                    else
                        ( model.week, Cmd.none )
            in
            ( { model | change = change, week = week, shown = Maybe.map Just saved |> Maybe.withDefault model.shown }
            , Cmd.batch
                [ Cmd.map ChangeMsg cmd
                , Cmd.map WeekMsg weekCmd
                , saved |> Maybe.map (\_ -> loadLessons context model.date) |> Maybe.withDefault Cmd.none
                ]
            , NoEffect
            )

        GestureMsg inner ->
            let
                out =
                    Gesture.update context (roomList model) inner model.gesture

                withSaved =
                    case out.saved of
                        Just lesson ->
                            { model
                                | lessons =
                                    Remote.map
                                        (List.map
                                            (\l ->
                                                if l.id == lesson.id then
                                                    lesson

                                                else
                                                    l
                                            )
                                        )
                                        model.lessons
                                , week = Week.replace lesson model.week
                            }

                        Nothing ->
                            model

                ( week, weekCmd ) =
                    if out.series && model.mode == "week" then
                        Week.reload context model.week

                    else
                        ( withSaved.week, Cmd.none )
            in
            ( { withSaved | gesture = out.model, week = week }
            , Cmd.batch
                [ Cmd.map GestureMsg out.cmd
                , Cmd.map WeekMsg weekCmd
                , if out.series && model.mode == "day" then
                    loadLessons context model.date

                  else
                    Cmd.none
                , out.settled |> Maybe.map (focusLesson withSaved) |> Maybe.withDefault Cmd.none
                ]
            , NoEffect
            )

        CloseLesson ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )


roomList : Model -> List Room
roomList model =
    model.rooms |> Remote.toMaybe |> Maybe.withDefault []


{-| The focus back on the event of a lesson, in the grid of the view shown.
-}
focusLesson : Model -> Int -> Cmd Msg
focusLesson model id =
    if id == 0 then
        Cmd.none

    else if model.mode == "week" then
        Cmd.map WeekMsg (Week.focusEvent id model.week)

    else
        Cmd.map GridMsg (TimeGrid.focusEvent Timetable.lessonIds id model.grid)


{-| A finished gesture of either grid: a lesson moved or resized, or a click on an empty slot.
-}
gestureBegan : Context -> Cmd Msg -> String -> String -> Maybe Lesson -> TimeGrid.Change Int -> Model -> ( Model, Cmd Msg, Effect )
gestureBegan context cmd eventPrefix gridId lesson change model =
    let
        out =
            case lesson of
                Just l ->
                    Gesture.begin context (eventPrefix ++ String.fromInt l.id) l change model.gesture

                Nothing ->
                    Gesture.beginAdd context gridId change model.gesture
    in
    ( { model | gesture = out.model }
    , Cmd.batch [ cmd, Cmd.map GestureMsg out.cmd, out.settled |> Maybe.map (focusLesson model) |> Maybe.withDefault Cmd.none ]
    , NoEffect
    )


askMarksFor : Context -> ( String, String ) -> Model -> Cmd Msg -> ( Model, Cmd Msg, Effect )
askMarksFor context key model cmd =
    if model.marksFor /= Just key then
        ( { model | marks = Remote.Loading, marksFor = Just key }, Cmd.batch [ cmd, loadMarks context key ], NoEffect )

    else
        ( model, cmd, NoEffect )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        previous =
            Lesson.schoolDayFrom -(dayStep model) model.date

        next =
            Lesson.schoolDayFrom (dayStep model) model.date

        dayLink id label date icon =
            Button.view
                [ Button.secondary
                , Button.icon icon
                , Button.id id
                , Button.href (Link.internal (withDate date model))
                , Button.settings settings
                ]
                label

        week =
            model.mode == "week"

        modeSwitch =
            SegmentedControl.view
                [ SegmentedControl.options
                    [ SegmentedControl.option "day" (text locale "Dag etter rom" "Day by room")
                    , SegmentedControl.option "week" (text locale "Uke" "Week")
                    ]
                , SegmentedControl.selected model.mode
                , SegmentedControl.onChange ModeChosen
                , SegmentedControl.label (text locale "Visning" "View")
                , SegmentedControl.id "timetable-view"
                , SegmentedControl.settings settings
                ]
    in
    ListKit.frame
        { title = text locale "Timeplan" "Timetable"
        , intro = Lesson.longDate locale model.date
        , actions =
            [ dayLink "timetable-previous"
                (text locale
                    (if week then
                        "Forrige uke"

                     else
                        "Forrige dag"
                    )
                    (if week then
                        "Previous week"

                     else
                        "Previous day"
                    )
                )
                previous
                Icon.chevronLeft
            , dayLink "timetable-today" (text locale "I dag" "Today") (todayIso context) Icon.calendar
            , dayLink "timetable-next"
                (text locale
                    (if week then
                        "Neste uke"

                     else
                        "Neste dag"
                    )
                    (if week then
                        "Next week"

                     else
                        "Next day"
                    )
                )
                next
                Icon.chevronRight
            , Button.view
                [ Button.secondary
                , Button.icon Icon.alertOctagon
                , Button.id "timetable-clashes"
                , Button.href (Link.internal (Route.href Route.TimetableClashes))
                , Button.settings settings
                ]
                (text locale "Konfliktrapport" "Clash report")
            ]
        }
        (Layout.stack [ Layout.gap 3 ]
            (modeSwitch
                :: Html.map GestureMsg (Gesture.alerts context model.gesture)
                :: Lesson.noSchoolAlert settings model.date model.marks
                :: (if week then
                        [ weekBody context model ]

                    else
                        dayItems context model
                   )
            )
        )


calendarView : Context -> Model -> Html Msg
calendarView context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Calendar.view CalendarMsg
        [ Calendar.settings settings
        , Calendar.ariaLabel (text locale "Velg dag" "Choose a day")
        , Calendar.remote (Remote.map (Lesson.markers locale) model.marks)
        , Calendar.onRetry RetryMarks
        ]
        model.calendar


{-| The week of a teacher, a room or a group, with the calendar that chooses the week.
-}
weekBody : Context -> Model -> Html Msg
weekBody context model =
    Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
        [ calendarView context model
        , Layout.stack [ Layout.gap 2, Layout.grow ]
            [ Html.map WeekMsg (Week.view context model.rooms { writable = Context.can context "timetable.write", pending = Gesture.pending model.gesture } model.week) ]
        ]


dayItems : Context -> Model -> List (Html Msg)
dayItems context model =
    Day.view
        { context = context
        , calendar = calendarView context model
        , grid = model.grid
        , buildingSelect = model.buildings
        , buildingNames = buildingsOf model.rooms
        , building = effectiveBuilding model.rooms model.building
        , roomsLoaded = Remote.toMaybe model.rooms /= Nothing
        , shownRooms = shownRooms model
        , pager = roomPager context model (List.length (roomsOfBuilding model))
        , lessons = model.lessons
        , date = model.date
        , writable = Context.can context "timetable.write"
        , pending = Gesture.pending model.gesture
        , onGrid = GridMsg
        , onBuilding = BuildingMsg
        , onOpen = OpenLesson
        , onRetry = RetryLessons
        }


roomPager : Context -> Model -> Int -> List (Html Msg)
roomPager context model roomCount =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        pages =
            lastPage (roomsOfBuilding model)

        page =
            min model.roomPage pages

        go id label target icon enabled =
            Button.view
                ([ Button.secondary, Button.icon icon, Button.id id, Button.settings settings ]
                    ++ (if enabled then
                            [ Button.href (Link.internal (address { model | roomPage = target })) ]

                        else
                            [ Button.disabled True ]
                       )
                )
                label
    in
    if roomCount <= roomsPerPage then
        []

    else
        [ go "timetable-rooms-previous" (text locale "Forrige rom" "Previous rooms") (page - 1) Icon.chevronLeft (page > 1)
        , go "timetable-rooms-next" (text locale "Neste rom" "Next rooms") (page + 1) Icon.chevronRight (page < pages)
        , Html.text
            (text locale "Rom " "Rooms "
                ++ String.fromInt ((page - 1) * roomsPerPage + 1)
                ++ "–"
                ++ String.fromInt (min roomCount (page * roomsPerPage))
                ++ text locale " av " " of "
                ++ String.fromInt roomCount
            )
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        lesson =
            model.shown
    in
    [ Overlay.map GestureMsg (Gesture.modal context model.gesture)
    , Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseLesson, Drawer.settings settings ]
        model.drawer
        (lesson |> Maybe.map .section |> Maybe.withDefault (text locale "Time" "Lesson"))
        (case lesson of
            Just l ->
                [ Lesson.lessonDetails settings l, Html.map ChangeMsg (Change.view context (model.rooms |> Remote.toMaybe |> Maybe.withDefault []) model.change) ]

            Nothing ->
                []
        )
    ]
