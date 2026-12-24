module Api.Print exposing (Bill, Document(..), Quote, QuoteLine, decoder, path)

{-| The documents of the print screen (screens 36 and 14): the delivery note of a delivery group
(`P/deliveries/{number}`), the pick list of a day (`P/shipments/pick?date=`) a quotation
(`P/quotations/{id}`, its `view` block) and a purchase order (`P/purchases/{id}`). The address says which: `#/print/{doc}/{id}`.
-}

import Api.Delivery as Delivery
import Api.Supply as Supply
import Json.Decode as D exposing (Decoder)


type alias QuoteLine =
    { sku : String, product : String, quantity : Int, price : Int, net : Int }


type alias Quote =
    { number : String
    , customer : String
    , language : String
    , validUntil : String
    , currency : String
    , lines : List QuoteLine
    , net : Int
    , vat : Int
    , gross : Int
    }


{-| A customer invoice, or a credit note (`credit`) against the invoice `against`. A line of a credit
note has no price of its own: the note is one amount.
-}
type alias Bill =
    { number : String
    , credit : Bool
    , against : String
    , customer : String
    , language : String
    , currency : String
    , issued : String
    , due : String
    , reason : String
    , lines : List BillLine
    , net : Int
    , vat : Int
    , gross : Int
    }


type alias BillLine =
    { title : String, quantity : Int, price : Int, discount : Int, net : Int }


type Document
    = NoteDoc Delivery.Note
    | BillDoc Bill
    | PickDoc String (List Delivery.PickRow)
    | QuoteDoc Quote
    | PurchaseDoc String Supply.Purchase


{-| Where a document is read from; `Nothing` for a document this screen does not know.
-}
path : String -> String -> Maybe String
path doc id =
    case doc of
        "delivery-note" ->
            Just ("deliveries/" ++ id)

        "pick-list" ->
            Just ("shipments/pick?date=" ++ id)

        "invoice" ->
            Just ("invoices/" ++ id)

        "credit-note" ->
            Just ("credits/" ++ id)

        "quotation" ->
            Just ("quotations/" ++ id)

        "purchase-order" ->
            Just ("purchases/" ++ id)

        _ ->
            Nothing


decoder : String -> String -> Maybe (Decoder Document)
decoder doc id =
    case doc of
        "delivery-note" ->
            Just (D.map NoteDoc Delivery.noteDecoder)

        "pick-list" ->
            Just (D.map (PickDoc id) Delivery.pickDecoder)

        "invoice" ->
            Just (D.map BillDoc (D.field "view" (billDecoder False)))

        "credit-note" ->
            Just (D.map BillDoc (D.field "view" (billDecoder True)))

        "quotation" ->
            Just (D.map QuoteDoc quoteDecoder)

        "purchase-order" ->
            Just (D.map2 PurchaseDoc (D.at [ "view", "number" ] D.string) Supply.purchaseDecoder)

        _ ->
            Nothing


billDecoder : Bool -> Decoder Bill
billDecoder credit =
    let
        andMap =
            D.map2 (|>)

        text key =
            andMap (D.oneOf [ D.field key D.string, D.succeed "" ])

        int key =
            andMap (D.oneOf [ D.field key D.int, D.succeed 0 ])
    in
    D.succeed Bill
        |> text "number"
        |> andMap (D.succeed credit)
        |> text "invoiceNumber"
        |> text
            (if credit then
                "party"

             else
                "partyTitle"
            )
        |> text "language"
        |> text "currency"
        |> text "issued"
        |> text "due"
        |> text "reason"
        |> andMap (D.field "lines" (D.list (D.succeed BillLine |> andMap (D.map2 withSite (D.field "title" D.string) (D.oneOf [ D.field "site" D.string, D.succeed "" ])) |> int "quantity" |> int "price" |> int "discount" |> int "net")))
        |> int "net"
        |> int "vatTotal"
        |> int "gross"


withSite : String -> String -> String
withSite title site =
    if site == "" then
        title

    else
        title ++ " · " ++ site


quoteDecoder : Decoder Quote
quoteDecoder =
    D.map2 (\number view -> view number)
        (D.at [ "record", "title" ] D.string)
        (D.field "view"
            (D.map8 (\customer language validUntil currency lines net vat gross -> \number -> Quote number customer language validUntil currency lines net vat gross)
                (D.field "customerTitle" D.string)
                (D.oneOf [ D.field "language" D.string, D.succeed "en" ])
                (D.field "validUntil" D.string)
                (D.field "currency" D.string)
                (D.field "lines" (D.list line))
                (D.field "net" D.int)
                (D.field "vatTotal" D.int)
                (D.field "gross" D.int)
            )
        )


line : Decoder QuoteLine
line =
    D.map5 QuoteLine
        (D.oneOf [ D.field "sku" D.string, D.succeed "" ])
        (D.field "productTitle" D.string)
        (D.field "quantity" D.int)
        (D.field "price" D.int)
        (D.field "net" D.int)
