module Api.Finance exposing (Charge, CustomerLine, Document, Invoice, Match, MatchLine, QueueItem, VatGroup, invoiceDecoder, money, queueDecoder, queuePath)

{-| The invoice page and the matching queue (H20): `P/invoices/{id}` with its `view` block, and the
supplier invoices still to match.
-}

import Api.Records exposing (Action, Event)
import Json.Decode as D exposing (Decoder)
import Klar.Money as Money exposing (Money)


type alias VatGroup =
    { rate : Int, net : Int, vat : Int }


type alias CustomerLine =
    { id : String, title : String, sku : String, site : String, quantity : Int, price : Int, discount : Int, net : Int, vatBp : Int }


type alias MatchLine =
    { id : String
    , product : String
    , title : String
    , sku : String
    , ordered : Int
    , received : Int
    , before : Int
    , quantity : Int
    , orderPrice : Int
    , price : Int
    , amount : Int
    , variance : Int
    , varianceBp : Int
    , codes : List String
    }


type alias Charge =
    { label : String, amount : Int }


type alias Match =
    { lines : List MatchLine
    , charges : List Charge
    , codes : List String
    , variance : Int
    , large : Bool
    , orderedFreight : Int
    , purchaseCurrency : String
    , purchaseNet : Int
    , receivedNet : Int
    , receipts : Int
    , reference : String
    , waitsForManager : Bool
    , disputeReason : String
    , acceptedVariance : Int
    , pricePercentBp : Int
    , amountMinor : Int
    , freightMinor : Int
    }


type alias Document =
    { id : String, title : String, status : String, amount : Int, at : String, reason : String }


type alias Invoice =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , history : List Event
    , supplier : Bool
    , party : String
    , partyTitle : String
    , currency : String
    , issued : String
    , due : String
    , overdue : Bool
    , net : Int
    , vat : List VatGroup
    , vatTotal : Int
    , gross : Int
    , paid : Int
    , credited : Int
    , open : Int
    , payments : List Document
    , credits : List Document
    , source : String
    , sourceTitle : String
    , lines : List CustomerLine
    , match : Maybe Match
    }


type alias QueueItem =
    { id : String, number : String, party : String, status : String, due : String, amount : Money, variance : String, duplicate : Bool }


{-| The invoices of the queue: supplier invoices that are issued or disputed, the oldest due first.
-}
queuePath : String
queuePath =
    "invoices?status=issued&status=disputed&flag=dir%3Asupplier&sort=date&dir=asc&page=1&pageSize=100"


queueDecoder : Decoder (List QueueItem)
queueDecoder =
    D.field "items" (D.list queueItem)


queueItem : Decoder QueueItem
queueItem =
    D.succeed QueueItem
        |> andMap (D.field "id" D.string)
        |> andMap (text "number")
        |> andMap (text "party")
        |> andMap (text "status")
        |> andMap (text "date")
        |> andMap (D.map2 money (text "currency") (D.field "amount" D.int))
        |> andMap (D.field "flags" (D.list D.string) |> D.map (List.filterMap varianceFlag >> List.head >> Maybe.withDefault ""))
        |> andMap (D.field "flags" (D.list D.string) |> D.map (List.member "dup"))


varianceFlag : String -> Maybe String
varianceFlag flag =
    if String.startsWith "var:" flag then
        Just (String.dropLeft 4 flag)

    else
        Nothing


money : String -> Int -> Money
money code minor =
    Money.currency code
        |> Maybe.withDefault Money.nok
        |> (\c -> Money.fromMinor c minor)
        |> Maybe.withDefault (Money.zero Money.nok)


invoiceDecoder : Decoder Invoice
invoiceDecoder =
    let
        inView =
            D.field "view"
    in
    D.succeed Invoice
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.at [ "record", "title" ] D.string)
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> andMap (D.oneOf [ D.field "history" (D.list Api.Records.eventDecoder), D.succeed [] ])
        |> andMap (inView (D.field "supplier" D.bool))
        |> andMap (inView (text "party"))
        |> andMap (inView (text "partyTitle"))
        |> andMap (inView (text "currency"))
        |> andMap (inView (text "issued"))
        |> andMap (inView (text "due"))
        |> andMap (inView (D.field "overdue" D.bool))
        |> andMap (inView (D.field "net" D.int))
        |> andMap (inView (D.field "vat" (D.list (D.map3 VatGroup (D.field "rate" D.int) (D.field "net" D.int) (D.field "vat" D.int)))))
        |> andMap (inView (D.field "vatTotal" D.int))
        |> andMap (inView (D.field "gross" D.int))
        |> andMap (inView (D.field "paid" D.int))
        |> andMap (inView (D.field "credited" D.int))
        |> andMap (inView (D.field "open" D.int))
        |> andMap (inView (D.field "payments" (D.list document)))
        |> andMap (inView (D.field "credits" (D.list document)))
        |> andMap (inView (text "source"))
        |> andMap (inView (text "sourceTitle"))
        |> andMap (inView (D.field "lines" (D.list customerLine)))
        |> andMap (inView (D.maybe (D.field "match" matchDecoder)))


document : Decoder Document
document =
    D.map6 Document (D.field "id" D.string) (text "title") (text "status") (int "amount") (text "at") (text "reason")


customerLine : Decoder CustomerLine
customerLine =
    D.succeed CustomerLine
        |> andMap (text "id")
        |> andMap (text "title")
        |> andMap (text "sku")
        |> andMap (text "site")
        |> andMap (int "quantity")
        |> andMap (int "price")
        |> andMap (int "discount")
        |> andMap (int "net")
        |> andMap (int "vatBp")


matchDecoder : Decoder Match
matchDecoder =
    D.succeed Match
        |> andMap (D.field "lines" (D.list matchLine))
        |> andMap (D.field "charges" (D.list (D.map2 Charge (D.field "label" D.string) (D.field "amount" D.int))))
        |> andMap (D.field "codes" (D.list D.string))
        |> andMap (D.field "variance" D.int)
        |> andMap (D.field "large" D.bool)
        |> andMap (int "orderedFreight")
        |> andMap (text "purchaseCurrency")
        |> andMap (int "purchaseNet")
        |> andMap (int "receivedNet")
        |> andMap (int "receipts")
        |> andMap (text "reference")
        |> andMap (D.field "waitsForManager" D.bool)
        |> andMap (text "disputeReason")
        |> andMap (int "acceptedVariance")
        |> andMap (D.at [ "tolerances", "pricePercentBp" ] D.int)
        |> andMap (D.at [ "tolerances", "amountMinor" ] D.int)
        |> andMap (D.at [ "tolerances", "freightMinor" ] D.int)


matchLine : Decoder MatchLine
matchLine =
    D.succeed MatchLine
        |> andMap (text "id")
        |> andMap (text "product")
        |> andMap (text "title")
        |> andMap (text "sku")
        |> andMap (int "ordered")
        |> andMap (int "received")
        |> andMap (int "before")
        |> andMap (int "quantity")
        |> andMap (int "orderPrice")
        |> andMap (int "price")
        |> andMap (int "amount")
        |> andMap (int "variance")
        |> andMap (int "varianceBp")
        |> andMap (D.field "codes" (D.list D.string))


text : String -> Decoder String
text key =
    D.oneOf [ D.field key D.string, D.succeed "" ]


int : String -> Decoder Int
int key =
    D.oneOf [ D.field key D.int, D.succeed 0 ]


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)
