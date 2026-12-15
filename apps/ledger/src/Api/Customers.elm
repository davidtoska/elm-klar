module Api.Customers exposing (Customer, customerDecoder)

{-| Customers as the server sends them.
-}

import Api.Json exposing (andMap, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias Customer =
    { id : Int
    , number : String
    , name : String
    , email : String
    , country : String
    , currency : String
    , vatNo : String
    , paymentDays : Int
    , active : Bool
    , revision : Int
    , orgNo : String
    , address : String
    , postalCode : String
    , city : String
    , contactName : String
    , phone : String
    , language : String
    , creditLimit : Int
    , notes : String
    , outstanding : Money
    , overdue : Money
    , lastInvoice : String
    , invoices : Int
    }


customerDecoder : Decoder Customer
customerDecoder =
    Decode.succeed Customer
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "name" Decode.string
        |> req "email" Decode.string
        |> req "country" Decode.string
        |> req "currency" Decode.string
        |> req "vatNo" Decode.string
        |> req "paymentDays" Decode.int
        |> req "active" Decode.bool
        |> req "version" Decode.int
        |> req "orgNo" Decode.string
        |> req "address" Decode.string
        |> req "postalCode" Decode.string
        |> req "city" Decode.string
        |> req "contactName" Decode.string
        |> req "phone" Decode.string
        |> req "language" Decode.string
        |> req "creditLimit" Decode.int
        |> req "notes" Decode.string
        |> andMap (nokMoney "outstanding")
        |> andMap (nokMoney "overdue")
        |> req "lastInvoice" Decode.string
        |> req "invoices" Decode.int
