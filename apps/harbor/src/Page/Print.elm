module Page.Print exposing (view)

{-| Print documents (screen 36, H19): the delivery note of a delivery group with its batch numbers,
the pick list of a day and a quotation, each in the counterpart's language. A document is drawn
without the application shell, so under print media there is no navigation (a page prints without
nav and with whole tables, RECIPES 15); there is no Print button, the browser's own print does it.
-}

import Api.Delivery exposing (Note, NoteLine, PickRow)
import Api.Print exposing (Bill, Document(..), Quote, QuoteLine)
import Api.Supply exposing (Purchase)
import Date.Text
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Format as Format
import Klar.Money as Money
import PrintText as P exposing (Language, Word(..))


view : Document -> Html msg
view document =
    case document of
        NoteDoc note ->
            noteView note

        PickDoc day rows ->
            pickView day rows

        QuoteDoc quote ->
            quoteView quote

        PurchaseDoc number purchase ->
            purchaseView number purchase

        BillDoc bill ->
            billView bill


page : List (Html msg) -> Html msg
page =
    Html.article [ Attr.id "print-document", Attr.class "print-page", Attr.style "padding" "24px", Attr.style "max-width" "820px" ]


facts : List ( String, String ) -> Html msg
facts items =
    Html.dl [ Attr.style "display" "grid", Attr.style "grid-template-columns" "max-content 1fr", Attr.style "gap" "4px 24px", Attr.style "margin" "16px 0" ]
        (List.concatMap (\( label, value ) -> [ Html.dt [] [ Html.text label ], Html.dd [] [ Html.text value ] ]) items)


table : List ( String, Bool ) -> List (List String) -> Html msg
table heads rows =
    Html.table [ Attr.style "width" "100%", Attr.style "border-collapse" "collapse" ]
        [ Html.thead []
            [ Html.tr []
                (List.map (\( text, right ) -> Html.th [ Attr.style "text-align" (align right), Attr.style "padding" "4px 8px" ] [ Html.text text ]) heads)
            ]
        , Html.tbody []
            (List.map
                (\cells ->
                    Html.tr [ Attr.class "print-row" ]
                        (List.map2 (\( _, right ) cell -> Html.td [ Attr.style "text-align" (align right), Attr.style "padding" "4px 8px" ] [ Html.text cell ]) heads cells)
                )
                rows
            )
        ]


align : Bool -> String
align right =
    if right then
        "right"

    else
        "left"


{-| A day in the language of the document.
-}
dayIn : P.Language -> String -> String
dayIn language iso =
    Date.Text.short (P.locale language) iso


noteView : Note -> Html msg
noteView note =
    let
        w =
            P.word (P.fromCode note.language)
    in
    page
        [ Html.h1 [] [ Html.text (w DeliveryNote ++ " " ++ note.number) ]
        , facts [ ( w Order, note.order ), ( w Customer, note.customer ), ( w Site, note.site ), ( w DeliveryDate, dayIn (P.fromCode note.language) note.due ) ]
        , table [ ( w Product, False ), ( w Quantity, True ), ( w Batches, False ) ] (List.map noteRow note.lines)
        ]


noteRow : NoteLine -> List String
noteRow line =
    [ line.sku ++ " · " ++ line.product
    , String.fromInt line.quantity
    , String.join ", " (List.map (\( batch, q ) -> batch ++ " × " ++ String.fromInt q) line.batches)
    ]


pickView : String -> List PickRow -> Html msg
pickView day rows =
    let
        w =
            P.word P.En
    in
    page
        [ Html.h1 [] [ Html.text (w PickList ++ " " ++ day) ]
        , table [ ( w Bin, False ), ( w Product, False ), ( w Order, False ), ( w Batch, False ), ( w ToPick, True ) ]
            (List.map (\r -> [ r.bin, r.sku ++ " · " ++ r.productTitle, r.delivery ++ " · " ++ r.orderTitle, r.batch, String.fromInt r.toPick ]) rows)
        ]


