module TimeGridColorTest exposing (suite)

{-| `TimeGrid.color`: an event filled with a `Klar.Color` of the application, its ink
black or white by WCAG contrast (`Klar.TimeGrid.Ink`), the last of `tone`,
`category` and `color` winning, in the hours, the all-day row, a month and a
background range.
-}

import Expect
import Html.Attributes as Attr
import Klar.Color as Color exposing (Color)
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme exposing (Tone(..))
import Klar.TimeGrid as TimeGrid
import Klar.TimeGrid.Ink as Ink
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S
import Time


type Msg
    = GridMsg TimeGrid.Msg


suite : Test
suite =
    describe "Klar.TimeGrid.color"
        [ inkTests
        , viewTests
        , categoryTests
        ]


{-| `TimeGrid.category` counts 1 to 8 as the slots of `Klar.Chart` do: class
`category-n` is drawn with `--klar-chart-n`, a number outside goes round as a
slot does (`Chart.Colors`: `modBy 8 (slot - 1)`), so 0 is 8.
-}
categoryTests : Test
categoryTests =
    let
        classOf n =
            eventIn week "t1" [ TimeGrid.category n ]
    in
    describe "the categories count as the chart slots"
        [ test "1 to 8 are their own class" <|
            \_ ->
                Expect.all
                    (List.map (\n -> \_ -> classOf n |> Query.has [ S.class ("klar-time-grid__event--category-" ++ String.fromInt n) ]) (List.range 1 8))
                    ()
        , test "0 goes round to 8, as a chart slot does" <|
            \_ -> classOf 0 |> Query.has [ S.class "klar-time-grid__event--category-8" ]
        , test "9 goes round to 1" <|
            \_ -> classOf 9 |> Query.has [ S.class "klar-time-grid__event--category-1" ]
        , test "16 is 8" <|
            \_ -> classOf 16 |> Query.has [ S.class "klar-time-grid__event--category-8" ]
        , test "-1 goes round to 7, as a chart slot does" <|
            \_ -> classOf -1 |> Query.has [ S.class "klar-time-grid__event--category-7" ]
        ]


inkTests : Test
inkTests =
    describe "the ink"
        [ test "black on white" <|
            \_ -> Ink.darkText (Color.rgb 255 255 255) |> Expect.equal True
        , test "white on black" <|
            \_ -> Ink.darkText (Color.rgb 0 0 0) |> Expect.equal False
        , test "black on a yellow" <|
            \_ -> Ink.darkText (Color.rgb 0xF6 0xBF 0x26) |> Expect.equal True
        , test "white on a navy" <|
            \_ -> Ink.darkText (Color.rgb 0x1E 0x3A 0x8A) |> Expect.equal False
        , test "white on a strong red" <|
            \_ -> Ink.darkText (Color.rgb 0xB0 0x1E 0x1E) |> Expect.equal False
        , test "every gray reads at 4.5:1 or more" <|
            \_ ->
                List.range 0 255
                    |> List.map (\v -> Ink.contrast (Color.rgb v v v))
                    |> List.minimum
                    |> Maybe.withDefault 0
                    |> Expect.atLeast 4.5
        , test "every color of a coarse cube reads at 4.5:1 or more" <|
            \_ ->
                let
                    steps =
                        List.map (\i -> i * 17) (List.range 0 15)
                in
                steps
                    |> List.concatMap (\r -> List.concatMap (\g -> List.map (\b -> Ink.contrast (Color.rgb r g b)) steps) steps)
                    |> List.minimum
                    |> Maybe.withDefault 0
                    |> Expect.atLeast 4.5
        , test "the vars: the fill and the ink" <|
            \_ ->
                Ink.eventVars (Just navy)
                    |> Expect.equal [ ( "--klar-time-grid-event-color", "#1e3a8a" ), ( "--klar-time-grid-event-ink", "#ffffff" ) ]
        , test "no color, no vars" <|
            \_ -> Ink.eventVars Nothing |> Expect.equal []
        ]


