module Api.Journal exposing (Audit, Entry, EntryLine, EntryRow, auditDecoder, entryDecoder, entryRowDecoder)

{-| Journal entries as the server sends them: the row of the list, and the entry with its lines
and its trail.
-}

import Api.Json exposing (andMap, moneyIn, nokMoney, optional, posixDecoder, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)
import Time


type alias EntryRow =
    { id : Int
    , number : String
    , date : String
    , memo : String
    , memoNb : String
    , currency : String
    , total : Int
    , baseTotal : Money
    , lines : Int
    , status : String
    , source : String
    , createdBy : String
    }


{-| A row of the audit trail shown on a record's page.
-}
type alias Audit =
    { id : Int
    , at : Time.Posix
    , userName : String
    , action : String
    , detail : String
    }


type alias EntryLine =
    { id : Int
    , accountId : Int
    , accountCode : String
    , accountName : String
    , accountNameNb : String
    , debit : Money
    , credit : Money
    , baseDebit : Money
    , baseCredit : Money
    , memo : String
    , memoNb : String
    , vatCode : String
    , generated : Bool
    }


type alias Entry =
    { id : Int
    , number : String
    , date : String
    , memo : String
    , memoNb : String
    , currency : String
    , total : Money
    , baseTotal : Money
    , status : String
    , source : String
    , sourceId : Maybe Int
    , createdBy : String
    , period : String
    , periodId : Int
    , periodStatus : String
    , ratePpm : Int
    , reversesId : Maybe Int
    , reversesNumber : String
    , reversedById : Maybe Int
    , reversedByNumber : String
    , lines : List EntryLine
    , trail : List Audit
    , bankAccountId : Int
    , bankLine : String
    }


entryRowDecoder : Decoder EntryRow
entryRowDecoder =
    Decode.succeed EntryRow
        |> req "id" Decode.int
        |> req "number" Decode.string
        |> req "date" Decode.string
        |> req "memo" Decode.string
        |> optional "memoNb" Decode.string ""
        |> req "currency" Decode.string
        |> req "total" Decode.int
        |> andMap (nokMoney "baseTotal")
        |> req "lines" Decode.int
        |> req "status" Decode.string
        |> req "source" Decode.string
        |> req "createdBy" Decode.string


auditDecoder : Decoder Audit
auditDecoder =
    Decode.succeed Audit
        |> req "id" Decode.int
        |> req "at" posixDecoder
        |> req "userName" Decode.string
        |> req "action" Decode.string
        |> req "detail" Decode.string


entryLineDecoder : String -> Decoder EntryLine
entryLineDecoder code =
    let
        major name =
            Decode.field name (Money.minorDecoder (Money.currency code |> Maybe.withDefault Money.nok))
    in
    Decode.succeed EntryLine
        |> req "id" Decode.int
        |> req "accountId" Decode.int
        |> req "accountCode" Decode.string
        |> req "accountName" Decode.string
        |> req "accountNameNb" Decode.string
        |> andMap (major "debit")
        |> andMap (major "credit")
        |> andMap (nokMoney "baseDebit")
        |> andMap (nokMoney "baseCredit")
        |> req "memo" Decode.string
        |> optional "memoNb" Decode.string ""
        |> req "vatCode" Decode.string
        |> req "generated" Decode.bool


entryDecoder : Decoder Entry
entryDecoder =
    Decode.field "currency" Decode.string
        |> Decode.andThen
            (\code ->
                Decode.succeed Entry
                    |> req "id" Decode.int
                    |> req "number" Decode.string
                    |> req "date" Decode.string
                    |> req "memo" Decode.string
                    |> optional "memoNb" Decode.string ""
                    |> req "currency" Decode.string
                    |> andMap (moneyIn "currency" "total")
                    |> andMap (nokMoney "baseTotal")
                    |> req "status" Decode.string
                    |> req "source" Decode.string
                    |> req "sourceId" (Decode.nullable Decode.int)
                    |> req "createdBy" Decode.string
                    |> req "period" Decode.string
                    |> req "periodId" Decode.int
                    |> req "periodStatus" Decode.string
                    |> req "ratePpm" Decode.int
                    |> req "reversesId" (Decode.nullable Decode.int)
                    |> req "reversesNumber" Decode.string
                    |> req "reversedById" (Decode.nullable Decode.int)
                    |> req "reversedByNumber" Decode.string
                    |> req "lineItems" (Decode.list (entryLineDecoder code))
                    |> req "trail" (Decode.list auditDecoder)
                    |> req "bankAccountId" Decode.int
                    |> req "bankLine" Decode.string
            )
