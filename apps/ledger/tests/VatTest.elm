module VatTest exposing (suite)

{-| The fourteen vectors of `server/testdata/vat_vectors.json`, copied by hand: the Go test
and this one must hold the same cases.
-}

import Copy.Vat
import Expect
import Klar.Locale as Locale
import Klar.Money as Money
import Ledger.Vat as Vat
import Test exposing (Test, describe, test)


type alias Vector =
    { name : String
    , gross : Int
    , rateBp : Int
    , net : Int
    , tax : Int
    , base : Maybe ( Int, Int )
    }


vectors : List Vector
vectors =
    [ Vector "round amount at 25 %" 12500 2500 10000 2500 Nothing
    , Vector "ten thousand at 25 %" 10000 2500 8000 2000 Nothing
    , Vector "small amount" 100 2500 80 20 Nothing
    , Vector "net rounds down" 99 2500 79 20 Nothing
    , Vector "net rounds up at 15 %" 12345 1500 10735 1610 Nothing
    , Vector "one ore" 1 2500 1 0 Nothing
    , Vector "round amount at 12 %" 11200 1200 10000 1200 Nothing
    , Vector "round amount at 15 %" 115 1500 100 15 Nothing
    , Vector "no tax at 0 %" 5000 0 5000 0 Nothing
    , Vector "a half rounds away from zero at 12 %" 14 1200 13 1 Nothing
    , Vector "net rounds down at 12 %" 1250 1200 1116 134 Nothing
    , Vector "nearly ten thousand at 25 %" 999999 2500 799999 200000 Nothing
    , Vector "25 000 000.00 NOK at 25 %" 2500000000 2500 2000000000 500000000 Nothing
    , Vector "9 000 000.00 EUR at 25 % and the rate 11.65" 900000000 2500 720000000 180000000 (Just ( 11650000, 10485000000 ))
    ]


minor : Money.Currency -> Int -> Money.Money
minor currency n =
    Money.fromMinor currency n |> Maybe.withDefault (Money.zero currency)


check : Vector -> Test
check v =
    let
        split gross =
            Vat.splitGross v.rateBp (minor Money.eur gross)
                |> Result.map (\s -> ( Money.toMinor s.net, Money.toMinor s.tax ))
    in
    describe v.name
        [ test "gross splits into net and tax" <|
            \_ -> Expect.equal (Ok ( v.net, v.tax )) (split v.gross)
        , test "a negative amount is the mirror image" <|
            \_ -> Expect.equal (Ok ( -v.net, -v.tax )) (split -v.gross)
        , test "the base amount" <|
            \_ ->
                case v.base of
                    Just ( ratePpm, base ) ->
                        Expect.equal (Ok ( base, -base ))
                            (Result.map2 (\a b -> ( Money.toMinor a, Money.toMinor b ))
                                (Vat.toBase ratePpm Money.nok (minor Money.eur v.gross))
                                (Vat.toBase ratePpm Money.nok (minor Money.eur -v.gross))
                            )

                    Nothing ->
                        Expect.pass
        ]


suite : Test
suite =
    describe "Ledger.Vat"
        [ test "there are fourteen vectors" <| \_ -> Expect.equal 14 (List.length vectors)
        , test "blocked reasons are in Norwegian" <|
            \_ ->
                [ "The term has not ended.", "The earlier term 2026-T4 is not filed.", "The period 2026-12 is not open." ]
                    |> List.map (Copy.Vat.blockedText Locale.nb)
                    |> Expect.equal
                        [ "Kan ikke sendes inn ennå: Terminen er ikke avsluttet."
                        , "Kan ikke sendes inn ennå: Den tidligere terminen 2026-T4 er ikke sendt inn."
                        , "Kan ikke sendes inn ennå: Perioden 2026-12 er ikke åpen."
                        ]
        , describe "vectors" (List.map check vectors)
        , test "reverse charge: tax on the net" <|
            \_ ->
                Expect.equal (Ok 2500)
                    (Vat.taxOnNet 2500 (minor Money.nok 10000) |> Result.map Money.toMinor)
        ]
