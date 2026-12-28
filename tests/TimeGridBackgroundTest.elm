module TimeGridBackgroundTest exposing (suite)

{-| The calendar looks of `Klar.TimeGrid`: `declined` (outlined and struck through,
said "declined" in both languages, apart from `cancelled`), a categorical color on a
background range, and `background` ranges: shaded over their minutes in their columns
(cut at midnight and at the shown hours, an all-day one over the whole day, only in
their resource's column), never an event (no button, not counted, no room taken from
the events beside them), said by the focused slot they cover, and not drawn in a
month or while the events load.
-}

import Expect
import Html.Attributes as Attr
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Tone(..))
import Klar.TimeGrid as TimeGrid
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg


suite : Test
suite =
    describe "Klar.TimeGrid declined events and background ranges"
        [ declinedTests
        , backgroundTests
        , resourceTests
        , otherSpanTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


monday : Date
monday =
    date 2026 12 14


tuesday : Date
tuesday =
    date 2026 12 15


wednesday : Date
wednesday =
    date 2026 12 16


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


week : TimeGrid.State
week =
    TimeGrid.init "agenda" |> TimeGrid.showDate tuesday |> TimeGrid.setSpan (TimeGrid.week Time.Mon)


timed : String -> String -> Date -> ( Int, Int ) -> Date -> ( Int, Int ) -> List TimeGrid.EventAttribute -> TimeGrid.Event String
timed id title fromDay ( fromHour, fromMinute ) toDay ( toHour, toMinute ) attributes =
    TimeGrid.event id
        { title = title, when = TimeGrid.Timed { start = utc fromDay fromHour fromMinute, end = utc toDay toHour toMinute } }
        attributes


allDay : String -> String -> Date -> Date -> List TimeGrid.EventAttribute -> TimeGrid.Event String
allDay id title from to attributes =
    TimeGrid.event id { title = title, when = TimeGrid.AllDay { from = from, to = to } } attributes


renderWith : Settings -> List (TimeGrid.Attribute String Msg) -> Remote (List (TimeGrid.Event String)) -> TimeGrid.State -> Query.Single Msg
renderWith given attributes data current =
    TimeGrid.view GridMsg
        ([ TimeGrid.settings given
         , TimeGrid.ariaLabel "Agenda"
         , TimeGrid.hours { from = 8, to = 18 }
         , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) data
         ]
            ++ attributes
        )
        current
        |> Query.fromHtml


render : List (TimeGrid.Event String) -> Query.Single Msg
render events =
    renderWith settings [] (Remote.Loaded events) week


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


cls : String -> Selector
cls =
    S.class


eventButton : Selector
eventButton =
    S.all [ S.tag "button", cls "klar-time-grid__event" ]


backdrop : Selector
backdrop =
    cls "klar-time-grid__background"


column : Int -> Selector
column c =
    S.all [ cls "klar-time-grid__column", attr "data-column" (String.fromInt c) ]


tabStop : Selector
tabStop =
    S.all [ attr "role" "gridcell", S.attribute (Attr.tabindex 0) ]


position : Int -> Int -> Selector
position top size =
    attr "style" ("--klar-time-grid-top:" ++ String.fromInt top ++ ";--klar-time-grid-size:" ++ String.fromInt size)



-- DECLINED


planning : List TimeGrid.EventAttribute -> TimeGrid.Event String
planning =
    timed "e1" "Planning" monday ( 10, 0 ) monday ( 10, 30 )


