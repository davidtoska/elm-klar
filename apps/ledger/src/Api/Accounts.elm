module Api.Accounts exposing
    ( Account
    , Line
    , LinesAnswer
    , TrendPoint
    , accountDecoder
    , lineDecoder
    , linesAnswerDecoder
    , nameIn
    , netOf
    , nokOf
    , trendDecoder
    )

{-| The chart of accounts, the lines of one account and its monthly trend, as the server sends them.
-}

import Api.Json exposing (andMap, nokMoney, optional, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)


type alias Account =
    { id : Int
    , code : String
    , name : String
    , nameNb : String
    , kind : String
    , parentId : Maybe Int
    , parentName : String
    , postable : Bool
    , active : Bool
    , revision : Int
    , balance : Money
    , children : Int
    , vatCode : String
    , systemKey : String
    }


accountDecoder : Decoder Account
accountDecoder =
    Decode.succeed Account
        |> req "id" Decode.int
        |> req "code" Decode.string
        |> req "name" Decode.string
        |> req "nameNb" Decode.string
        |> req "kind" Decode.string
        |> req "parentId" (Decode.nullable Decode.int)
        |> req "parentName" Decode.string
        |> req "postable" Decode.bool
        |> req "active" Decode.bool
        |> req "version" Decode.int
        |> andMap (nokMoney "balance")
        |> req "children" Decode.int
        |> req "vatCode" Decode.string
        |> req "systemKey" Decode.string


{-| The name of an account in the language of the person: Norwegian when the account has one.
-}
nameIn : Locale -> Account -> String
nameIn locale account =
    Locale.pick locale
        { nb =
            if String.isEmpty account.nameNb then
                account.name

            else
                account.nameNb
        , en = account.name
        }


{-| Kroner from minor units (øre).
-}
nokOf : Int -> Money
nokOf minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


{-| Debit minus credit of a posting, in øre.
-}
netOf : Line -> Int
netOf line =
    Money.toMinor line.debit - Money.toMinor line.credit


{-| One posting on the ledger of an account. `balance` is absent when a counterparty filter is set.
-}
type alias Line =
    { id : Int
    , entryId : Int
    , number : String
    , date : String
    , memo : String
    , memoNb : String
    , debit : Money
    , credit : Money
    , balance : Maybe Money
    }


lineDecoder : Decoder Line
lineDecoder =
    Decode.succeed Line
        |> req "id" Decode.int
        |> req "entryId" Decode.int
        |> req "number" Decode.string
        |> req "date" Decode.string
        |> req "memo" Decode.string
        |> optional "memoNb" Decode.string ""
        |> andMap (nokMoney "debit")
        |> andMap (nokMoney "credit")
        |> andMap (Decode.maybe (nokMoney "balance"))


{-| The figures of the whole filtered range, which the footer of one page cannot give.
-}
type alias LinesAnswer =
    { rows : List Line
    , total : Int
    , opening : Money
    , closing : Money
    , debit : Money
    , credit : Money
    }


linesAnswerDecoder : Decoder LinesAnswer
linesAnswerDecoder =
    Decode.succeed LinesAnswer
        |> req "items" (Decode.list lineDecoder)
        |> req "total" Decode.int
        |> andMap (nokMoney "opening")
        |> andMap (nokMoney "closing")
        |> andMap (nokMoney "debit")
        |> andMap (nokMoney "credit")


{-| The closing balance at the end of one month.
-}
type alias TrendPoint =
    { month : String
    , balance : Money
    }


trendDecoder : Decoder (List TrendPoint)
trendDecoder =
    Decode.field "items"
        (Decode.list
            (Decode.map2 TrendPoint
                (Decode.field "month" Decode.string)
                (nokMoney "balance")
            )
        )