quoteView : Quote -> Html msg
quoteView quote =
    let
        language : Language
        language =
            P.fromCode quote.language

        w =
            P.word language

        currency =
            Money.currency quote.currency |> Maybe.withDefault Money.nok

        money minor =
            Money.fromMinor currency minor |> Maybe.map (Money.toString (P.locale language)) |> Maybe.withDefault (String.fromInt minor)

        row : QuoteLine -> List String
        row line =
            [ line.sku ++ " · " ++ line.product, String.fromInt line.quantity, money line.price, money line.net ]
    in
    page
        [ Html.h1 [] [ Html.text (w Quotation ++ " " ++ quote.number) ]
        , facts [ ( w Customer, quote.customer ), ( w ValidUntil, dayIn language quote.validUntil ) ]
        , table [ ( w Product, False ), ( w Quantity, True ), ( w Price, True ), ( w Net, True ) ] (List.map row quote.lines)
        , facts [ ( w Net, money quote.net ), ( w Vat, money quote.vat ), ( w Total, money quote.gross ) ]
        ]


{-| An invoice, or a credit note with the invoice it is against and why.
-}
billView : Bill -> Html msg
billView bill =
    let
        language =
            P.fromCode bill.language

        w =
            P.word language

        money minor =
            Money.fromMinor (Money.currency bill.currency |> Maybe.withDefault Money.nok) minor |> Maybe.map (Money.toString (P.locale language)) |> Maybe.withDefault (String.fromInt minor)

        discount basisPoints =
            if basisPoints == 0 then
                ""

            else
                Format.percent (P.locale language) 2 (toFloat basisPoints / 10000)

        about =
            List.filter (\( _, value ) -> value /= "")

        ( title, facts_, lines ) =
            if bill.credit then
                ( CreditNote
                , [ ( w ForInvoice, bill.against ), ( w Issued, dayIn language bill.issued ), ( w Reason, bill.reason ) ]
                , if List.isEmpty bill.lines then
                    Html.text ""

                  else
                    table [ ( w Product, False ), ( w Quantity, True ) ] (List.map (\l -> [ l.title, String.fromInt l.quantity ]) bill.lines)
                )

            else
                ( Invoice
                , [ ( w Issued, dayIn language bill.issued ), ( w PayBy, dayIn language bill.due ) ]
                , table [ ( w Product, False ), ( w Quantity, True ), ( w Price, True ), ( w Discount, True ), ( w Net, True ) ]
                    (List.map (\l -> [ l.title, String.fromInt l.quantity, money l.price, discount l.discount, money l.net ]) bill.lines)
                )
    in
    page
        [ Html.h1 [] [ Html.text (w title ++ " " ++ bill.number) ]
        , facts (about (( w Customer, bill.customer ) :: facts_))
        , lines
        , facts [ ( w Net, money bill.net ), ( w Vat, money bill.vat ), ( w Total, money bill.gross ) ]
        ]


{-| The order as the supplier gets it. The suppliers have no language of their own, so it is in English.
A purchase that is not placed yet says so: the document is a preview until then.
-}
purchaseView : String -> Purchase -> Html msg
purchaseView number purchase =
    let
        w =
            P.word P.En

        money minor =
            Money.fromMinor (Money.currency purchase.currency |> Maybe.withDefault Money.nok) minor |> Maybe.map (Money.toString (P.locale P.En)) |> Maybe.withDefault (String.fromInt minor)

        preview =
            List.member purchase.status [ "draft", "awaiting approval", "approved", "rejected" ]
    in
    page
        [ Html.h1 []
            [ Html.text
                (w
                    (if preview then
                        PurchasePreview

                     else
                        PurchaseOrder
                    )
                    ++ " "
                    ++ number
                )
            ]
        , facts [ ( w Supplier, purchase.supplierTitle ), ( w DeliverTo, purchase.warehouseTitle ), ( w DeliveryDate, purchase.due ) ]
        , table [ ( w Product, False ), ( w Quantity, True ), ( w Price, True ), ( w DeliveryDate, False ), ( w Total, True ) ]
            (List.map (\line -> [ line.sku ++ " · " ++ line.title, String.fromInt line.quantity, money line.cost, line.due, money line.amount ]) purchase.lines)
        , facts [ ( w Shipping, money purchase.shipping ), ( w Total, money purchase.total ) ]
        ]