declinedTests : Test
declinedTests =
    describe "declined"
        [ test "is drawn declined and says so" <|
            \_ ->
                render [ planning [ TimeGrid.declined ] ]
                    |> Query.find [ eventButton ]
                    |> Expect.all
                        [ Query.has [ cls "klar-time-grid__event--declined" ]
                        , Query.hasNot [ cls "klar-time-grid__event--cancelled" ]
                        , Query.has [ attr "aria-label" "Planning, Monday 14 December, 10:00 to 10:30, declined" ]
                        ]
        , test "in Norwegian too" <|
            \_ ->
                renderWith (Settings.withLocale Locale.nb settings) [] (Remote.Loaded [ planning [ TimeGrid.declined ] ]) week
                    |> Query.find [ eventButton ]
                    |> Query.has [ attr "aria-label" "Planning, mandag 14. desember, 10:00 til 10:30, avslått" ]
        , test "cancelled stays cancelled, not declined" <|
            \_ ->
                render [ planning [ TimeGrid.cancelled ] ]
                    |> Query.find [ eventButton ]
                    |> Expect.all
                        [ Query.has [ cls "klar-time-grid__event--cancelled" ]
                        , Query.hasNot [ cls "klar-time-grid__event--declined" ]
                        , Query.has [ attr "aria-label" "Planning, Monday 14 December, 10:00 to 10:30, cancelled" ]
                        ]
        , test "keeps the color of its calendar" <|
            \_ ->
                render [ planning [ TimeGrid.category 2, TimeGrid.declined ] ]
                    |> Query.find [ eventButton ]
                    |> Query.has [ cls "klar-time-grid__event--category-2", cls "klar-time-grid__event--declined" ]
        , test "a declined event in a month is drawn and said declined" <|
            \_ ->
                renderWith settings [] (Remote.Loaded [ planning [ TimeGrid.declined ] ]) (TimeGrid.setSpan (TimeGrid.month Time.Mon) week)
                    |> Query.find [ eventButton ]
                    |> Expect.all
                        [ Query.has [ cls "klar-time-grid__event--declined" ]
                        , Query.has [ attr "aria-label" "Planning, Monday 14 December, 10:00 to 10:30, declined" ]
                        ]
        ]



-- BACKGROUND RANGES


outOfOffice : TimeGrid.Event String
outOfOffice =
    timed "b1" "Out of office" monday ( 8, 0 ) monday ( 10, 0 ) [ TimeGrid.background ]


