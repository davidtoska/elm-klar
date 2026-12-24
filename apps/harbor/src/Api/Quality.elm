module Api.Quality exposing
    ( Credit
    , Held
    , Incident
    , IncidentRow
    , Line
    , Return
    , ReturnRow
    , Returnable
    , answer
    , create
    , dispose
    , incidentDecoder
    , incidentRow
    , orders
    , returnDecoder
    , returnRow
    , returnableDecoder
    )

{-| Returns and incidents (H31): the rows of the two lists, the `view` blocks of the two pages, what
of an order can be sent back, and the commands of the two forms.
-}

import Api exposing (Failure)
import Api.Records exposing (Action, Event, Outcome)
import Api.Sourcing exposing (money)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Money exposing (Money)
import Klar.Select as Select
import Url.Builder


{-| `age` is whole days since it was asked for, 0 when it is settled.
-}
type alias ReturnRow =
    { id : String, number : String, title : String, status : String, party : String, order : String, orderNumber : String, quantity : Int, cause : String, date : String, age : Int }


type alias IncidentRow =
    { id : String, number : String, title : String, status : String, severity : String, party : String, held : Int, date : String, age : Int }


{-| `decided` is False until the line is inspected.
-}
type alias Line =
    { id : String
    , product : String
    , title : String
    , sku : String
    , quantity : Int
    , cause : String
    , decided : Bool
    , restock : Int
    , scrap : Int
    , replace : Int
    , credit : Int
    , batch : String
    , batchTitle : String
    }


type alias Credit =
    { id : String, number : String, status : String, amount : Money }


{-| `amount` is what the units to credit are worth, `Nothing` for a role that sees no prices.
-}
type alias Return =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , order : String
    , orderNumber : String
    , party : String
    , requestedAt : String
    , warehouse : String
    , notes : String
    , authorization : String
    , received : String
    , inspection : String
    , rejection : String
    , lines : List Line
    , amount : Maybe Money
    , invoice : String
    , invoiceNumber : String
    , credit : Maybe Credit
    , history : List Event
    }


{-| A batch an incident holds or held, with the open orders and deliveries it touches.
-}
type alias Held =
    { id : String
    , number : String
    , status : String
    , product : String
    , warehouse : String
    , onHand : Int
    , reserved : Int
    , reservations : List { order : String, title : String, quantity : Int }
    , shipments : List { id : String, title : String, status : String }
    }


type alias Incident =
    { id : String
    , title : String
    , status : String
    , revision : Int
    , actions : List Action
    , severity : String
    , notes : String
    , resolution : String
    , owner : String
    , party : String
    , target : Maybe { id : String, kind : String, title : String }
    , batches : List Held
    , history : List Event
    }


{-| A delivered line of an order and what of it can still be sent back.
-}
type alias Returnable =
    { line : String, title : String, sku : String, site : String, delivered : Int, returned : Int, returnable : Int }


returnRow : Decoder ReturnRow
returnRow =
    D.succeed ReturnRow
        |> text "id"
        |> text "number"
        |> text "title"
        |> text "status"
        |> text "party"
        |> text "order"
        |> text "orderNumber"
        |> int "quantity"
        |> text "cause"
        |> text "date"
        |> int "age"


incidentRow : Decoder IncidentRow
incidentRow =
    D.succeed IncidentRow
        |> text "id"
        |> text "number"
        |> text "title"
        |> text "status"
        |> text "severity"
        |> text "party"
        |> int "held"
        |> text "date"
        |> int "age"


returnDecoder : Decoder Return
returnDecoder =
    D.succeed Return
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.map2 numbered (D.at [ "view", "number" ] D.string) (D.at [ "record", "title" ] D.string))
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> field "actions" (D.list Api.Records.actionDecoder)
        |> inView "order" D.string
        |> inView "orderNumber" D.string
        |> inView "party" D.string
        |> inView "requestedAt" D.string
        |> inView "warehouse" D.string
        |> inView "notes" D.string
        |> inView "authorization" D.string
        |> inView "received" D.string
        |> inView "inspection" D.string
        |> inView "rejection" D.string
        |> inView "lines" (D.list line)
        |> andMap (D.field "view" worth)
        |> inView "invoice" D.string
        |> inView "invoiceNumber" D.string
        |> andMap (D.field "view" credit)
        |> andMap history


{-| Seeded titles have the number in them, titles made here do not.
-}
numbered : String -> String -> String
numbered number title =
    if number == "" || String.contains number title then
        title

    else
        number ++ " · " ++ title


history : Decoder (List Event)
history =
    D.oneOf [ D.field "history" (D.list Api.Records.eventDecoder), D.succeed [] ]


worth : Decoder (Maybe Money)
worth =
    D.map3
        (\prices currency amount ->
            if prices then
                Just (money currency amount)

            else
                Nothing
        )
        (D.field "prices" D.bool)
        (D.field "currency" D.string)
        (D.field "amount" D.int)


credit : Decoder (Maybe Credit)
credit =
    D.field "currency" D.string
        |> D.andThen
            (\currency ->
                D.field "credit"
                    (D.nullable
                        (D.map4 Credit
                            (D.field "id" D.string)
                            (D.field "number" D.string)
                            (D.field "status" D.string)
                            (D.field "amount" (D.map (money currency) D.int))
                        )
                    )
            )


