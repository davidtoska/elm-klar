module Api.PaymentRuns exposing (Item, Payable, PayableBill, Payer, Run, payableDecoder, runDecoder, runsDecoder)

{-| The answers of `/api/payment-runs` (S36). No transport here.
-}

import Api.Json exposing (andMap, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


{-| An approved bill that waits for payment. `problem` is `noAccount` when the supplier has no bank
account, else empty.
-}
type alias PayableBill =
    { id : Int
    , number : String
    , supplierId : Int
    , supplierName : String
    , supplierRef : String
    , dueDate : String
    , overdue : Bool
    , account : String
    , kid : String
    , outstanding : Money
    , problem : String
    }


{-| A bank account to pay from: its balance, and what earlier runs still take from it.
-}
type alias Payer =
    { id : Int
    , name : String
    , nameNb : String
    , balance : Money
    , scheduled : Money
    }


type alias Payable =
    { today : String
    , bills : List PayableBill
    , accounts : List Payer
    }


{-| `state` is `waiting`, `paid`, or `gone` when the bill was reversed.
-}
type alias Item =
    { billId : Int
    , number : String
    , supplierName : String
    , supplierRef : String
    , account : String
    , kid : String
    , amount : Money
    , state : String
    }


{-| `state` is `waiting`, `paid` or `cancelled`.
-}
type alias Run =
    { id : Int
    , number : String
    , payDate : String
    , bankName : String
    , bankNameNb : String
    , bankAccountNo : String
    , total : Money
    , createdBy : String
    , state : String
    , paidCount : Int
    , items : List Item
    }


payableDecoder : Decoder Payable
payableDecoder =
    Decode.map3 Payable
        (Decode.field "today" Decode.string)
        (Decode.field "bills" (Decode.list billDecoder))
        (Decode.field "accounts" (Decode.list payerDecoder))


billDecoder : Decoder PayableBill
billDecoder =
    Decode.succeed PayableBill
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "supplierId" Decode.int
        |> req "supplierName" Decode.string
        |> req "supplierRef" Decode.string
        |> req "dueDate" Decode.string
        |> req "overdue" Decode.bool
        |> req "account" Decode.string
        |> req "kid" Decode.string
        |> andMap (nokMoney "outstanding")
        |> req "problem" Decode.string


payerDecoder : Decoder Payer
payerDecoder =
    Decode.map5 Payer
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "nameNb" Decode.string)
        (nokMoney "balance")
        (nokMoney "scheduled")


runsDecoder : Decoder (List Run)
runsDecoder =
    Decode.field "items" (Decode.list runDecoder)


runDecoder : Decoder Run
runDecoder =
    Decode.succeed Run
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "payDate" Decode.string
        |> req "bankName" Decode.string
        |> req "bankNameNb" Decode.string
        |> req "bankAccountNo" Decode.string
        |> andMap (nokMoney "total")
        |> req "createdBy" Decode.string
        |> req "state" Decode.string
        |> req "paidCount" Decode.int
        |> req "items" (Decode.list itemDecoder)


itemDecoder : Decoder Item
itemDecoder =
    Decode.map8 Item
        (Decode.field "billId" Decode.int)
        (Decode.field "number" Decode.string)
        (Decode.field "supplierName" Decode.string)
        (Decode.field "supplierRef" Decode.string)
        (Decode.field "account" Decode.string)
        (Decode.field "kid" Decode.string)
        (nokMoney "amount")
        (Decode.field "state" Decode.string)
