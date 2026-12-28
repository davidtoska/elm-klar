module Page.Gallery.TimeGrid exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: scheduling by the hour (`Klar.TimeGrid`).

A week of loading-dock bookings that the reader moves, resizes and creates with the
mouse or the keyboard (the page applies every `TimeGrid.change` at once, as an
application does with a pending draft); twelve docks of one day as columns, scrolling
sideways under sticky hours and header; a week of
five docks with a header of days over docks, sideways scrolling, working hours to the minute and per dock, and a move that goes on into the next week; every state
of the events (loading, failed, empty, refreshing, old); a month of bookings
(`TimeGrid.month`) in the same states; and the grid in Norwegian, read only. The gallery pretends it is `Showcase.Sample.today`, 10:00 UTC.

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Color as Color exposing (Color)
import Klar.Date as Date exposing (Date)
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme exposing (Tone(..))
import Klar.TimeGrid as TimeGrid
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Sample as Sample
import Time



-- MODEL


type alias Booking =
    { id : String
    , title : String
    , dock : String
    , when : TimeGrid.When
    , detail : String
    , look : Look
    }


type Look
    = Plain
    | Tentative
    | Cancelled
    | Locked
    | Category Int
    | Toned Tone
    | Colored Color


type Shown
    = OneDay
    | WorkWeek
    | WholeWeek


type EventsState
    = HasData
    | IsLoading
    | HasFailed
    | IsEmpty
    | IsRefreshing
    | IsOld


type alias Model =
    { week : TimeGrid.State
    , shown : Shown
    , bookings : List Booking
    , created : Int
    , read : String
    , docks : TimeGrid.State
    , dockBookings : List Booking
    , dockWeek : TimeGrid.State
    , dockWeekBookings : List Booking
    , dockWeekRead : String
    , states : TimeGrid.State
    , eventsState : EventsState
    , norwegian : TimeGrid.State
    , month : TimeGrid.State
    , monthState : EventsState
    , monthRead : String
    , monthData : List Booking
    }


type Msg
    = WeekMsg TimeGrid.Msg
    | Show Shown
    | Previous
    | Next
    | Today
    | Opened String
    | DayOpened Date
    | Duplicated String
    | Deleted String
    | DocksMsg TimeGrid.Msg
    | DockOpened String
    | DockWeekMsg TimeGrid.Msg
    | StatesMsg TimeGrid.Msg
    | ChooseState EventsState
    | Retry
    | NorwegianMsg TimeGrid.Msg
    | MonthGridMsg TimeGrid.Msg
    | MonthPrevious
    | MonthNext
    | MonthToday
    | ChooseMonthState EventsState
    | MonthOpened String
    | MonthDayOpened Date
    | MonthRetry


today : Date
today =
    Sample.today


init : ( Model, Cmd Msg )
init =
    let
        dockGrid =
            TimeGrid.init "timegrid-docks" |> TimeGrid.showDate today |> TimeGrid.setSpan TimeGrid.day
    in
    ( { week = TimeGrid.init "timegrid-week" |> TimeGrid.showDate today |> TimeGrid.setSpan weekSpan
      , shown = WholeWeek
      , bookings = weekBookings
      , created = 0
      , read = ""
      , docks = dockGrid
      , dockBookings = dockDay
      , dockWeek = TimeGrid.init "timegrid-dock-week" |> TimeGrid.showDate today |> TimeGrid.setSpan weekSpan
      , dockWeekBookings = dockWeekBookingsAtStart
      , dockWeekRead = ""
      , states = TimeGrid.init "timegrid-states" |> TimeGrid.showDate today
      , eventsState = IsLoading
      , norwegian = TimeGrid.init "timegrid-norwegian" |> TimeGrid.showDate today |> TimeGrid.setSpan (TimeGrid.days 3)
      , month = TimeGrid.init "timegrid-month" |> TimeGrid.showDate today |> TimeGrid.setSpan (TimeGrid.month Time.Mon)
      , monthState = HasData
      , monthRead = ""
      , monthData = monthBookings
      }
    , Cmd.map DocksMsg (TimeGrid.reveal (7 * 60) dockGrid)
    )


