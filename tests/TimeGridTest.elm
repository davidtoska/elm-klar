module TimeGridTest exposing (suite)

{-| The markup of the time grid: roles and counts, the Tab stops, the labels of
events (with the offset in a repeated hour), the skipped hour, the now line, the
states of the events, the warnings, and the Norwegian texts.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone(..))
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Core as Core
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | Open String
    | Retry


suite : Test
suite =
    describe "Klar.TimeGrid"
        [ gridTests
        , eventTests
        , clockTests
        , remoteTests
        , warningTests
        , norwegianTests
        , stateTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


{-| Central European time in 2026 (see TimeGridCoreTest).
-}
oslo : Time.Zone
oslo =
    let
        minutesAt day hourUtc =
            Date.toEpochDay day * 1440 + hourUtc * 60 - 1
    in
    Time.customZone 60
        [ { start = minutesAt (date 2026 10 25) 1, offset = 60 }
        , { start = minutesAt (date 2026 3 29) 1, offset = 120 }
        ]


tuesday : Date
tuesday =
    date 2026 12 15


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default
        |> Settings.withZone Time.utc
        |> Settings.withNow (utc tuesday 10 30)


state : TimeGrid.State
state =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg (TimeGrid.settings settings :: attributes) current
        |> Query.fromHtml


loaded : List (TimeGrid.Event String) -> TimeGrid.Attribute String Msg
loaded list =
    TimeGrid.remote ids (TimeGrid.visibleRange state) (Remote.Loaded list)


timed : String -> { title : String, start : Time.Posix, end : Time.Posix } -> List TimeGrid.EventAttribute -> TimeGrid.Event String
timed id data =
    TimeGrid.event id { title = data.title, when = TimeGrid.Timed { start = data.start, end = data.end } }


allDay : String -> { title : String, from : Date, to : Date } -> List TimeGrid.EventAttribute -> TimeGrid.Event String
allDay id data =
    TimeGrid.event id { title = data.title, when = TimeGrid.AllDay { from = data.from, to = data.to } }


morning : List (TimeGrid.Attribute String Msg)
morning =
    [ TimeGrid.ariaLabel "Room bookings", TimeGrid.hours { from = 8, to = 12 }, TimeGrid.slotMinutes 30 ]


role : String -> Selector
role name =
    S.attribute (Attr.attribute "role" name)


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


planning : TimeGrid.Event String
planning =
    timed "a" { title = "Planning", start = utc tuesday 10 0, end = utc tuesday 11 30 } []


review : TimeGrid.Event String
review =
    timed "b" { title = "Review", start = utc tuesday 11 0, end = utc tuesday 12 0 } [ TimeGrid.detail "Room 4", TimeGrid.tentative ]


tabStop : Selector
tabStop =
    S.attribute (Attr.tabindex 0)


eventButtons : Selector
eventButtons =
    S.class "klar-time-grid__event"



-- GRID


gridTests : Test
gridTests =
    describe "the slot grid"
        [ test "is a grid with its label and its row and column counts" <|
            \_ ->
                render morning state
                    |> Query.find [ role "grid" ]
                    |> Query.has
                        [ attr "aria-label" "Room bookings"
                        , attr "aria-rowcount" "10"
                        , attr "aria-colcount" "6"
                        , attr "aria-describedby" "bookings-help"
                        ]
        , test "the help line it is described by is always drawn" <|
            \_ ->
                render morning state
                    |> Query.find [ S.id "bookings-help" ]
                    |> Query.has [ S.text "Enter starts a new event" ]
        , test "has a header row of five days and a corner" <|
            \_ ->
                render morning state
                    |> Query.findAll [ role "columnheader" ]
                    |> Query.count (Expect.equal 6)
        , test "has a row header per slot and one for the all-day row" <|
            \_ ->
                render morning state
                    |> Query.findAll [ role "rowheader" ]
                    |> Query.count (Expect.equal 9)
        , test "has a cell per slot and column, and the all-day cells" <|
            \_ ->
                render morning state
                    |> Query.findAll [ role "gridcell" ]
                    |> Query.count (Expect.equal (8 * 5 + 5))
        , test "has one Tab stop among the cells, at the first slot" <|
            \_ ->
                render morning state
                    |> Query.findAll [ role "gridcell", tabStop ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ attr "data-column" "0", attr "data-minute" "480" ]
                        ]
        , test "today's header is the current date with its full name" <|
            \_ ->
                render morning state
                    |> Query.find [ role "columnheader", attr "aria-current" "date" ]
                    |> Query.has [ S.text "Tuesday 15 December" ]
        , test "draws the now line in today's column inside the shown hours" <|
            \_ ->
                render morning state
                    |> Query.findAll [ S.class "klar-time-grid__now" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ attr "aria-hidden" "true" ]
                        ]
        , test "its time stands once, over the hours that stay while the days scroll sideways" <|
            \_ ->
                render morning state
                    |> Query.findAll [ S.class "klar-time-grid__now-gutter" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ attr "aria-hidden" "true", S.text "10:30" ]
                        ]
        , test "draws no now line when now is outside the shown hours" <|
            \_ ->
                render [ TimeGrid.hours { from = 12, to = 18 } ] state
                    |> Query.findAll [ S.class "klar-time-grid__now" ]
                    |> Query.count (Expect.equal 0)
        , test "resources split each day into columns" <|
            \_ ->
                render
                    (TimeGrid.resources Ids.string [ { id = "r1", label = "Room 1" }, { id = "r2", label = "Room 2" } ] :: morning)
                    state
                    |> Query.find [ role "grid" ]
                    |> Query.has [ attr "aria-colcount" "11" ]
        ]



