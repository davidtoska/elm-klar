module Api.Deliveries exposing
    ( Attempt
    , Brief
    , BulkResult
    , Day
    , Detail
    , Row
    , Target(..)
    , Tested
    , bulkBody
    , bulkDecoder
    , cap
    , dateParams
    , dayListDecoder
    , detailDecoder
    , detailPath
    , encodeViews
    , examplesDecoder
    , listParams
    , rowDecoder
    , savedViewsDecoder
    , statuses
    , testedDecoder
    )

{-| The delivery log and the delivery inspector: a row of the list (with its attempts, for the
expanded row), one delivery with every attempt and the headers that were signed, the answer of a
bulk resend, and the mapping from the filter bar's rule to the server's query (COMMON 1.12).
-}

import Api.Json as Json
import Api.Tenants as Tenants
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Rule as Rule
import Klar.SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Time


statuses : List String
statuses =
    [ "pending", "retrying", "delivered", "failed" ]


type alias Brief =
    { n : Int
    , kind : String
    , at : Time.Posix
    , statusCode : Int
    , durationMs : Int
    , error : String
    }


type alias Row =
    { rowId : Int
    , id : String
    , eventId : String
    , eventType : String
    , tenantId : Int
    , tenantName : String
    , endpointId : Int
    , endpointHost : String
    , status : String
    , attempts : Int
    , nextAttemptAt : Maybe Time.Posix
    , statusCode : Int
    , durationMs : Int
    , createdAt : Time.Posix
    , attemptList : List Brief
    }


briefDecoder : Decoder Brief
briefDecoder =
    Decode.map6 Brief
        (Decode.field "n" Decode.int)
        (Decode.field "kind" Decode.string)
        (Decode.field "at" Json.momentOr)
        (Decode.field "statusCode" Decode.int)
        (Decode.field "durationMs" Decode.int)
        (Decode.field "error" Decode.string)


rowDecoder : Decoder Row
rowDecoder =
    Decode.map8
        (\rowId id eventId eventType tenantId tenantName endpointId endpointHost ->
            \status attempts next ( code, ms ) createdAt list ->
                Row rowId id eventId eventType tenantId tenantName endpointId endpointHost status attempts next code ms createdAt list
        )
        (Decode.field "rowId" Decode.int)
        (Decode.field "id" Decode.string)
        (Decode.field "eventId" Decode.string)
        (Decode.field "type" Decode.string)
        (Decode.field "tenantId" Decode.int)
        (Decode.field "tenantName" Decode.string)
        (Decode.field "endpointId" Decode.int)
        (Decode.field "endpointHost" Decode.string)
        |> Decode.andThen
            (\partial ->
                Decode.map6 partial
                    (Decode.field "status" Decode.string)
                    (Decode.field "attempts" Decode.int)
                    (Decode.field "nextAttemptAt" (Decode.nullable Json.moment))
                    (Decode.map2 Tuple.pair (Decode.field "statusCode" Decode.int) (Decode.field "durationMs" Decode.int))
                    (Decode.field "createdAt" Json.momentOr)
                    (Decode.oneOf [ Decode.field "attemptList" (Decode.list briefDecoder), Decode.succeed [] ])
            )



-- ONE DELIVERY


type alias Attempt =
    { n : Int
    , kind : String
    , at : Time.Posix
    , signedAt : Int
    , signature : String
    , statusCode : Int
    , durationMs : Int
    , error : String
    , responseBody : String
    , headers : List ( String, String )
    }


type alias Detail =
    { delivery : Row
    , eventId : String
    , eventType : String
    , eventAt : Time.Posix
    , payload : Decode.Value
    , endpointUrl : String
    , endpointStatus : String
    , disabledReason : String
    , secretLast4 : String
    , attempts : List Attempt
    , body : String
    }


attemptDecoder : Decoder Attempt
attemptDecoder =
    Decode.map8
        (\n kind at signedAt signature code ms error ->
            \responseBody headers -> Attempt n kind at signedAt signature code ms error responseBody headers
        )
        (Decode.field "n" Decode.int)
        (Decode.field "kind" Decode.string)
        (Decode.field "at" Json.momentOr)
        (Decode.field "signedAt" Decode.int)
        (Decode.field "signature" Decode.string)
        (Decode.field "statusCode" Decode.int)
        (Decode.field "durationMs" Decode.int)
        (Decode.field "error" Decode.string)
        |> Decode.andThen
            (\partial ->
                Decode.map2 partial
                    (Decode.field "responseBody" Decode.string)
                    (Decode.field "headers"
                        (Decode.list
                            (Decode.map2 Tuple.pair (Decode.field "name" Decode.string) (Decode.field "value" Decode.string))
                        )
                    )
            )


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map8
        (\delivery eventId eventType eventAt payload endpoint attempts body ->
            Detail delivery eventId eventType eventAt payload endpoint.url endpoint.status endpoint.reason endpoint.last4 attempts body
        )
        (Decode.field "delivery" rowDecoder)
        (Decode.at [ "event", "id" ] Decode.string)
        (Decode.at [ "event", "type" ] Decode.string)
        (Decode.at [ "event", "createdAt" ] Json.momentOr)
        (Decode.at [ "event", "payload" ] Decode.value)
        (Decode.field "endpoint"
            (Decode.map4 (\url status reason last4 -> { url = url, status = status, reason = reason, last4 = last4 })
                (Decode.field "url" Decode.string)
                (Decode.field "status" Decode.string)
                (Decode.field "disabledReason" Decode.string)
                (Decode.field "secretLast4" Decode.string)
            )
        )
        (Decode.field "attempts" (Decode.list attemptDecoder))
        (Decode.field "body" Decode.string)


