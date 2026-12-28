module TimeGridSplitTest exposing (suite)

{-| A week of resources (a header of days over resources, aria-colspan and
aria-colindex, the hours and the header sticky while the body scrolls sideways) and
the working hours (`TimeGrid.workingHours`: the slots outside them shaded and said).
-}

import Expect
import Html.Attributes as Attr
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Internal.Css.TimeGrid as Css
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg


suite : Test
suite =
    describe "Klar.TimeGrid split header and working hours"
        [ splitTests
        , stickyTests
        , workingTests
        ]



-- FIXTURES


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


tuesday : Date
tuesday =
    date 2026 12 15


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


rooms : List { id : String, label : String }
rooms =
    List.map (\n -> { id = "r" ++ String.fromInt n, label = "Room " ++ String.fromInt n }) (List.range 1 5)


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg
        ([ TimeGrid.settings settings
         , TimeGrid.ariaLabel "Room bookings"
         , TimeGrid.hours { from = 8, to = 14 }
         , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded [])
         ]
            ++ attributes
        )
        current
        |> Query.fromHtml


week : TimeGrid.State
week =
    TimeGrid.init "rooms" |> TimeGrid.showDate tuesday |> TimeGrid.setSpan (TimeGrid.week Time.Mon)


oneDay : TimeGrid.State
oneDay =
    TimeGrid.init "rooms" |> TimeGrid.showDate tuesday |> TimeGrid.setSpan TimeGrid.day


cls : String -> Selector
cls =
    S.class


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


grid : Query.Single Msg -> Query.Single Msg
grid =
    Query.find [ attr "role" "grid" ]


tabStop : Selector
tabStop =
    S.all [ attr "role" "gridcell", S.attribute (Attr.tabindex 0) ]


cell : Int -> Int -> Selector
cell column minute =
    S.all [ attr "data-column" (String.fromInt column), attr "data-minute" (String.fromInt minute) ]



-- SPLIT HEADER