-- EVENTS


eventTests : Test
eventTests =
    describe "events"
        [ test "an event is a button that says its title, day and time" <|
            \_ ->
                render (loaded [ planning ] :: morning) state
                    |> Query.find [ S.id "bookings-event-a" ]
                    |> Query.has
                        [ S.tag "button"
                        , attr "aria-label" "Planning, Tuesday 15 December, 10:00 to 11:30"
                        , S.text "10:00–11:30"
                        ]
        , test "the label carries the detail and the state words" <|
            \_ ->
                render (loaded [ review ] :: morning) state
                    |> Query.find [ S.id "bookings-event-b" ]
                    |> Query.has [ attr "aria-label" "Review, Tuesday 15 December, 11:00 to 12:00, Room 4, tentative", S.class "klar-time-grid__event--tentative" ]
        , test "overlapping events are placed side by side" <|
            \_ ->
                render (loaded [ planning, review ] :: morning) state
                    |> Query.find [ S.id "bookings-event-b" ]
                    |> Query.has [ attr "style" "--klar-time-grid-top:6;--klar-time-grid-size:2;--klar-time-grid-x:0.5;--klar-time-grid-w:0.5" ]
        , test "the events have one Tab stop" <|
            \_ ->
                render (loaded [ planning, review ] :: morning) state
                    |> Query.findAll [ eventButtons, tabStop ]
                    |> Query.count (Expect.equal 1)
        , test "events are drawn before the slot grid, in a group per day" <|
            \_ ->
                render (loaded [ planning ] :: morning) state
                    |> Query.find [ role "group", attr "aria-label" "Tuesday 15 December" ]
                    |> Query.has [ S.id "bookings-event-a" ]
        , test "a click opens the event" <|
            \_ ->
                render (TimeGrid.onOpen Open :: loaded [ planning ] :: morning) state
                    |> Query.find [ S.id "bookings-event-a" ]
                    |> Event.simulate Event.click
                    |> Event.expect (Open "a")
        , test "an all-day event is a bar over its days" <|
            \_ ->
                render (loaded [ allDay "c" { title = "Offsite", from = tuesday, to = date 2026 12 17 } [] ] :: morning) state
                    |> Query.find [ S.id "bookings-event-c" ]
                    |> Query.has
                        [ attr "aria-label" "Offsite, Tuesday 15 December to Thursday 17 December, all day"
                        , attr "style" "grid-column:2 / 5;grid-row:1"
                        ]
        , test "a timed event of a whole day or more goes to the all-day row" <|
            \_ ->
                render (loaded [ timed "d" { title = "Audit", start = utc tuesday 6 0, end = utc (date 2026 12 16) 6 0 } [] ] :: morning) state
                    |> Query.find [ S.id "bookings-event-d" ]
                    |> Query.has [ S.class "klar-time-grid__event--bar" ]
        , test "an event across midnight is one button and a hidden piece" <|
            \_ ->
                render (loaded [ timed "e" { title = "Night run", start = utc tuesday 22 0, end = utc (date 2026 12 16) 2 0 } [] ] :: []) state
                    |> Expect.all
                        [ Query.findAll [ S.tag "button", eventButtons ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ S.class "klar-time-grid__event--piece", attr "aria-hidden" "true" ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.id "bookings-event-e" ] >> Query.has [ attr "aria-label" "Night run, Tuesday 15 December, 22:00 to Wednesday 16 December, 02:00, continues" ]
                        ]
        , test "an event before the shown hours is a mark at the top edge" <|
            \_ ->
                render (loaded [ timed "f" { title = "Early", start = utc tuesday 6 0, end = utc tuesday 7 0 } [] ] :: morning) state
                    |> Query.find [ S.id "bookings-event-f" ]
                    |> Query.has [ S.class "klar-time-grid__event--above" ]
        , test "an event cut at the shown hours says where it starts" <|
            \_ ->
                render (loaded [ timed "g" { title = "Setup", start = utc tuesday 7 30, end = utc tuesday 9 0 } [] ] :: morning) state
                    |> Query.find [ S.id "bookings-event-g" ]
                    |> Query.has [ S.text "starts 07:30", S.class "klar-time-grid__event--cut-top" ]
        , test "a tone and a category are classes" <|
            \_ ->
                render
                    (loaded
                        [ timed "h" { title = "A", start = utc tuesday 8 0, end = utc tuesday 9 0 } [ TimeGrid.tone Warning ]
                        , timed "i" { title = "B", start = utc tuesday 9 0, end = utc tuesday 10 0 } [ TimeGrid.category 3 ]
                        ]
                        :: morning
                    )
                    state
                    |> Expect.all
                        [ Query.find [ S.id "bookings-event-h" ] >> Query.has [ S.class "klar-time-grid__event--warning" ]
                        , Query.find [ S.id "bookings-event-i" ] >> Query.has [ S.class "klar-time-grid__event--category-3" ]
                        ]
        ]