weekSpan : TimeGrid.Span
weekSpan =
    TimeGrid.week Time.Mon


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        WeekMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.week
            in
            case TimeGrid.change Ids.string model.week grid of
                Just c ->
                    let
                        ( bookings, created, words ) =
                            apply c model.created model.bookings
                    in
                    ( { model | week = grid, bookings = bookings, created = created, read = words }, Cmd.map WeekMsg cmd )

                Nothing ->
                    ( { model | week = grid }, Cmd.map WeekMsg cmd )

        Show shown ->
            ( { model
                | shown = shown
                , week =
                    TimeGrid.setSpan
                        (case shown of
                            OneDay ->
                                TimeGrid.day

                            WorkWeek ->
                                TimeGrid.workWeek

                            WholeWeek ->
                                weekSpan
                        )
                        model.week
              }
            , Cmd.none
            )

        Previous ->
            ( { model | week = TimeGrid.showPrevious model.week }, Cmd.none )

        Next ->
            ( { model | week = TimeGrid.showNext model.week }, Cmd.none )

        Today ->
            ( { model | week = TimeGrid.showDate today model.week }, Cmd.none )

        Opened id ->
            ( { model | read = "onOpen " ++ id }, Cmd.none )

        DayOpened date ->
            -- the day's header (or Shift+Enter on a slot): show that day in the same grid
            let
                grid =
                    model.week |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate date
            in
            ( { model | shown = OneDay, week = grid, read = "onOpenDay " ++ Date.toIso date }
            , Cmd.map WeekMsg (TimeGrid.focus grid)
            )

        Duplicated id ->
            ( { model | read = "menu: Duplicate " ++ id }, Cmd.none )

        Deleted id ->
            ( { model | bookings = List.filter (\b -> b.id /= id) model.bookings, read = "menu: Delete " ++ id }
            , Cmd.map WeekMsg (TimeGrid.focus model.week)
            )

        DocksMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.docks
            in
            case TimeGrid.change Ids.string model.docks grid of
                Just c ->
                    let
                        ( bookings, _, _ ) =
                            apply c 0 model.dockBookings
                    in
                    ( { model | docks = grid, dockBookings = bookings }, Cmd.map DocksMsg cmd )

                Nothing ->
                    ( { model | docks = grid }, Cmd.map DocksMsg cmd )

        DockOpened _ ->
            ( model, Cmd.none )

        DockWeekMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.dockWeek
            in
            case TimeGrid.change Ids.string model.dockWeek grid of
                Just c ->
                    let
                        ( bookings, _, words ) =
                            apply c (List.length model.dockWeekBookings) model.dockWeekBookings
                    in
                    ( { model | dockWeek = grid, dockWeekBookings = bookings, dockWeekRead = words }, Cmd.map DockWeekMsg cmd )

                Nothing ->
                    ( { model | dockWeek = grid }, Cmd.map DockWeekMsg cmd )

        StatesMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.states
            in
            ( { model | states = grid }, Cmd.map StatesMsg cmd )

        ChooseState state ->
            ( { model | eventsState = state }, Cmd.none )

        Retry ->
            ( { model | eventsState = HasData }, Cmd.none )

        NorwegianMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.norwegian
            in
            ( { model | norwegian = grid }, Cmd.map NorwegianMsg cmd )

        MonthGridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.month
            in
            case TimeGrid.change Ids.string model.month grid of
                Just c ->
                    let
                        ( bookings, _, words ) =
                            apply c 0 model.monthData
                    in
                    ( { model | month = grid, monthData = bookings, monthRead = words }, Cmd.map MonthGridMsg cmd )

                Nothing ->
                    ( { model | month = grid }, Cmd.map MonthGridMsg cmd )

        MonthPrevious ->
            ( { model | month = TimeGrid.showPrevious model.month }, Cmd.none )

        MonthNext ->
            ( { model | month = TimeGrid.showNext model.month }, Cmd.none )

        MonthToday ->
            ( { model | month = TimeGrid.showDate today model.month }, Cmd.none )

        ChooseMonthState state ->
            ( { model | monthState = state }, Cmd.none )

        MonthOpened id ->
            ( { model | monthRead = "onOpen " ++ id }, Cmd.none )

        MonthDayOpened date ->
            ( { model | monthRead = "onOpenDay " ++ Date.toIso date }, Cmd.none )

        MonthRetry ->
            -- Try again goes away with the failure: the focus goes back to the grid
            ( { model | monthState = HasData }, Cmd.map MonthGridMsg (TimeGrid.focus model.month) )


{-| Applies a finished gesture to the bookings, as an application applies it as a
pending draft before it saves: a moved or resized booking takes the new time (and
dock), a new one is added. Also says what the application read.
-}
apply : TimeGrid.Change String -> Int -> List Booking -> ( List Booking, Int, String )
apply c created bookings =
    let
        when =
            TimeGrid.changeWhen c

        dock =
            TimeGrid.changeResource Ids.string c

        words =
            whenText when
                ++ (case dock of
                        Just d ->
                            ", " ++ d

                        Nothing ->
                            ""
                   )
    in
    case TimeGrid.changeEvent c of
        Just id ->
            ( List.map
                (\b ->
                    if b.id == id then
                        { b | when = when, dock = Maybe.withDefault b.dock dock }

                    else
                        b
                )
                bookings
            , created
            , "change: " ++ id ++ " moved to " ++ words
            )

        Nothing ->
            let
                id =
                    "new-" ++ String.fromInt (created + 1)
            in
            ( bookings ++ [ { id = id, title = "New booking", dock = Maybe.withDefault "Dock 1" dock, when = when, detail = "", look = Plain } ]
            , created + 1
            , "change: a new event, " ++ words
            )


whenText : TimeGrid.When -> String
whenText when =
    case when of
        TimeGrid.Timed w ->
            Date.toIso (Date.fromPosix Time.utc w.start) ++ " " ++ clock w.start ++ "–" ++ clock w.end

        TimeGrid.AllDay d ->
            Date.toIso d.from ++ " to " ++ Date.toIso d.to ++ ", all day"


