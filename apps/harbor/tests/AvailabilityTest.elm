module AvailabilityTest exposing (suite)

import Availability exposing (Line)
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


inStock : Line
inStock =
    { reserved = 10, inStock = 10, incoming = [], transfer = "", short = 0, earliest = "" }


short : Line
short =
    { reserved = 0, inStock = 0, incoming = [], transfer = "", short = 10, earliest = "2027-01-12" }


suite : Test
suite =
    describe "Availability"
        [ test "a line's label names incoming and short parts" <|
            \_ ->
                Availability.label Locale.en { short | inStock = 3, short = 3, incoming = [ { quantity = 4, date = "2026-12-15", purchase = "po-1" } ] }
                    |> Expect.equal "4 incoming 2026-12-15; Short 3, earliest 2027-01-12"
        , test "the flagship summary: 8 lines in stock, 4 short" <|
            \_ ->
                Availability.summary Locale.en (List.repeat 8 inStock ++ List.repeat 4 short)
                    |> Expect.equal "8 lines in stock, 4 lines short (40 units), earliest 2027-01-12"
        , test "a document with nothing short says only what is in stock" <|
            \_ ->
                Availability.summary Locale.en [ inStock ]
                    |> Expect.equal "1 line in stock"
        , test "one line and one unit are singular in Norwegian too" <|
            \_ ->
                [ [ inStock ], [ { short | short = 1, earliest = "" } ], [ inStock, inStock, { short | earliest = "" }, { short | earliest = "" } ] ]
                    |> List.map (Availability.summary Locale.nb)
                    |> Expect.equal [ "1 linje på lager", "0 linjer på lager, 1 linje mangler (1 enhet)", "2 linjer på lager, 2 linjer mangler (20 enheter)" ]
        , test "quoted margin of the flagship: 22 800 000 net over 15 960 000 cost is 30,0 %" <|
            \_ ->
                Availability.marginBasisPoints { net = 22800000, cost = 15960000 }
                    |> Expect.equal 3000
        ]