-- THE CLOCK


osloSettings : Settings
osloSettings =
    Settings.default |> Settings.withZone oslo


clockTests : Test
clockTests =
    describe "changes of the clock"
        [ test "the two passes of the repeated hour say their offsets" <|
            \_ ->
                let
                    autumn =
                        date 2026 10 25

                    shown =
                        TimeGrid.init "bookings" |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate autumn

                    first =
                        timed "first" { title = "First", start = utc autumn 0 30, end = utc autumn 0 45 } []

                    second =
                        timed "second" { title = "Second", start = utc autumn 1 30, end = utc autumn 1 45 } []
                in
                TimeGrid.view GridMsg
                    [ TimeGrid.settings osloSettings
                    , TimeGrid.remote ids (TimeGrid.visibleRange shown) (Remote.Loaded [ first, second ])
                    ]
                    shown
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.id "bookings-event-first" ] >> Query.has [ attr "aria-label" "First, Sunday 25 October, 02:30 UTC+2 to 02:45 UTC+2" ]
                        , Query.find [ S.id "bookings-event-second" ] >> Query.has [ attr "aria-label" "Second, Sunday 25 October, 02:30 UTC+1 to 02:45 UTC+1" ]
                        ]
        , test "the skipped hour's cells are disabled and say so" <|
            \_ ->
                let
                    shown =
                        TimeGrid.init "bookings" |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate (date 2026 3 29)
                in
                TimeGrid.view GridMsg [ TimeGrid.settings osloSettings ] shown
                    |> Query.fromHtml
                    |> Query.findAll [ role "gridcell", attr "aria-disabled" "true" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.first >> Query.has [ attr "data-minute" "120", S.text "Does not exist" ]
                        ]
        , test "without a zone the times say UTC" <|
            \_ ->
                TimeGrid.view GridMsg [ loaded [ planning ] ] state
                    |> Query.fromHtml
                    |> Query.find [ S.id "bookings-event-a" ]
                    |> Query.has [ attr "aria-label" "Planning, Tuesday 15 December, 10:00 UTC to 11:30 UTC" ]
        ]



-- REMOTE


withRemote : Remote (List (TimeGrid.Event String)) -> Query.Single Msg
withRemote remote =
    render (TimeGrid.onRetry Retry :: TimeGrid.remote ids (TimeGrid.visibleRange state) remote :: morning) state


