module Page.PlanEdit.Version exposing (Price, Values, fill, pricesView, versionForm)

{-| The form of a new price version (E5): the date and one row of amounts per currency. Each row
gets its own currency with `Form.setCurrency`, so an amount is typed and read in it. The usage
tiers are beside this form: they are one list per metric and currency, chosen on the page.
-}

import Copy.PlanEdit as Texts
import Html exposing (Html)
import Klar.Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.Settings exposing (Settings)


type alias PriceFields =
    { code : Form.Field String
    , monthly : Form.Field (Maybe Money)
    , annual : Form.Field (Maybe Money)
    , seat : Form.Field (Maybe Money)
    }


type alias Price =
    { code : String
    , monthly : Money
    , annual : Money
    , seat : Money
    }


type alias Fields =
    { effective : Form.Field (Maybe Date)
    , prices : Form.Field (Form.Rows PriceFields)
    }


type alias Values =
    { effective : Maybe Date
    , prices : List Price
    }


priceForm : Locale -> Form.Form () PriceFields Price
priceForm locale =
    let
        amount label =
            Spec.money Money.nok label |> Spec.required
    in
    Spec.define "price" PriceFields Price
        |> Spec.with (Spec.text (Texts.tierCurrency locale) |> Spec.required |> Spec.serverKey "currency")
        |> Spec.with (amount (Texts.monthly locale))
        |> Spec.with (amount (Texts.annual locale))
        |> Spec.with (amount (Texts.seat locale))
        |> Spec.build


versionForm : Locale -> Form.Form () Fields Values
versionForm locale =
    Spec.define "planedit" Fields Values
        |> Spec.with (Spec.date (Texts.effective locale) |> Spec.hint (Texts.effectiveHint locale) |> Spec.serverKey "effectiveFrom")
        |> Spec.with (Spec.rows { label = Texts.prices locale, item = Texts.price locale } (priceForm locale) |> Spec.serverKey "prices")
        |> Spec.build


{-| Values written into the form (also for the round-trip test); the caller marks it clean.
-}
fill : Locale -> Values -> Form.State () -> Form.State ()
fill locale values state =
    let
        f =
            Form.fields (versionForm locale)

        amount field money =
            Form.setCurrency field (Money.currencyOf money) >> Form.set field (Just money)
    in
    state
        |> Form.set f.effective values.effective
        |> Form.fillRows f.prices
            (\price row ->
                Form.set row.code price.code
                    >> amount row.monthly price.monthly
                    >> amount row.annual price.annual
                    >> amount row.seat price.seat
            )
            values.prices


{-| One row of three amounts per currency; the field shows its currency.
-}
pricesView : Settings -> Locale -> (Form.Msg -> msg) -> Form.State () -> Html msg
pricesView settings locale toMsg state =
    let
        v =
            Form.bind locale toMsg (versionForm locale) state

        amount field =
            Form.moneyInput v field [ MoneyInput.settings settings ]

        row fields =
            Layout.grid [ Layout.minColumn 180, Layout.columns 3, Layout.gap 3 ]
                [ amount fields.monthly
                , amount fields.annual
                , amount fields.seat
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        (List.map row (Form.rowFields (Form.fields (versionForm locale)).prices state))
