module StatNumberTest exposing (suite)

{-| The number of a tile: money written as `Money.toString`, and the `current` of a change when
no number is given.
-}

import Expect
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


nok : Int -> Money
nok minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


tile : List (Stat.Attribute msg) -> Query.Single msg
tile attributes =
    Stat.view attributes |> Query.fromHtml


shows : String -> Query.Single msg -> Expect.Expectation
shows text =
    Query.find [ Selector.class "klar-stat__value" ] >> Query.has [ Selector.exactText text ]


suite : Test
suite =
    describe "the number of a tile"
        [ test "money is written with its code, as in a table" <|
            \_ ->
                Expect.all
                    [ \_ -> tile [ Stat.money (nok 5793993) ] |> shows (Money.toString Locale.en (nok 5793993))
                    , \_ ->
                        tile [ Stat.money (nok 5793993), Stat.settings (Settings.withLocale Locale.nb Settings.default) ]
                            |> shows (Money.toString Locale.nb (nok 5793993))
                    ]
                    ()
        , test "moneyChange alone shows its current amount" <|
            \_ ->
                tile [ Stat.moneyChange { current = nok 150000, previous = nok 120000 } ]
                    |> Expect.all [ shows (Money.toString Locale.en (nok 150000)), Query.has [ Selector.text "+25%" ] ]
        , test "moneyChange from zero shows the amount and no change" <|
            \_ ->
                tile [ Stat.moneyChange { current = nok 150000, previous = nok 0 } ]
                    |> Expect.all
                        [ shows (Money.toString Locale.en (nok 150000))
                        , Query.findAll [ Selector.class "klar-stat__change" ] >> Query.count (Expect.equal 0)
                        ]
        , test "change alone shows its current value with the decimals it needs" <|
            \_ ->
                Expect.all
                    [ \_ -> tile [ Stat.change { current = 1500, previous = 1200 } ] |> shows "1,500"
                    , \_ -> tile [ Stat.change { current = 2.5, previous = 2 } ] |> shows "2.5"
                    ]
                    ()
        , test "a number of its own wins in either order" <|
            \_ ->
                Expect.all
                    [ \_ -> tile [ Stat.int 7, Stat.change { current = 150, previous = 120 } ] |> shows "7"
                    , \_ -> tile [ Stat.change { current = 150, previous = 120 }, Stat.int 7 ] |> shows "7"
                    ]
                    ()
        , test "without any number there is a dash" <|
            \_ -> tile [ Stat.label "Orders" ] |> Query.has [ Selector.text "No data" ]
        ]
