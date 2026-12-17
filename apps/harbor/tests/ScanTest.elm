module ScanTest exposing (suite)

import Expect
import Scan exposing (Outcome(..))
import Test exposing (Test, describe, test)


rows : List { id : String, sku : String, ean : String, expected : Int, received : Maybe Float }
rows =
    [ { id = "a", sku = "KIT-0000", ean = "7012345678905", expected = 2, received = Nothing }
    , { id = "b", sku = "CH-1", ean = "7099999999990", expected = 5, received = Just 1 }
    ]


receivedOf : List { r | id : String, received : Maybe Float } -> List ( String, Maybe Float )
receivedOf =
    List.map (\r -> ( r.id, r.received ))


suite : Test
suite =
    describe "Scan"
        [ test "an EAN, and a SKU in any case, add one to their line" <|
            \_ ->
                let
                    ( first, o1 ) =
                        Scan.apply " 7012345678905 " rows

                    ( second, o2 ) =
                        Scan.apply "ch-1" first
                in
                Expect.equal ( receivedOf second, o1, o2 ) ( [ ( "a", Just 1 ), ( "b", Just 2 ) ], Added "a", Added "b" )
        , test "an unknown or empty code changes nothing and is counted" <|
            \_ ->
                let
                    ( same, o1 ) =
                        Scan.apply "0000" rows

                    ( _, o2 ) =
                        Scan.apply "" rows
                in
                Expect.equal ( ( receivedOf same, o1, o2 ), Scan.tally o1 { unknown = 0, over = 0 } ) ( ( receivedOf rows, Unknown, Unknown ), { unknown = 1, over = 0 } )
        , test "a code over the open quantity changes nothing and is counted" <|
            \_ ->
                let
                    ( once, _ ) =
                        Scan.apply "KIT-0000" rows

                    ( twice, _ ) =
                        Scan.apply "KIT-0000" once

                    ( third, o3 ) =
                        Scan.apply "KIT-0000" twice
                in
                Expect.equal ( receivedOf third, o3, Scan.tally o3 { unknown = 0, over = 0 } ) ( [ ( "a", Just 2 ), ( "b", Just 1 ) ], OverQuantity "a", { unknown = 0, over = 1 } )
        ]
