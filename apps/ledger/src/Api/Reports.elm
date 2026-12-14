module Api.Reports exposing (AuditRow, Dashboard, Period, auditRowDecoder, dashboardDecoder, periodDecoder)

{-| What the dashboard, the periods page and the audit log read (written in run B4; S18, S21
and S22 replace them).
-}

import Api.Json exposing (andMap, nokMoney, posixDecoder, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)
import Time


type alias Period =
    { id : Int
    , label : String
    , start : String
    , end : String
    , status : String
    , requestedBy : String
    , requestedAt : String
    , closedBy : String
    , closedAt : String
    , note : String
    , entries : Int
    , drafts : Int
    }


type alias AuditRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , action : String
    , entity : String
    , entityId : Maybe Int
    , detail : String
    }


{-| The dashboard figures, in NOK minor units; `aged` is the receivables by age.
-}
type alias Dashboard =
    { asOf : String
    , months : List { month : String, revenue : Money, expenses : Money }
    , aged : List { label : String, amount : Money }
    , cash : Money
    , receivables : Money
    , overdueCount : Int
    , overdueTotal : Money
    , openPeriods : Int
    , closingPeriods : Int
    , draftInvoices : Int
    , unmatchedBank : Int
    }


periodDecoder : Decoder Period
periodDecoder =
    Decode.succeed Period
        |> req "id" Decode.int
        |> req "label" Decode.string
        |> req "start" Decode.string
        |> req "end" Decode.string
        |> req "status" Decode.string
        |> req "requestedBy" Decode.string
        |> req "requestedAt" Decode.string
        |> req "closedBy" Decode.string
        |> req "closedAt" Decode.string
        |> req "note" Decode.string
        |> req "entries" Decode.int
        |> req "drafts" Decode.int


auditRowDecoder : Decoder AuditRow
auditRowDecoder =
    Decode.succeed AuditRow
        |> req "id" Decode.int
        |> req "at" posixDecoder
        |> req "userName" Decode.string
        |> req "action" Decode.string
        |> req "entity" Decode.string
        |> req "entityId" (Decode.nullable Decode.int)
        |> req "detail" Decode.string


dashboardDecoder : Decoder Dashboard
dashboardDecoder =
    let
        month =
            Decode.map3 (\m r e -> { month = m, revenue = r, expenses = e })
                (Decode.field "month" Decode.string)
                (nokMoney "revenue")
                (nokMoney "expenses")

        bucket name key =
            Decode.map (\amount -> { label = key, amount = amount }) (Decode.at [ "aged", "totals", name ] (Money.minorDecoder Money.nok))

        count name =
            Decode.at [ "counts", name ] Decode.int
    in
    Decode.succeed Dashboard
        |> req "asOf" Decode.string
        |> req "months" (Decode.list month)
        |> andMap
            (Decode.map5 (\a b c d e -> [ a, b, c, d, e ])
                (bucket "current" "current")
                (bucket "days1to30" "1-30")
                (bucket "days31to60" "31-60")
                (bucket "days61to90" "61-90")
                (bucket "over90" "90+")
            )
        |> andMap (nokMoney "cash")
        |> andMap (nokMoney "receivables")
        |> req "overdueCount" Decode.int
        |> andMap (nokMoney "overdueTotal")
        |> andMap (count "openPeriods")
        |> andMap (count "closingPeriods")
        |> andMap (count "draftInvoices")
        |> andMap (count "unmatchedBank")
