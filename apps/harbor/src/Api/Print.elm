module Api.Print exposing (Document(..), Quote, QuoteLine, decoder, path)

{-| The three documents of the print screen (screen 36): the delivery note of a delivery group
(`P/deliveries/{number}`), the pick list of a day (`P/shipments/pick?date=`) and a quotation
(`P/quotations/{id}`, its `view` block). The address says which: `#/print/{doc}/{id}`.
-}

import Api.Delivery as Delivery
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


type Document
    = NoteDoc Delivery.Note
    | PickDoc String (List Delivery.PickRow)
    | QuoteDoc Quote


{-| Where a document is read from; `Nothing` for a document this screen does not know.
-}
path : String -> String -> Maybe String
path doc id =
    case doc of
        "delivery-note" ->
            Just ("deliveries/" ++ id)

        "pick-list" ->
            Just ("shipments/pick?date=" ++ id)

        "quotation" ->
            Just ("quotations/" ++ id)

        _ ->
            Nothing


decoder : String -> String -> Maybe (Decoder Document)
decoder doc id =
    case doc of
        "delivery-note" ->
            Just (D.map NoteDoc Delivery.noteDecoder)

        "pick-list" ->
            Just (D.map (PickDoc id) Delivery.pickDecoder)

        "quotation" ->
            Just (D.map QuoteDoc quoteDecoder)

        _ ->
            Nothing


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
