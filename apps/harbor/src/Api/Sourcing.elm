module Api.Sourcing exposing
    ( Document
    , Invited
    , LastOffer
    , Month
    , Offer
    , PricePoint
    , Rfq
    , RfqRow
    , Supplier
    , SupplierRow
    , lastOffersDecoder
    , listDecoder
    , money
    , rfqDecoder
    , rfqRow
    , send
    , supplierDecoder
    , supplierRow
    )

{-| Suppliers and requests for offers (H30): the rows of the two lists, the `view` blocks of the
two pages, the last offers for a product and the commands of the two forms.
-}

import Api exposing (Failure)
import Api.Records exposing (Action, Event, Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Money as Money exposing (Money)
import Klar.ServerList as ServerList


{-| `due` and `onTime`: the purchases due in the last twelve months and those that came in time.
-}
type alias SupplierRow =
    { id : String, number : String, title : String, status : String, currency : String, leadDays : Int, due : Int, onTime : Int, openPurchases : Int }


type alias RfqRow =
    { id : String, number : String, title : String, status : String, quantity : Int, needBy : String, answerBy : String, invited : Int, offers : Int }


type alias Month =
    { month : String, due : Int, onTime : Int }


type alias PricePoint =
    { purchase : String, number : String, product : String, title : String, sku : String, quantity : Int, cost : Money, date : String }


type alias Document =
    { id : String, number : String, title : String, status : String, date : String, amount : Money }


type alias Supplier =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , number : String
    , currency : String
    , leadDays : Int
    , minOrder : Int
    , contact : String
    , email : String
    , phone : String
    , products : Int
    , due : Int
    , onTime : Int
    , months : List Month
    , lead : { count : Int, least : Int, most : Int, average : Int }
    , prices : List PricePoint
    , purchases : List Document
    , offers : List Document
    , history : List Event
    }


type alias Invited =
    { id : String, title : String, answered : Bool }


{-| `refusal` is why the offer cannot be awarded (`Copy.Sourcing.refusal`), "" when it can;
`awardable` the part of the asked quantity it covers.
-}
type alias Offer =
    { id : String
    , number : String
    , status : String
    , supplier : String
    , supplierTitle : String
    , price : Money
    , shipping : Money
    , minimum : Int
    , quantity : Int
    , awardable : Int
    , due : String
    , validUntil : String
    , late : Bool
    , refusal : String
    , landed : Money
    , landedNok : Money
    , unitNok : Money
    , evidence : String
    }


type alias Rfq =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , product : String
    , productTitle : String
    , sku : String
    , quantity : Int
    , needBy : String
    , answerBy : String
    , warehouseTitle : String
    , notes : String
    , order : ( String, String )
    , purchase : ( String, String )
    , invited : List Invited
    , offers : List Offer
    , history : List Event
    }


type alias LastOffer =
    { supplier : String, supplierTitle : String, leadDays : Int, minimum : Int, price : Money, due : String, status : String }


money : String -> Int -> Money
money code minor =
    Money.currency code
        |> Maybe.withDefault Money.nok
        |> (\currency -> Money.fromMinor currency minor)
        |> Maybe.withDefault (Money.zero Money.nok)


listDecoder : Decoder row -> Decoder ( ServerList.Answer row, Maybe Action )
listDecoder row =
    D.map3 (\rows total create -> ( { rows = rows, total = Just total }, create ))
        (D.field "items" (D.list row))
        (D.field "total" D.int)
        (D.maybe (D.field "create" Api.Records.actionDecoder))


supplierRow : Decoder SupplierRow
supplierRow =
    D.succeed SupplierRow
        |> text "id"
        |> text "number"
        |> text "title"
        |> text "status"
        |> text "currency"
        |> int "leadDays"
        |> int "due"
        |> int "onTime"
        |> int "openPurchases"


rfqRow : Decoder RfqRow
rfqRow =
    D.succeed RfqRow
        |> text "id"
        |> text "number"
        |> text "title"
        |> text "status"
        |> int "quantity"
        |> text "needBy"
        |> text "date"
        |> int "invited"
        |> int "offers"