splitTests : Test
splitTests =
    let
        split =
            render [ TimeGrid.resources Ids.string rooms ] week
    in
    describe "a week of five resources"
        [ test "the root says the header is split" <|
            \_ ->
                split |> Query.has [ cls "klar-time-grid--split-head" ]
        , test "the header is a rowgroup of two rows" <|
            \_ ->
                split
                    |> grid
                    |> Query.find [ attr "role" "rowgroup" ]
                    |> Query.findAll [ attr "role" "row" ]
                    |> Query.count (Expect.equal 2)
        , test "the row count holds both header rows; the column count every resource of every day" <|
            \_ ->
                -- two header rows, the all-day row and 12 half hours from 08:00 to 14:00
                split
                    |> grid
                    |> Query.has [ attr "aria-rowcount" "15", attr "aria-colcount" "36" ]
        , test "the corner spans both rows" <|
            \_ ->
                split
                    |> Query.find [ cls "klar-time-grid__corner" ]
                    |> Query.has [ attr "aria-rowspan" "2", attr "aria-colindex" "1" ]
        , test "a day spans its five resources" <|
            \_ ->
                split
                    |> Query.findAll [ cls "klar-time-grid__day--span" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 7)
                        , Query.each (Query.has [ attr "aria-colspan" "5", attr "role" "columnheader" ])
                        , Query.index 1 >> Query.has [ attr "aria-colindex" "7", S.text "Tuesday 15 December" ]
                        , Query.index 6 >> Query.has [ attr "aria-colindex" "32" ]
                        ]
        , test "a resource header per column, numbered from 2" <|
            \_ ->
                split
                    |> Query.findAll [ cls "klar-time-grid__resource-head" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 35)
                        , Query.first >> Query.has [ attr "aria-colindex" "2", S.text "Room 1" ]
                        , Query.index 34 >> Query.has [ attr "aria-colindex" "36", S.text "Room 5" ]
                        , Query.index 5 >> Query.has [ cls "klar-time-grid__resource-head--day-start" ]
                        , Query.index 5 >> Query.has [ S.text "Tuesday 15 December, " ]
                        ]
        , test "today is the current date in the day row" <|
            \_ ->
                TimeGrid.view GridMsg
                    [ TimeGrid.settings (Settings.withNow (Time.millisToPosix (Date.toEpochDay tuesday * 86400000 + 10 * 3600000)) settings)
                    , TimeGrid.resources Ids.string rooms
                    ]
                    week
                    |> Query.fromHtml
                    |> Query.findAll [ attr "aria-current" "date" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ cls "klar-time-grid__day--span" ]
                        ]
        , test "the first slot of each later day is marked as a day start" <|
            \_ ->
                split
                    |> Expect.all
                        [ Query.find [ cell 5 480 ] >> Query.has [ cls "klar-time-grid__cell--day-start" ]
                        , Query.find [ cell 4 480 ] >> Query.hasNot [ cls "klar-time-grid__cell--day-start" ]
                        , Query.find [ cell 0 480 ] >> Query.hasNot [ cls "klar-time-grid__cell--day-start" ]
                        ]
        , test "a day of resources says its date once, over them all, and in each resource's own name" <|
            \_ ->
                render [ TimeGrid.resources Ids.string rooms ] oneDay
                    |> Expect.all
                        [ Query.has [ cls "klar-time-grid--split-head" ]
                        , grid >> Query.findAll [ attr "role" "rowgroup" ] >> Query.count (Expect.equal 1)
                        , grid >> Query.has [ attr "aria-rowcount" "15", attr "aria-colcount" "6" ]
                        , Query.findAll [ cls "klar-time-grid__day-number" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ cls "klar-time-grid__day--span" ]
                            >> Expect.all
                                [ Query.count (Expect.equal 1)
                                , Query.first >> Query.has [ attr "aria-colspan" "5", cls "klar-time-grid__day--once", S.text "Tuesday 15 December" ]
                                ]
                        , Query.findAll [ cls "klar-time-grid__resource-head" ]
                            >> Expect.all
                                [ Query.count (Expect.equal 5)
                                , Query.each (Query.has [ S.text "Tuesday 15 December, " ])
                                , Query.index 4 >> Query.has [ S.text "Room 5" ]
                                ]
                        ]
        , test "a week without resources keeps the one header row" <|
            \_ ->
                render [] week
                    |> Expect.all
                        [ Query.hasNot [ cls "klar-time-grid--split-head" ]
                        , Query.findAll [ cls "klar-time-grid__day--span" ] >> Query.count (Expect.equal 0)
                        ]
        ]



-- STICKY


stickyTests : Test
stickyTests =
    describe "sticky header and hours"
        [ test "the hours of the gutter stick to the start" <|
            \_ ->
                Css.css
                    |> String.contains ".klar-time-grid__time{position: sticky;inset-inline-start: 0;z-index: var(--klar-z-sticky)"
                    |> Expect.equal True
        , test "the corner sticks to the start" <|
            \_ ->
                Css.css
                    |> String.contains ".klar-time-grid__corner{position: sticky;inset-inline-start: 0"
                    |> Expect.equal True
        , test "the header sticks to the top, over the hours" <|
            \_ ->
                Css.css
                    |> String.contains ".klar-time-grid__head{position: sticky;inset-block-start: 0;z-index: calc(var(--klar-z-sticky) + 1)"
                    |> Expect.equal True
        , test "focus scrolls clear of the sticky parts" <|
            \_ ->
                Css.css
                    |> String.contains "scroll-padding-inline-start: var(--klar-time-grid-gutter-w)"
                    |> Expect.equal True
        ]



-- WORKING HOURS


weekdays : List Time.Weekday
weekdays =
    [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ]


