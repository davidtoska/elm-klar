module ChartAnnotationTest exposing (suite)

{-| `Chart.annotations`: upright markers at a category or a moment, drawn in the
plot, said in the trend note and in the tooltip of the nearest category.
-}

import Expect
import Html.Attributes as Attr
import Klar.Chart as Chart
import Klar.Chart.Annotations as Annotations
import Klar.Chart.Config as Config
import Klar.Chart.Data as Data
import Klar.Chart.Preparation as Preparation
import Klar.Chart.Types exposing (Attribute)
import Klar.Date as Date
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


days : List String
days =
    [ "Mon", "Tue", "Wed" ]


orders : List Chart.Series
orders =
    [ Chart.series "Orders" [ 10, 40, 100 ] ]


marker : Query.Single msg -> Query.Single msg
marker =
    Query.find [ Selector.class "klar-chart__annotation" ]


markers : Query.Single msg -> Query.Multiple msg
markers =
    Query.findAll [ Selector.class "klar-chart__annotation" ]


at : String -> Selector.Selector
at style =
    Selector.attribute (Attr.attribute "style" style)


note : Query.Single msg -> Query.Single msg
note =
    Query.find [ Selector.tag "p", Selector.class "klar-sr-only" ]


seconds : Int -> Time.Posix
seconds s =
    Time.millisToPosix (s * 1000)


march : List Date.Date
march =
    List.filterMap identity [ Date.fromParts 2026 3 1, Date.fromParts 2026 3 2, Date.fromParts 2026 3 3 ]


{-| Noon (UTC) of 2 March 2026.
-}
noonOfMarch2 : Time.Posix
noonOfMarch2 =
    case Date.fromParts 2026 3 2 of
        Just day ->
            Time.millisToPosix (Date.toEpochDay day * 86400000 + 43200000)

        Nothing ->
            Time.millisToPosix 0