clock : Time.Posix -> String
clock posix =
    pad (Time.toHour Time.utc posix) ++ ":" ++ pad (Time.toMinute Time.utc posix)


pad : Int -> String
pad n =
    String.padLeft 2 '0' (String.fromInt n)


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none



-- DATA


{-| The Monday of the pretend week.
-}
monday : Date
monday =
    Date.addDays (1 - Date.weekday today) today


{-| A moment on a day of the pretend week (0 is Monday), in UTC like the settings.
-}
at : Int -> Int -> Int -> Time.Posix
at dayOfWeek hour minute =
    Time.millisToPosix ((Date.toEpochDay (Date.addDays dayOfWeek monday) * 1440 + hour * 60 + minute) * 60000)


timed : String -> String -> String -> { day : Int, from : ( Int, Int ), to : ( Int, Int ) } -> Look -> Booking
timed id title dock w look =
    { id = id
    , title = title
    , dock = dock
    , when = TimeGrid.Timed { start = at w.day (Tuple.first w.from) (Tuple.second w.from), end = at w.day (Tuple.first w.to) (Tuple.second w.to) }
    , detail = dock
    , look = look
    }


weekBookings : List Booking
weekBookings =
    [ timed "b1" "Delivery, Nordic Supply" "Dock 1" { day = 0, from = ( 8, 0 ), to = ( 9, 30 ) } Plain
    , timed "b2" "Pick-up, Harbor Freight" "Dock 2" { day = 0, from = ( 9, 0 ), to = ( 10, 0 ) } (Category 3)
    , timed "b3" "Stock count" "Dock 3" { day = 0, from = ( 9, 15 ), to = ( 11, 0 ) } (Toned Warning)
    , timed "b4" "Delivery, Fjord Foods" "Dock 1" { day = 1, from = ( 10, 0 ), to = ( 11, 0 ) } Tentative
    , timed "b5" "Returns" "Dock 2" { day = 1, from = ( 13, 0 ), to = ( 14, 30 ) } (Colored (Color.rgb 0x1E 0x3A 0x8A))
    , timed "b6" "Inspection" "Dock 3" { day = 2, from = ( 7, 30 ), to = ( 8, 30 ) } Locked
    , timed "b7" "Delivery, Polar Paper" "Dock 1" { day = 2, from = ( 11, 0 ), to = ( 12, 0 ) } Cancelled
    , timed "b8" "Night shift loading" "Dock 4" { day = 3, from = ( 22, 0 ), to = ( 26, 0 ) } (Category 6)
    , timed "b9" "Pick-up, Coastal Trade" "Dock 2" { day = 4, from = ( 14, 0 ), to = ( 15, 0 ) } (Colored (Color.rgb 0xF6 0xBF 0x26))
    , { id = "b10"
      , title = "Warehouse audit"
      , dock = "Dock 1"
      , when = TimeGrid.AllDay { from = Date.addDays 1 monday, to = Date.addDays 2 monday }
      , detail = ""
      , look = Toned Info
      }
    , { id = "b11", title = "Inventory week", dock = "Dock 1", when = TimeGrid.AllDay { from = monday, to = Date.addDays 4 monday }, detail = "", look = Category 2 }
    ]


dayIndex : Int
dayIndex =
    Date.weekday today - 1


dockDay : List Booking
dockDay =
    [ timed "d1" "Delivery, Nordic Supply" "Dock 1" { day = dayIndex, from = ( 7, 0 ), to = ( 8, 15 ) } Plain
    , timed "d2" "Pick-up, Harbor Freight" "Dock 2" { day = dayIndex, from = ( 7, 30 ), to = ( 9, 0 ) } (Category 3)
    , timed "d3" "Delivery, Fjord Foods" "Dock 2" { day = dayIndex, from = ( 8, 30 ), to = ( 9, 15 ) } Tentative
    , timed "d4" "Returns" "Dock 3" { day = dayIndex, from = ( 9, 0 ), to = ( 10, 30 ) } Plain
    , timed "d5" "Inspection" "Dock 4" { day = dayIndex, from = ( 10, 0 ), to = ( 10, 45 ) } Locked
    , timed "d6" "Pick-up, Coastal Trade" "Dock 1" { day = dayIndex, from = ( 11, 0 ), to = ( 12, 0 ) } (Toned Success)
    , timed "d7" "Delivery, Polar Paper" "Dock 7" { day = dayIndex, from = ( 8, 0 ), to = ( 9, 30 ) } (Category 4)
    , timed "d8" "Pick-up, Valley Mills" "Dock 9" { day = dayIndex, from = ( 13, 0 ), to = ( 14, 0 ) } Plain
    , timed "d9" "Returns" "Dock 12" { day = dayIndex, from = ( 7, 30 ), to = ( 8, 30 ) } (Category 5)
    ]


{-| A moment on a day of the pretend month (0 is its first day), in UTC.
-}
inMonth : Int -> Int -> Int -> Time.Posix
inMonth day hour minute =
    Time.millisToPosix ((Date.toEpochDay (Date.addDays day (Date.startOfMonth today)) * 1440 + hour * 60 + minute) * 60000)


