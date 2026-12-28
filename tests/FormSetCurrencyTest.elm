module FormSetCurrencyTest exposing (suite)

{-| `Form.setCurrency` gives a `Spec.money` field the currency of its row: an
empty field shows it, `revert` gives back the currency of the baseline (also to
a row it brings back), an amount already there is read again in it, a new row
starts in the declaration's, and a `minMoney` in the declared currency reaches
neither the check nor the control of a field in another currency.
-}

import Expect
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.Money as Money exposing (Currency, Money)
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias PriceFields =
    { code : Form.Field String
    , monthly : Form.Field (Maybe Money)
    }


type alias PriceRow =
    { code : Maybe String
    , monthly : Maybe Money
    }


priceForm : Form.Form () PriceFields PriceRow
priceForm =
    Spec.define "price" PriceFields PriceRow
        |> Spec.with (Spec.text "Code")
        |> Spec.with (Spec.money Money.nok "Monthly" |> Spec.minMoney (Money.zero Money.nok))
        |> Spec.build


type alias Fields =
    { prices : Form.Field (Form.Rows PriceFields) }


type alias Values =
    { prices : List PriceRow }


form : Form.Form () Fields Values
form =
    Spec.define "plan" Fields Values
        |> Spec.with (Spec.rows { label = "Prices", item = \_ -> "Price" } priceForm)
        |> Spec.build


f : Fields
f =
    Form.fields form


type alias Price =
    { currency : Currency, monthly : Maybe Money }


minor : Currency -> Int -> Maybe Money
minor currency amount =
    Money.fromMinor currency amount


loaded : List Price -> Form.State ()
loaded prices =
    Form.init form
        |> Form.fillRows f.prices
            (\price row ->
                Form.set row.code (Money.currencyCode price.currency)
                    >> Form.setCurrency row.monthly price.currency
                    >> Form.set row.monthly price.monthly
            )
            prices
        |> Form.markClean


table : List Price
table =
    [ { currency = Money.nok, monthly = minor Money.nok 9900 }
    , { currency = Money.eur, monthly = Nothing }
    , { currency = Money.usd, monthly = minor Money.usd 1200 }
    ]


rowAt : Int -> Form.State () -> Maybe PriceFields
rowAt position state =
    Form.rowFields f.prices state |> List.drop position |> List.head


drawn : Int -> Form.State () -> Html Form.Msg
drawn position state =
    case rowAt position state of
        Just row ->
            Form.moneyInput (Form.bind Locale.en identity form state) row.monthly []

        Nothing ->
            Html.text ""


showsCurrency : String -> Int -> Form.State () -> Expect.Expectation
showsCurrency code position state =
    drawn position state |> Query.fromHtml |> Query.has [ Selector.text code ]


suite : Test
suite =
    describe "Form.setCurrency"
        [ test "an empty field shows the currency of its row" <|
            \_ -> showsCurrency "EUR" 1 (loaded table)
        , test "a loaded form with a currency per row is clean" <|
            \_ -> Expect.equal False (Form.isDirty (loaded table))
        , test "the values carry each row's amount in its currency" <|
            \_ ->
                Form.toValues Locale.en form (loaded table)
                    |> Result.map (.prices >> List.map .monthly)
                    |> Expect.equal (Ok [ minor Money.nok 9900, Nothing, minor Money.usd 1200 ])
        , test "an amount already there keeps its number in the new currency" <|
            \_ ->
                let
                    state =
                        loaded table
                in
                case rowAt 0 state of
                    Just row ->
                        Form.setCurrency row.monthly Money.sek state
                            |> Form.get row.monthly
                            |> Expect.equal (minor Money.sek 9900)

                    Nothing ->
                        Expect.fail "no first row"
        , test "revert keeps the currency of an empty field" <|
            \_ ->
                let
                    state =
                        loaded table
                in
                case rowAt 1 state of
                    Just row ->
                        Form.set row.monthly (minor Money.eur 500) state
                            |> Form.revert form
                            |> showsCurrency "EUR" 1

                    Nothing ->
                        Expect.fail "no second row"
        , test "revert gives back the currency of the baseline, not the last one given" <|
            \_ ->
                let
                    state =
                        loaded table
                in
                case rowAt 1 state of
                    Just row ->
                        Form.setCurrency row.monthly Money.gbp state
                            |> Form.revert form
                            |> showsCurrency "EUR" 1

                    Nothing ->
                        Expect.fail "no second row"
        , test "a row revert brings back has the currency of the baseline" <|
            \_ ->
                loaded table
                    |> Form.fillRows f.prices (\_ row -> Form.setCurrency row.monthly Money.nok) [ () ]
                    |> Form.revert form
                    |> showsCurrency "EUR" 1
        , test "a minMoney in the declared currency puts no limit error on a field in another currency" <|
            \_ ->
                loaded table
                    |> drawn 2
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.containing [ Selector.text "The limit is in" ] ]
                        , Query.has [ Selector.text "USD" ]
                        ]
        , test "the form's own check passes the moved field with the limit" <|
            \_ ->
                Form.problems Locale.en form (loaded table)
                    |> Expect.equal []
        , test "a row fillRows fills starts in the currency of the declaration" <|
            \_ ->
                loaded table
                    |> Form.fillRows f.prices (\_ _ -> identity) [ (), (), (), () ]
                    |> Expect.all
                        [ showsCurrency "NOK" 1
                        , showsCurrency "NOK" 3
                        ]
        , test "the field's currency is not part of its value: a clean form stays clean" <|
            \_ ->
                let
                    state =
                        loaded table
                in
                case rowAt 1 state of
                    Just row ->
                        Form.setCurrency row.monthly Money.gbp state
                            |> Form.isDirty
                            |> Expect.equal False

                    Nothing ->
                        Expect.fail "no second row"
        ]