workingTests : Test
workingTests =
    let
        shaded =
            render [ TimeGrid.workingHours [ { days = weekdays, from = 9 * 60, to = 13 * 60 } ] ] week

        offHours =
            cls "klar-time-grid__cell--off-hours"
    in
    describe "working hours"
        [ test "a slot before the start is shaded" <|
            \_ -> shaded |> Query.find [ cell 0 510 ] |> Query.has [ offHours ]
        , test "the slot at the start is not" <|
            \_ -> shaded |> Query.find [ cell 0 540 ] |> Query.hasNot [ offHours ]
        , test "the last slot before the end is not" <|
            \_ -> shaded |> Query.find [ cell 4 750 ] |> Query.hasNot [ offHours ]
        , test "the slot at the end is shaded" <|
            \_ -> shaded |> Query.find [ cell 4 780 ] |> Query.has [ offHours ]
        , test "a weekday in no entry is shaded all day" <|
            \_ -> shaded |> Query.find [ cell 5 600 ] |> Query.has [ offHours ]
        , test "entries add up: a lunch break and a Saturday" <|
            \_ ->
                render
                    [ TimeGrid.workingHours
                        [ { days = weekdays, from = 8 * 60, to = 11 * 60 }
                        , { days = weekdays, from = 12 * 60, to = 14 * 60 }
                        , { days = [ Time.Sat ], from = 10 * 60, to = 12 * 60 }
                        ]
                    ]
                    week
                    |> Expect.all
                        [ Query.find [ cell 1 630 ] >> Query.hasNot [ offHours ]
                        , Query.find [ cell 1 660 ] >> Query.has [ offHours ]
                        , Query.find [ cell 1 720 ] >> Query.hasNot [ offHours ]
                        , Query.find [ cell 5 600 ] >> Query.hasNot [ offHours ]
                        , Query.find [ cell 6 600 ] >> Query.has [ offHours ]
                        ]
        , test "without working hours nothing is shaded" <|
            \_ -> render [] week |> Query.findAll [ offHours ] |> Query.count (Expect.equal 0)
        , test "the same hours for every resource" <|
            \_ ->
                render [ TimeGrid.resources Ids.string rooms, TimeGrid.workingHours [ { days = weekdays, from = 9 * 60, to = 13 * 60 } ] ] week
                    |> Expect.all
                        [ Query.find [ cell 3 510 ] >> Query.has [ offHours ]
                        , Query.find [ cell 3 540 ] >> Query.hasNot [ offHours ]
                        ]
        , test "the focused slot says it is outside working hours" <|
            \_ ->
                -- the Tab stop is at 08:00 of the first day, before the start at 09:00
                shaded
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "Monday 14 December, 08:00, no events, outside working hours" ]
        , test "in Norwegian too" <|
            \_ ->
                TimeGrid.view GridMsg
                    [ TimeGrid.settings (Settings.withLocale Locale.nb settings)
                    , TimeGrid.hours { from = 8, to = 14 }
                    , TimeGrid.workingHours [ { days = weekdays, from = 9 * 60, to = 13 * 60 } ]
                    ]
                    week
                    |> Query.fromHtml
                    |> Query.find [ tabStop ]
                    |> Query.has [ S.attribute (Attr.attribute "aria-label" "mandag 14. desember, 08:00, ingen hendelser, utenfor arbeidstid") ]
        , test "a slot inside working hours says nothing more" <|
            \_ ->
                render [ TimeGrid.workingHours [ { days = weekdays, from = 8 * 60, to = 13 * 60 } ] ] week
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "Monday 14 December, 08:00, no events" ]
        , test "an entry that is not minutes of a day is left out with a warning" <|
            \_ ->
                render [ TimeGrid.workingHours [ { days = weekdays, from = 13 * 60, to = 9 * 60 } ] ] week
                    |> Expect.all
                        [ Query.find [ cls "klar-time-grid__warning" ] >> Query.has [ S.text "TimeGrid.workingHours takes minutes of the day" ]
                        , Query.findAll [ offHours ] >> Query.count (Expect.equal 0)
                        ]
        ]