monthDay : Int -> Date
monthDay day =
    Date.addDays day (Date.startOfMonth today)


{-| The pretend month: a move that began last month, a stock count over a week, a
busy tenth with five bookings (two of them behind "+2 more"), a night shift past
midnight, a trade fair and the month-end close.
-}
monthBookings : List Booking
monthBookings =
    let
        timedOn id title day ( h1, m1 ) ( h2, m2 ) look =
            { id = id, title = title, dock = "Dock 1", when = TimeGrid.Timed { start = inMonth day h1 m1, end = inMonth day h2 m2 }, detail = "", look = look }

        allDayOn id title from to look =
            { id = id, title = title, dock = "Dock 1", when = TimeGrid.AllDay { from = monthDay from, to = monthDay to }, detail = "", look = look }
    in
    [ allDayOn "m1" "Warehouse move" -3 1 (Toned Neutral)
    , timedOn "m2" "Opening count" 0 ( 9, 0 ) ( 10, 0 ) Plain
    , allDayOn "m3" "Quarterly stock count" 2 8 (Category 2)
    , timedOn "m4" "Delivery, Nordic Supply" 9 ( 8, 0 ) ( 9, 0 ) Plain
    , timedOn "m5" "Pick-up, Harbor Freight" 9 ( 9, 30 ) ( 10, 30 ) (Category 3)
    , timedOn "m6" "Returns" 9 ( 11, 0 ) ( 12, 0 ) Plain
    , timedOn "m7" "Inspection" 9 ( 13, 0 ) ( 14, 0 ) Tentative
    , timedOn "m8" "Delivery, Polar Paper" 9 ( 15, 0 ) ( 16, 0 ) Cancelled
    , allDayOn "m9" "Supplier visit" 13 13 (Toned Success)
    , { id = "m10", title = "Night shift loading", dock = "Dock 4", when = TimeGrid.Timed { start = inMonth 16 22 0, end = inMonth 17 4 0 }, detail = "", look = Category 6 }
    , allDayOn "m11" "Trade fair" 19 22 (Colored (Color.rgb 0x0B 0x80 0x43))
    , timedOn "m12" "Pick-up, Coastal Trade" 24 ( 14, 0 ) ( 15, 0 ) Plain
    , allDayOn "m13" "Month-end close" (Date.diffDays (Date.startOfMonth today) (Date.endOfMonth today)) (Date.diffDays (Date.startOfMonth today) (Date.endOfMonth today)) (Toned Warning)
    ]


{-| The twelve docks of one day: more than fit beside each other, so the grid scrolls
sideways.
-}
docks : List { id : String, label : String }
docks =
    List.map (\n -> { id = "Dock " ++ String.fromInt n, label = "Dock " ++ String.fromInt n }) (List.range 1 12)


{-| The five docks of the week of docks.
-}
fiveDocks : List { id : String, label : String }
fiveDocks =
    List.map (\n -> { id = "Dock " ++ String.fromInt n, label = "Dock " ++ String.fromInt n }) (List.range 1 5)


{-| A week at five docks: bookings spread over the days and docks, one of them early
on Saturday, outside the working hours.
-}
dockWeekBookingsAtStart : List Booking
dockWeekBookingsAtStart =
    [ timed "w1" "Delivery, Nordic Supply" "Dock 1" { day = 0, from = ( 7, 0 ), to = ( 8, 30 ) } Plain
    , timed "w2" "Pick-up, Harbor Freight" "Dock 3" { day = 0, from = ( 9, 0 ), to = ( 10, 0 ) } (Category 3)
    , timed "w3" "Returns" "Dock 5" { day = 1, from = ( 11, 0 ), to = ( 12, 30 ) } Plain
    , timed "w4" "Delivery, Fjord Foods" "Dock 2" { day = 2, from = ( 8, 0 ), to = ( 9, 0 ) } Tentative
    , timed "w5" "Inspection" "Dock 4" { day = 3, from = ( 13, 0 ), to = ( 14, 0 ) } Locked
    , timed "w6" "Pick-up, Coastal Trade" "Dock 5" { day = 4, from = ( 10, 0 ), to = ( 11, 30 ) } (Toned Success)
    , timed "w7" "Weekend delivery" "Dock 1" { day = 5, from = ( 6, 30 ), to = ( 8, 0 ) } (Category 5)
    ]


toEvent : Bool -> Booking -> TimeGrid.Event String
toEvent withDock b =
    TimeGrid.event b.id
        { title = b.title, when = b.when }
        ((if withDock then
            [ TimeGrid.resource Ids.string b.dock ]

          else if b.detail /= "" then
            [ TimeGrid.detail b.detail ]

          else
            []
         )
            ++ (case b.look of
                    Plain ->
                        []

                    Tentative ->
                        [ TimeGrid.tentative ]

                    Cancelled ->
                        [ TimeGrid.cancelled ]

                    Locked ->
                        [ TimeGrid.locked ]

                    Category n ->
                        [ TimeGrid.category n ]

                    Toned tone ->
                        [ TimeGrid.tone tone ]

                    Colored color ->
                        [ TimeGrid.color color ]
               )
        )


