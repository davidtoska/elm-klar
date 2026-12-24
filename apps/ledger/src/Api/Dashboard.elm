module Api.Dashboard exposing
    ( Aged
    , AgedBucket
    , Bank
    , Cash
    , Classes
    , CloseStatus
    , ForYou
    , Forecast
    , ForecastWeek
    , Invoiced
    , Months
    , Payables
    , Receivables
    , ResultTile
    , Vat
    , agedDecoder
    , bankDecoder
    , cashDecoder
    , classesDecoder
    , closeDecoder
    , forYouDecoder
    , forecastDecoder
    , invoicedDecoder
    , monthsDecoder
    , payablesDecoder
    , receivablesDecoder
    , resultDecoder
    , vatDecoder
    )

{-| What the tiles of the dashboard read, one decoder per `GET /api/reports/dashboard/:tile`.
Every amount is NOK minor units.
-}

import Api.Json exposing (andMap, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias Cash =
    { balance : Money }


type alias Receivables =
    { total : Money, overdue : Money, overdueCount : Int }


type alias Vat =
    { term : String, from : String, to : String, dueDate : String, payable : Money }


type alias ResultTile =
    { month : String, result : Money, previous : Money, marginBp : Int }


type alias Bank =
    { open : Int }


type alias Invoiced =
    { amount : Money, previous : Money, count : Int, from : String, to : String }


type alias Months =
    List { month : String, revenue : Money, expenses : Money }


type alias AgedBucket =
    { key : String, amount : Money, dueFrom : String, dueTo : String }


type alias Aged =
    List AgedBucket


type alias ForecastWeek =
    { start : String, receipts : Money, payments : Money, balance : Money }


type alias Forecast =
    List ForecastWeek


type alias Classes =
    List { class : String, amount : Money }


type alias ForYou =
    { drafts : Int, overdueCustomers : Int, approvals : Int, approvalPeriod : Int, empty : Bool, bills : Int, billsGross : Money }


{-| The oldest period that has ended and is not closed; `Nothing` when everything is closed.
-}
type alias CloseStatus =
    Maybe { id : Int, label : String, status : String, failing : Int, total : Int, due : String, overdue : Bool }


cashDecoder : Decoder Cash
cashDecoder =
    Decode.map Cash (nokMoney "balance")


{-| What is owed to suppliers: approved bills that are not paid.
-}
type alias Payables =
    Receivables


payablesDecoder : Decoder Payables
payablesDecoder =
    receivablesDecoder


receivablesDecoder : Decoder Receivables
receivablesDecoder =
    Decode.succeed Receivables
        |> andMap (nokMoney "total")
        |> andMap (nokMoney "overdue")
        |> req "overdueCount" Decode.int


vatDecoder : Decoder Vat
vatDecoder =
    Decode.succeed Vat
        |> req "term" Decode.string
        |> req "from" Decode.string
        |> req "to" Decode.string
        |> req "dueDate" Decode.string
        |> andMap (nokMoney "payable")


resultDecoder : Decoder ResultTile
resultDecoder =
    Decode.succeed ResultTile
        |> req "month" Decode.string
        |> andMap (nokMoney "result")
        |> andMap (nokMoney "previous")
        |> req "marginBp" Decode.int


bankDecoder : Decoder Bank
bankDecoder =
    Decode.map Bank (Decode.field "open" Decode.int)


invoicedDecoder : Decoder Invoiced
invoicedDecoder =
    Decode.succeed Invoiced
        |> andMap (nokMoney "amount")
        |> andMap (nokMoney "previous")
        |> req "count" Decode.int
        |> req "from" Decode.string
        |> req "to" Decode.string


monthsDecoder : Decoder Months
monthsDecoder =
    Decode.field "months"
        (Decode.list
            (Decode.map3 (\m r e -> { month = m, revenue = r, expenses = e })
                (Decode.field "month" Decode.string)
                (nokMoney "revenue")
                (nokMoney "expenses")
            )
        )


agedDecoder : Decoder Aged
agedDecoder =
    Decode.field "buckets"
        (Decode.list
            (Decode.succeed AgedBucket
                |> req "key" Decode.string
                |> andMap (nokMoney "amount")
                |> req "dueFrom" Decode.string
                |> req "dueTo" Decode.string
            )
        )


forecastDecoder : Decoder Forecast
forecastDecoder =
    Decode.field "weeks"
        (Decode.list
            (Decode.succeed ForecastWeek
                |> req "start" Decode.string
                |> andMap (nokMoney "receipts")
                |> andMap (nokMoney "payments")
                |> andMap (nokMoney "balance")
            )
        )


classesDecoder : Decoder Classes
classesDecoder =
    Decode.field "classes"
        (Decode.list
            (Decode.map2 (\c a -> { class = c, amount = a })
                (Decode.field "class" Decode.string)
                (nokMoney "amount")
            )
        )


forYouDecoder : Decoder ForYou
forYouDecoder =
    Decode.succeed ForYou
        |> req "drafts" Decode.int
        |> req "overdueCustomers" Decode.int
        |> req "approvals" Decode.int
        |> req "approvalPeriod" Decode.int
        |> req "empty" Decode.bool
        |> req "bills" Decode.int
        |> andMap (nokMoney "billsGross")


closeDecoder : Decoder CloseStatus
closeDecoder =
    Decode.field "period"
        (Decode.nullable
            (Decode.succeed (\id label status failing total due overdue -> { id = id, label = label, status = status, failing = failing, total = total, due = due, overdue = overdue })
                |> req "id" Decode.int
                |> req "label" Decode.string
                |> req "status" Decode.string
                |> req "failing" Decode.int
                |> req "total" Decode.int
                |> req "due" Decode.string
                |> req "overdue" Decode.bool
            )
        )
