module Api.Admin exposing (AuditDetail, AuditFilters, AuditRow, Matrix, Named, Options, Permission, Person, auditDetailDecoder, auditFiltersDecoder, auditPageDecoder, matrixDecoder, optionsDecoder, peopleDecoder, send)

{-| People, the permission matrix and the audit log (H25): `P/memberships`, `P/permissions`,
`P/people/options`, `P/audit`, `P/audit-filters` and `P/audit-entries/{id}`.
-}

import Api exposing (Failure)
import Api.Records exposing (Change, Outcome)
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.ServerList as ServerList


type alias Named =
    { id : String, name : String }


{-| `limit` is in NOK minor units; `Nothing` on a person who `approves` means no limit.
-}
type alias Person =
    { id : String
    , revision : Int
    , status : String
    , actor : String
    , name : String
    , email : String
    , jobTitle : String
    , role : String
    , scope : String
    , scopeTitle : String
    , approves : Bool
    , limit : Maybe Int
    , warehouses : List Named
    , lastSeen : String
    }


and : Decoder a -> Decoder (a -> b) -> Decoder b
and =
    D.map2 (|>)


field : String -> Decoder a -> Decoder (a -> b) -> Decoder b
field name decoder =
    and (D.field name decoder)


namedDecoder : Decoder Named
namedDecoder =
    D.map2 Named (D.field "value" D.string) (D.field "label" D.string)


personDecoder : Decoder Person
personDecoder =
    D.succeed Person
        |> field "id" D.string
        |> field "revision" D.int
        |> field "status" D.string
        |> field "actor" D.string
        |> field "name" D.string
        |> field "email" D.string
        |> field "jobTitle" D.string
        |> field "role" D.string
        |> field "scope" D.string
        |> field "scopeTitle" D.string
        |> field "approves" D.bool
        |> field "limit" (D.nullable D.int)
        |> field "warehouses" (D.list namedDecoder)
        |> field "lastSeen" D.string


answer : Decoder row -> Decoder (ServerList.Answer row)
answer row =
    D.map2 (\rows total -> { rows = rows, total = Just total }) (D.field "items" (D.list row)) (D.field "total" D.int)


peopleDecoder : Decoder (ServerList.Answer Person)
peopleDecoder =
    answer personDecoder


type alias Options =
    { roles : List String, approving : List String, customers : List Named, suppliers : List Named, warehouses : List Named }


optionsDecoder : Decoder Options
optionsDecoder =
    D.map5 Options
        (D.field "roles" (D.list D.string))
        (D.field "approving" (D.list D.string))
        (D.field "customers" (D.list namedDecoder))
        (D.field "suppliers" (D.list namedDecoder))
        (D.field "warehouses" (D.list namedDecoder))


{-| `kind` is the kind of record an action is for, or "" for a right to a whole area.
-}
type alias Permission =
    { name : String, label : String, kind : String, roles : List String }


type alias Matrix =
    { roles : List String, permissions : List Permission }


matrixDecoder : Decoder Matrix
matrixDecoder =
    D.map2 Matrix
        (D.field "roles" (D.list D.string))
        (D.field "permissions"
            (D.list
                (D.map4 Permission
                    (D.field "name" D.string)
                    (D.field "label" D.string)
                    (D.field "kind" D.string)
                    (D.field "roles" (D.list D.string))
                )
            )
        )


type alias AuditRow =
    { id : Int, at : String, actor : String, actorName : String, action : String, kind : String, number : String, record : String, summary : String, origin : String, actionLabel : String }


auditRowDecoder : Decoder AuditRow
auditRowDecoder =
    D.succeed AuditRow
        |> field "id" D.int
        |> field "at" D.string
        |> field "actor" D.string
        |> field "actorName" D.string
        |> field "action" D.string
        |> field "kind" D.string
        |> field "number" D.string
        |> field "record" D.string
        |> field "summary" D.string
        |> field "origin" D.string
        |> field "actionLabel" D.string


auditPageDecoder : Decoder (ServerList.Answer AuditRow)
auditPageDecoder =
    answer auditRowDecoder


type alias AuditFilters =
    { actors : List Named, actions : List Named, kinds : List Named }


auditFiltersDecoder : Decoder AuditFilters
auditFiltersDecoder =
    D.map3 AuditFilters
        (D.field "actors" (D.list namedDecoder))
        (D.field "actions" (D.list namedDecoder))
        (D.field "kinds" (D.list namedDecoder))


{-| One entry with what changed; `hidden` says that the person may not read this kind of record.
-}
type alias AuditDetail =
    { changes : List Change, hidden : Bool }


auditDetailDecoder : Decoder AuditDetail
auditDetailDecoder =
    let
        shown =
            D.oneOf [ D.map Just D.string, D.null Nothing, D.map (E.encode 0 >> Just) D.value ]

        optional name decoder fallback =
            D.oneOf [ D.field name decoder, D.succeed fallback ]
    in
    D.map2 AuditDetail
        (D.field "detail" (optional "changes" (D.list (D.map3 Change (D.field "field" D.string) (optional "from" shown Nothing) (optional "to" shown Nothing))) []))
        (D.field "hidden" D.bool)


{-| One membership command; no id adds a person. The command id is also the Idempotency-Key, so a
retry after a lost answer changes nothing twice.
-}
send : (String -> String) -> { key : String, id : String, revision : Int, action : String, fields : List ( String, String ) } -> (Result Failure Outcome -> msg) -> Cmd msg
send scope command toMsg =
    Api.command command.key
        (scope
            (if command.id == "" then
                "memberships"

             else
                "memberships/" ++ command.id ++ "/commands"
            )
        )
        (E.object
            [ ( "id", E.string command.key )
            , ( "action", E.string command.action )
            , ( "revision", E.int command.revision )
            , ( "fields", E.object (List.map (Tuple.mapSecond E.string) command.fields) )
            ]
        )
        Api.Records.outcomeDecoder
        toMsg
