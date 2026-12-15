module Api.Impersonation exposing
    ( Access
    , AuditRow
    , Detail
    , Row
    , accessDecoder
    , detailDecoder
    , listParams
    , rowDecoder
    , startBody
    , startedDecoder
    )

{-| Support sessions ("view as") and the customer's consent to them: the row of the list, the
detail with the session's audit rows, the consent page's answer and the body of a start.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Row =
    { id : Int
    , staffName : String
    , memberId : Int
    , memberName : String
    , tenantId : Int
    , tenantName : String
    , reason : String
    , mode : String
    , startedAt : Time.Posix
    , endsAt : Time.Posix
    , endedAt : Maybe Time.Posix
    , status : String
    , endReason : String
    , writes : Int
    }


type alias AuditRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , actorKind : String
    , action : String
    , summary : String
    , onBehalfOfName : String
    }


type alias Detail =
    { session : Row
    , audit : List AuditRow
    }


{-| The consent page: the choice (`off`, `24h`, `7d`, `open`), when a timed one ends, and the
past sessions of the tenant.
-}
type alias Access =
    { choice : String
    , untilAt : Maybe Time.Posix
    , sessions : List Row
    }


rowDecoder : Decoder Row
rowDecoder =
    Decode.map8
        (\id staffName memberId memberName tenantId tenantName reason mode ->
            \startedAt endsAt endedAt status endReason writes ->
                Row id staffName memberId memberName tenantId tenantName reason mode startedAt endsAt endedAt status endReason writes
        )
        (Decode.field "id" Decode.int)
        (Decode.field "staffName" Decode.string)
        (Decode.field "memberId" Decode.int)
        (Decode.field "memberName" Decode.string)
        (Decode.field "tenantId" Decode.int)
        (Decode.field "tenantName" Decode.string)
        (Decode.field "reason" Decode.string)
        (Decode.field "mode" Decode.string)
        |> Decode.andThen
            (\partial ->
                Decode.map6 partial
                    (Decode.field "startedAt" Json.momentOr)
                    (Decode.field "endsAt" Json.momentOr)
                    (Decode.field "endedAt" (Decode.nullable Json.moment))
                    (Decode.field "status" Decode.string)
                    (Decode.field "endReason" Decode.string)
                    (Decode.field "writes" Decode.int)
            )


auditDecoder : Decoder AuditRow
auditDecoder =
    Decode.map7 AuditRow
        (Decode.field "id" Decode.int)
        (Decode.field "at" Json.momentOr)
        (Decode.field "userName" Decode.string)
        (Decode.field "actorKind" Decode.string)
        (Decode.field "action" Decode.string)
        (Decode.field "summary" Decode.string)
        (Decode.field "onBehalfOfName" Decode.string)


detailDecoder : Decoder Detail
detailDecoder =
    Decode.map2 Detail
        (Decode.field "session" rowDecoder)
        (Decode.field "audit" (Decode.list auditDecoder))


accessDecoder : Decoder Access
accessDecoder =
    Decode.map3 Access
        (Decode.field "choice" Decode.string)
        (Decode.field "untilAt" (Decode.nullable Json.moment))
        (Decode.field "sessions" (Decode.list rowDecoder))


{-| The answer of a start: only that it worked (the page reloads the session).
-}
startedDecoder : Decoder Int
startedDecoder =
    Decode.field "id" Decode.int


startBody : { tenantId : Int, memberId : Int, reason : String, minutes : Int, mode : String } -> Encode.Value
startBody config =
    Encode.object
        [ ( "tenantId", Encode.int config.tenantId )
        , ( "memberId", Encode.int config.memberId )
        , ( "reason", Encode.string (String.trim config.reason) )
        , ( "minutes", Encode.int config.minutes )
        , ( "mode", Encode.string config.mode )
        ]


{-| The filter bar's `status` (active or ended) and `mode` as the server's parameters.
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    let
        one name =
            Rule.valuesOf fields name request.rule |> Maybe.andThen List.head
    in
    List.filterMap identity
        [ one "status" |> Maybe.map (\status -> ( "active", boolText (status == "active") ))
        , one "mode" |> Maybe.map (\mode -> ( "mode", mode ))
        ]


boolText : Bool -> String
boolText flag =
    if flag then
        "true"

    else
        "false"
