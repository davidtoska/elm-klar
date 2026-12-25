module Page.InvoiceSide exposing (conflict, notYours, totalLines, view, warnings)

{-| The totals card beside the invoice editor, its warnings and its conflict notice, and the lines as
the totals function wants them. Split out of `Page.InvoiceEditor`.
-}

import Api.Products
import Copy.InvoiceEditor as W
import Copy.Invoices as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Money as Money
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Ledger.InvoiceTotals exposing (Line, Totals)
import Page.InvoiceForm exposing (LineFields)
import Ui


amountText : Settings -> String -> Int -> String
amountText settings currency minor =
    Money.currency currency
        |> Maybe.andThen (\c -> Money.fromMinor c minor)
        |> Maybe.map (Ui.money settings)
        |> Maybe.withDefault (String.fromInt minor)


{-| Instead of the form for a sales user at the address of someone else's draft: the server refuses
the save, so there is nothing to fill in.
-}
notYours : Settings -> Html msg
notYours settings =
    Alert.view [ Alert.tone Theme.Warning, Alert.id "invoice-not-yours", Alert.settings settings ] (T.reasonNotYours (Settings.locale settings))


percentText : Settings -> Int -> String
percentText settings bp =
    Format.decimalUpTo (Settings.locale settings) 2 (toFloat bp / 100) ++ " %"


view : Settings -> String -> Float -> Totals -> Html msg
view settings currency rate t =
    let
        locale =
            Settings.locale settings

        gross =
            t.net + t.vat

        money =
            amountText settings currency
    in
    Card.view [ Card.title (W.totals locale), Card.headingLevel 2, Card.id "invoice-totals" ]
        [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings settings ]
            ([ DescriptionList.text (W.net locale) (money t.net) ]
                ++ List.map (\( bp, _, vat ) -> DescriptionList.text (W.vatAt locale (percentText settings bp)) (money vat)) t.groups
                ++ [ DescriptionList.text (W.grandTotal locale) (money gross) ]
                ++ (if currency /= "NOK" then
                        [ DescriptionList.text (W.totalNok locale) (amountText settings "NOK" (round (toFloat gross * rate))) ]

                    else
                        []
                   )
            )
        ]


{-| The server's warnings of a saved draft, with the way to open it.
-}
warnings : Settings -> Maybe Int -> List String -> Html msg
warnings settings id found =
    let
        locale =
            Settings.locale settings
    in
    if List.isEmpty found then
        Html.text ""

    else
        Alert.view [ Alert.tone Theme.Warning, Alert.title (W.warningsTitle locale), Alert.settings settings ]
            (String.join " " found
                ++ (case id of
                        Just _ ->
                            " " ++ W.openDraft locale

                        Nothing ->
                            ""
                   )
            )


{-| Someone else changed the draft: say so and offer the reload.
-}
conflict : Settings -> msg -> Bool -> Html msg
conflict settings reload shown =
    let
        locale =
            Settings.locale settings
    in
    if shown then
        Layout.stack [ Layout.gap 2 ]
            [ Alert.view [ Alert.tone Theme.Warning, Alert.title (W.conflictTitle locale), Alert.settings settings ] (W.conflictText locale)
            , Button.view [ Button.secondary, Button.onClick reload, Button.id "invoice-reload", Button.settings settings ] (W.reloadLatest locale)
            ]

    else
        Html.text ""


{-| The lines as the totals function wants them. A line's rate is its VAT code's when the user
may choose one, 0 for a customer outside Norway, else the product's.
-}
totalLines :
    { mayCode : Bool, foreign : Bool, vatCodes : List Api.Products.VatCode, productBp : Int -> Maybe Int }
    -> List LineFields
    -> Form.State ()
    -> List Line
totalLines ctx rows state =
    let
        codeRate code =
            ctx.vatCodes |> List.filter (\v -> v.code == code) |> List.head |> Maybe.map .rateBp

        rateOf r =
            case ( ctx.mayCode, Form.get r.vatCode state |> Maybe.andThen codeRate ) of
                ( True, Just bp ) ->
                    bp

                _ ->
                    if ctx.foreign then
                        0

                    else
                        Form.get r.product state |> Maybe.andThen ctx.productBp |> Maybe.withDefault 2500

        line r =
            { quantity = Form.get r.quantity state |> Maybe.withDefault 0 |> round
            , unitMinor = Form.get r.unitPrice state |> Maybe.withDefault 0 |> (\p -> round (p * 100))
            , discountBp = Form.get r.discount state |> Maybe.withDefault 0 |> (\d -> round (d * 100))
            , rateBp = rateOf r
            }
    in
    List.map line rows
