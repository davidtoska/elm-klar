module Page.InvoiceLines exposing (Hits, view)

{-| One line of the invoice editor: product picker, description, quantity, unit, price,
discount and, for a user who may read the ledger, VAT code and account. Split out of
`Page.InvoiceEditor`.
-}

import Api.Products
import Copy.InvoiceEditor as W
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.NumberInput as NumberInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Page.InvoiceForm exposing (Fields, LineFields)


{-| What the editor knows for one line: the search text of its product picker, the hits for
that text, the editor's accounts and VAT codes, and the message that retries the search.
-}
type alias Hits msg =
    { text : String
    , hits : Remote (List Api.Products.Product)
    , editor : Maybe Api.Products.Editor
    , retry : msg
    }


productLabel : Locale.Locale -> Api.Products.Product -> String
productLabel locale p =
    p.sku ++ " " ++ Locale.pick locale { nb = p.nameNb, en = p.name }


view : Settings -> Bool -> Hits msg -> Form.View msg -> Fields -> Int -> LineFields -> Html msg
view settings mayCode h bound f index r =
    let
        locale =
            Settings.locale settings

        accountOptions =
            h.editor
                |> Maybe.map (\e -> List.map (\a -> Select.option a.id (a.code ++ " " ++ Locale.pick locale { nb = a.nameNb, en = a.name })) e.accounts)
                |> Maybe.withDefault []

        vatOptions =
            h.editor
                |> Maybe.map (\e -> List.map (\v -> Select.option v.code (v.code ++ " " ++ Locale.pick locale { nb = v.nameNb, en = v.name })) e.vatCodes)
                |> Maybe.withDefault []
    in
    Layout.stack [ Layout.gap 2 ]
        [ FormLayout.grid 4
            ([ Form.select bound
                r.product
                (Remote.map (List.map (\p -> Select.option p.id (productLabel locale p))) h.hits)
                [ Select.serverSearch
                , Select.onRetry h.retry
                , Select.clearable
                , Select.label (W.product locale)
                , Select.searchPlaceholder (W.productSearch locale)
                , Select.settings settings
                ]
             , Form.textInput bound r.description [ TextInput.label (W.description locale), TextInput.settings settings ]
             , Form.numberInput bound r.quantity [ NumberInput.label (W.quantity locale), NumberInput.decimals 0, NumberInput.min 1, NumberInput.settings settings ]
             , Form.textInput bound r.unit [ TextInput.label (W.unit locale), TextInput.settings settings ]
             , Form.numberInput bound r.unitPrice [ NumberInput.label (W.unitPrice locale), NumberInput.decimals 2, NumberInput.min 0, NumberInput.settings settings ]
             , Form.numberInput bound r.discount [ NumberInput.label (W.discount locale), NumberInput.decimals 2, NumberInput.min 0, NumberInput.settings settings ]
             ]
                ++ (if mayCode then
                        [ Form.select bound r.vatCode (Remote.Loaded vatOptions) [ Select.label (W.vatCode locale), Select.clearable, Select.settings settings ]
                        , Form.select bound r.account (Remote.Loaded accountOptions) [ Select.label (W.account locale), Select.clearable, Select.settings settings ]
                        ]

                    else
                        []
                   )
            )
        , Form.removeRow bound f.lines index []
        ]