viewTests : Test
viewTests =
    describe "the view"
        [ test "a timed event is marked and carries its fill and ink" <|
            \_ ->
                eventIn week "t1" [ TimeGrid.color navy ]
                    |> Query.has
                        [ S.class "klar-time-grid__event--color"
                        , S.attribute (Attr.attribute "style" "--klar-time-grid-top:4;--klar-time-grid-size:2;--klar-time-grid-x:0;--klar-time-grid-w:1;--klar-time-grid-event-color:#1e3a8a;--klar-time-grid-event-ink:#ffffff")
                        ]
        , test "an all-day bar too" <|
            \_ ->
                renderWith week [ TimeGrid.event "a1" { title = "Audit", when = TimeGrid.AllDay { from = tuesday, to = tuesday } } [ TimeGrid.color yellow ] ]
                    |> Query.find [ S.id "g-event-a1" ]
                    |> Query.has [ S.class "klar-time-grid__event--color", S.attribute (Attr.attribute "style" "grid-column:2 / 3;grid-row:1;--klar-time-grid-event-color:#f6bf26;--klar-time-grid-event-ink:#000000") ]
        , test "color after tone wins" <|
            \_ ->
                eventIn week "t1" [ TimeGrid.tone Danger, TimeGrid.color navy ]
                    |> Expect.all
                        [ Query.has [ S.class "klar-time-grid__event--color" ]
                        , Query.hasNot [ S.class "klar-time-grid__event--danger" ]
                        ]
        , test "category after color wins" <|
            \_ ->
                eventIn week "t1" [ TimeGrid.color navy, TimeGrid.category 3 ]
                    |> Expect.all
                        [ Query.hasNot [ S.class "klar-time-grid__event--color" ]
                        , Query.has [ S.class "klar-time-grid__event--category-3" ]
                        , Query.hasNot [ S.attribute (Attr.attribute "style" "--klar-time-grid-top:4;--klar-time-grid-size:2;--klar-time-grid-x:0;--klar-time-grid-w:1;--klar-time-grid-event-color:#1e3a8a;--klar-time-grid-event-ink:#ffffff") ]
                        ]
        , test "tone after color wins" <|
            \_ ->
                eventIn week "t1" [ TimeGrid.color navy, TimeGrid.tone Success ]
                    |> Query.has [ S.class "klar-time-grid__event--success" ]
        , test "in a month, a bar and a chip carry it" <|
            \_ ->
                eventIn (TimeGrid.setSpan (TimeGrid.month Time.Mon) week) "t1" [ TimeGrid.color navy ]
                    |> Query.has [ S.class "klar-time-grid__event--color", S.class "klar-time-grid__event--chip" ]
        , test "a background range takes it as its tint" <|
            \_ ->
                renderWith week [ TimeGrid.event "b1" { title = "Busy", when = TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 11 0 } } [ TimeGrid.background, TimeGrid.color navy ] ]
                    |> Query.find [ S.attribute (Attr.attribute "data-background" "b1") ]
                    |> Query.has [ S.class "klar-time-grid__background--color", S.attribute (Attr.attribute "style" "--klar-time-grid-top:4;--klar-time-grid-size:2;--klar-time-grid-background-color:#1e3a8a") ]
        ]



-- FIXTURES


navy : Color
navy =
    Color.rgb 0x1E 0x3A 0x8A


yellow : Color
yellow =
    Color.rgb 0xF6 0xBF 0x26


date : Int -> Int -> Int -> Date
date y m d =
    Date.fromParts y m d |> Maybe.withDefault (Date.fromEpochDay 0)


utc : Date -> Int -> Int -> Time.Posix
utc day hour minute =
    Time.millisToPosix (Date.toEpochDay day * 86400000 + (hour * 60 + minute) * 60000)


tuesday : Date
tuesday =
    date 2026 12 15


week : TimeGrid.State
week =
    TimeGrid.init "g" |> TimeGrid.showDate tuesday


renderWith : TimeGrid.State -> List (TimeGrid.Event String) -> Query.Single Msg
renderWith current list =
    TimeGrid.view GridMsg
        [ TimeGrid.settings (Settings.default |> Settings.withZone Time.utc)
        , TimeGrid.hours { from = 8, to = 14 }
        , TimeGrid.remote Ids.string (TimeGrid.visibleRange current) (Remote.Loaded list)
        ]
        current
        |> Query.fromHtml


eventIn : TimeGrid.State -> String -> List TimeGrid.EventAttribute -> Query.Single Msg
eventIn current key attributes =
    renderWith current [ TimeGrid.event key { title = "Delivery", when = TimeGrid.Timed { start = utc tuesday 10 0, end = utc tuesday 11 0 } } attributes ]
        |> Query.find [ S.id ("g-event-" ++ key) ]
