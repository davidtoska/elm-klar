module TimeGridHoursTest exposing (suite)

{-| Working hours to the minute and per resource: a slot partly outside the working
hours is shaded with a band of exactly that part (`--klar-time-grid-off-band`, a
vertical gradient, the same in a right-to-left page) and says "partly outside working
hours"; days with other hours; `TimeGrid.resourceWorkingHours` replacing
`TimeGrid.workingHours` for the resources it lists, also in the two-row header of a
week of resources; and the warning for an entry that cannot be drawn.
-}

import Expect
import Html.Attributes as Attr
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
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
    describe "Klar.TimeGrid working hours to the minute and per resource"
        [ exactTests
        , resourceTests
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


weekdays : List Time.Weekday
weekdays =
    [ Time.Mon, Time.Tue, Time.Wed, Time.Thu, Time.Fri ]


rooms : List { id : String, label : String }
rooms =
    List.map (\n -> { id = "r" ++ String.fromInt n, label = "Room " ++ String.fromInt n }) (List.range 1 3)


render : List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render attributes current =
    TimeGrid.view GridMsg
        ([ TimeGrid.settings settings
         , TimeGrid.ariaLabel "Room bookings"
         , TimeGrid.hours { from = 8, to = 18 }
         , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded [])
         ]
            ++ attributes
        )
        current
        |> Query.fromHtml


week : TimeGrid.State
week =
    TimeGrid.init "rooms" |> TimeGrid.showDate tuesday |> TimeGrid.setSpan (TimeGrid.week Time.Mon)


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


cell : Int -> Int -> Selector
cell column minute =
    S.all [ attr "role" "gridcell", attr "data-column" (String.fromInt column), attr "data-minute" (String.fromInt minute) ]


tabStop : Selector
tabStop =
    S.all [ attr "role" "gridcell", S.attribute (Attr.tabindex 0) ]


offHours : Selector
offHours =
    S.class "klar-time-grid__cell--off-hours"


offPart : Selector
offPart =
    S.class "klar-time-grid__cell--off-part"


band : String -> Selector
band stops =
    attr "style" ("--klar-time-grid-off-band:linear-gradient(to bottom, " ++ stops ++ ")")


off : String
off =
    "var(--klar-time-grid-off-bg)"



-- TO THE MINUTE


exactTests : Test
exactTests =
    let
        quarter =
            render [ TimeGrid.workingHours [ { days = weekdays, from = 8 * 60 + 15, to = 16 * 60 + 15 } ] ] week
    in
    describe "to the minute"
        [ test "the first half of the 08:00 slot is shaded, not all of it" <|
            \_ ->
                quarter
                    |> Query.find [ cell 0 480 ]
                    |> Expect.all
                        [ Query.has [ offPart, band (off ++ " 0% 50%, transparent 50% 100%") ]
                        , Query.hasNot [ offHours ]
                        ]
        , test "the second half of the 16:00 slot is shaded" <|
            \_ ->
                quarter
                    |> Query.find [ cell 0 960 ]
                    |> Query.has [ offPart, band ("transparent 0% 50%, " ++ off ++ " 50% 100%") ]
        , test "a slot all outside is shaded whole, with no band" <|
            \_ ->
                quarter
                    |> Query.find [ cell 0 990 ]
                    |> Expect.all [ Query.has [ offHours ], Query.hasNot [ offPart ] ]
        , test "a slot all inside is not shaded" <|
            \_ ->
                quarter
                    |> Query.find [ cell 0 510 ]
                    |> Expect.all [ Query.hasNot [ offHours ], Query.hasNot [ offPart ] ]
        , test "two short stretches in one hour slot: a band for each part outside" <|
            \_ ->
                render
                    [ TimeGrid.slotMinutes 60
                    , TimeGrid.workingHours
                        [ { days = weekdays, from = 9 * 60 + 15, to = 9 * 60 + 30 }
                        , { days = weekdays, from = 9 * 60 + 45, to = 12 * 60 }
                        ]
                    ]
                    week
                    |> Query.find [ cell 0 540 ]
                    |> Query.has [ offPart, band (off ++ " 0% 25%, transparent 25% 50%, " ++ off ++ " 50% 75%, transparent 75% 100%") ]
        , test "entries that overlap shade nothing twice" <|
            \_ ->
                render
                    [ TimeGrid.workingHours
                        [ { days = weekdays, from = 8 * 60, to = 9 * 60 + 10 }
                        , { days = weekdays, from = 9 * 60, to = 12 * 60 }
                        ]
                    ]
                    week
                    |> Query.find [ cell 0 540 ]
                    |> Expect.all [ Query.hasNot [ offPart ], Query.hasNot [ offHours ] ]
        , test "a day with other hours has its own bands" <|
            \_ ->
                render
                    [ TimeGrid.workingHours
                        [ { days = weekdays, from = 8 * 60, to = 16 * 60 }
                        , { days = [ Time.Sat ], from = 9 * 60 + 15, to = 12 * 60 }
                        ]
                    ]
                    week
                    |> Expect.all
                        [ Query.find [ cell 0 540 ] >> Query.hasNot [ offPart ]
                        , Query.find [ cell 5 540 ] >> Query.has [ offPart, band (off ++ " 0% 50%, transparent 50% 100%") ]
                        , Query.find [ cell 5 480 ] >> Query.has [ offHours ]
                        , Query.find [ cell 6 600 ] >> Query.has [ offHours ]
                        ]
        , test "the focused slot says it is partly outside working hours" <|
            \_ ->
                quarter
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "Monday 14 December, 08:00, no events, partly outside working hours" ]
        , test "in Norwegian too" <|
            \_ ->
                render
                    [ TimeGrid.settings (Settings.withLocale Locale.nb settings)
                    , TimeGrid.workingHours [ { days = weekdays, from = 8 * 60 + 15, to = 16 * 60 + 15 } ]
                    ]
                    week
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "mandag 14. desember, 08:00, ingen hendelser, delvis utenfor arbeidstid" ]
        ]



