module ChartBucketsTest exposing (suite)

{-| Large series in Klar.Chart: a line of more than 1000 categories is drawn from
min-max buckets with one slot per bucket (500). The thinned line keeps each bucket's
lowest and highest point, the first and the last, in order; the slots stand for real
categories, so `onSelect` sends a raw index and the keyboard reaches both ends.
-}

import Array
import Dict
import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Chart as Chart
import Klar.Chart.Buckets as Buckets
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Locale as Locale
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Picked Int


{-| 10 000 small values (0 to 6) with a spike of 999 at index 4321 and a dip of
-500 at index 7000.
-}
big : List Float
big =
    List.range 0 9999
        |> List.map
            (\i ->
                if i == 4321 then
                    999

                else if i == 7000 then
                    -500

                else
                    toFloat (modBy 7 i)
            )


keys : Query.Single msg -> Query.Multiple msg
keys =
    Query.findAll [ Selector.tag "input", Selector.class "klar-chart__key" ]


press : String -> Query.Single msg -> Event.Event msg
press name =
    Event.simulate (Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ) ]))


lineOf : Int -> Html Msg
lineOf n =
    Chart.line [ Chart.onSelect Picked ] [ Chart.series "Orders" (List.take n big) ]


ariaLabel : String -> Selector.Selector
ariaLabel text =
    Selector.attribute (Attr.attribute "aria-label" text)


date : Int -> Date
date day =
    Date.addDays day (Date.fromParts 2020 1 1 |> Maybe.withDefault (Date.fromEpochDay 0))


indexed : List ( Int, Float )
indexed =
    List.indexedMap Tuple.pair big


thinned : List ( Int, Float )
thinned =
    Buckets.thin (Buckets.bucketOf 10000) indexed


