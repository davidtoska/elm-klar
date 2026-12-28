module QuantityInputSymbolTest exposing (suite)

{-| `Klar.QuantityInput`: the symbol of the selected unit written with the number
(`12 kg`) is read, another unit's symbol is refused, and the range message writes
its limits through `Klar.Format`.
-}

import Expect
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.QuantityInput as Quantity
import Klar.Settings as Settings
import Test exposing (Test, describe, test)


type UnitId
    = Grams
    | Kilograms
    | Pounds
    | Percent


ids : Ids.Ids UnitId
ids =
    Ids.list
        (\id ->
            case id of
                Grams ->
                    "g"

                Kilograms ->
                    "kg"

                Pounds ->
                    "lb"

                Percent ->
                    "percent"
        )
        [ Grams, Kilograms, Pounds, Percent ]


catalogue : { ids : Ids.Ids UnitId, units : List (Quantity.Unit UnitId) }
catalogue =
    { ids = ids
    , units =
        [ Quantity.unit Grams "Grams" "g"
        , Quantity.unit Kilograms "Kilograms" "kg"
        , Quantity.unit Pounds "Pounds" "lb"
        , Quantity.unit Percent "Percent" "%"
        ]
    }


read : UnitId -> List (Quantity.Attribute msg) -> String -> Result String (Maybe { amount : Float, unit : UnitId })
read unit attributes text =
    Quantity.init "weight" |> Quantity.setUnit ids unit |> Quantity.setValue text |> Quantity.value attributes catalogue


kg : String -> Result String (Maybe { amount : Float, unit : UnitId })
kg =
    read Kilograms []


nb : List (Quantity.Attribute msg)
nb =
    [ Quantity.settings (Settings.withLocale Locale.nb Settings.default) ]


bounded : Float -> Float -> List (Quantity.Attribute msg)
bounded low high =
    Quantity.between low high |> Maybe.map (Quantity.limits >> List.singleton) |> Maybe.withDefault []


suite : Test
suite =
    describe "Klar.QuantityInput unit symbols and range message"
        [ test "the selected unit's symbol after the number is read" <|
            \_ ->
                Expect.equal (List.map kg [ "12 kg", "12kg", "12 KG", " 12 Kg " ]) (List.repeat 4 (Ok (Just { amount = 12, unit = Kilograms })))
        , test "the symbol before the number is read too" <|
            \_ -> kg "kg 12.5" |> Expect.equal (Ok (Just { amount = 12.5, unit = Kilograms }))
        , test "a symbol with a Norwegian decimal comma" <|
            \_ -> read Kilograms nb "1,5 kg" |> Expect.equal (Ok (Just { amount = 1.5, unit = Kilograms }))
        , test "the text the user typed is never changed" <|
            \_ -> Quantity.init "w" |> Quantity.setValue "12 kg" |> Quantity.raw |> Expect.equal "12 kg"
        , test "a percent sign is read like any symbol" <|
            \_ -> read Percent [] "25 %" |> Expect.equal (Ok (Just { amount = 25, unit = Percent }))
        , test "the longest symbol wins, so g does not eat the end of kg" <|
            \_ ->
                Expect.equal
                    [ read Grams [] "5 g", read Kilograms [] "5 kg" ]
                    [ Ok (Just { amount = 5, unit = Grams }), Ok (Just { amount = 5, unit = Kilograms }) ]
        , test "another unit's symbol is refused, naming that unit" <|
            \_ -> kg "12 lb" |> Expect.equal (Err "The number is written in Pounds (lb): choose that unit, or write the number without a unit")
        , test "the refusal is in Norwegian too" <|
            \_ -> read Kilograms nb "12 lb" |> Expect.equal (Err "Tallet er skrevet i Pounds (lb): velg den enheten, eller skriv tallet uten enhet")
        , test "g selected, 12 kg is refused rather than read as 12 k" <|
            \_ -> read Grams [] "12 kg" |> Result.mapError (String.startsWith "The number is written in Kilograms") |> Expect.equal (Err True)
        , test "a lone symbol is not a number" <|
            \_ -> kg "kg" |> Expect.equal (Err "Must be a number")
        , test "limits apply to the number after the symbol" <|
            \_ -> read Kilograms (bounded 0 10) "11 kg" |> Expect.equal (Err "Must be between 0 and 10")
        , test "an unfinished number with a symbol is still unfinished" <|
            \_ -> kg "12. kg" |> Expect.equal (Err "Finish entering the number")
        , test "the range message groups thousands and uses the real minus sign" <|
            \_ ->
                read Kilograms (bounded -1000 1234567) "2000000"
                    |> Expect.equal (Err ("Must be between " ++ Format.decimal Locale.en 0 -1000 ++ " and " ++ Format.decimal Locale.en 0 1234567))
        , test "the range message in Norwegian uses its grouping and decimal comma" <|
            \_ ->
                read Kilograms (nb ++ [ Quantity.atLeast 2.5 |> Maybe.map Quantity.limits |> Maybe.withDefault (Quantity.settings Settings.default) ]) "1"
                    |> Expect.equal (Err ("Må være minst " ++ Format.decimal Locale.nb 1 2.5))
        , test "an English message with a minus limit contains the real minus sign" <|
            \_ ->
                read Kilograms (bounded -5 5) "9"
                    |> Result.mapError (String.contains "−5")
                    |> Expect.equal (Err True)
        ]
