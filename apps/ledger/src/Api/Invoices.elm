module Api.Invoices exposing (Company, Invoice, InvoiceLine, InvoiceRow, Payment, companyDecoder, invoiceDecoder, invoiceRowDecoder)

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
    }


type alias InvoiceLine =
    { description : String
    , quantity : Int
    , unitPrice : Money
    , vatBp : Int
    , net : Money
    , vat : Money
    , vatCode : String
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


type alias Payment =
    { id : Int
    , date : String
    , amount : Money
    , by : String
    }


type alias Invoice =
    { row : InvoiceRow
    , ratePpm : Int
    , creditOf : Maybe Int
    , creditedBy : Maybe Int
    , entryId : Maybe Int
    , note : String
    , revision : Int
    , createdBy : String
    , kid : String
    , customerNumber : String
    , creditOfNumber : String
    , lines : List InvoiceLine
    , payments : List Payment
    , trail : List Audit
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
                            |> req "description" Decode.string
                            |> req "quantity" Decode.int
                            |> andMap (amount "unitPrice")
                            |> req "vatBp" Decode.int
                            |> andMap (amount "net")
                            |> andMap (amount "vat")
                            |> req "vatCode" Decode.string

                    paymentDecoder =
                        Decode.succeed Payment
                            |> req "id" Decode.int
                            |> req "date" Decode.string
                            |> andMap (amount "amount")
                            |> req "by" Decode.string
                in
                Decode.succeed Invoice
                    |> andMap invoiceRowDecoder
                    |> req "ratePpm" Decode.int
                    |> req "creditOf" (Decode.nullable Decode.int)
                    |> req "creditedBy" (Decode.nullable Decode.int)
                    |> req "entryId" (Decode.nullable Decode.int)
                    |> req "note" Decode.string
                    |> req "version" Decode.int
                    |> req "createdBy" Decode.string
                    |> req "kid" Decode.string
                    |> req "customerNumber" Decode.string
                    |> req "creditOfNumber" Decode.string
                    |> req "lines" (Decode.list lineDecoder)
                    |> req "payments" (Decode.list paymentDecoder)
                    |> req "trail" (Decode.list auditDecoder)
            )
