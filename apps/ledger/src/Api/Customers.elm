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
    , outstanding : Money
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
        |> req "revision" Decode.int
        |> andMap (nokMoney "outstanding")
        |> req "invoices" Decode.int
