module Page.Gallery.FormModel.PriceList exposing (Model, Msg, code, init, update, view)

{-| Gallery: `Form.setCurrency`. A price list with one row per currency: the row has
one `Spec.money` field, and `Form.fillRows` loads the rows, each with its own currency.
-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Text as Text


type alias PriceFields =
    { code : Form.Field String
    , monthly : Form.Field (Maybe Money)
    }


type alias Price =
    { code : String
    , monthly : Maybe Money
    }


type alias Fields =
    { prices : Form.Field (Form.Rows PriceFields)
    }


type alias PriceList =
    { prices : List Price
    }


priceForm : Form.Form () PriceFields Price
priceForm =
    Spec.define "price" PriceFields Price
        |> Spec.with (Spec.text "Currency" |> Spec.required)
        |> Spec.with (Spec.money Money.nok "Monthly price")
        |> Spec.build


form : Form.Form () Fields PriceList
form =
    Spec.define "prices" Fields PriceList
        |> Spec.with (Spec.rows { label = "Prices", item = \_ -> "Price" } priceForm)
        |> Spec.build


f : Fields
f =
    Form.fields form


{-| What the server has: a price in each currency (the euro price is not set yet).
-}
stored : List ( Money.Currency, Maybe Money )
stored =
    [ ( Money.nok, Money.fromMinor Money.nok 49900 )
    , ( Money.eur, Nothing )
    , ( Money.usd, Money.fromMinor Money.usd 4900 )
    ]


fill : ( Money.Currency, Maybe Money ) -> PriceFields -> Form.State () -> Form.State ()
fill ( currency, price ) row =
    Form.set row.code (Money.currencyCode currency)
        >> Form.setCurrency row.monthly currency
        >> Form.set row.monthly price


type alias Model =
    { form : Form.State ()
    , saved : Maybe PriceList
    }


type Msg
    = FormMsg Form.Msg
    | Save


init : Model
init =
    { form =
        Form.init form
            |> Form.fillRows f.prices fill stored
            |> Form.markClean
    , saved = Nothing
    }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)

        Save ->
            case Form.toValues Locale.default form model.form of
                Ok list ->
                    ( { model | form = Form.markClean model.form, saved = Just list }, Cmd.none )

                Err _ ->
                    Form.reveal form model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)


view : Locale -> Model -> Html Msg
view locale model =
    let
        v =
            Form.bind locale FormMsg form model.form

        card row =
            Card.view
                [ Card.headingLevel 3
                , Card.title (Form.get row.code model.form)
                ]
                [ Form.moneyInput v row.monthly [] ]

        savedText list =
            list.prices
                |> List.map
                    (\price ->
                        price.code
                            ++ ": "
                            ++ (price.monthly |> Maybe.map (Money.toString locale) |> Maybe.withDefault "-")
                    )
                |> String.join ", "
    in
    Layout.stack [ Layout.gap 3 ]
        [ FormLayout.view [ FormLayout.id "price-list-form", FormLayout.onSubmit Save ]
            (Form.summary v
                :: List.map card (Form.rowFields f.prices model.form)
                ++ [ FormLayout.actions [ Layout.spacer, Button.view [ Button.primary, Button.submit ] "Save prices" ] ]
            )
        , Text.caption
            (case model.saved of
                Just list ->
                    "Saved: " ++ savedText list

                Nothing ->
                    "Nothing saved yet."
            )
        ]


code : String
code =
    String.join "\n"
        [ "priceForm ="
        , "    Spec.define \"price\" PriceFields Price"
        , "        |> Spec.with (Spec.text \"Currency\" |> Spec.required)"
        , "        |> Spec.with (Spec.money Money.nok \"Monthly price\")"
        , "        |> Spec.build"
        , ""
        , "-- one row per currency: the row's own currency, then its price"
        , "fill ( currency, price ) row ="
        , "    Form.set row.code (Money.currencyCode currency)"
        , "        >> Form.setCurrency row.monthly currency"
        , "        >> Form.set row.monthly price"
        , ""
        , "Form.init form"
        , "    |> Form.fillRows f.prices fill [ ( Money.nok, nok ), ( Money.eur, Nothing ), ( Money.usd, usd ) ]"
        , "    |> Form.markClean"
        ]