{-| The path of one delivery: the platform's or the organisation's.
-}
detailPath : Maybe Int -> String -> String
detailPath tenant id =
    case tenant of
        Just t ->
            "/api/tenants/" ++ String.fromInt t ++ "/deliveries/" ++ id

        Nothing ->
            "/api/deliveries/" ++ id



-- THE ENDPOINT'S HEALTH


type alias Day =
    { day : String
    , delivered : Int
    , failed : Int
    , waiting : Int
    }


dayListDecoder : Decoder (List Day)
dayListDecoder =
    Decode.field "days"
        (Decode.list
            (Decode.map4 Day
                (Decode.field "day" Decode.string)
                (Decode.field "delivered" Decode.int)
                (Decode.field "failed" Decode.int)
                (Decode.field "waiting" Decode.int)
            )
        )



-- BULK RESEND


type Target
    = Ids (List Int)
    | Matching (List ( String, String )) (List Int)


bulkBody : Target -> Encode.Value
bulkBody target =
    case target of
        Ids ids ->
            Encode.object [ ( "ids", Encode.list Encode.int ids ) ]

        Matching params except ->
            Encode.object
                [ ( "matching", Encode.object (List.map (Tuple.mapSecond Encode.string) params) )
                , ( "except", Encode.list Encode.int except )
                ]


type alias BulkResult =
    { total : Int
    , delivered : Int
    , retrying : Int
    , failed : Int
    , skipped : Int
    }


bulkDecoder : Decoder BulkResult
bulkDecoder =
    Decode.map5 BulkResult
        (Decode.field "total" Decode.int)
        (Decode.field "delivered" Decode.int)
        (Decode.field "retrying" Decode.int)
        (Decode.field "failed" Decode.int)
        (Decode.field "skipped" Decode.int)


cap : Int
cap =
    1000


encodeViews : List SavedView -> Encode.Value
encodeViews =
    Tenants.encodeViews


savedViewsDecoder : (String -> String -> String) -> Decoder (List SavedView)
savedViewsDecoder =
    Tenants.savedViewsDecoder



-- THE LIST'S QUERY


{-| The filter bar's rule as the server's parameters: `status`, `type` and `codeClass` (one
value or several), and `from` and `to` for the date of creation.
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    List.filterMap
        (\( field, name ) ->
            Rule.valuesOf fields field request.rule
                |> Maybe.andThen
                    (\values ->
                        if List.isEmpty values then
                            Nothing

                        else
                            Just ( name, String.join "," values )
                    )
        )
        [ ( "status", "status" ), ( "type", "type" ), ( "code", "codeClass" ) ]
        ++ dateParams "created" fields request.rule


{-| "on or after" and "on or before" of a date field as the server's `from` and `to`.
-}
dateParams : String -> List (Rule.Field row) -> Rule.Rule -> List ( String, String )
dateParams field fields rule =
    List.filterMap (dateCondition field fields rule) [ ( Rule.OnOrAfter, "from" ), ( Rule.OnOrBefore, "to" ) ]


dateCondition : String -> List (Rule.Field row) -> Rule.Rule -> ( Rule.Operator, String ) -> Maybe ( String, String )
dateCondition field fields rule ( operator, name ) =
    case Rule.settled fields rule of
        Rule.GroupRule group ->
            if group.combinator == Rule.All && not group.negated then
                group.children
                    |> List.filterMap
                        (\node ->
                            case node of
                                Rule.ConditionRule c ->
                                    if c.field == field && c.operator == operator then
                                        List.head c.values

                                    else
                                        Nothing

                                Rule.GroupRule _ ->
                                    Nothing
                        )
                    |> List.head
                    |> Maybe.map (Tuple.pair name)

            else
                Nothing

        Rule.ConditionRule _ ->
            Nothing



-- THE TEST EVENT


{-| The example payload of every event type, in the catalogue order.
-}
examplesDecoder : Decoder (List ( String, Decode.Value ))
examplesDecoder =
    Decode.field "items"
        (Decode.list (Decode.map2 Tuple.pair (Decode.field "key" Decode.string) (Decode.field "example" Decode.value)))


type alias Tested =
    { deliveryId : String
    , statusCode : Int
    , durationMs : Int
    , error : String
    }


testedDecoder : Decoder Tested
testedDecoder =
    Decode.map4 Tested
        (Decode.field "deliveryPublicId" Decode.string)
        (Decode.at [ "attempt", "statusCode" ] Decode.int)
        (Decode.at [ "attempt", "durationMs" ] Decode.int)
        (Decode.at [ "attempt", "error" ] Decode.string)
