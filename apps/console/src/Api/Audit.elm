module Api.Audit exposing
    ( Row
    , decoder
    , listParams
    , tenantListPath
    )

{-| The audit log (`GET /api/audit`, `GET /api/tenants/{id}/audit`): the row of a list, and the
filter bar's fields as the server's parameters. A detail answers the same shape with `detail`
(the changed fields) filled in.
-}

import Api.Json as Json
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Time


type alias Row =
    { id : Int
    , at : Time.Posix
    , userId : Int
    , userName : String
    , actorKind : String
    , action : String
    , entity : String
    , entityId : Int
    , summary : String
    , tenantId : Int
    , tenantName : String
    , ip : String
    , userAgent : String
    , onBehalfOfId : Int
    , onBehalfOfName : String
    , changes : List Change
    }


type alias Change =
    { field : String
    , before : Maybe String
    , after : Maybe String
    }


decoder : Decoder Row
decoder =
    Decode.map8
        (\id at userId userName actorKind action entity entityId ->
            \summary tenantId tenantName ip userAgent onBehalfOfId onBehalfOfName changes ->
                Row id at userId userName actorKind action entity entityId summary tenantId tenantName ip userAgent onBehalfOfId onBehalfOfName changes
        )
        (Decode.field "id" Decode.int)
        (Decode.field "at" Json.momentOr)
        (Decode.field "userId" Decode.int)
        (Decode.field "userName" Decode.string)
        (Decode.field "actorKind" Decode.string)
        (Decode.field "action" Decode.string)
        (Decode.field "entity" Decode.string)
        (Decode.field "entityId" Decode.int)
        |> Decode.andThen
            (\partial ->
                Decode.map8 partial
                    (Decode.field "summary" Decode.string)
                    (Decode.field "tenantId" Decode.int)
                    (Decode.field "tenantName" Decode.string)
                    (Decode.field "ip" Decode.string)
                    (Decode.field "userAgent" Decode.string)
                    (Decode.field "onBehalfOfId" Decode.int)
                    (Decode.field "onBehalfOfName" Decode.string)
                    (Decode.oneOf [ Decode.at [ "detail", "changes" ] (Decode.list changeDecoder), Decode.succeed [] ])
            )


changeDecoder : Decoder Change
changeDecoder =
    Decode.map3 Change
        (Decode.field "field" Decode.string)
        (Decode.oneOf [ Decode.field "from" (Decode.nullable valueText), Decode.succeed Nothing ])
        (Decode.oneOf [ Decode.field "to" (Decode.nullable valueText), Decode.succeed Nothing ])


{-| Any JSON value as the text a diff shows.
-}
valueText : Decoder String
valueText =
    Decode.oneOf
        [ Decode.string
        , Decode.map String.fromInt Decode.int
        , Decode.map String.fromFloat Decode.float
        , Decode.map
            (\flag ->
                if flag then
                    "true"

                else
                    "false"
            )
            Decode.bool
        , Decode.map (Encode.encode 0) Decode.value
        ]


tenantListPath : Int -> String
tenantListPath id =
    "tenants/" ++ String.fromInt id ++ "/audit"


{-| The filter bar's `entity`, `actor` and `behalf` fields as the server's `entity`,
`actorKind` and `impersonated` parameters. The two "all from..." links of the detail
drawer set the search text, which the server matches on the name and the address.
-}
listParams : List (Rule.Field row) -> ServerList.Request -> List ( String, String )
listParams fields request =
    let
        many name =
            Rule.valuesOf fields name request.rule |> Maybe.map (String.join ",")

        one name =
            Rule.valuesOf fields name request.rule |> Maybe.andThen List.head
    in
    List.filterMap identity
        [ many "entity" |> Maybe.map (\value -> ( "entity", value ))
        , one "actor" |> Maybe.map (\value -> ( "actorKind", value ))
        , one "behalf" |> Maybe.map (\_ -> ( "impersonated", "true" ))
        ]
