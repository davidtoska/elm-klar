module Page.AdjustForm exposing (Fields, Values, commandFields, fields, form, view)

{-| The dialog "Adjust prices" of a price change (H37): which products, by percent or by an amount, and
how to round. The server does the adjustment, for the products of a category or for the whole list.
-}

import Copy.Pricing as T
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Text as Text


type alias Fields =
    { scope : Form.Field (Maybe String), mode : Form.Field (Maybe String), value : Form.Field (Maybe Float), rounding : Form.Field (Maybe String) }


type alias Values =
    { scope : String, mode : String, value : Float, rounding : String }


form : Form.Form () Fields Values
form =
    Spec.define "adjust" Fields Values
        |> Spec.with (Spec.choice Ids.string "Which products" |> Spec.label T.scope |> Spec.serverKey "category" |> Spec.initial (Just "category") |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Adjust by" |> Spec.label T.mode |> Spec.initial (Just "percent") |> Spec.required)
        |> Spec.with (Spec.number "Change" |> Spec.label T.value |> Spec.required |> Spec.rule ((/=) 0) T.notZero)
        |> Spec.with (Spec.choice Ids.string "Round to" |> Spec.label T.rounding |> Spec.initial (Just "none") |> Spec.required)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| The command: percent as basis points, an amount as minor units.
-}
commandFields : String -> Values -> List ( String, String )
commandFields category values =
    [ ( "category"
      , if values.scope == "all" then
            ""

        else
            category
      )
    , ( "mode", values.mode )
    , ( "value", String.fromInt (round (values.value * 100)) )
    , ( "rounding", values.rounding )
    ]


view : Locale -> { category : String, currency : String } -> Form.State () -> Html Form.Msg
view locale names state =
    let
        v =
            Form.bind locale identity form state
    in
    Layout.stack [ Layout.gap 5 ]
        [ Text.paragraph (T.adjustIntro locale)
        , Form.summary v
        , Form.segmented v fields.scope [ Select.option "category" names.category, Select.option "all" (T.wholeList locale) ] []
        , FormLayout.grid 2
            [ Form.segmented v fields.mode [ Select.option "percent" (T.percentMode locale), Select.option "amount" (T.amountMode locale) ] []
            , Form.numberInput v
                fields.value
                [ NumberInput.hint (T.valueHint locale)
                , NumberInput.suffixText
                    (if Form.get fields.mode state == Just "amount" then
                        names.currency

                     else
                        "%"
                    )
                ]
            ]
        , Form.select v fields.rounding (Remote.Loaded (Select.option "none" (T.noRounding locale) :: List.map (\n -> Select.option n (T.roundTo locale (n ++ " " ++ names.currency))) [ "1", "5", "10" ])) []
        ]
