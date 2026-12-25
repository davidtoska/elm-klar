module Api.Invoices exposing
    ( BankAccount
    , BulkResult
    , BulkSummary
    , Company
    , CreditNoteRef
    , Invoice
    , InvoiceLine
    , InvoiceRow
    , Payment
    , Reminder
    , Summary
    , bankAccountsDecoder
    , bulkDecoder
    , companyDecoder
    , invoiceDecoder
    , invoiceRowDecoder
    , reminderDecoder
    , summaryDecoder
    )

{-| Invoices and credit notes as the server sends them: the row of the list, and the invoice
with its lines, payments and trail.
-}

import Api.Journal exposing (Audit, auditDecoder)
import Api.Json exposing (andMap, moneyIn, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)


type alias InvoiceRow =
    { id : Int
    , number : String
    , kind : String
    , customerId : Int
    , customerName : String
    , issueDate : String
    , dueDate : String
    , currency : String
    , status : String
    , net : Money
    , vat : Money
    , gross : Money
    , paid : Money
    , outstanding : Money
    , overdue : Bool
    , fees : Money
    , credited : Money
    , holdUntil : String
    , holdReason : String
    }


{-| The four tiles above the list (`GET /api/invoices/summary`); every amount is in NOK.
-}
type alias Summary =
    { outstanding : Money
    , outstandingCount : Int
    , overdue : Money
    , overdueCount : Int
    , drafts : Int
    , issuedThisMonth : Int
    , issuedThisMonthAmount : Money
    }


summaryDecoder : Decoder Summary
summaryDecoder =
    Decode.succeed Summary
        |> andMap (Api.Json.nokMoney "outstandingBase")
        |> req "outstandingCount" Decode.int
        |> andMap (Api.Json.nokMoney "overdueBase")
        |> req "overdueCount" Decode.int
        |> req "drafts" Decode.int
        |> req "issuedThisMonth" Decode.int
        |> andMap (Api.Json.nokMoney "issuedThisMonthBase")


type alias BulkResult =
    { id : Int
    , ok : Bool
    , number : String
    , code : String
    , message : String
    }


type alias BulkSummary =
    { results : List BulkResult
    , issued : Int
    , refused : Int
    }


bulkDecoder : Decoder BulkSummary
bulkDecoder =
    Decode.succeed BulkSummary
        |> req "results"
            (Decode.list
                (Decode.succeed BulkResult
                    |> req "id" Decode.int
                    |> req "ok" Decode.bool
                    |> req "number" Decode.string
                    |> req "code" Decode.string
                    |> req "message" Decode.string
                )
            )
        |> req "issued" Decode.int
        |> req "refused" Decode.int


{-| An account the money of a payment can arrive on: an active, postable asset account in the 19xx
group of the chart (`GET /api/meta`).
-}
type alias BankAccount =
    { id : Int
    , code : String
    , name : String
    , nameNb : String
    }


bankAccountsDecoder : Decoder (List BankAccount)
bankAccountsDecoder =
    Decode.field "chart"
        (Decode.list
            (Decode.map4 (\kind postable active account -> ( kind == "asset" && postable && active && String.startsWith "19" account.code, account ))
                (Decode.field "kind" Decode.string)
                (Decode.field "postable" Decode.bool)
                (Decode.field "active" Decode.bool)
                (Decode.map4 BankAccount
                    (Decode.field "id" Decode.int)
                    (Decode.field "code" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "nameNb" Decode.string)
                )
            )
        )
        |> Decode.map (List.filter Tuple.first >> List.map Tuple.second)


type alias InvoiceLine =
    { id : Int
    , creditedQuantity : Int
    , creditedNet : Money
    , creditedVat : Money
    , description : String
    , quantity : Int
    , unitPrice : Money
    , vatBp : Int
    , net : Money
    , vat : Money
    , vatCode : String
    , unit : String
    , discountBp : Int
    , productId : Maybe Int
    , accountId : Maybe Int
    }


{-| The seller printed on every invoice (`GET /api/company`).
-}
type alias Company =
    { name : String
    , orgNo : String
    , vatRegistered : Bool
    , address : String
    , postalCode : String
    , city : String
    , bankAccountNo : String
    , iban : String
    , termsDays : Int
    , reminderFee : Money
    , reminderFeeMax : Money
    }


companyDecoder : Decoder Company
companyDecoder =
    Decode.succeed Company
        |> req "name" Decode.string
        |> req "orgNo" Decode.string
        |> req "vatRegistered" Decode.bool
        |> req "address" Decode.string
        |> req "postalCode" Decode.string
        |> req "city" Decode.string
        |> req "bankAccountNo" Decode.string
        |> req "iban" Decode.string
        |> req "invoiceTermsDays" Decode.int
        |> andMap (Api.Json.nokMoney "reminderFee")
        |> andMap (Api.Json.nokMoney "reminderFeeMax")


