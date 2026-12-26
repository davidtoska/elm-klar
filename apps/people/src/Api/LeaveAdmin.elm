module Api.LeaveAdmin exposing
    ( BalanceRow
    , HolidayAdded
    , Policies
    , Policy
    , PolicyAnswer
    , TypeName
    , YearTotal
    , balanceRowDecoder
    , holidayAddedDecoder
    , policiesDecoder
    , policyAnswerDecoder
    , policyDecoder
    , yearTotalsDecoder
    )

{-| The leave administration endpoints: policies, company days off, the balances of
everyone and the year-end totals. Amounts are centidays.
-}

import Api exposing (andMap)
import Json.Decode as D exposing (Decoder)


type alias Policy =
    { id : Int
    , code : String
    , country : String
    , method : String
    , annualC : Int
    , extraFromAge : Int
    , extraC : Int
    , carryCapC : Int
    , carryExpiry : String
    , halfDays : Bool
    , minNoticeDays : Int
    , maxDays : Int
    , negativeLimitC : Int
    , statutoryMinC : Int
    , version : Int
    }


type alias TypeName =
    { code : String, nameEn : String, nameNb : String, hasBalance : Bool }


type alias Policies =
    { items : List Policy, types : List TypeName, countries : List String }


type alias PolicyAnswer =
    { policy : Policy, warnings : List String }


type alias HolidayAdded =
    { country : String, day : String, requests : Int, returnedC : Int }


type alias BalanceRow =
    { id : Int, number : String, name : String, department : String, vacationC : Maybe Int, careC : Maybe Int }


type alias YearTotal =
    { code : String, people : Int, carryC : Int, expiredC : Int }


policyDecoder : Decoder Policy
policyDecoder =
    D.succeed Policy
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "type" D.string)
        |> andMap (D.field "country" D.string)
        |> andMap (D.field "method" D.string)
        |> andMap (D.field "annualC" D.int)
        |> andMap (D.field "extraFromAge" D.int)
        |> andMap (D.field "extraC" D.int)
        |> andMap (D.field "carryCapC" D.int)
        |> andMap (D.field "carryExpiry" D.string)
        |> andMap (D.field "halfDays" D.bool)
        |> andMap (D.field "minNoticeDays" D.int)
        |> andMap (D.field "maxDays" D.int)
        |> andMap (D.field "negativeLimitC" D.int)
        |> andMap (D.field "statutoryMinC" D.int)
        |> andMap (D.field "version" D.int)


policiesDecoder : Decoder Policies
policiesDecoder =
    D.map3 Policies
        (D.field "items" (D.list policyDecoder))
        (D.field "types"
            (D.list
                (D.map4 TypeName
                    (D.field "code" D.string)
                    (D.field "nameEn" D.string)
                    (D.field "nameNb" D.string)
                    (D.field "hasBalance" D.bool)
                )
            )
        )
        (D.field "countries" (D.list D.string))


policyAnswerDecoder : Decoder PolicyAnswer
policyAnswerDecoder =
    D.map2 PolicyAnswer
        (D.field "policy" policyDecoder)
        (D.field "warnings" (D.list (D.field "message" D.string)))


holidayAddedDecoder : Decoder HolidayAdded
holidayAddedDecoder =
    D.map4 HolidayAdded
        (D.field "country" D.string)
        (D.field "day" D.string)
        (D.field "requests" D.int)
        (D.field "returnedC" D.int)


balanceRowDecoder : Decoder BalanceRow
balanceRowDecoder =
    let
        cards =
            D.oneOf [ D.field "balances" (D.list (D.map2 Tuple.pair (D.field "type" D.string) (D.field "availableC" D.int))), D.succeed [] ]

        find code list =
            list |> List.filter (\( c, _ ) -> c == code) |> List.head |> Maybe.map Tuple.second
    in
    D.map5 (\id number name department list -> BalanceRow id number name department (find "vacation" list) (find "care" list))
        (D.field "id" D.int)
        (D.field "number" D.string)
        (D.field "name" D.string)
        (D.field "department" D.string)
        cards


yearTotalsDecoder : Decoder (List YearTotal)
yearTotalsDecoder =
    D.field "items"
        (D.list
            (D.map4 YearTotal
                (D.field "type" D.string)
                (D.field "people" D.int)
                (D.field "carryC" D.int)
                (D.field "expiredC" D.int)
            )
        )
