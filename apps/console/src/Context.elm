module Context exposing (Context, InvitationUndo, Out(..), Place, RoleUndo, can, canInTenant, fromSession, openList, refused, unshown, write, writeAnew)

{-| What every page is given by Main: the settings, who is signed in, what they may do and the
seed of the Idempotency-Keys (another one for every message Main takes, see `write`). A page
never reads the session itself. `Out` is what a page asks
of Main after an update.
-}

import Api
import Api.Session
import Dict
import Json.Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.ServerList as ServerList
import Klar.Settings exposing (Settings)
import Klar.Theme as Theme


type alias Context =
    { settings : Settings
    , origin : String
    , user : Api.Session.User
    , permissions : List String
    , tenantPermissions : List String
    , keySeed : String
    , zoneKey : String
    , tenantId : Maybe Int
    , viewing : Bool
    , closed : Bool
    , secondFactor : String
    , place : Maybe Place
    , opened : Bool
    }


{-| The organisation whose page a staff member has open; the name is empty until it has arrived.
-}
type alias Place =
    { id : Int, name : String }


{-| A toast, a new address (a push), the address the page is on written without a history
entry (a list's query), the end of the session (a 401), a preference the person chose (key and value, as the server
names them), the new name of the person after a save on the Profile page, and a look at the session
after a change that may have closed it to the person (`CheckSession`), and the focus on the element with
this id (`FocusOn`): where a refused save says why, when that is out of sight.
-}
type Out
    = Notify Theme.Tone String
    | Go String
    | Replace String
    | SessionEnded
    | SetPreference String String
    | SetName String
    | NotifyUndoRole String RoleUndo
    | NotifyUndoInvitation String InvitationUndo
    | ViewAsStarted Int
    | CheckSession
    | FocusOn String


{-| What an Undo toast needs to put a member's role back: who, in which tenant, and the role
before (the page sends it with the version it then holds).
-}
type alias RoleUndo =
    { tenantId : Int
    , memberId : Int
    , roleId : Int
    }


{-| What an Undo toast needs to restore a revoked invitation: which, in which tenant.
-}
type alias InvitationUndo =
    { tenantId : Int
    , invitationId : Int
    }


can : Context -> String -> Bool
can context permission =
    List.member permission context.permissions


{-| May the person do this inside a tenant? A member holds tenant permissions; a staff member's
session lists the platform permissions and, beside them, the tenant permissions of the staff role.
The server decides in the end.
-}
canInTenant : Context -> String -> Bool
canInTenant context permission =
    if context.user.kind == "staff" then
        List.member permission context.tenantPermissions

    else
        can context permission


fromSession : Settings -> String -> String -> String -> Maybe Place -> Api.Session.Session -> Context
fromSession settings origin keySeed zoneKey place session =
    { settings = settings
    , origin = origin
    , zoneKey = zoneKey
    , tenantId = session.tenantId
    , user = session.user
    , permissions = viewedPermissions session
    , tenantPermissions = session.tenantPermissions
    , keySeed = keySeed
    , viewing = session.impersonation /= Nothing
    , closed = session.tenantClosed
    , secondFactor = session.secondFactor
    , place = place
    , opened = False
    }


{-| The step of a list whose page is entered with this address. When the person came from another page
(`opened`) the list is read again also when the address is the one it shows: rows change while it is
away (a paid invoice, a switched flag). An address that changes while the page stays open only asks
when the list differs, or a list that writes its own address would ask for ever.
-}
openList : Context -> String -> ServerList.State id row -> ServerList.Step id row
openList context query list =
    let
        step =
            ServerList.fromQueryString query list
    in
    if context.opened && List.isEmpty step.requests then
        ServerList.refresh step.state

    else
        step


{-| The toast of a 422 whose fields the form does not show (these are the ones it shows): without it
the dialog would stay open and say nothing. It says what is wrong with the first of them, not only that something is.
-}
unshown : Locale -> List String -> Remote.Problem -> List Out
unshown locale shown problem =
    let
        fields =
            KlarApi.fields problem
    in
    if List.any (\name -> Api.fieldUnder name fields /= Nothing) shown then
        []

    else
        [ Notify Theme.Danger (Dict.values fields |> List.head |> Maybe.withDefault (Api.message locale problem)) ]


{-| What follows a refused save: the focus on the first field with an error, in the order they stand on the
screen (the name the server gives it, the id of its control), or the toast of `unshown`.
-}
refused : Locale -> List ( String, String ) -> Remote.Problem -> List Out
refused locale fields problem =
    case List.filter (\( name, _ ) -> Api.fieldUnder name (KlarApi.fields problem) /= Nothing) fields of
        ( _, id ) :: _ ->
            [ FocusOn id ]

        [] ->
            unshown locale [] problem


{-| `KlarApi.write` with the keys of a page. A page starts from `KlarApi.keys ""`, which has no seed, also
when it is opened again; the first write after that gives its `Keys` the seed of the message that makes
it. So a page needs no seed when it is opened, and no two of them ever have the same one. A message
that writes with two `Keys` gives one of them a seed of its own (`Page.ListViews` does).
-}
write : Context -> { method : String, url : String, body : Maybe Encode.Value } -> Decoder a -> KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply a) )
write context options decoder keys =
    KlarApi.write options decoder (seeded context keys)


{-| `KlarApi.writeAnew` with the keys of a page: every press is a new one. For what sets a state and may be
done twice (off and on, revoke and restore, "all that match"), so that "off" whose answer was lost, "on",
and "off" again is not answered as the first "off" was. A dialog that adds something starts from
`KlarApi.keys ""` each time it is opened, and only a second try inside it is the same write.
-}
writeAnew : Context -> { method : String, url : String, body : Maybe Encode.Value } -> Decoder a -> KlarApi.Keys -> ( KlarApi.Keys, KlarApi.Request (KlarApi.Reply a) )
writeAnew context options decoder keys =
    KlarApi.writeAnew options decoder (seeded context keys)


seeded : Context -> KlarApi.Keys -> KlarApi.Keys
seeded context keys =
    if keys == KlarApi.keys "" then
        KlarApi.keys context.keySeed

    else
        keys


{-| While a staff member views as a member, the controls follow what the session may do: a
read-only session holds the permissions that only read (every change control is hidden or disabled),
and no session holds the permissions the server keeps closed (section 2). The server decides.
-}
viewedPermissions : Api.Session.Session -> List String
viewedPermissions session =
    case session.impersonation of
        Nothing ->
            session.permissions

        Just viewing ->
            if viewing.mode == "write" then
                List.filter (\p -> not (List.member p closedWhileViewing)) session.permissions

            else
                List.filter onlyReads session.permissions


{-| The permissions that open pages and downloads and change nothing: every `.read`, and the three of
the catalogue with another name.
-}
onlyReads : String -> Bool
onlyReads permission =
    String.endsWith ".read" permission || List.member permission [ "org.audit", "billing.invoices", "usage.export" ]


closedWhileViewing : List String
closedWhileViewing =
    [ "apikey.create", "apikey.rotate", "webhook.secret", "security.manage", "sso.manage", "billing.changePlan", "billing.cancel", "role.manage" ]
