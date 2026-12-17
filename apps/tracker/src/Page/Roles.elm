module Page.Roles exposing
    ( Model
    , Msg
    , init
    , update
    , view
    )

{-| The roles and their permissions as a read-only matrix, from GET /api/roles.
-}

import Api exposing (Failure)
import Api.Admin as Wire exposing (Roles)
import Context exposing (Context, Out(..))
import Copy.Admin as Text
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings


type alias Model =
    { matrix : PermissionMatrix.State
    , roles : Remote Roles
    }


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | Got (Result Failure Roles)
    | Reload


init : ( Model, Cmd Msg )
init =
    ( { matrix = PermissionMatrix.init "role-matrix", roles = Remote.Loading }, load )


load : Cmd Msg
load =
    Api.get "roles" Wire.rolesDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update _ msg model =
    case msg of
        MatrixMsg inner ->
            let
                ( matrix, cmd ) =
                    PermissionMatrix.update inner model.matrix
            in
            ( { model | matrix = matrix }, Cmd.map MatrixMsg cmd, [] )

        Got result ->
            ( { model | roles = Remote.settle model.roles (Result.mapError Api.failureProblem result) }
            , Cmd.none
            , case result of
                Err failure ->
                    if failure.status == 401 then
                        [ SessionEnded ]

                    else
                        []

                Ok _ ->
                    []
            )

        Reload ->
            ( { model | roles = Remote.refresh model.roles }, load, [] )


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Text.rolesTitle l), PageHeader.subtitle (Text.rolesHint l) ]
        , PermissionMatrix.viewRemote MatrixMsg
            [ PermissionMatrix.ariaLabel (Text.rolesTitle l)
            , PermissionMatrix.onRetry Reload
            , PermissionMatrix.settings ctx.settings
            ]
            model.matrix
            (Remote.map (toMatrix l) model.roles)
        ]


toMatrix : Locale -> Roles -> PermissionMatrix.Matrix String String
toMatrix l data =
    PermissionMatrix.matrix
        { roles =
            List.map
                (\r -> PermissionMatrix.role r.name (Text.roleName l r.name ++ " (" ++ Text.peopleLabel l r.people ++ ")"))
                data.roles
        , roleKey = identity
        , permissions =
            List.map
                (\name -> PermissionMatrix.permission name name |> PermissionMatrix.inGroup (Text.groupName l name))
                data.permissions
        , permissionKey = identity
        , cell = \role permission -> PermissionMatrix.direct (PermissionMatrix.fromBool (holds data role permission))
        }


holds : Roles -> String -> String -> Bool
holds data role permission =
    List.any (\r -> r.name == role && List.member permission r.permissions) data.roles
