module TimeGridOpenDayTest exposing (suite)

{-| `TimeGrid.onOpenDay`: without it the day headers and the month's day numbers are
plain text and Shift+Enter does nothing; with it they are buttons named "Open" and the
day (not Tab stops), a click sends the day, and Shift+Enter on the focused slot or day
sends its day. In both languages, in the hours, a split header and a month.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.TimeGrid as TimeGrid
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type Msg
    = GridMsg TimeGrid.Msg
    | OpenDay Date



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


ids : Ids String
ids =
    Ids.string


settings : Settings
settings =
    Settings.default |> Settings.withZone Time.utc


week : TimeGrid.State
week =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday


month : TimeGrid.State
month =
    TimeGrid.init "bookings" |> TimeGrid.showDate tuesday |> TimeGrid.setSpan (TimeGrid.month Time.Mon)


render : Settings -> List (TimeGrid.Attribute String Msg) -> TimeGrid.State -> Query.Single Msg
render s attributes current =
    TimeGrid.view GridMsg
        (TimeGrid.settings s
            :: TimeGrid.hours { from = 8, to = 12 }
            :: TimeGrid.remote ids (TimeGrid.visibleRange current) (Remote.Loaded [])
            :: attributes
        )
        current
        |> Query.fromHtml


role : String -> Selector
role name =
    S.attribute (Attr.attribute "role" name)


attr : String -> String -> Selector
attr name value =
    S.attribute (Attr.attribute name value)


tabStop : Selector
tabStop =
    S.attribute (Attr.tabindex 0)


shiftEnter : ( String, Encode.Value )
shiftEnter =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string "Enter" )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool True )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| The message Shift+Enter on the Tab stop among the cells sends.
-}
shiftEnterOnStop : Query.Single Msg -> Result String Msg
shiftEnterOnStop query =
    query
        |> Query.find [ role "gridcell", tabStop ]
        |> Event.simulate shiftEnter
        |> Event.toResult


suite : Test
suite =
    describe "TimeGrid.onOpenDay"
        [ withoutTests
        , hoursTests
        , splitTests
        , monthTests
        , norwegianTests
        ]



-- WITHOUT


