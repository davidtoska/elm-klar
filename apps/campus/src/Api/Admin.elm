module Api.Admin exposing
    ( AuditChange
    , AuditRow
    , Band
    , Grant
    , Roles
    , School
    , Term
    , User
    , auditRowDecoder
    , rolesDecoder
    , schoolDecoder
    , termDatesDecoder
    , userDecoder
    )

{-| The types and decoders of administration (S22): users, the roles map, the audit list and the
school settings. No transport here.
-}

import Api.Json exposing (maybeInt, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date
import Time


type alias User =
    { id : Int
    , name : String
    , email : String
    , role : String
    , active : Bool
    , staffId : Maybe Int
    , version : Int
    }


type alias Grant =
    { name : String, area : String, roles : List String }


type alias Roles =
    { roles : List String, permissions : List Grant }


type alias AuditChange =
    { field : String, from : String, to : String }


type alias AuditRow =
    { id : Int
    , at : Time.Posix
    , user : String
    , action : String
    , entity : String
    , entityId : Maybe Int
    , summary : String
    , changes : List AuditChange
    }


type alias Band =
    { mark : String, minBp : Int }


type alias Term =
    { id : Int, name : String, startsOn : String, endsOn : String, status : String, version : Int }


type alias School =
    { version : Int
    , registerLockDays : Int
    , absenceLimitBp : Int
    , absenceWarnBp : Int
    , absenceLimitFromYear : Int
    , portalShowsRunningAverage : Bool
    , bands : List Band
    , terms : List Term
    , periods : List ( Int, Int, Int )
    }


userDecoder : Decoder User
userDecoder =
    Decode.succeed User
        |> req "id" Decode.int
        |> req "name" Decode.string
        |> req "email" Decode.string
        |> req "role" Decode.string
        |> req "active" Decode.bool
        |> (\d -> Decode.map2 (|>) (maybeInt "staffId") d)
        |> req "version" Decode.int


rolesDecoder : Decoder Roles
rolesDecoder =
    Decode.map2 Roles
        (Decode.field "roles" (Decode.list Decode.string))
        (Decode.field "permissions"
            (Decode.list
                (Decode.map3 Grant
                    (Decode.field "name" Decode.string)
                    (Decode.field "area" Decode.string)
                    (Decode.field "roles" (Decode.list Decode.string))
                )
            )
        )


{-| Any scalar of a stored change, as the text the diff shows; null is empty.
-}
scalar : Decoder String
scalar =
    Decode.oneOf
        [ Decode.string
        , Decode.map String.fromInt Decode.int
        , Decode.map String.fromFloat Decode.float
        , Decode.map
            (\b ->
                if b then
                    "true"

                else
                    "false"
            )
            Decode.bool
        , Decode.null ""
        ]


{-| The detail of an audit row: a list of `{ field, from, to }`; anything else is no changes.
-}
changesDecoder : Decoder (List AuditChange)
changesDecoder =
    Decode.oneOf
        [ Decode.list
            (Decode.map3 AuditChange
                (Decode.field "field" Decode.string)
                (Decode.oneOf [ Decode.field "from" scalar, Decode.succeed "" ])
                (Decode.oneOf [ Decode.field "to" scalar, Decode.succeed "" ])
            )
        , Decode.succeed []
        ]


auditRowDecoder : Decoder AuditRow
auditRowDecoder =
    Decode.succeed AuditRow
        |> req "id" Decode.int
        |> req "at" (Decode.string |> Decode.map (\s -> Maybe.withDefault (Time.millisToPosix 0) (isoToPosix s)))
        |> req "user" Decode.string
        |> req "action" Decode.string
        |> req "entity" Decode.string
        |> (\d -> Decode.map2 (|>) (maybeInt "entityId") d)
        |> req "summary" Decode.string
        |> (\d -> Decode.map2 (|>) (Decode.oneOf [ Decode.field "detail" changesDecoder, Decode.succeed [] ]) d)


isoToPosix : String -> Maybe Time.Posix
isoToPosix text =
    Date.posixFromIso text


schoolDecoder : Decoder School
schoolDecoder =
    Decode.succeed School
        |> req "version" Decode.int
        |> req "registerLockDays" Decode.int
        |> req "absenceLimitBp" Decode.int
        |> req "absenceWarnBp" Decode.int
        |> req "absenceLimitFromYear" Decode.int
        |> req "portalShowsRunningAverage" Decode.bool
        |> req "bands" (Decode.list (Decode.map2 Band (Decode.field "mark" Decode.string) (Decode.field "minBp" Decode.int)))
        |> req "terms"
            (Decode.list
                (Decode.map6 Term
                    (Decode.field "id" Decode.int)
                    (Decode.field "name" Decode.string)
                    (Decode.field "startsOn" Decode.string)
                    (Decode.field "endsOn" Decode.string)
                    (Decode.field "status" Decode.string)
                    (Decode.field "version" Decode.int)
                )
            )
        |> req "periods"
            (Decode.list
                (Decode.map3 (\n a b -> ( n, a, b ))
                    (Decode.field "number" Decode.int)
                    (Decode.field "startsMin" Decode.int)
                    (Decode.field "endsMin" Decode.int)
                )
            )


{-| The answer of PUT `/api/terms/{id}/dates`.
-}
termDatesDecoder : Decoder ( Int, String, String )
termDatesDecoder =
    Decode.map3 (\v a b -> ( v, a, b ))
        (Decode.field "version" Decode.int)
        (Decode.field "startsOn" Decode.string)
        (Decode.field "endsOn" Decode.string)
