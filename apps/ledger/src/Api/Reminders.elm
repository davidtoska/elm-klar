module Api.Reminders exposing
    ( Aged
    , AgedDoc
    , Candidate
    , Letter
    , Run
    , agedDecoder
    , candidateDecoder
    , letterDecoder
    , runDecoder
    )

{-| Reminders as the server sends them (S29): the invoices a run may remind now, the reminders that
went out, one letter with everything it prints, and what is owed by age at a date.
-}

import Api.Customers
import Api.Invoices
import Api.Json exposing (andMap, moneyIn, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias Candidate =
    { id : Int
    , number : String
    , customerId : Int
    , customerName : String
    , dueDate : String
    , daysLate : Int
    , outstanding : Money
    , level : Int
    , lastReminder : String
    }


candidateDecoder : Decoder Candidate
candidateDecoder =
    Decode.succeed Candidate
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "customerId" Decode.int
        |> req "customerName" Decode.string
        |> req "dueDate" Decode.string
        |> req "daysLate" Decode.int
        |> andMap (moneyIn "currency" "outstanding")
        |> req "level" Decode.int
        |> req "lastReminderAt" Decode.string


type alias Run =
    { id : Int
    , count : Int
    , totalFee : Money
    , skipped : Int
    , items : List Api.Invoices.Reminder
    }


runDecoder : Decoder Run
runDecoder =
    Decode.succeed Run
        |> req "id" Decode.int
        |> req "count" Decode.int
        |> andMap (nokMoney "totalFee")
        |> req "skipped" Decode.int
        |> req "items" (Decode.list Api.Invoices.reminderDecoder)


type alias Letter =
    { reminder : Api.Invoices.Reminder
    , invoice : Api.Invoices.Invoice
    , customer : Api.Customers.Customer
    , company : Api.Invoices.Company
    }


letterDecoder : Decoder Letter
letterDecoder =
    Decode.map4 Letter
        (Decode.field "reminder" Api.Invoices.reminderDecoder)
        (Decode.field "invoice" Api.Invoices.invoiceDecoder)
        (Decode.field "customer" Api.Customers.customerDecoder)
        (Decode.field "company" Api.Invoices.companyDecoder)


type alias AgedDoc =
    { id : Int
    , number : String
    , partyId : Int
    , partyName : String
    , dueDate : String
    , daysLate : Int
    , bucket : Int
    , amount : Money
    }


type alias Aged =
    { side : String
    , at : String
    , docs : List AgedDoc
    , buckets : List Money
    , total : Money
    , account : String
    , balance : Money
    }


agedDecoder : Decoder Aged
agedDecoder =
    Decode.succeed Aged
        |> req "side" Decode.string
        |> req "at" Decode.string
        |> req "items"
            (Decode.list
                (Decode.succeed AgedDoc
                    |> req "id" Decode.int
                    |> req "number" Decode.string
                    |> req "partyId" Decode.int
                    |> req "partyName" Decode.string
                    |> req "dueDate" Decode.string
                    |> req "daysLate" Decode.int
                    |> req "bucket" Decode.int
                    |> andMap (nokMoney "amount")
                )
            )
        |> andMap (Decode.field "buckets" (Decode.list (Klar.Money.minorDecoder Klar.Money.nok)))
        |> andMap (nokMoney "total")
        |> req "accountCode" Decode.string
        |> andMap (nokMoney "balance")
