module QuantityInputSymbolTiesTest exposing (suite)

{-| `Klar.QuantityInput`: when two units have the same symbol up to case, or the
same symbol, the symbol the user types is read as the selected unit's.
-}

import Expect
import Klar.Ids as Ids
import Klar.QuantityInput as Quantity
import Test exposing (Test, describe, test)


type UnitId
    = Megabit
    | Megabyte
    | Metric
    | Short


ids : Ids.Ids UnitId
ids =
    Ids.list
        (\id ->
            case id of
                Megabit ->
                    "megabit"

                Megabyte ->
                    "megabyte"

                Metric ->
                    "metric"

                Short ->
                    "short"
        )
        [ Megabit, Megabyte, Metric, Short ]


catalogue : { ids : Ids.Ids UnitId, units : List (Quantity.Unit UnitId) }
catalogue =
    { ids = ids
    , units =
        [ Quantity.unit Megabit "Megabits" "Mb"
        , Quantity.unit Megabyte "Megabytes" "MB"
        , Quantity.unit Metric "Metric tons" "t"
        , Quantity.unit Short "Short tons" "t"
        ]
    }


read : UnitId -> String -> Result String (Maybe { amount : Float, unit : UnitId })
read unit text =
    Quantity.init "size" |> Quantity.setUnit ids unit |> Quantity.setValue text |> Quantity.value [] catalogue


suite : Test
suite =
    describe "Klar.QuantityInput symbols that tie"
        [ test "MB is read for Megabytes although Mb comes first" <|
            \_ -> read Megabyte "12 MB" |> Expect.equal (Ok (Just { amount = 12, unit = Megabyte }))
        , test "Mb is read for Megabits" <|
            \_ -> read Megabit "12 Mb" |> Expect.equal (Ok (Just { amount = 12, unit = Megabit }))
        , test "the other case is refused as the other unit" <|
            \_ -> read Megabyte "12 Mb" |> Result.mapError (String.startsWith "The number is written in Megabits") |> Expect.equal (Err True)
        , test "a symbol in a case of neither prefers the selected unit" <|
            \_ -> read Megabyte "12 mb" |> Expect.equal (Ok (Just { amount = 12, unit = Megabyte }))
        , test "a shared symbol is read for the selected unit, first or not" <|
            \_ ->
                Expect.equal
                    [ read Short "5 t", read Metric "5 t", read Short "t 5" ]
                    [ Ok (Just { amount = 5, unit = Short }), Ok (Just { amount = 5, unit = Metric }), Ok (Just { amount = 5, unit = Short }) ]
        ]