supplierDecoder : Decoder Supplier
supplierDecoder =
    D.succeed Supplier
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.at [ "record", "title" ] D.string)
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> inView (text "number")
        |> inView (text "currency")
        |> inView (int "leadDays")
        |> inView (int "minOrder")
        |> inView (text "contact")
        |> inView (text "email")
        |> inView (text "phone")
        |> inView (int "products")
        |> inView (int "due")
        |> inView (int "onTime")
        |> inView (list "months" (D.succeed Month |> text "month" |> int "due" |> int "onTime"))
        |> inView (field "lead" (D.succeed (\count least most average -> { count = count, least = least, most = most, average = average }) |> int "count" |> int "min" |> int "max" |> int "average"))
        |> inView (list "prices" pricePoint)
        |> inView (list "purchases" document)
        |> inView (list "offers" document)
        |> andMap (D.oneOf [ D.field "history" (D.list Api.Records.eventDecoder), D.succeed [] ])


pricePoint : Decoder PricePoint
pricePoint =
    D.succeed PricePoint
        |> text "id"
        |> text "number"
        |> text "product"
        |> text "title"
        |> text "sku"
        |> int "quantity"
        |> andMap (amount "cost")
        |> text "date"


document : Decoder Document
document =
    D.succeed Document
        |> text "id"
        |> text "number"
        |> text "title"
        |> text "status"
        |> text "date"
        |> andMap (amount "amount")


rfqDecoder : Decoder Rfq
rfqDecoder =
    D.succeed Rfq
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.at [ "record", "title" ] D.string)
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (D.field "actions" (D.list Api.Records.actionDecoder))
        |> inView (text "product")
        |> inView (text "productTitle")
        |> inView (text "sku")
        |> inView (int "quantity")
        |> inView (text "needBy")
        |> inView (text "answerBy")
        |> inView (text "warehouseTitle")
        |> inView (text "notes")
        |> inView (andMap (linked "order"))
        |> inView (andMap (linked "purchase"))
        |> inView (list "invited" (D.succeed Invited |> text "id" |> text "title" |> field "answered" D.bool))
        |> inView (list "offers" offer)
        |> andMap (D.oneOf [ D.field "history" (D.list Api.Records.eventDecoder), D.succeed [] ])


linked : String -> Decoder ( String, String )
linked key =
    D.map2 Tuple.pair (D.field key D.string) (D.field (key ++ "Number") D.string)


offer : Decoder Offer
offer =
    D.succeed Offer
        |> text "id"
        |> text "number"
        |> text "status"
        |> text "supplier"
        |> text "supplierTitle"
        |> andMap (amount "price")
        |> andMap (amount "shipping")
        |> int "minimum"
        |> int "quantity"
        |> int "awardable"
        |> text "due"
        |> text "validUntil"
        |> field "late" D.bool
        |> text "refusal"
        |> andMap (amount "landed")
        |> field "landedNok" (Money.minorDecoder Money.nok)
        |> field "unitNok" (Money.minorDecoder Money.nok)
        |> text "evidence"


lastOffersDecoder : Decoder (List LastOffer)
lastOffersDecoder =
    D.field "items"
        (D.list
            (D.succeed LastOffer
                |> text "supplier"
                |> text "supplierTitle"
                |> int "leadDays"
                |> int "minimum"
                |> andMap (amount "price")
                |> text "due"
                |> text "status"
            )
        )


{-| An amount in the currency of its own object.
-}
amount : String -> Decoder Money
amount key =
    D.map2 money (D.field "currency" D.string) (D.field key D.int)


{-| `create` without an id, else `edit`. The command id is also the Idempotency-Key.
-}
send : (String -> String) -> String -> { key : String, id : String, revision : Int, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope kind command toMsg =
    let
        ( path, action ) =
            if command.id == "" then
                ( kind, "create" )

            else
                ( kind ++ "/" ++ command.id ++ "/commands", "edit" )
    in
    Api.command command.key
        (scope path)
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field key decoder =
    andMap (D.field key decoder)


text : String -> Decoder (String -> b) -> Decoder b
text key =
    field key D.string


int : String -> Decoder (Int -> b) -> Decoder b
int key =
    field key D.int


list : String -> Decoder a -> Decoder (List a -> b) -> Decoder b
list key decoder =
    field key (D.list decoder)


{-| The next value is read inside the answer's `view`.
-}
inView : (Decoder (a -> a) -> Decoder a) -> Decoder (a -> b) -> Decoder b
inView read =
    andMap (D.field "view" (read (D.succeed identity)))