suite : Test
suite =
    describe "Klar.Chart large series"
        [ describe "Buckets.thin"
            [ test "keeps every bucket's lowest and highest value" <|
                \_ ->
                    let
                        kept =
                            List.map Tuple.first thinned

                        -- each bucket's lowest and highest value
                        bucketsOf list =
                            List.foldl
                                (\( i, v ) dict ->
                                    Dict.update (Buckets.bucketOf 10000 i)
                                        (\found ->
                                            case found of
                                                Just ( lo, hi ) ->
                                                    Just ( min lo v, max hi v )

                                                Nothing ->
                                                    Just ( v, v )
                                        )
                                        dict
                                )
                                Dict.empty
                                list
                    in
                    Expect.all
                        [ \_ -> Expect.equal (bucketsOf indexed) (bucketsOf thinned)
                        , \_ -> Expect.equal True (List.member 4321 kept && List.member 7000 kept)
                        ]
                        ()
            , test "keeps the order, the first and the last point, at most two points a bucket plus the ends" <|
                \_ ->
                    let
                        kept =
                            List.map Tuple.first thinned
                    in
                    Expect.all
                        [ \k -> Expect.equal (List.sort k) k
                        , \k -> Expect.equal (List.length k) (List.length (dedupe k))
                        , \k -> Expect.equal (Just 0) (List.head k)
                        , \k -> Expect.equal (Just 9999) (List.head (List.reverse k))
                        , \k -> Expect.atMost (2 * Buckets.count + 2) (List.length k)
                        ]
                        kept
            , test "an empty or one-point run stays as it is" <|
                \_ ->
                    Expect.equal ( [], [ ( 3, 1.5 ) ] )
                        ( Buckets.thin identity [], Buckets.thin identity [ ( 3, 1.5 ) ] )
            , test "every bucket holds a category, and chunks keep the order" <|
                \_ ->
                    Buckets.chunks (List.range 0 1000)
                        |> Expect.all
                            [ List.length >> Expect.equal Buckets.count
                            , List.concat >> Expect.equal (List.range 0 1000)
                            ]
            , test "the first and last bucket stand for the first and last category, the others for their peak or dip" <|
                \_ ->
                    let
                        value i =
                            Array.get i (Array.fromList big)

                        reps =
                            Buckets.representatives value (Buckets.chunks (List.range 0 9999))
                    in
                    Expect.all
                        [ List.length >> Expect.equal Buckets.count
                        , List.head >> Expect.equal (Just 0)
                        , List.reverse >> List.head >> Expect.equal (Just 9999)
                        , List.member 4321 >> Expect.equal True
                        , List.member 7000 >> Expect.equal True
                        ]
                        reps
            ]
        , describe "threshold"
            [ test "1000 categories are not bucketed" <|
                \_ ->
                    Expect.equal ( False, True ) ( Buckets.on 1000, Buckets.on 1001 )
            , test "a line of 1000 categories keeps a radio and a slot per category" <|
                \_ ->
                    lineOf 1000
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 1000)
                            , Query.findAll [ Selector.class "klar-chart__slot" ] >> Query.count (Expect.equal 1000)
                            ]
            , test "a line of 10 000 categories has 500 radios, slots and points" <|
                \_ ->
                    lineOf 10000
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 500)
                            , Query.findAll [ Selector.class "klar-chart__slot" ] >> Query.count (Expect.equal 500)
                            , Query.findAll [ Selector.class "klar-chart__point" ] >> Query.count (Expect.equal 500)
                            ]
            , test "the accessible name counts the raw points" <|
                \_ ->
                    lineOf 10000
                        |> Query.fromHtml
                        |> Query.find [ Selector.attribute (Attr.attribute "role" "group") ]
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" ("Line chart. 1 series, " ++ Format.int Locale.en 10000 ++ " points. Arrow keys move, Enter selects")) ]
            , test "the trend note is computed from the raw data" <|
                \_ ->
                    lineOf 10000
                        |> Query.fromHtml
                        |> Query.has [ Selector.containing [ Selector.text "high 999 (4322)" ] ]
            ]
        , describe "keyboard and onSelect"
            [ test "Enter on the spike's radio sends its raw index" <|
                \_ ->
                    lineOf 10000
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-chart__key", ariaLabel "4322. Orders: 999" ]
                        |> press "Enter"
                        |> Event.expect (Picked 4321)
            , test "a click on the spike's slot sends its raw index" <|
                \_ ->
                    lineOf 10000
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "button", Selector.class "klar-chart__slot", Selector.attribute (Attr.attribute "data-tip" "4322\nOrders: 999") ]
                        |> Event.simulate Event.click
                        |> Event.expect (Picked 4321)
            , test "the first radio is the first point" <|
                \_ ->
                    lineOf 10000
                        |> Query.fromHtml
                        |> keys
                        |> Query.first
                        |> press "Enter"
                        |> Event.expect (Picked 0)
            , test "the last radio is the last point" <|
                \_ ->
                    lineOf 10000
                        |> Query.fromHtml
                        |> keys
                        |> Query.index -1
                        |> press "Enter"
                        |> Event.expect (Picked 9999)
            , test "dates with a hole: 500 slots, the first is the first date" <|
                \_ ->
                    let
                        days =
                            List.range 0 599 ++ List.range 610 1209
                    in
                    Chart.line [ Chart.onSelect Picked, Chart.dates (List.map date days) ]
                        [ Chart.series "Orders" (List.map (\d -> toFloat (modBy 5 d)) days) ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ keys >> Query.count (Expect.equal 500)
                            , keys >> Query.first >> press "Enter" >> Event.expect (Picked 0)
                            , keys >> Query.index -1 >> press "Enter" >> Event.expect (Picked 1199)
                            ]
            ]
        ]


dedupe : List Int -> List Int
dedupe list =
    List.foldr
        (\x acc ->
            case acc of
                y :: _ ->
                    if x == y then
                        acc

                    else
                        x :: acc

                [] ->
                    [ x ]
        )
        []
        list
