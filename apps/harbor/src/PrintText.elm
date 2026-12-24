module PrintText exposing (Language(..), Word(..), fromCode, locale, word)

{-| The language of a print document: the counterpart's (the customer's), not the reader's. The
customer record's `language` is "nb" or "en"; anything else prints in English.
-}

import Klar.Locale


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
    | Quotation
    | ValidUntil
    | Price
    | Net
    | Vat
    | Total
    | PickList
    | Bin
    | Batch
    | ToPick
    | Day
    | PurchaseOrder
    | PurchasePreview
    | Supplier
    | DeliverTo
    | Shipping
    | Invoice
    | CreditNote
    | ForInvoice
    | Issued
    | PayBy
    | Discount
    | Reason


{-| The number format of the document's language.
-}
locale : Language -> Klar.Locale.Locale
locale language =
    case language of
        Nb ->
            Klar.Locale.nb

        En ->
            Klar.Locale.en


fromCode : String -> Language
fromCode code =
    if code == "nb" then
        Nb

    else
        En


word : Language -> Word -> String
word language w =
    case ( language, w ) of
        ( En, Invoice ) ->
            "Invoice"

        ( Nb, Invoice ) ->
            "Faktura"

        ( En, CreditNote ) ->
            "Credit note"

        ( Nb, CreditNote ) ->
            "Kreditnota"

        ( En, ForInvoice ) ->
            "Against invoice"

        ( Nb, ForInvoice ) ->
            "Mot faktura"

        ( En, Issued ) ->
            "Issued"

        ( Nb, Issued ) ->
            "Utstedt"

        ( En, PayBy ) ->
            "Pay by"

        ( Nb, PayBy ) ->
            "Betales innen"

        ( En, Discount ) ->
            "Discount"

        ( Nb, Discount ) ->
            "Rabatt"

        ( En, Reason ) ->
            "Reason"

        ( Nb, Reason ) ->
            "Årsak"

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

        ( En, Quotation ) ->
            "Quotation"

        ( Nb, Quotation ) ->
            "Tilbud"

        ( En, ValidUntil ) ->
            "Valid until"

        ( Nb, ValidUntil ) ->
            "Gyldig til"

        ( En, Price ) ->
            "Unit price"

        ( Nb, Price ) ->
            "Enhetspris"

        ( En, Net ) ->
            "Net"

        ( Nb, Net ) ->
            "Netto"

        ( En, Vat ) ->
            "VAT"

        ( Nb, Vat ) ->
            "MVA"

        ( En, Total ) ->
            "Total"

        ( Nb, Total ) ->
            "Totalt"

        ( En, PickList ) ->
            "Pick list"

        ( Nb, PickList ) ->
            "Plukkliste"

        ( En, Bin ) ->
            "Bin"

        ( Nb, Bin ) ->
            "Hylle"

        ( En, Batch ) ->
            "Batch"

        ( Nb, Batch ) ->
            "Parti"

        ( En, ToPick ) ->
            "To pick"

        ( Nb, ToPick ) ->
            "Å plukke"

        ( En, Day ) ->
            "Day"

        ( Nb, Day ) ->
            "Dag"

        ( En, PurchaseOrder ) ->
            "Purchase order"

        ( Nb, PurchaseOrder ) ->
            "Innkjøpsordre"

        ( En, PurchasePreview ) ->
            "Preview, not placed:"

        ( Nb, PurchasePreview ) ->
            "Forhåndsvisning, ikke bestilt:"

        ( En, Supplier ) ->
            "Supplier"

        ( Nb, Supplier ) ->
            "Leverandør"

        ( En, DeliverTo ) ->
            "Deliver to"

        ( Nb, DeliverTo ) ->
            "Leveres til"

        ( En, Shipping ) ->
            "Shipping"

        ( Nb, Shipping ) ->
            "Frakt"
