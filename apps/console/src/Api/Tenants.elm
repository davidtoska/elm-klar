module Api.Tenants exposing (Overview, Tenant, TrailRow, countries, listParams, overviewDecoder, plans, regions, statuses, tenantDecoder)

{-| The Tenants list: the row, its decoder, the closed sets the filters offer, and the mapping
from the filter bar's rule to the server's one-parameter-per-filter query (COMMON 1.12).
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Klar.Money as Money exposing (Money)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Tenant =
    { id : Int
    , slug : String
    , name : String
    , country : String
    , region : String
    , status : String
    , planKey : String
    , seats : Int
    , mrr : Money
    , tags : List String
    , createdAt : Time.Posix
    , lastActivityAt : Time.Posix
    }


{-| One tenant for its overview page (`GET /api/tenants/{id}`).
-}
type alias Overview =
    { id : Int
    , slug : String
    , name : String
    , status : String
    , planKey : String
    , country : String
    , orgNumber : String
    , vatId : String
    , billingEmail : String
    , seats : Int
    , mrr : Money
    , createdAt : Time.Posix
    , members : Int
    , activeMembers : Int
    , pendingInvitations : Int
    , suspendedReason : String
    , suspendedByName : String
    , trail : List TrailRow
    }


{-| One row of the tenant's audit trail, newest first, for "Recent activity".
-}
type alias TrailRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , action : String
    , summary : String
    }


trailDecoder : Decoder TrailRow
trailDecoder =
    Decode.map5 TrailRow
        (Decode.field "id" Decode.int)
        (Decode.field "at" Json.momentOr)
        (Decode.field "userName" Decode.string)
        (Decode.field "action" Decode.string)
        (Decode.field "summary" Decode.string)


overviewDecoder : Decoder Overview
overviewDecoder =
    Decode.map8 (\id slug name status planKey country orgNumber vatId -> { id = id, slug = slug, name = name, status = status, planKey = planKey, country = country, orgNumber = orgNumber, vatId = vatId })
        (Decode.field "id" Decode.int)
        (Decode.field "slug" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "status" Decode.string)
        (Decode.field "planKey" Decode.string)
        (Decode.field "country" Decode.string)
        (Decode.field "orgNumber" Decode.string)
        (Decode.field "vatId" Decode.string)
        |> Decode.andThen
            (\head ->
                Decode.map8
                    (\billingEmail seats mrr createdAt members activeMembers pending reason ->
                        { id = head.id
                        , slug = head.slug
                        , name = head.name
                        , status = head.status
                        , planKey = head.planKey
                        , country = head.country
                        , orgNumber = head.orgNumber
                        , vatId = head.vatId
                        , billingEmail = billingEmail
                        , seats = seats
                        , mrr = mrr
                        , createdAt = createdAt
                        , members = members
                        , activeMembers = activeMembers
                        , pendingInvitations = pending
                        , suspendedReason = reason
                        , suspendedByName = ""
                        , trail = []
                        }
                    )
                    (Decode.field "billingEmail" Decode.string)
                    (Decode.field "seats" Decode.int)
                    (Decode.field "mrrNokMinor" (Money.minorDecoder Money.nok))
                    (Decode.field "createdAt" Json.momentOr)
                    (Decode.at [ "counts", "members" ] Decode.int)
                    (Decode.at [ "counts", "activeMembers" ] Decode.int)
                    (Decode.at [ "counts", "pendingInvitations" ] Decode.int)
                    (Decode.field "suspendedReason" Decode.string)
            )
        |> Decode.andThen
            (\overview ->
                Decode.map2 (\by trail -> { overview | suspendedByName = by, trail = trail })
                    (Decode.field "suspendedByName" Decode.string)
                    (Decode.oneOf [ Decode.field "trail" (Decode.list trailDecoder), Decode.succeed [] ])
            )


statuses : List String
statuses =
    [ "trial", "active", "suspended", "cancelled", "pendingDeletion" ]


plans : List String
plans =
    [ "free", "starter", "growth", "scale", "enterprise" ]


countries : List String
countries =
    [ "NO", "SE", "DK", "DE", "GB", "US", "NL", "FI" ]


regions : List String
regions =
    [ "eu", "us" ]


tenantDecoder : Decoder Tenant
tenantDecoder =
    Decode.map8 Tenant
        (Decode.field "id" Decode.int)
        (Decode.field "slug" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "country" Decode.string)
        (Decode.field "region" Decode.string)
        (Decode.field "status" Decode.string)
        (Decode.field "planKey" Decode.string)
        (Decode.field "seats" Decode.int)
        |> Decode.andThen
            (\partial ->
                Decode.map4 (\mrr tags created active -> partial mrr tags created active)
                    (Decode.field "mrrNokMinor" (Money.minorDecoder Money.nok))
                    (Decode.field "tags" (Decode.list Decode.string))
                    (Decode.field "createdAt" Json.momentOr)
                    (Decode.field "lastActivityAt" Json.momentOr)
            )


{-| The query parameters a request's rule stands for: `status`, `plan`, `country` and `region`
as comma-separated values; `tag`; `from` and `to` on the created date; `mrrMin` and `mrrMax`
in minor units (the field is written in whole kroner).
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    List.concat
        [ List.filterMap (choice fields request.rule) [ "status", "plan", "country", "region" ]
        , conditions fields request.rule
        ]


choice : List (Rule.Field row) -> Rule.Rule -> String -> Maybe ( String, String )
choice fields rule name =
    Rule.valuesOf fields name rule
        |> Maybe.andThen
            (\values ->
                if List.isEmpty values then
                    Nothing

                else
                    Just ( name, String.join "," values )
            )


{-| The conditions straight under the root "all of" group of the settled rule.
-}
conditions : List (Rule.Field row) -> Rule.Rule -> List ( String, String )
conditions fields rule =
    case Rule.settled fields rule of
        Rule.GroupRule group ->
            if group.combinator == Rule.All && not group.negated then
                List.filterMap condition group.children

            else
                []

        Rule.ConditionRule _ ->
            []


condition : Rule.Rule -> Maybe ( String, String )
condition node =
    case node of
        Rule.ConditionRule c ->
            case ( c.field, c.operator, c.values ) of
                ( "tag", Rule.Is, [ value ] ) ->
                    Just ( "tag", value )

                ( "created", Rule.OnOrAfter, [ value ] ) ->
                    Just ( "from", value )

                ( "created", Rule.OnOrBefore, [ value ] ) ->
                    Just ( "to", value )

                ( "mrr", Rule.GreaterOrEqual, [ value ] ) ->
                    Maybe.map (\minor -> ( "mrrMin", minor )) (kronerToMinor value)

                ( "mrr", Rule.LessOrEqual, [ value ] ) ->
                    Maybe.map (\minor -> ( "mrrMax", minor )) (kronerToMinor value)

                _ ->
                    Nothing

        Rule.GroupRule _ ->
            Nothing


kronerToMinor : String -> Maybe String
kronerToMinor value =
    String.toFloat value
        |> Maybe.map (\kroner -> String.fromInt (max 0 (round (kroner * 100))))