remoteTests : Test
remoteTests =
    describe "the states of the events"
        [ test "the root keeps the grid's id in every state" <|
            \_ ->
                Expect.all
                    (List.map (\remote -> \_ -> withRemote remote |> Query.has [ S.id "bookings", S.class "klar-time-grid" ])
                        [ Remote.Loading, Remote.Failed (Remote.problem Remote.network), Remote.Loaded [], Remote.Loaded [ planning ] ]
                    )
                    ()
        , test "loading says so in the live region and marks the events busy" <|
            \_ ->
                withRemote Remote.Loading
                    |> Expect.all
                        [ Query.children [ role "status" ] >> Query.first >> Query.has [ S.text "Loading events" ]
                        , Query.find [ S.class "klar-time-grid__events" ] >> Query.has [ attr "aria-busy" "true" ]
                        ]
        , test "data for another range is drawn as loading" <|
            \_ ->
                render
                    (TimeGrid.remote ids { from = date 2026 12 7, to = date 2026 12 11 } (Remote.Loaded [ planning ]) :: morning)
                    state
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.class "klar-time-grid__status" ] >> Query.has [ S.text "Loading events" ]
                        ]
        , test "data for a range that only partly covers the shown one is drawn as loading" <|
            \_ ->
                render
                    (TimeGrid.remote ids { from = date 2026 12 15, to = date 2026 12 31 } (Remote.Loaded [ planning ]) :: morning)
                    state
                    |> Query.findAll [ eventButtons ]
                    |> Query.count (Expect.equal 0)
        , test "data for a range that covers the shown one (the month) is drawn" <|
            \_ ->
                render
                    (TimeGrid.remote ids { from = date 2026 12 1, to = date 2026 12 31 } (Remote.Loaded [ planning ]) :: morning)
                    state
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.class "klar-time-grid__status" ] >> Query.hasNot [ S.text "Loading events" ]
                        ]
        , test "a failure has Try again, which sends onRetry" <|
            \_ ->
                withRemote (Remote.Failed (Remote.problem Remote.network))
                    |> Query.find [ S.tag "button", S.containing [ S.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        , test "no events in the period is said quietly" <|
            \_ ->
                withRemote (Remote.Loaded [])
                    |> Query.find [ S.class "klar-time-grid__status" ]
                    |> Query.has [ S.text "No events in this period" ]
        , test "the slot grid is there in every state" <|
            \_ ->
                withRemote Remote.Loading
                    |> Query.findAll [ role "grid" ]
                    |> Query.count (Expect.equal 1)
        ]



-- WARNINGS


warningTests : Test
warningTests =
    describe "configuration that is wrong is shown"
        [ test "a slot length that is not allowed draws 30 minutes and a warning" <|
            \_ ->
                render [ TimeGrid.hours { from = 8, to = 12 }, TimeGrid.slotMinutes 25 ] state
                    |> Expect.all
                        [ Query.find [ S.class "klar-time-grid__warning" ] >> Query.has [ S.text "not 25" ]
                        , Query.findAll [ role "rowheader" ] >> Query.count (Expect.equal 9)
                        ]
        , test "hours that are not allowed draw the whole day and a warning" <|
            \_ ->
                render [ TimeGrid.hours { from = 12, to = 8 }, TimeGrid.slotMinutes 60 ] state
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-time-grid__warning" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ role "rowheader" ] >> Query.count (Expect.equal 25)
                        ]
        , test "with resources, events with no resource or an unknown one are not drawn, with a warning" <|
            \_ ->
                render
                    (TimeGrid.resources Ids.string [ { id = "r1", label = "Oak" } ]
                        :: loaded
                            [ planning
                            , timed "k" { title = "Known", start = utc tuesday 8 0, end = utc tuesday 9 0 } [ TimeGrid.resource Ids.string "r1" ]
                            , timed "u" { title = "Unknown", start = utc tuesday 9 0, end = utc tuesday 10 0 } [ TimeGrid.resource Ids.string "r9" ]
                            ]
                        :: morning
                    )
                    state
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.class "klar-time-grid__warning" ] >> Query.has [ S.text "2 events have no resource of TimeGrid.resources" ]
                        ]
        , test "without resources an event's resource gives no warning" <|
            \_ ->
                render (loaded [ timed "u" { title = "Unknown", start = utc tuesday 9 0, end = utc tuesday 10 0 } [ TimeGrid.resource Ids.string "r9" ] ] :: morning) state
                    |> Query.findAll [ S.class "klar-time-grid__warning" ]
                    |> Query.count (Expect.equal 0)
        , test "a second event with the same id is not drawn, with a warning" <|
            \_ ->
                render (loaded [ planning, planning ] :: morning) state
                    |> Expect.all
                        [ Query.findAll [ eventButtons ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ S.class "klar-time-grid__warning" ] >> Query.count (Expect.equal 1)
                        ]
        ]



-- NORWEGIAN