-- PER RESOURCE


resourceTests : Test
resourceTests =
    let
        own =
            render
                [ TimeGrid.resources Ids.string rooms
                , TimeGrid.workingHours [ { days = weekdays, from = 9 * 60, to = 17 * 60 } ]
                , TimeGrid.resourceWorkingHours Ids.string
                    [ { id = "r2", workingHours = [ { days = weekdays, from = 8 * 60, to = 12 * 60 + 15 } ] }
                    , { id = "r3", workingHours = [] }
                    ]
                ]
                week
    in
    describe "per resource, in the two-row header of a week"
        [ test "a resource not listed keeps the working hours of all" <|
            \_ ->
                own
                    |> Expect.all
                        [ Query.find [ cell 0 480 ] >> Query.has [ offHours ]
                        , Query.find [ cell 0 540 ] >> Query.hasNot [ offHours ]
                        ]
        , test "a listed resource uses its own hours instead" <|
            \_ ->
                own
                    |> Expect.all
                        [ Query.find [ cell 1 480 ] >> Query.hasNot [ offHours ]
                        , Query.find [ cell 1 720 ] >> Query.has [ offPart, band ("transparent 0% 50%, " ++ off ++ " 50% 100%") ]
                        , Query.find [ cell 1 900 ] >> Query.has [ offHours ]
                        ]
        , test "the same on every day shown: Tuesday's columns too" <|
            \_ ->
                -- Tuesday is columns 3 to 5
                own
                    |> Expect.all
                        [ Query.find [ cell 3 480 ] >> Query.has [ offHours ]
                        , Query.find [ cell 4 480 ] >> Query.hasNot [ offHours ]
                        ]
        , test "a resource listed with no entries is off all week" <|
            \_ ->
                own
                    |> Expect.all
                        [ Query.find [ cell 2 600 ] >> Query.has [ offHours ]
                        , Query.find [ cell 5 600 ] >> Query.has [ offHours ]
                        ]
        , test "without working hours for all, only the listed resources are shaded" <|
            \_ ->
                render
                    [ TimeGrid.resources Ids.string rooms
                    , TimeGrid.resourceWorkingHours Ids.string
                        [ { id = "r2", workingHours = [ { days = weekdays, from = 9 * 60, to = 12 * 60 } ] } ]
                    ]
                    week
                    |> Expect.all
                        [ Query.find [ cell 0 480 ] >> Query.hasNot [ offHours ]
                        , Query.find [ cell 1 480 ] >> Query.has [ offHours ]
                        , Query.find [ cell 2 480 ] >> Query.hasNot [ offHours ]
                        ]
        , test "the focused slot of a resource says its own hours" <|
            \_ ->
                render
                    [ TimeGrid.resources Ids.string rooms
                    , TimeGrid.resourceWorkingHours Ids.string
                        [ { id = "r1", workingHours = [ { days = weekdays, from = 9 * 60, to = 12 * 60 } ] } ]
                    ]
                    week
                    |> Query.find [ tabStop ]
                    |> Query.has [ attr "aria-label" "Monday 14 December, Room 1, 08:00, no events, outside working hours" ]
        , test "an entry of a resource that cannot be drawn is warned about" <|
            \_ ->
                render
                    [ TimeGrid.resources Ids.string rooms
                    , TimeGrid.resourceWorkingHours Ids.string
                        [ { id = "r1", workingHours = [ { days = weekdays, from = 12 * 60, to = 9 * 60 } ] } ]
                    ]
                    week
                    |> Query.find [ S.class "klar-time-grid__warning" ]
                    |> Query.has [ S.text "TimeGrid.resourceWorkingHours takes minutes of the day" ]
        , test "a resource that is not among the resources is warned about" <|
            \_ ->
                render
                    [ TimeGrid.resources Ids.string rooms
                    , TimeGrid.resourceWorkingHours Ids.string [ { id = "r9", workingHours = [] } ]
                    ]
                    week
                    |> Expect.all
                        [ Query.find [ S.class "klar-time-grid__warning" ]
                            >> Query.has [ S.text "TimeGrid.resourceWorkingHours names a resource that is not in TimeGrid.resources" ]
                        , Query.findAll [ offHours ] >> Query.count (Expect.equal 0)
                        ]
        , test "a resource listed twice is warned about, and the first is used" <|
            \_ ->
                render
                    [ TimeGrid.resources Ids.string rooms
                    , TimeGrid.resourceWorkingHours Ids.string
                        [ { id = "r1", workingHours = [] }
                        , { id = "r1", workingHours = [ { days = weekdays, from = 8 * 60, to = 18 * 60 } ] }
                        ]
                    ]
                    week
                    |> Expect.all
                        [ Query.find [ S.class "klar-time-grid__warning" ]
                            >> Query.has [ S.text "TimeGrid.resourceWorkingHours names a resource more than once" ]
                        , Query.find [ cell 0 600 ] >> Query.has [ offHours ]
                        ]
        , test "today's column: the band of a partial slot is a variable that today's cells set" <|
            \_ ->
                -- the shade comes from --klar-time-grid-off-bg, which .klar-time-grid__cell--today
                -- sets to today's mix, so whole and partial slots of today match
                render
                    [ TimeGrid.settings (Settings.withNow (Time.millisToPosix ((Date.toEpochDay tuesday * 24 + 10) * 3600000)) settings)
                    , TimeGrid.workingHours [ { days = weekdays, from = 8 * 60 + 15, to = 16 * 60 } ]
                    ]
                    week
                    |> Query.find [ cell 1 480 ]
                    |> Query.has [ S.class "klar-time-grid__cell--today", offPart, band (off ++ " 0% 50%, transparent 50% 100%") ]
        , test "hours taken for minutes are drawn with a warning that says the unit" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render [ TimeGrid.workingHours [ { days = weekdays, from = 8, to = 16 } ] ] week
                            |> Query.find [ S.class "klar-time-grid__warning" ]
                            |> Query.has [ S.text "TimeGrid.workingHours takes minutes: 8 * 60 is 08:00." ]
                    , \_ ->
                        render
                            [ TimeGrid.resources Ids.string rooms
                            , TimeGrid.resourceWorkingHours Ids.string [ { id = "r1", workingHours = [ { days = weekdays, from = 0, to = 24 } ] } ]
                            ]
                            week
                            |> Query.find [ S.class "klar-time-grid__warning" ]
                            |> Query.has [ S.text "TimeGrid.resourceWorkingHours takes minutes: 8 * 60 is 08:00." ]
                    , \_ ->
                        render [ TimeGrid.workingHours [ { days = weekdays, from = 0, to = 30 }, { days = weekdays, from = 480, to = 500 } ] ] week
                            |> Query.findAll [ S.class "klar-time-grid__warning" ]
                            |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "without resources the resource hours are not used" <|
            \_ ->
                render
                    [ TimeGrid.resourceWorkingHours Ids.string
                        [ { id = "r1", workingHours = [] } ]
                    ]
                    week
                    |> Query.findAll [ offHours ]
                    |> Query.count (Expect.equal 0)
        ]