{-| The whole pretend year: the data covers every period the reader can page to.
-}
fetched : { from : Date, to : Date }
fetched =
    { from = Date.addDays -366 today, to = Date.addDays 366 today }



-- VIEW


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    let
        settings =
            Settings.withLocale locale Sample.settings
    in
    Doc.configuredPage playground
        { title = "Scheduling"
        , description = "A day, work week or week of hours with events placed by their time, optionally split into resources as columns. People open an event, and create, move or resize one with the mouse, a finger or the keyboard; the application reads each finished gesture as a TimeGrid.change and saves it."
        }
        [ weekSection playground settings model
        , docksSection playground settings model
        , dockWeekSection playground settings model
        , statesSection playground settings model
        , monthSection playground settings model
        , norwegianSection playground model
        ]


weekSection : Config.Config -> Settings -> Model -> Html Msg
weekSection playground settings model =
    Doc.configuredSection playground
        [ "TimeGrid" ]
        "A week of bookings"
        "Drag an empty slot to create, drag an event to move it or its lower edge to resize it, or click a slot for a booking of one slot. With the keyboard: Tab to the events (arrows go between them, Space picks one up, arrows move it, Shift+arrows resize, Enter drops) or on to the slots (arrows move, Enter starts a new event, Shift+Down stretches it, Enter creates). Page Up and Page Down change the period; the buttons call showPrevious, showNext and showDate."
        [ Doc.configuredExample playground
            [ "TimeGrid" ]
            { title = "Move, resize and create"
            , description = Just "The page applies every change at once. The locked inspection on Wednesday cannot be moved; the cancelled and tentative deliveries say so; the night shift on Thursday continues past midnight; the all-day row holds the audit and the inventory week. Shift+F10, the context menu key or a right click on a booking opens its actions (TimeGrid.menu). A click on a day's header, or Shift+Enter on a slot, opens that day (TimeGrid.onOpenDay): the page shows it as a day. The returns on Tuesday and the pick-up on Friday have colors of the application (TimeGrid.color), with black or white text, whichever reads better."
            , code = Just weekCode
            }
            (Layout.stack [ Layout.gap 3 ]
                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ Button.view [ Button.secondary, Button.small, Button.icon Icon.chevronLeft, Button.onClick Previous ] "Previous"
                    , Button.view [ Button.secondary, Button.small, Button.onClick Today ] "Today"
                    , Button.view [ Button.secondary, Button.small, Button.iconRight Icon.chevronRight, Button.onClick Next ] "Next"
                    , SegmentedControl.view
                        [ SegmentedControl.id "timegrid-span"
                        , SegmentedControl.label "Shown days"
                        , SegmentedControl.labelHidden
                        , SegmentedControl.size Klar.Theme.Small
                        , SegmentedControl.options
                            [ SegmentedControl.option OneDay "Day"
                            , SegmentedControl.option WorkWeek "Work week"
                            , SegmentedControl.option WholeWeek "Week"
                            ]
                        , SegmentedControl.selected model.shown
                        , SegmentedControl.onChange Show
                        ]
                    ]
                , TimeGrid.view WeekMsg
                    [ TimeGrid.ariaLabel "Dock bookings"
                    , TimeGrid.settings settings
                    , TimeGrid.remote Ids.string fetched (Remote.Loaded (List.map (toEvent False) model.bookings))
                    , TimeGrid.hours { from = 6, to = 20 }
                    , TimeGrid.maxHeight 520
                    , TimeGrid.onOpen Opened
                    , TimeGrid.onOpenDay DayOpened
                    , TimeGrid.menu bookingActions
                    ]
                    model.week
                , Layout.stack [ Layout.gap 1 ]
                    [ Text.caption "What the application read last (TimeGrid.change, onOpen, onOpenDay)"
                    , Html.code [ Attr.id "timegrid-read", Attr.style "font-size" "var(--klar-text-sm)" ]
                        [ Html.text
                            (if model.read == "" then
                                "nothing yet"

                             else
                                model.read
                            )
                        ]
                    ]
                ]
            )
        ]


bookingActions : String -> List (Menu.Item Msg)
bookingActions id =
    [ Menu.item "Duplicate" (Duplicated id) |> Menu.withIcon Icon.copy
    , Menu.separator
    , Menu.item "Delete" (Deleted id) |> Menu.danger |> Menu.withIcon Icon.trash
    ]


