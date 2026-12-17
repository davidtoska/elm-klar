module PrintText exposing (Language(..), Word(..), fromCode, word)

{-| The language of a print document: the counterpart's (the customer's), not the reader's. The
customer record's `language` is "nb" or "en"; anything else prints in English.
-}


type Language
    = En
    | Nb


type Word
    = DeliveryNote
    | Order
    | Customer
    | Site
    | DeliveryDate
    | Product
    | Quantity
    | Batches
    | Print


fromCode : String -> Language
fromCode code =
    if code == "nb" then
        Nb

    else
        En


word : Language -> Word -> String
word language w =
    case ( language, w ) of
        ( En, DeliveryNote ) ->
            "Delivery note"

        ( Nb, DeliveryNote ) ->
            "Følgeseddel"

        ( En, Order ) ->
            "Order"

        ( Nb, Order ) ->
            "Ordre"

        ( En, Customer ) ->
            "Customer"

        ( Nb, Customer ) ->
            "Kunde"

        ( En, Site ) ->
            "Delivery site"

        ( Nb, Site ) ->
            "Leveringssted"

        ( En, DeliveryDate ) ->
            "Delivery date"

        ( Nb, DeliveryDate ) ->
            "Leveringsdato"

        ( En, Product ) ->
            "Product"

        ( Nb, Product ) ->
            "Produkt"

        ( En, Quantity ) ->
            "Quantity"

        ( Nb, Quantity ) ->
            "Antall"

        ( En, Batches ) ->
            "Batch numbers"

        ( Nb, Batches ) ->
            "Partinumre"

        ( En, Print ) ->
            "Print"

        ( Nb, Print ) ->
            "Skriv ut"