suite : Test
suite =
    describe "Klar.Chart.annotations"
        [ describe "at a category"
            [ test "a line chart draws it in the middle of the category's slot, with its label, hidden from screen readers" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.annotations [ Chart.annotationOn "Tue" "Price change" ] ] orders
                        |> Query.fromHtml
                        |> Expect.all
                            [ marker >> Query.has [ at "left:50%" ]
                            , marker >> Query.find [ Selector.class "klar-chart__annotation-label" ] >> Query.has [ Selector.text "Price change" ]
                            , Query.find [ Selector.class "klar-chart__annotations" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                            ]
            , test "the trend note says it in words" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.annotations [ Chart.annotationOn "Tue" "Price change" ] ] orders
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Annotation: Price change, at Tue." ]
            , test "in Norwegian" <|
                \_ ->
                    Chart.line
                        [ Chart.categories days
                        , Chart.settings (Settings.default |> Settings.withLocale Locale.nb)
                        , Chart.annotations [ Chart.annotationOn "Tue" "Prisendring" ]
                        ]
                        orders
                        |> Query.fromHtml
                        |> note
                        |> Query.has [ Selector.text "Merknad: Prisendring, ved Tue." ]
            , test "without a label it is named by its place, and drawn without a label" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.annotations [ Chart.annotationOn "Wed" "" ] ] orders
                        |> Query.fromHtml
                        |> Expect.all
                            [ note >> Query.has [ Selector.text "Annotation at Wed." ]
                            , marker >> Query.findAll [ Selector.class "klar-chart__annotation-label" ] >> Query.count (Expect.equal 0)
                            ]
            , test "the keyboard tooltip of the category carries it" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.annotations [ Chart.annotationOn "Tue" "Price change" ] ] orders
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.attribute (Attr.attribute "data-keytip" "Tue\nOrders: 40\nAnnotation: Price change") ]
                        |> Query.count (Expect.equal 1)
            , test "a name that is not a category is left out everywhere" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.annotations [ Chart.annotationOn "Sun" "Price change" ] ] orders
                        |> Query.fromHtml
                        |> Expect.all
                            [ markers >> Query.count (Expect.equal 0)
                            , Query.findAll [ Selector.text "Price change" ] >> Query.count (Expect.equal 0)
                            ]
            , test "a moment on a chart with categories is left out" <|
                \_ ->
                    Chart.line [ Chart.categories days, Chart.annotations [ Chart.annotationAt (seconds 0) "Deploy" ] ] orders
                        |> Query.fromHtml
                        |> markers
                        |> Query.count (Expect.equal 0)
            , test "a bar chart draws it" <|
                \_ ->
                    Chart.bar [ Chart.categories days, Chart.annotations [ Chart.annotationOn "Mon" "Launch" ] ] orders
                        |> Query.fromHtml
                        |> marker
                        |> Query.has [ at "left:16.67%" ]
            , test "a horizontal bar chart draws none but says it" <|
                \_ ->
                    Chart.bar [ Chart.categories days, Chart.horizontal, Chart.annotations [ Chart.annotationOn "Mon" "Launch" ] ] orders
                        |> Query.fromHtml
                        |> Expect.all
                            [ markers >> Query.count (Expect.equal 0)
                            , note >> Query.has [ Selector.text "Annotation: Launch, at Mon." ]
                            ]
            , test "a combo chart draws it" <|
                \_ ->
                    Chart.combo [ Chart.categories days, Chart.annotations [ Chart.annotationOn "Wed" "Launch" ] ]
                        [ Chart.series "Orders" [ 10, 40, 100 ] |> Chart.asBars ]
                        |> Query.fromHtml
                        |> marker
                        |> Query.has [ at "left:83.33%", Selector.class "klar-chart__annotation--flip" ]
            , test "the last annotations given win" <|
                \_ ->
                    Chart.line
                        [ Chart.categories days
                        , Chart.annotations [ Chart.annotationOn "Mon" "A" ]
                        , Chart.annotations [ Chart.annotationOn "Tue" "B", Chart.annotationOn "Wed" "C" ]
                        ]
                        orders
                        |> Query.fromHtml
                        |> markers
                        |> Query.count (Expect.equal 2)
            , test "two close labels: the second goes one row down" <|
                \_ ->
                    Chart.line
                        [ Chart.categories (List.map String.fromInt (List.range 1 20))
                        , Chart.annotations [ Chart.annotationOn "3" "A", Chart.annotationOn "4" "B" ]
                        ]
                        [ Chart.series "Orders" (List.repeat 20 1) ]
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.class "klar-chart__annotation--low" ]
                        |> Query.count (Expect.equal 1)
            ]
        , describe "at a moment"
            [ test "on a times axis it sits between samples, linear in time" <|
                \_ ->
                    -- samples at 0, 300 and 600 s: the plot spans 900 s with half a step
                    -- at each end, so 150 s is at (150 + 150) / 900 of the width
                    placeAt [ Config.times [ seconds 0, seconds 300, seconds 600 ] ] 3 (seconds 150)
                        |> Maybe.map (\x -> Expect.within (Expect.Absolute 0.01) 33.333 x)
                        |> Maybe.withDefault (Expect.fail "not placed")
            , test "on a times axis the line chart draws it and says the moment" <|
                \_ ->
                    Chart.line
                        [ Chart.times [ seconds 0, seconds 300, seconds 600 ]
                        , Chart.annotations [ Chart.annotationAt (seconds 300) "Deploy 2.4" ]
                        ]
                        orders
                        |> Query.fromHtml
                        |> Expect.all
                            [ marker >> Query.has [ at "left:50%" ]
                            , note >> Query.has [ Selector.text "Annotation: Deploy 2.4, at " ]
                            ]
            , test "a moment before the first sample is not drawn but is said" <|
                \_ ->
                    Chart.line
                        [ Chart.times [ seconds 3600, seconds 3900, seconds 4200 ]
                        , Chart.annotations [ Chart.annotationAt (seconds 0) "Deploy 2.3" ]
                        ]
                        orders
                        |> Query.fromHtml
                        |> Expect.all
                            [ markers >> Query.count (Expect.equal 0)
                            , note >> Query.has [ Selector.text "Annotation: Deploy 2.3, at " ]
                            ]
            , test "a moment a little before the first sample falls in the plot's margin and is drawn" <|
                \_ ->
                    -- samples every 300 s from 3600 s: half a step (150 s) of margin before
                    -- the first, so 3500 s is at (3500 - 3600 + 150) / 900 of the width
                    Chart.line
                        [ Chart.times [ seconds 3600, seconds 3900, seconds 4200 ]
                        , Chart.annotations [ Chart.annotationAt (seconds 3500) "Deploy 2.3" ]
                        ]
                        orders
                        |> Query.fromHtml
                        |> marker
                        |> Query.has [ at "left:5.56%" ]
            , test "a combo chart (slots by index) puts a moment between the two samples around it" <|
                \_ ->
                    -- samples at 0, 60 and 600 s sit in the middle of three equal slots
                    -- (16.67 %, 50 %, 83.33 %): 30 s is halfway between the first two
                    Chart.combo
                        [ Chart.times [ seconds 0, seconds 60, seconds 600 ]
                        , Chart.annotations [ Chart.annotationAt (seconds 30) "Deploy" ]
                        ]
                        [ Chart.series "Orders" [ 10, 40, 100 ] |> Chart.asBars ]
                        |> Query.fromHtml
                        |> marker
                        |> Query.has [ at "left:33.33%" ]
            , test "uneven moments: the place is linear between neighbours, not end to end" <|
                \_ ->
                    -- unsorted input; by index (no placement) the slots are at 16.67, 50, 83.33 %
                    placeIndexed [ 600, 0, 60 ] 30
                        |> Maybe.map (\x -> Expect.within (Expect.Absolute 0.01) 66.667 x)
                        |> Maybe.withDefault (Expect.fail "not placed")
            , test "on a dates axis it sits on its day" <|
                \_ ->
                    Chart.line [ Chart.dates march, Chart.annotations [ Chart.annotationAt noonOfMarch2 "Release" ] ] orders
                        |> Query.fromHtml
                        |> Expect.all
                            [ marker >> Query.has [ at "left:50%" ]
                            , note >> Query.has [ Selector.text "Annotation: Release, at " ]
                            ]
            , test "a category annotation on a times axis is left out" <|
                \_ ->
                    Chart.line
                        [ Chart.times [ seconds 0, seconds 300, seconds 600 ]
                        , Chart.annotations [ Chart.annotationOn "Mon" "Deploy" ]
                        ]
                        orders
                        |> Query.fromHtml
                        |> markers
                        |> Query.count (Expect.equal 0)
            ]
        ]


{-| The x of an annotation at second `moment` on a chart of samples at `moments`
seconds, laid out by index (no time placement, as a combo chart).
-}
placeIndexed : List Int -> Int -> Maybe Float
placeIndexed moments moment =
    let
        config =
            Config.configure [ Config.times (List.map seconds moments), Config.annotations [ Config.annotationAt (seconds moment) "" ] ]

        prepared =
            Preparation.prepare config [ Data.series "A" (List.repeat (List.length moments) 1) ]
    in
    Annotations.placeAll config prepared Nothing
        |> List.head
        |> Maybe.map .x


placeAt : List (Attribute msg) -> Int -> Time.Posix -> Maybe Float
placeAt attributes n moment =
    let
        config =
            Config.configure (attributes ++ [ Config.annotations [ Config.annotationAt moment "" ] ])

        prepared =
            Preparation.prepare config [ Data.series "A" (List.repeat n 1) ]
    in
    Annotations.placeAll config prepared (Preparation.placement config prepared)
        |> List.head
        |> Maybe.map .x