backgroundTests : Test
backgroundTests =
    describe "background"
        [ test "is shaded over its minutes in its column, hidden from assistive technology" <|
            \_ ->
                render [ outOfOffice ]
                    |> Query.find [ column 0 ]
                    |> Query.find [ backdrop ]
                    |> Expect.all
                        [ Query.has [ position 0 4, attr "aria-hidden" "true" ]
                        , Query.has [ S.text "Out of office" ]
                        ]
        , test "is not an event: no button, nothing to open or pick up" <|
            \_ ->
                render [ outOfOffice ]
                    |> Query.findAll [ eventButton ]
                    |> Query.count (Expect.equal 0)
        , test "the focused slot it covers says its title, and counts no event" <|
            \_ ->
                render [ outOfOffice ]
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "Monday 14 December, 08:00, Out of office, no events" ]
        , test "in Norwegian too" <|
            \_ ->
                renderWith (Settings.withLocale Locale.nb settings) [] (Remote.Loaded [ outOfOffice ]) week
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "mandag 14. desember, 08:00, Out of office, ingen hendelser" ]
        , test "an event over it is counted, and keeps the whole width of its column" <|
            \_ ->
                render [ outOfOffice, timed "e1" "Planning" monday ( 8, 0 ) monday ( 8, 30 ) [] ]
                    |> Expect.all
                        [ Query.find [ tabStop ]
                            >> Query.has [ attr "aria-label" "Monday 14 December, 08:00, Out of office, 1 event" ]
                        , Query.find [ eventButton ]
                            >> Query.has [ attr "style" "--klar-time-grid-top:0;--klar-time-grid-size:1;--klar-time-grid-x:0;--klar-time-grid-w:1" ]
                        ]
        , test "is drawn before the events of its column, so they lie over it" <|
            \_ ->
                render [ timed "e1" "Planning" monday ( 8, 0 ) monday ( 8, 30 ) [], outOfOffice ]
                    |> Query.find [ column 0 ]
                    |> Query.children []
                    |> Query.first
                    |> Query.has [ backdrop ]
        , test "over midnight it is cut into each day, and at the shown hours" <|
            \_ ->
                render [ timed "b2" "Travel" monday ( 16, 0 ) tuesday ( 9, 0 ) [ TimeGrid.background ] ]
                    |> Expect.all
                        [ Query.find [ column 0 ] >> Query.find [ backdrop ] >> Query.has [ position 16 4 ]
                        , Query.find [ column 1 ] >> Query.find [ backdrop ] >> Query.has [ position 0 2 ]
                        , Query.findAll [ backdrop ] >> Query.count (Expect.equal 2)
                        ]
        , test "an all-day range covers the whole of each of its days and is no all-day bar" <|
            \_ ->
                render [ allDay "h1" "Holiday" wednesday wednesday [ TimeGrid.background ] ]
                    |> Expect.all
                        [ Query.find [ column 2 ] >> Query.find [ backdrop ] >> Query.has [ position 0 20 ]
                        , Query.findAll [ backdrop ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ cls "klar-time-grid__event--bar" ] >> Query.count (Expect.equal 0)
                        ]
        , test "outside the shown hours it is not drawn" <|
            \_ ->
                render [ timed "b3" "Early" monday ( 5, 0 ) monday ( 7, 0 ) [ TimeGrid.background ] ]
                    |> Query.findAll [ backdrop ]
                    |> Query.count (Expect.equal 0)
        , test "takes a tone or a category as its color" <|
            \_ ->
                render
                    [ timed "b4" "Focus" monday ( 8, 0 ) monday ( 9, 0 ) [ TimeGrid.background, TimeGrid.category 5 ]
                    , timed "b5" "Leave" tuesday ( 8, 0 ) tuesday ( 9, 0 ) [ TimeGrid.background, TimeGrid.tone Warning ]
                    ]
                    |> Expect.all
                        [ Query.find [ column 0 ] >> Query.find [ backdrop ] >> Query.has [ cls "klar-time-grid__background--category-5" ]
                        , Query.find [ column 1 ] >> Query.find [ backdrop ] >> Query.has [ cls "klar-time-grid__background--warning" ]
                        ]
        , test "two ranges with one id: the first is drawn, with the duplicate warning" <|
            \_ ->
                render
                    [ outOfOffice
                    , timed "b1" "Out again" monday ( 9, 0 ) monday ( 11, 0 ) [ TimeGrid.background ]
                    ]
                    |> Expect.all
                        [ Query.findAll [ backdrop ] >> Query.count (Expect.equal 1)
                        , Query.find [ backdrop ] >> Query.has [ position 0 4 ]
                        , Query.has [ S.text "Two events have the same id: only the first is drawn." ]
                        ]
        , test "an event and a range with one id: the first is drawn, with the duplicate warning" <|
            \_ ->
                render
                    [ timed "b1" "Planning" monday ( 8, 0 ) monday ( 8, 30 ) []
                    , outOfOffice
                    ]
                    |> Expect.all
                        [ Query.findAll [ backdrop ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ eventButton ] >> Query.count (Expect.equal 1)
                        , Query.has [ S.text "Two events have the same id: only the first is drawn." ]
                        ]
        , test "ranges starting within a slot of each other write their titles once, joined" <|
            \_ ->
                render
                    [ allDay "h1" "Holiday" monday monday [ TimeGrid.background ]
                    , timed "b2" "Out of office" monday ( 8, 15 ) monday ( 10, 0 ) [ TimeGrid.background ]
                    , timed "b3" "Busy" monday ( 12, 0 ) monday ( 13, 0 ) [ TimeGrid.background ]
                    ]
                    |> Query.find [ column 0 ]
                    |> Expect.all
                        [ Query.findAll [ backdrop ] >> Query.count (Expect.equal 3)
                        , Query.findAll [ cls "klar-time-grid__background-title" ] >> Query.count (Expect.equal 2)
                        , Query.has [ S.text "Holiday, Out of office" ]
                        , Query.has [ S.text "Busy" ]
                        ]
        , test "the focused slot says every range drawn over a part of it" <|
            \_ ->
                render
                    [ allDay "h1" "Holiday" monday monday [ TimeGrid.background ]
                    , timed "b2" "Out of office" monday ( 8, 15 ) monday ( 10, 0 ) [ TimeGrid.background ]
                    ]
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "Monday 14 December, 08:00, Holiday, Out of office, no events" ]
        , test "in a read-only grid it is drawn and said the same" <|
            \_ ->
                renderWith settings [ TimeGrid.readOnly True ] (Remote.Loaded [ outOfOffice ]) week
                    |> Expect.all
                        [ Query.find [ column 0 ] >> Query.find [ backdrop ] >> Query.has [ position 0 4 ]
                        , Query.find [ tabStop ] >> Query.has [ attr "aria-label" "Monday 14 December, 08:00, Out of office, no events" ]
                        ]
        , test "a period with only background ranges says it has no events" <|
            \_ ->
                render [ outOfOffice ]
                    |> Query.find [ cls "klar-time-grid__status" ]
                    |> Query.has [ S.text "No events in this period" ]
        , test "is not drawn while the events load" <|
            \_ ->
                renderWith settings [] Remote.Loading week
                    |> Query.findAll [ backdrop ]
                    |> Query.count (Expect.equal 0)
        ]



