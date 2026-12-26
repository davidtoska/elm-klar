module Api.Fees exposing
    ( Account
    , Detail
    , FeeItem
    , Invoice
    , Line
    , Payer
    , Payment
    , Totals
    , accountDecoder
    , currencyCode
    , detailDecoder
    , feeItemNow
    , feeItemsDecoder
    , invoiceDecoder
    , paymentDecoder
    , totalsDecoder
    )

{-| Invoices, payments and the price list (S30). An amount is a whole number of the currency's minor unit
on the wire and a `Money` here, so two currencies cannot be added by mistake.
-}

import Api.Json exposing (maybeInt, maybeString, req)
import Api.People exposing (Trail)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)


type alias Invoice =
    { id : Int
    , version : Int
    , number : String
    , kid : String
    , studentId : Int
    , student : String
    , studentNumber : String
    , guardianId : Int
    , guardian : String
    , term : String
    , kind : String
    , status : String
    , currency : Money.Currency
    , total : Money
    , paid : Money
    , balance : Money
    , note : String
    , voidReason : String
    , overdue : Bool
    , credited : Money
    , reminders : Int
    , creditsNumber : String
    , creditsId : Maybe Int
    , lastRemindedOn : Maybe String
    , termId : Maybe Int
    , issuedOn : Maybe String
    , dueOn : Maybe String
    }


type alias Line =
    { id : Int, description : String, quantity : Int, unit : Money, amount : Money, feeItemId : Maybe Int }


type alias Payment =
    { id : Int
    , invoiceId : Int
    , number : String
    , student : String
    , receivedOn : String
    , method : String
    , reference : String
    , recordedBy : String
    , reversed : Bool
    , reverseReason : String
    , amount : Money
    }


type alias Detail =
    { invoice : Invoice, lines : List Line, payments : List Payment, credits : List CreditNote, trail : List Trail }


{-| A credit note written on the invoice.
-}
type alias CreditNote =
    { id : Int, number : String, issuedOn : String, reason : String, amount : Money }


{-| The sums of a whole list in one currency.
-}
type alias Totals =
    { total : Money, balance : Money }


type alias Payer =
    { id : Int, name : String, billing : Bool }


{-| The invoices of one student or guardian, what is open per currency, and for a student who can pay.
-}
type alias Account =
    { invoices : List Invoice, balances : List Money, payers : List Payer, currency : Money.Currency }


type alias FeeItem =
    { id : Int
    , version : Int
    , code : String
    , name : String
    , kind : String
    , per : String
    , active : Bool
    , yearLevel : Maybe Int
    , currency : Money.Currency
    , amount : Money
    }


currencyCode : Money.Currency -> String
currencyCode =
    Money.currencyCode


currency : Decoder Money.Currency
currency =
    Decode.field "currency" Decode.string
        |> Decode.andThen
            (\code ->
                case Money.currency code of
                    Just known ->
                        Decode.succeed known

                    Nothing ->
                        Decode.fail ("unknown currency " ++ code)
            )


minor : String -> Money.Currency -> Decoder (Money -> b) -> Decoder b
minor name unit =
    req name (Money.minorDecoder unit)


invoiceDecoder : Decoder Invoice
invoiceDecoder =
    currency
        |> Decode.andThen
            (\unit ->
                Decode.succeed Invoice
                    |> req "id" Decode.int
                    |> req "version" Decode.int
                    |> req "number" Decode.string
                    |> req "kid" Decode.string
                    |> req "studentId" Decode.int
                    |> req "student" Decode.string
                    |> req "studentNumber" Decode.string
                    |> req "guardianId" Decode.int
                    |> req "guardian" Decode.string
                    |> req "term" Decode.string
                    |> req "kind" Decode.string
                    |> req "status" Decode.string
                    |> Decode.map2 (|>) (Decode.succeed unit)
                    |> minor "totalMinor" unit
                    |> minor "paidMinor" unit
                    |> minor "balanceMinor" unit
                    |> req "note" Decode.string
                    |> req "voidReason" Decode.string
                    |> req "overdue" Decode.bool
                    |> minor "creditedMinor" unit
                    |> req "reminderLevel" Decode.int
                    |> req "creditsNumber" Decode.string
                    |> Decode.map2 (|>) (maybeInt "creditsId")
                    |> Decode.map2 (|>) (maybeString "lastRemindedOn")
                    |> Decode.map2 (|>) (maybeInt "termId")
                    |> Decode.map2 (|>) (maybeString "issuedOn")
                    |> Decode.map2 (|>) (maybeString "dueOn")
            )