weekCode : String
weekCode =
    """TimeGrid.view GridMsg
    [ TimeGrid.ariaLabel "Dock bookings"
    , TimeGrid.settings model.settings
    , TimeGrid.remote bookingIds model.range (Remote.map (List.map toEvent) model.bookings)
    , TimeGrid.hours { from = 6, to = 20 }
    , TimeGrid.maxHeight 520
    , TimeGrid.onOpen OpenBooking
    -- a click on a day's header, or Shift+Enter on a slot
    , TimeGrid.onOpenDay OpenDay
    -- Shift+F10, the context menu key or a right click on an event
    , TimeGrid.menu
        (\\id ->
            [ Menu.item "Duplicate" (Duplicate id) |> Menu.withIcon Icon.copy
            , Menu.separator
            , Menu.item "Delete" (AskDelete id) |> Menu.danger |> Menu.withIcon Icon.trash
            ]
        )
    ]
    model.grid

-- update: read a finished gesture once
case TimeGrid.change bookingIds model.grid grid of
    Just c -> save (TimeGrid.changeEvent c) (TimeGrid.changeWhen c)
    Nothing -> ...

-- update: open a day in the same grid
OpenDay date ->
    let
        grid =
            model.grid |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate date
    in
    ( { model | grid = grid }
    , Cmd.batch [ fetchBookings (TimeGrid.visibleRange grid), Cmd.map GridMsg (TimeGrid.focus grid) ]
    )"""


docksSection : Config.Config -> Settings -> Model -> Html Msg
docksSection playground settings model =
    Doc.configuredSection playground
        [ "TimeGrid" ]
        "Resources as columns"
        "TimeGrid.resources splits each day into a column per resource, in the order given; every event names its resource with TimeGrid.resource. A move to another column changes the resource, and the change gives it with changeResource. Overlapping events share a column; past the room they have, a \"+n\" button lists the rest."
        [ Doc.configuredExample playground
            [ "TimeGrid" ]
            { title = "Twelve docks, 15-minute slots"
            , description = Just "The body scrolls inside maxHeight, and sideways when the docks are wider than the page: the hours stay at the start and the docks at the top, and a slot the arrow keys move to is scrolled clear of both. TimeGrid.reveal opened it at 07:00."
            , code = Just "TimeGrid.view DocksMsg\n    [ TimeGrid.resources dockIds docks\n    , TimeGrid.slotMinutes 15\n    , TimeGrid.maxHeight 420\n    , ...\n    ]\n    (TimeGrid.setSpan TimeGrid.day model.docks)"
            }
            (TimeGrid.view DocksMsg
                [ TimeGrid.ariaLabel "Docks today"
                , TimeGrid.settings settings
                , TimeGrid.remote Ids.string fetched (Remote.Loaded (List.map (toEvent True) model.dockBookings))
                , TimeGrid.resources Ids.string docks
                , TimeGrid.slotMinutes 15
                , TimeGrid.maxHeight 420
                , TimeGrid.onOpen DockOpened
                ]
                model.docks
            )
        ]


dockWeekSection : Config.Config -> Settings -> Model -> Html Msg
dockWeekSection playground settings model =
    Doc.configuredSection playground
        [ "TimeGrid" ]
        "A week of resources, with working hours"
        "With resources over more than one day the header has two rows, each day over its resources, and the grid scrolls sideways while the hours and the header stay in view; a slot or event the keyboard moves to is scrolled into view. TimeGrid.workingHours shades the time outside the working hours to the minute, also half a slot, and a focused slot says so; TimeGrid.resourceWorkingHours gives a resource hours of its own. It only shades: a booking can still be made there, and an application that must refuse it checks the change before it applies it. A booking held with the keyboard and moved past the last day shown goes on into the next week, held, and Escape brings it and the week back; a mouse drag held past the edge for a moment shows the next week too, while a finger or a pen stops at the edge and says to drop it there."
        [ Doc.configuredExample playground
            [ "TimeGrid" ]
            { title = "Five docks, Monday to Friday 07:30 to 15:30, Saturday 08:00 to 12:00; Dock 4 works weekdays 06:00 to 14:15, and Docks 4 and 5 are closed on Saturday"
            , description = Just "Saturday's early delivery starts outside the working hours. Move the focus with the arrow keys past the right edge, or scroll sideways. Pick up a booking with Space and press Right past Sunday's last dock, or drag it past the edge and hold it there."
            , code = Just dockWeekCode
            }
            (Layout.stack [ Layout.gap 3 ]
                [ TimeGrid.view DockWeekMsg
                    [ TimeGrid.ariaLabel "Docks this week"
                    , TimeGrid.settings settings
                    , TimeGrid.remote Ids.string fetched (Remote.Loaded (List.map (toEvent True) model.dockWeekBookings))
                    , TimeGrid.resources Ids.string fiveDocks
                    , TimeGrid.hours { from = 6, to = 18 }
                    , TimeGrid.workingHours
                        [ { days = weekdays, from = 7 * 60 + 30, to = 15 * 60 + 30 }
                        , { days = [ Time.Sat ], from = 8 * 60, to = 12 * 60 }
                        ]
                    , TimeGrid.resourceWorkingHours Ids.string
                        [ { id = "Dock 4", workingHours = [ { days = weekdays, from = 6 * 60, to = 14 * 60 + 15 } ] }
                        , { id = "Dock 5", workingHours = [ { days = weekdays, from = 7 * 60 + 30, to = 15 * 60 + 30 } ] }
                        ]
                    , TimeGrid.maxHeight 420
                    , TimeGrid.onOpen DockOpened
                    ]
                    model.dockWeek
                , Layout.stack [ Layout.gap 1 ]
                    [ Text.caption "What the application read last (TimeGrid.change)"
                    , Html.code [ Attr.id "timegrid-dock-week-read", Attr.style "font-size" "var(--klar-text-sm)" ]
                        [ Html.text
                            (if model.dockWeekRead == "" then
                                "nothing yet"

                             else
                                model.dockWeekRead
                            )
                        ]
                    ]
                ]
            )
        ]