withoutTests : Test
withoutTests =
    describe "without it"
        [ test "the day headers have no button" <|
            \_ ->
                render settings [] week
                    |> Query.findAll [ S.tag "button" ]
                    |> Query.count (Expect.equal 0)
        , test "a day header has no name of its own and its parts are drawn as before" <|
            \_ ->
                render settings [] week
                    |> Query.findAll [ role "columnheader", S.class "klar-time-grid__day" ]
                    |> Query.first
                    |> Expect.all
                        [ Query.hasNot [ S.attribute (Attr.attribute "aria-label" "Monday 14 December") ]
                        , Query.has [ S.class "klar-time-grid__day-number" ]
                        , Query.findAll [ S.class "klar-time-grid__day-open" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the month's day numbers are not buttons" <|
            \_ ->
                render settings [] month
                    |> Query.findAll [ S.tag "button" ]
                    |> Query.count (Expect.equal 0)
        , test "Shift+Enter on a slot does nothing" <|
            \_ ->
                render settings [] week
                    |> shiftEnterOnStop
                    |> Expect.err
        , test "Shift+Enter on a day of a month does nothing" <|
            \_ ->
                render settings [] month
                    |> shiftEnterOnStop
                    |> Expect.err
        , test "the help line does not speak of it" <|
            \_ ->
                render settings [] week
                    |> Query.find [ S.id "bookings-help" ]
                    |> Query.hasNot [ S.text "Shift+Enter" ]
        , test "no cell has a key shortcut" <|
            \_ ->
                render settings [] week
                    |> Query.findAll [ attr "aria-keyshortcuts" "Shift+Enter" ]
                    |> Query.count (Expect.equal 0)
        ]



-- HOURS


hoursTests : Test
hoursTests =
    describe "in the hours"
        [ test "each day header holds a button named by its text, then Open and the day" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.findAll [ role "columnheader" ]
                    |> Expect.all
                        [ Query.keep (S.tag "button") >> Query.count (Expect.equal 5)
                        , Query.keep (S.tag "button")
                            >> Query.first
                            >> Query.has
                                [ attr "aria-label" "Mo 14, Open Monday 14 December"
                                , attr "type" "button"
                                , S.class "klar-time-grid__day-open"
                                ]
                        ]
        , test "the buttons are not Tab stops" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.findAll [ S.class "klar-time-grid__day-open", S.attribute (Attr.tabindex -1) ]
                    |> Query.count (Expect.equal 5)
        , test "the Tab stops stay one among the cells" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.findAll [ tabStop ]
                    |> Query.count (Expect.equal 1)
        , test "a header keeps the day as its own name for the cells under it" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.find [ role "columnheader", attr "aria-label" "Tuesday 15 December" ]
                    |> Query.has [ S.class "klar-time-grid__day" ]
        , test "a header with a button says the day once: no hidden copy beside the button" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.find [ role "columnheader", attr "aria-label" "Tuesday 15 December" ]
                    |> Query.findAll [ S.class "klar-sr-only" ]
                    |> Query.count (Expect.equal 0)
        , test "over the resources of one day there is one button, and the resource says the day too" <|
            \_ ->
                render settings
                    [ TimeGrid.resources Ids.string [ { id = "r1", label = "Room 1" } ], TimeGrid.onOpenDay OpenDay ]
                    (TimeGrid.setSpan TimeGrid.day week)
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-time-grid__day-open" ] >> Query.count (Expect.equal 1)
                        , Query.find [ role "columnheader", attr "aria-label" "Tuesday 15 December" ] >> Query.has [ S.class "klar-time-grid__day-open" ]
                        , Query.find [ role "columnheader", S.class "klar-time-grid__resource-head" ]
                            >> Query.has [ S.text "Tuesday 15 December, ", S.text "Room 1" ]
                        ]
        , test "a click on a header sends its day" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.find [ S.tag "button", attr "aria-label" "Tu 15, Open Tuesday 15 December" ]
                    |> Event.simulate Event.click
                    |> Event.expect (OpenDay tuesday)
        , test "Shift+Enter on the focused slot sends the slot's day" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> shiftEnterOnStop
                    |> Expect.equal (Ok (OpenDay monday))
        , test "the focused slot says the key" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.find [ role "gridcell", tabStop ]
                    |> Query.has [ attr "aria-keyshortcuts" "Shift+Enter" ]
        , test "the help line says the key" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.find [ S.id "bookings-help" ]
                    |> Query.has [ S.text "Shift+Enter on a time slot opens its day." ]
        , test "a day view has its one header button" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] (TimeGrid.setSpan TimeGrid.day week)
                    |> Query.findAll [ S.class "klar-time-grid__day-open" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ attr "aria-label" "Tu 15, Open Tuesday 15 December" ]
                        ]
        ]



-- SPLIT HEADER


splitTests : Test
splitTests =
    let
        rooms =
            TimeGrid.resources Ids.string [ { id = "r1", label = "Room 1" }, { id = "r2", label = "Room 2" } ]
    in
    describe "over resources"
        [ test "the day row holds a button per day, the resource row none" <|
            \_ ->
                render settings [ rooms, TimeGrid.onOpenDay OpenDay ] week
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-time-grid__day--span" ] >> Query.keep (S.tag "button") >> Query.count (Expect.equal 5)
                        , Query.findAll [ S.class "klar-time-grid__resource-head" ] >> Query.keep (S.tag "button") >> Query.count (Expect.equal 0)
                        ]
        , test "a day's button sends that day" <|
            \_ ->
                render settings [ rooms, TimeGrid.onOpenDay OpenDay ] week
                    |> Query.find [ S.tag "button", attr "aria-label" "Mo 14, Open Monday 14 December" ]
                    |> Event.simulate Event.click
                    |> Event.expect (OpenDay monday)
        , test "a day header keeps the day as its name" <|
            \_ ->
                render settings [ rooms, TimeGrid.onOpenDay OpenDay ] week
                    |> Query.findAll [ role "columnheader", attr "aria-label" "Monday 14 December", attr "aria-colspan" "2" ]
                    |> Query.count (Expect.equal 1)
        ]



-- MONTH