norwegianTests : Test
norwegianTests =
    let
        nb =
            TimeGrid.settings (Settings.withLocale Locale.nb settings)
    in
    describe "Norwegian"
        [ test "the all-day row, the days and the help line are in Norwegian" <|
            \_ ->
                render (nb :: morning) state
                    |> Expect.all
                        [ Query.find [ role "rowheader", S.class "klar-time-grid__time--all-day" ] >> Query.has [ S.text "Hele dagen" ]
                        , Query.find [ role "columnheader", attr "aria-current" "date" ] >> Query.has [ S.text "tirsdag 15. desember" ]
                        , Query.find [ S.id "bookings-help" ] >> Query.has [ S.text "Enter starter en ny hendelse" ]
                        ]
        , test "an event's label is in Norwegian" <|
            \_ ->
                render (nb :: loaded [ review ] :: morning) state
                    |> Query.find [ S.id "bookings-event-b" ]
                    |> Query.has [ attr "aria-label" "Review, tirsdag 15. desember, 11:00 til 12:00, Room 4, foreløpig" ]
        , test "loading and no events are in Norwegian" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render (nb :: TimeGrid.remote ids (TimeGrid.visibleRange state) Remote.Loading :: morning) state
                            |> Query.find [ S.class "klar-time-grid__status" ]
                            |> Query.has [ S.text "Laster hendelser" ]
                    , \_ ->
                        render (nb :: loaded [] :: morning) state
                            |> Query.find [ S.class "klar-time-grid__status" ]
                            |> Query.has [ S.text "Ingen hendelser i denne perioden" ]
                    ]
                    ()
        ]



-- STATE


stateTests : Test
stateTests =
    describe "the state"
        [ test "shows the work week that holds the shown date" <|
            \_ ->
                TimeGrid.visibleRange state
                    |> Expect.equal { from = date 2026 12 14, to = date 2026 12 18 }
        , test "showNext and showPrevious step by the span" <|
            \_ ->
                Expect.all
                    [ \_ -> TimeGrid.showNext state |> TimeGrid.visibleRange |> Expect.equal { from = date 2026 12 21, to = date 2026 12 25 }
                    , \_ -> TimeGrid.showPrevious state |> TimeGrid.visibleRange |> Expect.equal { from = date 2026 12 7, to = date 2026 12 11 }
                    , \_ -> state |> TimeGrid.setSpan (TimeGrid.days 3) |> TimeGrid.showNext |> TimeGrid.visibleRange |> Expect.equal { from = date 2026 12 18, to = date 2026 12 20 }
                    , \_ -> state |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showPrevious |> TimeGrid.visibleRange |> Expect.equal { from = date 2026 12 14, to = date 2026 12 14 }
                    ]
                    ()
        , test "showNext cancels a gesture in progress" <|
            \_ ->
                let
                    (Core.State before) =
                        state

                    (Core.State after) =
                        TimeGrid.showNext (Core.State { before | selection = Just { anchor = { date = tuesday, resource = Nothing, minute = 600 }, end = { date = tuesday, resource = Nothing, minute = 600 }, slot = 30 } })
                in
                after.selection |> Expect.equal Nothing
        , test "no change without a finished gesture" <|
            \_ ->
                TimeGrid.change ids state state
                    |> Expect.equal Nothing
        , test "a focused cell takes the Tab stop (one focusin handler on the grid)" <|
            \_ ->
                render morning state
                    |> Query.find [ role "grid" ]
                    |> Event.simulate
                        (Event.custom "focusin"
                            (Encode.object
                                [ ( "target"
                                  , Encode.object
                                        [ ( "dataset", Encode.object [ ( "column", Encode.string "1" ), ( "minute", Encode.string "600" ) ] ) ]
                                  )
                                ]
                            )
                        )
                    |> Event.expect (GridMsg (Core.SlotMsg (Core.SlotFocus { date = tuesday, resource = Nothing, minute = 600 })))
        , test "after a focus the Tab stop is that cell" <|
            \_ ->
                let
                    ( next, _ ) =
                        TimeGrid.update (Core.SlotMsg (Core.SlotFocus { date = tuesday, resource = Nothing, minute = 600 })) state
                in
                render morning next
                    |> Query.find [ role "gridcell", tabStop ]
                    |> Query.has [ attr "data-column" "1", attr "data-minute" "600" ]
        , test "a focused event takes the Tab stop" <|
            \_ ->
                let
                    ( next, _ ) =
                        TimeGrid.update (Core.GrabMsg (Core.EventFocus "b")) state
                in
                render (loaded [ planning, review ] :: morning) next
                    |> Query.find [ eventButtons, tabStop ]
                    |> Query.has [ S.id "bookings-event-b" ]
        ]
