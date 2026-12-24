module Api.Catalog exposing
    ( Categories
    , Category
    , Flow
    , Month
    , Price
    , Product
    , Reorder
    , Row
    , StockRow
    , Substitute
    , answerDecoder
    , categoriesDecoder
    , lookup
    , productDecoder
    , send
    )

{-| The catalogue's types and decoders (H28): the category tree, a row of the product list, the
product page's `view` block, and the commands of the product form.
-}

import Api exposing (Failure)
import Api.Allocation exposing (Claim)
import Api.Records exposing (Action, Event, Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Money as Money exposing (Money)
import Klar.Select as Select
import Klar.ServerList as ServerList
import Url.Builder


type alias Category =
    { id : String, parent : String, nameEn : String, nameNb : String, count : Int }


{-| `total` counts every product, also one whose category is gone.
-}
type alias Categories =
    { items : List Category, total : Int }


type alias Row =
    { id : String
    , number : String
    , title : String
    , status : String
    , price : Maybe Money
    , available : Int
    , below : Bool
    , supplierTitle : String
    , categoryEn : String
    , categoryNb : String
    }


type alias StockRow =
    { warehouse : String, title : String, onHand : Int, held : Int, reserved : Int, available : Int, incoming : Int, point : Int, below : Bool }


type alias Reorder =
    { warehouse : String, title : String, point : Int, quantity : Int }


type alias Price =
    { list : String, title : String, price : Maybe Money, validFrom : String, current : Bool }


{-| One open order line (`covered` is what is reserved for it) or one open purchase line.
-}
type alias Flow =
    { id : String, number : String, party : String, status : String, due : String, quantity : Int, covered : Int }


type alias Month =
    { month : String, received : Int, shipped : Int }


type alias Substitute =
    { id : String, number : String, title : String, status : String }


type alias Product =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , history : List Event
    , sku : String
    , ean : String
    , unit : String
    , packSize : Int
    , price : Int
    , currency : String
    , cost : Maybe Int
    , vatBp : Int
    , tags : List String
    , supplier : String
    , supplierTitle : String
    , category : { id : String, nameEn : String, nameNb : String }
    , substitutes : List Substitute
    , stock : List StockRow
    , reorder : List Reorder
    , prices : List Price
    , demand : List Flow
    , supply : List Flow
    , months : List Month
    , discontinuedAt : String
    , claims : List Claim
    , free : Int
    }


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


text : String -> Decoder String
text name =
    D.field name D.string


int : String -> Decoder Int
int name =
    D.field name D.int


list : String -> Decoder a -> Decoder (List a)
list name decoder =
    D.field name (D.list decoder)


categoriesDecoder : Decoder Categories
categoriesDecoder =
    D.map2 Categories
        (list "items" (D.map5 Category (text "id") (text "parent") (text "nameEn") (text "nameNb") (int "count")))
        (int "total")


answerDecoder : Decoder ( ServerList.Answer Row, Maybe Action )
answerDecoder =
    D.map3 (\rows total create -> ( { rows = rows, total = Just total }, create ))
        (list "items" rowDecoder)
        (int "total")
        (D.maybe (D.field "create" Api.Records.actionDecoder))


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> andMap (text "id")
        |> andMap (text "number")
        |> andMap (text "title")
        |> andMap (text "status")
        |> andMap (moneyDecoder "amount")
        |> andMap (int "available")
        |> andMap (D.field "below" D.bool)
        |> andMap (text "supplierTitle")
        |> andMap (text "categoryEn")
        |> andMap (text "categoryNb")


moneyDecoder : String -> Decoder (Maybe Money)
moneyDecoder amount =
    D.map2 (\minor code -> Money.currency code |> Maybe.andThen (\currency -> Money.fromMinor currency minor)) (int amount) (text "currency")


{-| The detail answer of a product: the record, what the person may do, the history and the view.
-}
productDecoder : Decoder Product
productDecoder =
    D.succeed Product
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.at [ "record", "title" ] D.string)
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> andMap (list "actions" Api.Records.actionDecoder)
        |> andMap (list "history" Api.Records.eventDecoder)
        |> andView "sku" D.string
        |> andView "ean" D.string
        |> andView "unit" D.string
        |> andView "packSize" D.int
        |> andView "price" D.int
        |> andView "currency" D.string
        |> andView "cost" (D.nullable D.int)
        |> andView "vatBp" D.int
        |> andView "tags" (D.list D.string)
        |> andView "supplier" D.string
        |> andView "supplierTitle" D.string
        |> andView "category" (D.map3 (\id en nb -> { id = id, nameEn = en, nameNb = nb }) (text "id") (text "nameEn") (text "nameNb"))
        |> andView "substitutes" (D.list (D.map4 Substitute (text "id") (text "number") (text "title") (text "status")))
        |> andView "stock" (D.list stockDecoder)
        |> andView "reorder" (D.list (D.map4 Reorder (text "warehouse") (text "title") (int "point") (int "quantity")))
        |> andView "prices" (D.list (D.map5 Price (text "list") (text "title") (moneyDecoder "price") (text "validFrom") (D.field "current" D.bool)))
        |> andView "demand" (D.list flowDecoder)
        |> andView "supply" (D.list flowDecoder)
        |> andView "months" (D.list (D.map3 Month (text "month") (int "received") (int "shipped")))
        |> andView "discontinuedAt" D.string
        |> andView "claims" (D.list Api.Allocation.claimDecoder)
        |> andView "free" D.int


andView : String -> Decoder a -> Decoder (a -> b) -> Decoder b
andView name decoder =
    andMap (D.at [ "view", name ] decoder)


stockDecoder : Decoder StockRow
stockDecoder =
    D.succeed StockRow
        |> andMap (text "warehouse")
        |> andMap (text "warehouseTitle")
        |> andMap (int "onHand")
        |> andMap (int "held")
        |> andMap (int "reserved")
        |> andMap (int "available")
        |> andMap (int "incoming")
        |> andMap (int "reorderPoint")
        |> andMap (D.field "belowReorder" D.bool)


flowDecoder : Decoder Flow
flowDecoder =
    D.map7 Flow (text "id") (text "number") (text "party") (text "status") (text "due") (int "quantity") (int "covered")


{-| The first 25 records of a kind that match a text, as the options of a select.
-}
lookup : (String -> String) -> String -> String -> (Result Failure (List (Select.Option String)) -> msg) -> Cmd msg
lookup scope kind query toMsg =
    Api.get (scope (Url.Builder.relative [ "lookup", kind ] [ Url.Builder.string "q" query ]))
        (D.field "items" (D.list (D.map2 Select.option (text "id") (text "label"))))
        toMsg


{-| `create` without an id, else `edit`. The command id is also the Idempotency-Key.
-}
send : (String -> String) -> { key : String, id : String, revision : Int, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    let
        ( path, action ) =
            if command.id == "" then
                ( "products", "create" )

            else
                ( "products/" ++ command.id ++ "/commands", "edit" )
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