dockWeekCode : String
dockWeekCode =
    """TimeGrid.view GridMsg
    [ TimeGrid.resources dockIds docks   -- five docks: a day over its docks
    , TimeGrid.hours { from = 6, to = 18 }
    , TimeGrid.workingHours          -- minutes of the day, so 07:30 can be said
        [ { days = weekdays, from = 7 * 60 + 30, to = 15 * 60 + 30 }
        , { days = [ Time.Sat ], from = 8 * 60, to = 12 * 60 }
        ]
    , TimeGrid.resourceWorkingHours dockIds   -- instead of the above, for these docks
        [ { id = Dock4, workingHours = [ { days = weekdays, from = 6 * 60, to = 14 * 60 + 15 } ] }
        , { id = Dock5, workingHours = [ { days = weekdays, from = 7 * 60 + 30, to = 15 * 60 + 30 } ] }
        ]
    , TimeGrid.maxHeight 420
    , ...
    ]
    (TimeGrid.setSpan (TimeGrid.week Time.Mon) model.grid)

-- weekdays = [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ]"""


{-| Monday to Friday, for the working hours of the week of docks.
-}
weekdays : List Time.Weekday
weekdays =
    [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ]


statesSection : Config.Config -> Settings -> Model -> Html Msg
statesSection playground settings model =
    let
        events =
            List.map (toEvent False) (List.take 5 weekBookings)

        remote : Remote (List (TimeGrid.Event String))
        remote =
            case model.eventsState of
                HasData ->
                    Remote.Loaded events

                IsLoading ->
                    Remote.Loading

                HasFailed ->
                    Remote.Failed (Remote.problem Remote.network)

                IsEmpty ->
                    Remote.Loaded []

                IsRefreshing ->
                    Remote.refresh (Remote.Loaded events)

                IsOld ->
                    Remote.settle (Remote.Loaded events) (Err (Remote.problem Remote.timeout))
    in
    Doc.configuredSection playground
        [ "TimeGrid" ]
        "Every state of the events"
        "The events are a Remote of the range they were fetched for. The grid is usable in every state: the slots stay, so people can create while the events load. A failure shows Try again (onRetry); refreshing and old data stay drawn, dimmed and marked."
        [ Doc.configuredExample playground
            [ "TimeGrid" ]
            { title = "Loading, failed, empty, refreshing and old"
            , description = Just "Choose a state. Try again on the failure shows the data."
            , code = Just "TimeGrid.remote bookingIds range model.bookings   -- a Remote (List (TimeGrid.Event id))\nTimeGrid.onRetry RetryBookings"
            }
            (Layout.stack [ Layout.gap 3 ]
                [ SegmentedControl.view
                    [ SegmentedControl.id "timegrid-state"
                    , SegmentedControl.label "State of the events"
                    , SegmentedControl.size Klar.Theme.Small
                    , SegmentedControl.options
                        [ SegmentedControl.option IsLoading "Loading"
                        , SegmentedControl.option HasFailed "Failed"
                        , SegmentedControl.option IsEmpty "Empty"
                        , SegmentedControl.option HasData "Data"
                        , SegmentedControl.option IsRefreshing "Refreshing"
                        , SegmentedControl.option IsOld "Old"
                        ]
                    , SegmentedControl.selected model.eventsState
                    , SegmentedControl.onChange ChooseState
                    ]
                , TimeGrid.view StatesMsg
                    [ TimeGrid.ariaLabel "Dock bookings, states"
                    , TimeGrid.settings settings
                    , TimeGrid.remote Ids.string fetched remote
                    , TimeGrid.hours { from = 7, to = 15 }
                    , TimeGrid.slotMinutes 60
                    , TimeGrid.onRetry Retry
                    ]
                    model.states
                ]
            )
        ]


