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
import Html.Attributes
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Date as Date exposing (Date)
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Page.ListKit as ListKit
import Page.TimetableWeek as Week
import Route
import Timetable
import Ui exposing (Effect(..))
import Url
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


{-| `t` (0), `[` (-1) and `]` (1): today, and the day or week before and after.
-}
stepKey : Int -> Msg
stepKey =
    Step


init : Model
init =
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
    }


type alias Wanted =
    { date : String, building : String, page : Int, mode : String, kind : String, who : String }


fromQuery : String -> String -> Wanted
fromQuery today query =
    let
        pairs =
            query
                |> String.split "&"
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Url.percentDecode value |> Maybe.map (Tuple.pair name)

                            _ ->
                                Nothing
                    )

        get name =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""
    in
    { date =
        case Date.fromIso (get "date") of
            Just d ->
                Date.toIso d

            Nothing ->
                today
    , building = get "building"
    , page = String.toInt (get "rooms") |> Maybe.withDefault 1 |> max 1
    , mode =
        if get "view" == "week" then
            "week"

        else
            "day"
    , kind = get "kind"
    , who = get "who"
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
            fromQuery (todayIso context) query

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
    in
    ( if askMarks then
        { withLessons | marks = Remote.Loading, marksFor = Just marksKey, week = weekModel }

      else
        { withLessons | week = weekModel }
    , Cmd.batch
        [ Cmd.map WeekMsg weekCmd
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
            in
            ( { model | opened = Just id, shown = model.lessons |> Remote.toMaybe |> Maybe.andThen (List.filter (\l -> l.id == id) >> List.head), drawer = drawer }
            , Cmd.map DrawerMsg cmd
            , NoEffect
            )

        WeekMsg inner ->
            let
                out =
                    Week.update context model.rooms (weekAddress model) model.date inner model.week
            in
            case out.opened of
                Just lesson ->
                    let
                        ( drawer, cmd ) =
                            Drawer.open ("timetable-week-event-" ++ String.fromInt lesson.id) model.drawer
                    in
                    ( { model | week = out.model, opened = Just lesson.id, shown = Just lesson, drawer = drawer }
                    , Cmd.batch [ Cmd.map WeekMsg out.cmd, Cmd.map DrawerMsg cmd ]
                    , out.effect
                    )

                Nothing ->
                    ( { model | week = out.model }, Cmd.map WeekMsg out.cmd, out.effect )

        ModeChosen mode ->
            ( model, Cmd.none, GoTo (address { model | mode = mode }) )

        Step 0 ->
            ( model, Cmd.none, GoTo (withDate (todayIso context) model) )

        Step direction ->
            ( model, Cmd.none, GoTo (withDate (schoolDayFrom (direction * dayStep model) model.date) model) )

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


askMarksFor : Context -> ( String, String ) -> Model -> Cmd Msg -> ( Model, Cmd Msg, Effect )
askMarksFor context key model cmd =
    if model.marksFor /= Just key then
        ( { model | marks = Remote.Loading, marksFor = Just key }, Cmd.batch [ cmd, loadMarks context key ], NoEffect )

    else
        ( model, cmd, NoEffect )


{-| "Monday 14 December" (nb: "mandag 14. desember") for an ISO date.
-}
longDate : Locale -> String -> String
longDate locale iso =
    case Date.fromIso iso of
        Just d ->
            Locale.weekdayLong locale (Date.weekday d)
                ++ " "
                ++ String.fromInt (Date.day d)
                ++ (if Locale.toCode locale == "nb" then
                        ". "

                    else
                        " "
                   )
                ++ Locale.monthLong locale (Date.month d)

        Nothing ->
            iso


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| The next school day before or after a date (Saturday and Sunday are skipped).
-}
schoolDayFrom : Int -> String -> String
schoolDayFrom step iso =
    case Date.fromIso iso of
        Just d ->
            Date.toIso (stepOverWeekend (clamp -1 1 step) (Date.addDays step d))

        Nothing ->
            iso


stepOverWeekend : Int -> Date -> Date
stepOverWeekend step d =
    if Date.weekday d >= 6 then
        stepOverWeekend step (Date.addDays step d)

    else
        d


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        previous =
            schoolDayFrom -(dayStep model) model.date

        next =
            schoolDayFrom (dayStep model) model.date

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
        , intro = longDate locale model.date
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
                :: noSchoolAlert context model
                :: (if week then
                        [ weekBody context model ]

                    else
                        dayItems context model
                   )
            )
        )


noSchoolAlert : Context -> Model -> Html Msg
noSchoolAlert context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case
        model.marks
            |> Remote.toMaybe
            |> Maybe.map .events
            |> Maybe.withDefault []
            |> List.filter (\e -> e.noSchool && e.fromDate <= model.date && e.toDate >= model.date)
            |> List.head
    of
        Just e ->
            Alert.view [ Alert.tone Theme.Info, Alert.title (text locale "Skolefri" "No school"), Alert.settings settings ] e.title

        Nothing ->
            Html.text ""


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
        , Calendar.remote (Remote.map (markers locale) model.marks)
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
            [ Html.map WeekMsg (Week.view context model.rooms model.week) ]
        ]