type alias CreditNoteRef =
    { id : Int
    , number : String
    }


type alias Payment =
    { id : Int
    , date : String
    , amount : Money
    , by : String
    , kind : String
    }


type alias Reminder =
    { id : Int
    , invoiceId : Int
    , invoiceNumber : String
    , customerName : String
    , level : Int
    , sentAt : String
    , sentBy : String
    , fee : Money
    , newDueDate : String
    , cancelled : Bool
    , outstanding : Money
    }


reminderDecoder : Decoder Reminder
reminderDecoder =
    Decode.succeed Reminder
        |> req "id" Decode.int
        |> req "invoiceId" Decode.int
        |> req "invoiceNumber" Decode.string
        |> req "customerName" Decode.string
        |> req "level" Decode.int
        |> req "sentAt" (Decode.map (String.left 10) Decode.string)
        |> req "sentBy" Decode.string
        |> andMap (moneyIn "currency" "fee")
        |> req "newDueDate" Decode.string
        |> req "cancelled" Decode.bool
        |> andMap (moneyIn "currency" "outstanding")


type alias Invoice =
    { row : InvoiceRow
    , ratePpm : Int
    , creditOf : Maybe Int
    , creditNotes : List CreditNoteRef
    , customerAdvance : Money
    , entryId : Maybe Int
    , note : String
    , revision : Int
    , createdBy : String
    , createdById : Int
    , kid : String
    , customerNumber : String
    , creditOfNumber : String
    , lines : List InvoiceLine
    , payments : List Payment
    , reminders : List Reminder
    , trail : List Audit
    , warnings : List String
    }


invoiceRowDecoder : Decoder InvoiceRow
invoiceRowDecoder =
    Decode.succeed InvoiceRow
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "kind" Decode.string
        |> req "customerId" Decode.int
        |> req "customerName" Decode.string
        |> req "issueDate" Decode.string
        |> req "dueDate" Decode.string
        |> req "currency" Decode.string
        |> req "status" Decode.string
        |> andMap (moneyIn "currency" "net")
        |> andMap (moneyIn "currency" "vat")
        |> andMap (moneyIn "currency" "gross")
        |> andMap (moneyIn "currency" "paid")
        |> andMap (moneyIn "currency" "outstanding")
        |> req "overdue" Decode.bool
        |> andMap (moneyIn "currency" "fees")
        |> andMap (moneyIn "currency" "credited")
        |> req "holdUntil" Decode.string
        |> req "holdReason" Decode.string


invoiceDecoder : Decoder Invoice
invoiceDecoder =
    Decode.field "currency" Decode.string
        |> Decode.andThen
            (\code ->
                let
                    currency =
                        Money.currency code |> Maybe.withDefault Money.nok

                    amount name =
                        Decode.field name (Money.minorDecoder currency)

                    lineDecoder =
                        Decode.succeed InvoiceLine
                            |> req "id" Decode.int
                            |> req "creditedQuantity" Decode.int
                            |> andMap (amount "creditedNet")
                            |> andMap (amount "creditedVat")
                            |> req "description" Decode.string
                            |> req "quantity" Decode.int
                            |> andMap (amount "unitPrice")
                            |> req "vatBp" Decode.int
                            |> andMap (amount "net")
                            |> andMap (amount "vat")
                            |> req "vatCode" Decode.string
                            |> req "unit" Decode.string
                            |> req "discountBp" Decode.int
                            |> req "productId" (Decode.nullable Decode.int)
                            |> req "accountId" (Decode.nullable Decode.int)

                    paymentDecoder =
                        Decode.succeed Payment
                            |> req "id" Decode.int
                            |> req "date" Decode.string
                            |> andMap (amount "amount")
                            |> req "by" Decode.string
                            |> req "kind" Decode.string
                in
                Decode.succeed Invoice
                    |> andMap invoiceRowDecoder
                    |> req "ratePpm" Decode.int
                    |> req "creditOf" (Decode.nullable Decode.int)
                    |> req "creditNotes" (Decode.list (Decode.map2 CreditNoteRef (Decode.field "id" Decode.int) (Decode.field "number" Decode.string)))
                    |> andMap (Api.Json.nokMoney "customerAdvance")
                    |> req "entryId" (Decode.nullable Decode.int)
                    |> req "note" Decode.string
                    |> req "version" Decode.int
                    |> req "createdBy" Decode.string
                    |> req "createdById" Decode.int
                    |> req "kid" Decode.string
                    |> req "customerNumber" Decode.string
                    |> req "creditOfNumber" Decode.string
                    |> req "lines" (Decode.list lineDecoder)
                    |> req "payments" (Decode.list paymentDecoder)
                    |> req "reminders" (Decode.list reminderDecoder)
                    |> req "trail" (Decode.list auditDecoder)
                    |> andMap (Decode.oneOf [ Decode.field "warnings" (Decode.list Decode.string), Decode.succeed [] ])
            )