monthSection : Config.Config -> Settings -> Model -> Html Msg
monthSection playground settings model =
    let
        events =
            List.map (toEvent False) model.monthData

        remote : Remote (List (TimeGrid.Event String))
        remote =
            case model.monthState of
                HasData ->
                    Remote.Loaded events

                IsLoading ->
                    Remote.Loading

                HasFailed ->
                    Remote.Failed (Remote.problem Remote.network)

                IsEmpty ->
                    Remote.Loaded []

                IsRefreshing ->
                    Remote.refresh (Remote.Loaded events)

                IsOld ->
                    Remote.settle (Remote.Loaded events) (Err (Remote.problem Remote.timeout))
    in
    Doc.configuredSection playground
        [ "TimeGrid" ]
        "A month of events"
        "TimeGrid.month shows the weeks of a month with the same events: all-day events and events over several days are bars (cut at the end of a week, named once with their whole range), events within a day are lines with their start time. A week shows three lanes; a fuller day has \"+n more\", which lists every event of the day, as Enter on the day does. Days outside the month are muted and today is marked. With the keyboard: Tab to the events (arrows go between them, Enter opens; Space picks up an all-day event, the arrows move it by a day or a week, Shift+Left and Shift+Right change its last day, Enter drops it, as the same TimeGrid.change as in a week) or on to the days (arrows move by a day and a week, Home and End to the week's ends, Page Up and Page Down by a month, Shift+Enter opens the day). A click on a day's number opens that day (TimeGrid.onOpenDay)."
        [ Doc.configuredExample playground
            [ "TimeGrid" ]
            { title = "Bookings of the month, in every state"
            , description = Just "Choose a state of the events; the buttons call showPrevious, showDate and showNext. Try again on the failure shows the data."
            , code = Just monthCode
            }
            (Layout.stack [ Layout.gap 3 ]
                [ Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ Button.view [ Button.secondary, Button.small, Button.icon Icon.chevronLeft, Button.onClick MonthPrevious ] "Previous month"
                    , Button.view [ Button.secondary, Button.small, Button.onClick MonthToday ] "This month"
                    , Button.view [ Button.secondary, Button.small, Button.iconRight Icon.chevronRight, Button.onClick MonthNext ] "Next month"
                    , SegmentedControl.view
                        [ SegmentedControl.id "timegrid-month-state"
                        , SegmentedControl.label "State of the month's events"
                        , SegmentedControl.labelHidden
                        , SegmentedControl.size Klar.Theme.Small
                        , SegmentedControl.options
                            [ SegmentedControl.option HasData "Data"
                            , SegmentedControl.option IsLoading "Loading"
                            , SegmentedControl.option HasFailed "Failed"
                            , SegmentedControl.option IsEmpty "Empty"
                            , SegmentedControl.option IsRefreshing "Refreshing"
                            , SegmentedControl.option IsOld "Old"
                            ]
                        , SegmentedControl.selected model.monthState
                        , SegmentedControl.onChange ChooseMonthState
                        ]
                    ]
                , TimeGrid.view MonthGridMsg
                    [ TimeGrid.ariaLabel "Dock bookings"
                    , TimeGrid.settings settings
                    , TimeGrid.remote Ids.string fetched remote
                    , TimeGrid.onOpen MonthOpened
                    , TimeGrid.onOpenDay MonthDayOpened
                    , TimeGrid.onRetry MonthRetry
                    ]
                    model.month
                , Layout.stack [ Layout.gap 1 ]
                    [ Text.caption "What the application read last (TimeGrid.change, onOpen, onOpenDay)"
                    , Html.code [ Attr.id "timegrid-month-read", Attr.style "font-size" "var(--klar-text-sm)" ]
                        [ Html.text
                            (if model.monthRead == "" then
                                "nothing yet"

                             else
                                model.monthRead
                            )
                        ]
                    ]
                ]
            )
        ]


monthCode : String
monthCode =
    """-- init: the same grid, another span
TimeGrid.init "dock-month"
    |> TimeGrid.showDate today
    |> TimeGrid.setSpan (TimeGrid.month Time.Mon)

-- view: the same attributes as for the hours
TimeGrid.view GridMsg
    [ TimeGrid.ariaLabel "Dock bookings"
    , TimeGrid.settings model.settings
    , TimeGrid.remote bookingIds model.range (Remote.map (List.map toEvent) model.bookings)
    , TimeGrid.onOpen OpenBooking
    , TimeGrid.onOpenDay OpenDay
    , TimeGrid.onRetry RetryBookings
    ]
    model.grid

-- fetch the whole weeks shown after showNext or showPrevious
fetchBookings (TimeGrid.visibleRange grid)"""


norwegianSection : Config.Config -> Model -> Html Msg
norwegianSection playground model =
    Doc.configuredSection playground
        [ "TimeGrid" ]
        "Norwegian, read only"
        "The built-in text follows the language of the settings, whatever the switch in the top bar says. With readOnly the events can be opened, but nothing is created, moved or resized."
        [ Doc.configuredExample playground
            [ "TimeGrid" ]
            { title = "Three days in Norwegian Bokmål"
            , description = Nothing
            , code = Just "TimeGrid.view GridMsg\n    [ TimeGrid.settings (Settings.withLocale Locale.nb model.settings)\n    , TimeGrid.readOnly True\n    , ...\n    ]\n    (TimeGrid.setSpan (TimeGrid.days 3) model.grid)"
            }
            (TimeGrid.view NorwegianMsg
                [ TimeGrid.ariaLabel "Bookinger"
                , TimeGrid.settings (Settings.withLocale Locale.nb Sample.settings)
                , TimeGrid.remote Ids.string fetched (Remote.Loaded (List.map (toEvent False) weekBookings))
                , TimeGrid.hours { from = 7, to = 17 }
                , TimeGrid.readOnly True
                ]
                model.norwegian
            )
        ]