{-| The day by room: the building and rooms to show, then the calendar and the grid. On a
phone the grid has no room columns (one day of the building) and the lessons follow as a list.
-}
dayItems : Context -> Model -> List (Html Msg)
dayItems context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        zone =
            Settings.zone settings

        building =
            effectiveBuilding model.rooms model.building

        inBuilding =
            Remote.map (List.filter (\l -> l.building == building)) model.lessons

        rooms =
            shownRooms model

        roomCount =
            List.length (roomsOfBuilding model)

        events =
            Remote.map (List.filterMap (Timetable.event zone)) inBuilding

        range =
            Maybe.map2 (\a b -> { from = a, to = b }) (Date.fromIso model.date) (Date.fromIso model.date)
                |> Maybe.withDefault { from = Date.fromEpochDay 0, to = Date.fromEpochDay 0 }

        narrow =
            context.narrow

        grid =
            TimeGrid.view GridMsg
                ([ TimeGrid.ariaLabel (text locale "Timeplan, dag etter rom" "Timetable, day by room")
                 , TimeGrid.settings settings
                 , TimeGrid.readOnly True
                 , TimeGrid.remote Timetable.lessonIds range events
                 , TimeGrid.hours { from = 8, to = 15 }
                 , TimeGrid.slotMinutes 15
                 , TimeGrid.onOpen OpenLesson
                 , TimeGrid.onRetry RetryLessons
                 ]
                    ++ (if narrow then
                            []

                        else
                            [ TimeGrid.resources Timetable.roomIds (List.map (\r -> { id = r.code, label = r.code }) rooms) ]
                       )
                )
                model.grid
    in
    [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
        (Select.view BuildingMsg
            [ Select.label (text locale "Bygg" "Building")
            , Select.options (List.map (\b -> Select.option b b) (buildingsOf model.rooms))
            , Select.settings settings
            ]
            model.buildings
            :: (if narrow then
                    []

                else
                    roomPager context model roomCount
               )
        )
    , case model.rooms of
        Remote.Loaded _ ->
            if List.isEmpty rooms then
                EmptyState.view [ EmptyState.title (text locale "Ingen rom i dette bygget" "No rooms in this building"), EmptyState.settings settings ]

            else
                Html.text ""

        _ ->
            Html.text ""
    , if narrow then
        Layout.stack [ Layout.gap 3 ]
            [ calendarView context model
            , lessonList context (Remote.map (List.filter (\l -> l.building == building)) model.lessons)
            , grid
            ]

      else
        Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignStart ]
            [ calendarView context model
            , Layout.stack [ Layout.gap 2, Layout.grow ] [ grid ]
            ]
    ]


{-| The day's lessons as a list, the phone's way to read and open them.
-}
lessonList : Context -> Remote (List Lesson) -> Html Msg
lessonList context lessons =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case lessons of
        Remote.Loaded list ->
            if List.isEmpty list then
                Html.text ""

            else
                Html.ul [ Html.Attributes.id "timetable-list", Html.Attributes.attribute "aria-label" (text locale "Timer denne dagen" "Lessons of the day") ]
                    (List.map
                        (\l ->
                            Html.li []
                                [ Html.text
                                    (Timetable.clock l.startsMin
                                        ++ " "
                                        ++ l.section
                                        ++ ", "
                                        ++ l.room
                                    )
                                ]
                        )
                        list
                    )

        _ ->
            Html.text ""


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


markers : Locale -> CalendarAnswer -> List Calendar.Marker
markers locale answer =
    answer.noSchool
        |> List.filterMap Date.fromIso
        |> List.map (\d -> Calendar.dot d Theme.Warning (text locale "Skolefri" "No school"))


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
    [ Drawer.view DrawerMsg
        [ Drawer.onRequestClose CloseLesson, Drawer.settings settings ]
        model.drawer
        (lesson |> Maybe.map .section |> Maybe.withDefault (text locale "Time" "Lesson"))
        (case lesson of
            Just l ->
                [ lessonDetails settings l ]

            Nothing ->
                []
        )
    ]


lessonDetails : Settings.Settings -> Lesson -> Html Msg
lessonDetails settings l =
    let
        locale =
            Settings.locale settings

        none value =
            if String.isEmpty value then
                "–"

            else
                value
    in
    Layout.stack [ Layout.gap 3 ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
            ([ DescriptionList.html (text locale "Gruppe" "Section") (ListKit.link settings (Route.SectionDetail l.sectionId) l.section)
             , DescriptionList.text (text locale "Fag" "Course") (l.courseCode ++ " " ++ l.courseTitle)
             , DescriptionList.text (text locale "Dato" "Date") (Ui.date settings l.date)
             , DescriptionList.text (text locale "Tid" "Time")
                (Timetable.clock l.startsMin
                    ++ "–"
                    ++ Timetable.clock l.endsMin
                    ++ (if l.length == 2 then
                            text locale " (dobbelttime)" " (double lesson)"

                        else
                            ""
                       )
                )
             , DescriptionList.text (text locale "Rom" "Room") (none l.room)
             , DescriptionList.text (text locale "Lærer" "Teacher") (none l.teacher)
             ]
                ++ (if String.isEmpty l.substitute then
                        []

                    else
                        [ DescriptionList.text (text locale "Vikar" "Substitute") l.substitute ]
                   )
                ++ [ DescriptionList.text (text locale "Elever" "Students") (String.fromInt l.enrolled)
                   , DescriptionList.text (text locale "Oppmøteliste" "Register")
                        (if l.registerStatus == "taken" then
                            text locale "Tatt" "Taken"

                         else
                            text locale "Ikke tatt" "Not taken"
                        )
                   ]
            )
        , case l.status of
            "cancelled" ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (text locale "Avlyst" "Cancelled"), Alert.settings settings ] (none l.cancelReason)

            "substituted" ->
                Badge.view [ Badge.tone Theme.Warning, Badge.settings settings ] (text locale "Vikar" "Substitute")

            _ ->
                Html.text ""
        ]
