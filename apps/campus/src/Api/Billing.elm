module Api.Billing exposing
    ( Document
    , Head
    , Preview
    , PreviewRow
    , Report
    , Statement
    , documentDecoder
    , previewDecoder
    , reportDecoder
    , statementDecoder
    )

{-| The answers of the billing run, the fee report and the printed fee documents (S31). Amounts are
decoded with the currency that stands beside them.
-}

import Api.Fees as Fees exposing (Account, Detail)
import Api.Json exposing (req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)


type alias PreviewRow =
    { studentId : Int
    , student : String
    , yearLevel : Int
    , guardian : String
    , tuition : Money
    , activity : Money
    , discount : Money
    , total : Money
    }


type alias Preview =
    { term : String
    , toInvoice : Int
    , already : Int
    , withoutPayer : Int
    , siblings : Int
    , totals : List ( Int, Money )
    , rows : List PreviewRow
    }


{-| `aged` is a row per year level with the amount of every age, in the order of `Copy.Fees.ages`.
-}
type alias Report =
    { currency : String
    , aged : List { yearLevel : Int, invoices : Int, ages : List Money, total : Money }
    , total : Money
    , overdue : Money
    , thisMonth : Money
    , lastMonth : Money
    , collected : List { month : String, amount : Money }
    }


type alias Head =
    { school : String, account : String, payer : String, address : String, postal : String, today : String }


type alias Document =
    { head : Head, detail : Detail }


type alias Statement =
    { head : Head, account : Account, payments : List Fees.Payment }


money : Money.Currency -> String -> Decoder Money
money unit name =
    Decode.field name (Money.minorDecoder unit)


unitOf : (Money.Currency -> Decoder a) -> Decoder a
unitOf build =
    Decode.field "currency" Decode.string
        |> Decode.andThen (Money.currency >> Maybe.map build >> Maybe.withDefault (Decode.fail "unknown currency"))


previewDecoder : Decoder Preview
previewDecoder =
    Decode.succeed Preview
        |> req "term" Decode.string
        |> req "toInvoice" Decode.int
        |> req "alreadyInvoiced" Decode.int
        |> req "withoutPayer" Decode.int
        |> req "siblingDiscounts" Decode.int
        |> req "totals" (Decode.list (unitOf (\unit -> Decode.map2 Tuple.pair (Decode.field "invoices" Decode.int) (money unit "totalMinor"))))
        |> req "rows"
            (Decode.list
                (unitOf
                    (\unit ->
                        Decode.map8 PreviewRow
                            (Decode.field "studentId" Decode.int)
                            (Decode.field "student" Decode.string)
                            (Decode.field "yearLevel" Decode.int)
                            (Decode.field "guardian" Decode.string)
                            (money unit "tuitionMinor")
                            (money unit "activityMinor")
                            (money unit "discountMinor")
                            (money unit "totalMinor")
                    )
                )
            )


reportDecoder : Decoder Report
reportDecoder =
    unitOf
        (\unit ->
            Decode.map7 Report
                (Decode.field "currency" Decode.string)
                (Decode.field "aged"
                    (Decode.list
                        (Decode.map4 (\level invoices ages total -> { yearLevel = level, invoices = invoices, ages = ages, total = total })
                            (Decode.field "yearLevel" Decode.int)
                            (Decode.field "invoices" Decode.int)
                            (Decode.field "bucketsMinor" (Decode.list (Money.minorDecoder unit)))
                            (money unit "totalMinor")
                        )
                    )
                )
                (money unit "totalMinor")
                (money unit "overdueMinor")
                (money unit "thisMonthMinor")
                (money unit "lastMonthMinor")
                (Decode.field "collected"
                    (Decode.list (Decode.map2 (\month amount -> { month = month, amount = amount }) (Decode.field "month" Decode.string) (money unit "amountMinor")))
                )
        )


headDecoder : Decoder Head
headDecoder =
    Decode.map6 Head
        (Decode.field "school" Decode.string)
        (Decode.field "account" Decode.string)
        (Decode.field "payer" Decode.string)
        (Decode.field "address" Decode.string)
        (Decode.field "postal" Decode.string)
        (Decode.field "today" Decode.string)


documentDecoder : Decoder Document
documentDecoder =
    Decode.map2 Document (Decode.field "head" headDecoder) (Decode.field "invoice" Fees.detailDecoder)


statementDecoder : Decoder Statement
statementDecoder =
    Decode.map3 Statement (Decode.field "head" headDecoder) Fees.accountDecoder (Decode.field "payments" (Decode.list Fees.paymentDecoder))