-- RESOURCES


rooms : List { id : String, label : String }
rooms =
    [ { id = "r1", label = "Room 1" }, { id = "r2", label = "Room 2" } ]


resourceTests : Test
resourceTests =
    describe "background with resources"
        [ test "is drawn only in the column of its resource" <|
            \_ ->
                renderWith settings
                    [ TimeGrid.resources Ids.string rooms ]
                    (Remote.Loaded
                        [ timed "b1" "Busy" monday ( 8, 0 ) monday ( 9, 0 ) [ TimeGrid.background, TimeGrid.resource Ids.string "r2" ] ]
                    )
                    (TimeGrid.setSpan TimeGrid.day (TimeGrid.showDate monday week))
                    |> Expect.all
                        [ Query.find [ column 1 ] >> Query.find [ backdrop ] >> Query.has [ position 0 2 ]
                        , Query.find [ column 0 ] >> Query.findAll [ backdrop ] >> Query.count (Expect.equal 0)
                        ]
        , test "one with an unknown resource is warned about like an event" <|
            \_ ->
                renderWith settings
                    [ TimeGrid.resources Ids.string rooms ]
                    (Remote.Loaded
                        [ timed "b1" "Busy" monday ( 8, 0 ) monday ( 9, 0 ) [ TimeGrid.background, TimeGrid.resource Ids.string "r9" ] ]
                    )
                    (TimeGrid.setSpan TimeGrid.day (TimeGrid.showDate monday week))
                    |> Expect.all
                        [ Query.findAll [ backdrop ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ cls "klar-time-grid__warning" ] >> Query.count (Expect.equal 1)
                        ]
        ]



-- OTHER SPANS


otherSpanTests : Test
otherSpanTests =
    describe "background in a month"
        [ test "is not drawn, and is no chip" <|
            \_ ->
                renderWith settings [] (Remote.Loaded [ outOfOffice ]) (TimeGrid.setSpan (TimeGrid.month Time.Mon) week)
                    |> Expect.all
                        [ Query.findAll [ backdrop ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ eventButton ] >> Query.count (Expect.equal 0)
                        , Query.hasNot [ S.text "Out of office" ]
                        , Query.has [ S.text "No events this month" ]
                        ]
        ]