paymentDecoder : Decoder Payment
paymentDecoder =
    currency
        |> Decode.andThen
            (\unit ->
                Decode.succeed Payment
                    |> req "id" Decode.int
                    |> req "invoiceId" Decode.int
                    |> req "number" Decode.string
                    |> req "student" Decode.string
                    |> req "receivedOn" Decode.string
                    |> req "method" Decode.string
                    |> req "reference" Decode.string
                    |> req "recordedBy" Decode.string
                    |> req "reversed" Decode.bool
                    |> req "reverseReason" Decode.string
                    |> minor "amountMinor" unit
            )


detailDecoder : Decoder Detail
detailDecoder =
    invoiceDecoder
        |> Decode.andThen
            (\invoice ->
                Decode.map4 (Detail invoice)
                    (Decode.field "lines"
                        (Decode.list
                            (Decode.map6 Line
                                (Decode.field "id" Decode.int)
                                (Decode.field "description" Decode.string)
                                (Decode.field "quantity" Decode.int)
                                (Decode.field "unitMinor" (Money.minorDecoder invoice.currency))
                                (Decode.field "amountMinor" (Money.minorDecoder invoice.currency))
                                (maybeInt "feeItemId")
                            )
                        )
                    )
                    (Decode.field "payments" (Decode.list paymentDecoder))
                    (Decode.field "credits"
                        (Decode.list
                            (Decode.map5 CreditNote
                                (Decode.field "id" Decode.int)
                                (Decode.field "number" Decode.string)
                                (Decode.field "issuedOn" Decode.string)
                                (Decode.field "reason" Decode.string)
                                (Decode.field "amountMinor" (Money.minorDecoder invoice.currency))
                            )
                        )
                    )
                    Api.People.trailDecoder
            )


totalsDecoder : Decoder (List Totals)
totalsDecoder =
    Decode.field "totals"
        (Decode.list
            (currency
                |> Decode.andThen
                    (\unit ->
                        Decode.map2 Totals
                            (Decode.field "totalMinor" (Money.minorDecoder unit))
                            (Decode.field "balanceMinor" (Money.minorDecoder unit))
                    )
            )
        )


accountDecoder : Decoder Account
accountDecoder =
    Decode.map4 Account
        (Decode.field "items" (Decode.list invoiceDecoder))
        (Decode.field "balances" (Decode.list (currency |> Decode.andThen (\unit -> Decode.field "balanceMinor" (Money.minorDecoder unit)))))
        (Decode.oneOf
            [ Decode.field "payers"
                (Decode.list (Decode.map3 Payer (Decode.field "id" Decode.int) (Decode.field "name" Decode.string) (Decode.field "billing" Decode.bool)))
            , Decode.succeed []
            ]
        )
        (Decode.oneOf [ currency, Decode.succeed Money.nok ])


{-| An item with what the server holds now, which is all a refused save sends: the rest of an item never changes.
-}
feeItemNow : FeeItem -> Decoder FeeItem
feeItemNow item =
    Decode.map4 (\version name amount active -> { item | version = version, name = name, amount = amount, active = active })
        (Decode.field "version" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "amountMinor" (Money.minorDecoder item.currency))
        (Decode.field "active" Decode.bool)


feeItemsDecoder : Decoder (List FeeItem)
feeItemsDecoder =
    Decode.list
        (currency
            |> Decode.andThen
                (\unit ->
                    Decode.succeed FeeItem
                        |> req "id" Decode.int
                        |> req "version" Decode.int
                        |> req "code" Decode.string
                        |> req "name" Decode.string
                        |> req "kind" Decode.string
                        |> req "per" Decode.string
                        |> req "active" (Decode.oneOf [ Decode.bool, Decode.map (\n -> n == 1) Decode.int ])
                        |> Decode.map2 (|>) (maybeInt "yearLevel")
                        |> Decode.map2 (|>) (Decode.succeed unit)
                        |> minor "amountMinor" unit
                )
        )