line : Decoder Line
line =
    D.succeed Line
        |> text "id"
        |> text "product"
        |> text "title"
        |> text "sku"
        |> int "quantity"
        |> text "cause"
        |> field "decided" D.bool
        |> int "restock"
        |> int "scrap"
        |> int "replace"
        |> int "credit"
        |> text "batch"
        |> text "batchTitle"


incidentDecoder : Decoder Incident
incidentDecoder =
    D.succeed Incident
        |> andMap (D.at [ "record", "id" ] D.string)
        |> andMap (D.map2 numbered (D.at [ "view", "number" ] D.string) (D.at [ "record", "title" ] D.string))
        |> andMap (D.at [ "record", "status" ] D.string)
        |> andMap (D.at [ "record", "revision" ] D.int)
        |> field "actions" (D.list Api.Records.actionDecoder)
        |> inView "severity" D.string
        |> inView "notes" D.string
        |> inView "resolution" D.string
        |> inView "owner" D.string
        |> inView "party" D.string
        |> inView "target"
            (D.nullable
                (D.map3 (\id kind title -> { id = id, kind = kind, title = title })
                    (D.field "id" D.string)
                    (D.field "kind" D.string)
                    (D.field "title" D.string)
                )
            )
        |> inView "batches" (D.list held)
        |> andMap history


held : Decoder Held
held =
    D.succeed Held
        |> text "id"
        |> text "number"
        |> text "status"
        |> text "product"
        |> text "warehouse"
        |> int "onHand"
        |> int "reserved"
        |> field "reservations"
            (D.list
                (D.map3 (\order title quantity -> { order = order, title = title, quantity = quantity })
                    (D.field "order" D.string)
                    (D.field "title" D.string)
                    (D.field "quantity" D.int)
                )
            )
        |> field "shipments"
            (D.list
                (D.map3 (\id title status -> { id = id, title = title, status = status })
                    (D.field "id" D.string)
                    (D.field "title" D.string)
                    (D.field "status" D.string)
                )
            )


returnableDecoder : Decoder ( String, List Returnable )
returnableDecoder =
    D.map2 Tuple.pair
        (D.field "title" D.string)
        (D.field "lines"
            (D.list
                (D.succeed Returnable
                    |> text "line"
                    |> text "title"
                    |> text "sku"
                    |> text "site"
                    |> int "delivered"
                    |> int "returned"
                    |> int "returnable"
                )
            )
        )


{-| The orders with something delivered, for the first step of a new return.
-}
orders : (String -> String) -> String -> (Result Failure (List (Select.Option String)) -> msg) -> Cmd msg
orders scope query toMsg =
    Api.get (scope (Url.Builder.relative [ "lookup", "orders" ] [ Url.Builder.string "q" query, Url.Builder.string "delivered" "true" ]))
        (D.field "items" (D.list (D.map2 Select.option (D.field "id" D.string) (D.field "label" D.string))))
        toMsg


{-| Asks for the return: the lines and why, each with its order line.
-}
create : (String -> String) -> String -> { order : String, lines : List { line : String, quantity : Int, cause : String }, notes : String } -> (Result Failure Outcome -> msg) -> Cmd msg
create scope key values toMsg =
    send scope
        "returns"
        { key = key, action = "create", revision = 0 }
        [ ( "order", values.order )
        , ( "lines", E.encode 0 (E.list (\l -> E.object [ ( "line", E.string l.line ), ( "quantity", E.int l.quantity ), ( "cause", E.string l.cause ) ]) values.lines) )
        , ( "notes", values.notes )
        ]
        toMsg


{-| The inspection of every line of a return.
-}
dispose : (String -> String) -> { key : String, id : String, revision : Int } -> { lines : List { id : String, restock : Int, scrap : Int, replace : Int, credit : Int }, reason : String } -> (Result Failure Outcome -> msg) -> Cmd msg
dispose scope command values toMsg =
    let
        encoded l =
            E.object [ ( "id", E.string l.id ), ( "restock", E.int l.restock ), ( "scrap", E.int l.scrap ), ( "replace", E.int l.replace ), ( "credit", E.int l.credit ) ]
    in
    send scope
        ("returns/" ++ command.id ++ "/commands")
        { key = command.key, action = "set-dispositions", revision = command.revision }
        [ ( "lines", E.encode 0 (E.list encoded values.lines) ), ( "reason", values.reason ) ]
        toMsg


send : (String -> String) -> String -> { key : String, action : String, revision : Int } -> List ( String, String ) -> (Result Failure Outcome -> msg) -> Cmd msg
send scope path command fields toMsg =
    Api.command command.key
        (scope path)
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg


{-| The answer of a record's address.
-}
answer : (String -> String) -> String -> String -> Decoder a -> (Result Failure a -> msg) -> Cmd msg
answer scope kind id decoder toMsg =
    Api.get (scope (kind ++ "/" ++ id)) decoder toMsg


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


inView : String -> Decoder a -> Decoder (a -> b) -> Decoder b
inView key decoder =
    andMap (D.at [ "view", key ] decoder)
