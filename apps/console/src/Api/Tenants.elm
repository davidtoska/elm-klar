module Api.Tenants exposing (BulkTarget(..), Overview, Tenant, TrailRow, bulkBody, bulkDecoder, countries, encodeViews, extendBody, extendDecoder, listParams, overviewDecoder, plans, regions, savedViewsDecoder, sharedView, statuses, tenantDecoder)

{-| The Tenants list: the row, its decoder, the closed sets the filters offer, and the mapping
from the filter bar's rule to the server's one-parameter-per-filter query (COMMON 1.12); the
saved views (`/api/saved-views/tenants`) and the body of a bulk action (`/api/tenants/bulk`).
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Money as Money exposing (Money)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Table as Table
import Time
import Url



-- SAVED VIEWS


{-| The person's own views (as `SavedViews.encode` wrote them), then the shared views of the
list, which come as a key, a name and the server's list query and are shared and locked.
`nameOf key name` gives a shared view its name in the person's language.
-}
savedViewsDecoder : (String -> String -> String) -> Decoder (List SavedView)
savedViewsDecoder nameOf =
    Decode.map2 (++)
        (Decode.field "own" (Decode.list SavedViews.decoder)
            |> Decode.map (List.map (\v -> { v | isShared = False, isLocked = False }))
        )
        (Decode.field "shared"
            (Decode.list
                (Decode.map3 (\key name query -> sharedView (nameOf key name) key query)
                    (Decode.field "key" Decode.string)
                    (Decode.field "name" Decode.string)
                    (Decode.field "query" Decode.string)
                )
            )
        )


{-| A shared view from the server's query (`status=trial&sort=created&dir=desc`): every
parameter but `sort` and `dir` is a condition "is" (a comma means "is any of").
-}
sharedView : String -> String -> String -> SavedView
sharedView name key query =
    let
        pairs =
            String.split "&" query
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ k, v ] ->
                                Just ( k, Maybe.withDefault v (Url.percentDecode v) )

                            _ ->
                                Nothing
                    )

        get k =
            pairs |> List.filter (\( n, _ ) -> n == k) |> List.head |> Maybe.map Tuple.second

        sort =
            case get "sort" of
                Just column ->
                    [ ( Table.columnId column
                      , if get "dir" == Just "desc" then
                            Table.Descending

                        else
                            Table.Ascending
                      )
                    ]

                Nothing ->
                    []

        isCondition ( n, v ) =
            case String.split "," v of
                [ one ] ->
                    Rule.is n one

                many ->
                    Rule.isAnyOf n many
    in
    SavedViews.savedView name (Rule.allOf (pairs |> List.filter (\( n, _ ) -> n /= "sort" && n /= "dir") |> List.map isCondition))
        |> SavedViews.withQuery { search = "", sort = sort, filters = [], page = 1, pageSize = 25 }
        |> SavedViews.withKey key
        |> SavedViews.asShared
        |> SavedViews.asLocked


{-| The body of a PUT: only the person's own views; the shared ones are the server's.
-}
encodeViews : List SavedView -> Encode.Value
encodeViews views =
    Encode.object [ ( "own", Encode.list SavedViews.encode (List.filter (not << .isShared) views) ) ]



-- BULK


{-| What a bulk action is for: tenants picked by id, or every tenant the list's query (its
parameters as in the address) matches except some.
-}
type BulkTarget
    = Ids (List Int)
    | Matching (List ( String, String )) (List Int)


bulkBody : { action : String, tag : String } -> BulkTarget -> Encode.Value
bulkBody { action, tag } target =
    Encode.object
        (( "action", Encode.string action )
            :: ( "tag", Encode.string tag )
            :: (case target of
                    Ids ids ->
                        [ ( "ids", Encode.list Encode.int ids ) ]

                    Matching params except ->
                        [ ( "matching", Encode.object (List.map (Tuple.mapSecond Encode.string) params) )
                        , ( "except", Encode.list Encode.int except )
                        ]
               )
        )


{-| The body of `POST /api/tenants/extend-trials`: the target, the days and the reason.
-}
extendBody : { days : Int, reason : String } -> BulkTarget -> Encode.Value
extendBody { days, reason } target =
    Encode.object
        (( "days", Encode.int days )
            :: ( "reason", Encode.string reason )
            :: (case target of
                    Ids ids ->
                        [ ( "ids", Encode.list Encode.int ids ) ]

                    Matching params except ->
                        [ ( "matching", Encode.object (List.map (Tuple.mapSecond Encode.string) params) )
                        , ( "except", Encode.list Encode.int except )
                        ]
               )
        )


extendDecoder : Decoder { extended : Int, skipped : Int }
extendDecoder =
    Decode.map2 (\extended skipped -> { extended = extended, skipped = skipped })
        (Decode.field "extended" Decode.int)
        (Decode.field "skipped" Decode.int)


{-| How many tenants changed, of how many targeted.
-}
bulkDecoder : Decoder { changed : Int, total : Int }
bulkDecoder =
    Decode.map2 (\changed total -> { changed = changed, total = total })
        (Decode.field "changed" Decode.int)
        (Decode.field "total" Decode.int)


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
    , requests7d : Int
    , openInvoices : Int
    , suspendedReason : String
    , suspendedByName : String
    , trail : List TrailRow
    , owner : Maybe { id : Int, name : String }
    , supportOpen : Bool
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
                        , requests7d = 0
                        , openInvoices = 0
                        , suspendedReason = reason
                        , suspendedByName = ""
                        , trail = []
                        , owner = Nothing
                        , supportOpen = False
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
                Decode.map6 (\by trail owner requests open support -> { overview | suspendedByName = by, trail = trail, owner = owner, requests7d = requests, openInvoices = open, supportOpen = support })
                    (Decode.field "suspendedByName" Decode.string)
                    (Decode.oneOf [ Decode.field "trail" (Decode.list trailDecoder), Decode.succeed [] ])
                    (Decode.oneOf
                        [ Decode.field "owner" (Decode.nullable (Decode.map2 (\id name -> { id = id, name = name }) (Decode.field "id" Decode.int) (Decode.field "name" Decode.string)))
                        , Decode.succeed Nothing
                        ]
                    )
                    (Decode.oneOf [ Decode.at [ "counts", "requests7d" ] Decode.int, Decode.succeed 0 ])
                    (Decode.oneOf [ Decode.at [ "counts", "openInvoices" ] Decode.int, Decode.succeed 0 ])
                    (Decode.oneOf [ Decode.field "supportOpen" Decode.bool, Decode.succeed False ])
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