monthTests : Test
monthTests =
    describe "in a month"
        [ test "each day number is a button named by its text, then Open and the day" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] month
                    |> Query.find [ role "gridcell", attr "aria-label" "Monday 14 December, no events" ]
                    |> Query.find [ S.tag "button" ]
                    |> Query.has
                        [ attr "aria-label" "14, Open Monday 14 December"
                        , S.class "klar-time-grid__month-number"
                        , S.attribute (Attr.tabindex -1)
                        , S.text "14"
                        ]
        , test "every day of the shown weeks has one" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] month
                    |> Query.findAll [ S.class "klar-time-grid__month-number--open" ]
                    |> Query.count (Expect.equal 35)
        , test "a click on a day number sends the day" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] month
                    |> Query.find [ S.tag "button", attr "aria-label" "14, Open Monday 14 December" ]
                    |> Event.simulate Event.click
                    |> Event.expect (OpenDay monday)
        , test "the focused day number takes the Tab stop of the days" <|
            \_ ->
                let
                    button =
                        render settings [ TimeGrid.onOpenDay OpenDay ] month
                            |> Query.find [ S.tag "button", attr "aria-label" "14, Open Monday 14 December" ]
                in
                case button |> Event.simulate Event.focus |> Event.toResult of
                    Ok (GridMsg m) ->
                        render settings [ TimeGrid.onOpenDay OpenDay ] (Tuple.first (TimeGrid.update m month))
                            |> Query.find [ role "gridcell", tabStop ]
                            |> Query.has [ attr "aria-label" "Monday 14 December, no events" ]

                    _ ->
                        Expect.fail "no grid message on focus"
        , test "Enter and Space on the day number are its own, not the day's" <|
            \_ ->
                let
                    keyOn key =
                        render settings [ TimeGrid.onOpenDay OpenDay ] month
                            |> Query.find [ S.tag "button", attr "aria-label" "15, Open Tuesday 15 December" ]
                            |> Event.simulate
                                (Event.custom "keydown"
                                    (Encode.object
                                        [ ( "key", Encode.string key )
                                        , ( "ctrlKey", Encode.bool False )
                                        , ( "metaKey", Encode.bool False )
                                        , ( "shiftKey", Encode.bool False )
                                        , ( "altKey", Encode.bool False )
                                        ]
                                    )
                                )
                            |> Event.toResult
                in
                Expect.all
                    [ \_ -> keyOn "Enter" |> Result.toMaybe |> Maybe.map (always ()) |> Expect.equal (Just ())
                    , \_ -> keyOn " " |> Result.toMaybe |> Maybe.map (always ()) |> Expect.equal (Just ())
                    , \_ -> keyOn "ArrowLeft" |> Expect.err
                    ]
                    ()
        , test "Shift+Enter on the focused day sends it" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] month
                    |> shiftEnterOnStop
                    |> Expect.equal (Ok (OpenDay tuesday))
        , test "the focused day says the key, and the help line too" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] month
                    |> Expect.all
                        [ Query.find [ role "gridcell", tabStop ] >> Query.has [ attr "aria-keyshortcuts" "Shift+Enter" ]
                        , Query.find [ S.id "bookings-help" ] >> Query.has [ S.text "Shift+Enter on a day opens it." ]
                        ]
        , test "the Tab stops stay one day and no button" <|
            \_ ->
                render settings [ TimeGrid.onOpenDay OpenDay ] month
                    |> Query.findAll [ tabStop ]
                    |> Query.count (Expect.equal 1)
        ]



-- NORWEGIAN


norwegianTests : Test
norwegianTests =
    let
        nb =
            Settings.withLocale Locale.nb settings
    in
    describe "in Norwegian"
        [ test "a day header's button" <|
            \_ ->
                render nb [ TimeGrid.onOpenDay OpenDay ] week
                    |> Query.findAll [ S.class "klar-time-grid__day-open" ]
                    |> Query.first
                    |> Query.has [ attr "aria-label" "ma 14, Åpne mandag 14. desember" ]
        , test "a month's day number" <|
            \_ ->
                render nb [ TimeGrid.onOpenDay OpenDay ] month
                    |> Query.findAll [ S.class "klar-time-grid__month-number--open", attr "aria-label" "14, Åpne mandag 14. desember" ]
                    |> Query.count (Expect.equal 1)
        , test "the help lines" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        render nb [ TimeGrid.onOpenDay OpenDay ] week
                            |> Query.find [ S.id "bookings-help" ]
                            |> Query.has [ S.text "Shift+Enter på en tidsluke åpner dagen." ]
                    , \_ ->
                        render nb [ TimeGrid.onOpenDay OpenDay ] month
                            |> Query.find [ S.id "bookings-help" ]
                            |> Query.has [ S.text "Shift+Enter på en dag åpner den." ]
                    ]
                    ()
        ]
