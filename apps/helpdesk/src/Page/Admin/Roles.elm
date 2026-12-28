module Page.Admin.Roles exposing (Msg, State, init, open, update, view)

{-| The roles (screen 29): a read-only `PermissionMatrix` of the five roles and the 35
permissions of `GET /api/roles`, in groups. The roles are fixed in this version.
-}

import Api
import Api.Admin as Admin
import Copy
import Copy.Names as Names
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type alias State =
    { matrix : PermissionMatrix.State
    , roles : Remote Admin.Roles
    }


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | GotRoles (Result Remote.Problem Admin.Roles)
    | Retry


init : State
init =
    { matrix = PermissionMatrix.init "roles-matrix", roles = Remote.NotAsked }


open : Locale -> State -> ( State, Cmd Msg )
open l state =
    ( { state | roles = Remote.refresh state.roles }, load l )


load : Locale -> Cmd Msg
load l =
    Api.get l "/api/roles" Admin.roles GotRoles


{-| `True` when the answer was a 401: the session is gone.
-}
update : Locale -> Msg -> State -> ( State, Cmd Msg, Bool )
update l msg state =
    case msg of
        MatrixMsg inner ->
            let
                ( matrix, cmd ) =
                    PermissionMatrix.update inner state.matrix
            in
            ( { state | matrix = matrix }, Cmd.map MatrixMsg cmd, False )

        GotRoles (Ok roles) ->
            ( { state | roles = Remote.settle state.roles (Ok roles) }, Cmd.none, False )

        GotRoles (Err error) ->
            ( { state | roles = Remote.settle state.roles (Err error) }, Cmd.none, KlarApi.sessionEnded error )

        Retry ->
            open l state |> (\( next, cmd ) -> ( next, cmd, False ))


view : Settings -> State -> Html Msg
view settings state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.p l "Roller" "Roles")
            , PageHeader.subtitle (Copy.p l "Hva hver rolle kan gjøre." "What each role may do.")
            ]
        , Alert.view [ Alert.tone Theme.Info, Alert.settings settings ]
            (Copy.p l "Rollene er faste i denne versjonen. Rutene på tjeneren sjekker de samme rettighetene." "Roles are fixed in this version. The server's routes check the same permissions.")
        , PermissionMatrix.viewRemote MatrixMsg
            [ PermissionMatrix.ariaLabel (Copy.p l "Roller og rettigheter" "Roles and permissions")
            , PermissionMatrix.onRetry Retry
            , PermissionMatrix.settings settings
            ]
            state.matrix
            (Remote.map (toMatrix l) state.roles)
        ]


toMatrix : Locale -> Admin.Roles -> PermissionMatrix.Matrix String String
toMatrix l data =
    PermissionMatrix.matrix
        { roles =
            List.map
                (\r ->
                    PermissionMatrix.role r.name (roleName l r.name)
                        |> PermissionMatrix.locked (Copy.p l "Rollene er faste i denne versjonen" "Roles are fixed in this version")
                )
                data.roles
        , roleKey = identity
        , permissions = List.map (\name -> PermissionMatrix.permission name (Names.permission l name) |> PermissionMatrix.inGroup (Names.permissionGroup l (groupOf name))) data.permissions
        , permissionKey = identity
        , cell =
            \role permission ->
                data.roles
                    |> List.filter (\r -> r.name == role)
                    |> List.head
                    |> Maybe.map (\r -> List.member permission r.permissions)
                    |> Maybe.withDefault False
                    |> PermissionMatrix.fromBool
                    |> PermissionMatrix.direct
        }


groupOf : String -> String
groupOf name =
    String.split "." name |> List.head |> Maybe.withDefault name


roleName : Locale -> String -> String
roleName l role =
    case role of
        "observer" ->
            Copy.p l "Observatør" "Observer"

        "agent" ->
            Copy.p l "Agent" "Agent"

        "editor" ->
            Copy.p l "Redaktør" "Editor"

        "lead" ->
            Copy.p l "Teamleder" "Team lead"

        "admin" ->
            Copy.p l "Administrator" "Administrator"

        other ->
            other
