module Api.Admin exposing
    ( AuditChange
    , AuditRow
    , Duty
    , Member
    , Permission
    , RoleRow
    , Roles
    , TeamRow
    , UserRow
    , answerDecoder
    , auditDecoder
    , dutiesDecoder
    , rolesDecoder
    , teamDecoder
    , teamsDecoder
    , userBody
    , userDecoder
    )

{-| What the administration screens read and send (plan screen 31): the audit trail, people with their
team rows, a team's members, and the role table.
-}

import Api
import Json.Decode as D
import Json.Encode as E
import Klar.ServerList as ServerList
import Time


type alias AuditChange =
    { field : String, from : Maybe String, to : Maybe String }


type alias AuditRow =
    { id : Int
    , at : Time.Posix
    , userName : String
    , action : String
    , entity : String
    , entityId : String
    , summary : String
    , changes : List AuditChange
    }


auditDecoder : D.Decoder AuditRow
auditDecoder =
    D.map8 AuditRow
        (D.field "id" D.int)
        (D.field "at" Api.moment)
        (D.field "userName" D.string)
        (D.field "action" D.string)
        (D.field "entity" D.string)
        (D.field "entityId" D.string)
        (D.field "summary" D.string)
        (D.oneOf [ D.at [ "detail", "changes" ] (D.list changeDecoder), D.succeed [] ])


changeDecoder : D.Decoder AuditChange
changeDecoder =
    D.map3 AuditChange
        (D.field "field" D.string)
        (D.oneOf [ D.field "from" (D.map shown D.value), D.succeed Nothing ])
        (D.oneOf [ D.field "to" (D.map shown D.value), D.succeed Nothing ])


{-| A value of the detail as text: a string as it is, a list joined, null as no value.
-}
shown : D.Value -> Maybe String
shown value =
    case D.decodeValue D.string value of
        Ok text ->
            Just text

        Err _ ->
            case D.decodeValue (D.list D.string) value of
                Ok items ->
                    Just (String.join ", " items)

                Err _ ->
                    if value == E.null then
                        Nothing

                    else
                        Just (E.encode 0 value)


type alias UserRow =
    { id : Int
    , name : String
    , email : String
    , role : String
    , title : String
    , timeZone : String
    , active : Bool
    , version : Int
    , lastSignIn : Maybe Time.Posix
    , teams : List Api.UserTeam
    }


userDecoder : D.Decoder UserRow
userDecoder =
    D.map8 (\id name email role title zone active version -> UserRow id name email role title zone active version)
        (D.field "id" D.int)
        (D.field "name" D.string)
        (D.field "email" D.string)
        (D.field "role" D.string)
        (D.field "title" D.string)
        (D.field "timeZone" D.string)
        (D.field "active" D.bool)
        (D.field "version" D.int)
        |> D.andThen
            (\partial ->
                D.map2 partial
                    (D.oneOf [ D.field "lastSignIn" (D.nullable Api.moment), D.succeed Nothing ])
                    (D.field "teams" (D.list (D.map4 Api.UserTeam (D.field "id" D.int) (D.field "key" D.string) (D.field "name" D.string) (D.field "isLead" D.bool))))
            )


{-| What counts on a person: a schedule (`now`: on call in it at this moment) or an escalation policy.
-}
type alias Duty =
    { kind : String, name : String, now : Bool }


{-| The duties in the answer to `GET /users/{id}`.
-}
dutiesDecoder : D.Decoder (List Duty)
dutiesDecoder =
    D.oneOf
        [ D.field "duties" (D.list (D.map3 Duty (D.field "kind" D.string) (D.field "name" D.string) (D.field "now" D.bool)))
        , D.succeed []
        ]


{-| The body of a create or an edit; the team rows carry the server's order.
-}
userBody :
    { name : String, email : String, role : String, title : String, timeZone : String, teams : List { teamId : Int, isLead : Bool }, version : Int }
    -> E.Value
userBody v =
    E.object
        [ ( "name", E.string v.name )
        , ( "email", E.string v.email )
        , ( "role", E.string v.role )
        , ( "title", E.string v.title )
        , ( "timeZone", E.string v.timeZone )
        , ( "teams", E.list (\t -> E.object [ ( "teamId", E.int t.teamId ), ( "isLead", E.bool t.isLead ) ]) v.teams )
        , ( "version", E.int v.version )
        ]


type alias Member =
    { userId : Int, name : String, isLead : Bool }


type alias TeamRow =
    { id : Int, key : String, name : String, version : Int, members : List Member }


teamDecoder : D.Decoder TeamRow
teamDecoder =
    D.map5 TeamRow
        (D.field "id" D.int)
        (D.field "key" D.string)
        (D.field "name" D.string)
        (D.field "version" D.int)
        (D.field "members" (D.list (D.map3 Member (D.field "userId" D.int) (D.field "name" D.string) (D.oneOf [ D.field "isLead" D.bool, D.succeed False ]))))


teamsDecoder : D.Decoder (List TeamRow)
teamsDecoder =
    D.field "items" (D.list teamDecoder)


type alias Permission =
    { key : String, roles : List String }


type alias RoleRow =
    { key : String, permissions : Int, people : List Member }


type alias Roles =
    { permissions : List Permission, roles : List RoleRow }


rolesDecoder : D.Decoder Roles
rolesDecoder =
    D.map2 Roles
        (D.field "permissions" (D.list (D.map2 Permission (D.field "key" D.string) (D.field "roles" (D.list D.string)))))
        (D.field "roles"
            (D.list
                (D.map3 RoleRow
                    (D.field "key" D.string)
                    (D.field "permissions" D.int)
                    (D.field "people" (D.list (D.map3 Member (D.field "userId" D.int) (D.field "name" D.string) (D.succeed False))))
                )
            )
        )


answerDecoder : D.Decoder row -> D.Decoder (ServerList.Answer row)
answerDecoder row =
    D.map2 (\rows total -> { rows = rows, total = total })
        (D.field "items" (D.list row))
        (D.field "total" (D.map Just D.int))
