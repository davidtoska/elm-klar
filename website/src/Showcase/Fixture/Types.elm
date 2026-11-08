module Showcase.Fixture.Types exposing
    ( Country
    , CountryCode
    , Order
    , OrderId
    , OrderStatus(..)
    , Owner
    , OwnerId
    , Priority(..)
    , Product
    , Warehouse
    , WarehouseId
    , allOrderStatuses
    , allPriorities
    , allowedNextStatuses
    , countryCode
    , countryCodeText
    , countryName
    , isEditable
    , orderId
    , orderIdText
    , orderStatusLabel
    , ownerId
    , ownerIdText
    , ownerName
    , priorityLabel
    , warehouseId
    , warehouseIdText
    , warehouseName
    )

{-| Domain values used by isolated component demonstrations. No transport or server.
-}

import Klar.Date exposing (Date)



-- ORDERS


{-| The number of an order ("ORD-10001"). A type of its own, so that an order
number cannot be mixed up with a customer name or a warehouse code.
-}
type OrderId
    = OrderId String


orderId : String -> OrderId
orderId =
    OrderId


orderIdText : OrderId -> String
orderIdText (OrderId text) =
    text


{-| Where an order is in its life.
-}
type OrderStatus
    = Draft
    | Confirmed
    | Picking
    | Shipped
    | Delivered
    | Cancelled


type Priority
    = Low
    | Normal
    | High
    | Urgent


type alias Order =
    { id : OrderId
    , customer : String
    , email : String
    , country : CountryCode
    , city : String
    , status : OrderStatus
    , priority : Priority
    , owner : Maybe OwnerId
    , warehouse : WarehouseId
    , created : Date
    , due : Date
    , delivered : Maybe Date
    , lines : Int
    , total : Float
    , note : String
    }


allOrderStatuses : List OrderStatus
allOrderStatuses =
    [ Draft, Confirmed, Picking, Shipped, Delivered, Cancelled ]


allPriorities : List Priority
allPriorities =
    [ Low, Normal, High, Urgent ]


{-| Example allowed transitions used by the table and action demonstrations.
Orders may be cancelled before shipping; shipped orders only move forward.
-}
allowedNextStatuses : OrderStatus -> List OrderStatus
allowedNextStatuses status =
    case status of
        Draft ->
            [ Confirmed, Cancelled ]

        Confirmed ->
            [ Picking, Cancelled ]

        Picking ->
            [ Shipped, Cancelled ]

        Shipped ->
            [ Delivered ]

        Delivered ->
            []

        Cancelled ->
            []


{-| Whether the details of an order can still be edited: not once it has shipped.
-}
isEditable : OrderStatus -> Bool
isEditable status =
    List.member status [ Draft, Confirmed, Picking ]


orderStatusLabel : OrderStatus -> String
orderStatusLabel status =
    case status of
        Draft ->
            "Draft"

        Confirmed ->
            "Confirmed"

        Picking ->
            "Picking"

        Shipped ->
            "Shipped"

        Delivered ->
            "Delivered"

        Cancelled ->
            "Cancelled"


priorityLabel : Priority -> String
priorityLabel priority =
    case priority of
        Low ->
            "Low"

        Normal ->
            "Normal"

        High ->
            "High"

        Urgent ->
            "Urgent"



-- REFERENCE DATA


{-| The two-letter code of a country ("NL"). A type of its own, so that a country
cannot be mixed up with a city or a warehouse.
-}
type CountryCode
    = CountryCode String


countryCode : String -> CountryCode
countryCode =
    CountryCode


countryCodeText : CountryCode -> String
countryCodeText (CountryCode text) =
    text


{-| The code of a warehouse ("RTM").
-}
type WarehouseId
    = WarehouseId String


warehouseId : String -> WarehouseId
warehouseId =
    WarehouseId


warehouseIdText : WarehouseId -> String
warehouseIdText (WarehouseId text) =
    text


{-| The id of an owner. Not the name: two people can have the same name.
-}
type OwnerId
    = OwnerId String


ownerId : String -> OwnerId
ownerId =
    OwnerId


ownerIdText : OwnerId -> String
ownerIdText (OwnerId text) =
    text


{-| The name for an id, from the fixture lookup list. An id the list does not
have is shown as it is written.
-}
countryName : List Country -> CountryCode -> String
countryName countries code =
    countries
        |> List.filter (\c -> c.code == code)
        |> List.head
        |> Maybe.map .name
        |> Maybe.withDefault (countryCodeText code)


warehouseName : List Warehouse -> WarehouseId -> String
warehouseName warehouses id =
    warehouses
        |> List.filter (\w -> w.id == id)
        |> List.head
        |> Maybe.map .name
        |> Maybe.withDefault (warehouseIdText id)


ownerName : List Owner -> OwnerId -> String
ownerName owners id =
    owners
        |> List.filter (\o -> o.id == id)
        |> List.head
        |> Maybe.map .name
        |> Maybe.withDefault (ownerIdText id)


type alias Country =
    { code : CountryCode
    , name : String
    , region : String
    }


type alias Warehouse =
    { id : WarehouseId
    , name : String
    , city : String
    , country : CountryCode
    }


{-| Someone who looks after orders. The order holds the `OwnerId`; the name is
looked up in the list of owners.
-}
type alias Owner =
    { id : OwnerId
    , name : String
    }


type alias Product =
    { sku : String
    , name : String
    , category : List String
    , price : Float
    , stock : Int
    , reorderLevel : Int
    , supplier : String
    , active : Bool
    }
