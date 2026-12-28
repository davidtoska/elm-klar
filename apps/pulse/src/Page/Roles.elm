module Page.Roles exposing (Model, Msg, init, update, view)

{-| Administration: the roles and their permissions. The matrix is read-only (no `onChange`): the roles
are part of the application; each role's people stand beside it.
-}

import Api
import Api.Admin as Admin exposing (Roles)
import Context exposing (Context, Out(..))
import Copy
import Copy.Admin as Copy
import Dict
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.PermissionMatrix as Matrix
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text


type alias Model =
    { roles : Remote Roles
    , matrix : Matrix.State
    }


type Msg
    = Got (Result Remote.Problem Roles)
    | Retry
    | MatrixMsg Matrix.Msg


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    ( { roles = Remote.Loading, matrix = Matrix.init "role-matrix" }, load ctx, [] )


load : Context -> Cmd Msg
load ctx =
    Api.get (Settings.locale ctx.settings) "/roles" Admin.rolesDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got result ->
            let
                ( roles, ended ) =
                    Api.settle model.roles result
            in
            ( { model | roles = roles }
            , Cmd.none
            , if ended then
                [ SessionEnded ]

              else
                []
            )

        Retry ->
            ( { model | roles = Remote.refresh model.roles }, load ctx, [] )

        MatrixMsg inner ->
            let
                ( state, cmd ) =
                    Matrix.update inner model.matrix
            in
            ( { model | matrix = state }, Cmd.map MatrixMsg cmd, [] )


toMatrix : Context -> Roles -> Matrix.Matrix String String
toMatrix ctx roles =
    let
        l =
            Settings.locale ctx.settings

        held =
            Dict.fromList (List.map (\p -> ( p.key, p.roles )) roles.permissions)
    in
    Matrix.matrix
        { roles = List.map (\r -> Matrix.role r.key (Copy.roleName l r.key)) roles.roles
        , roleKey = identity
        , permissions =
            List.map
                (\p ->
                    Matrix.permission p.key p.key
                        |> Matrix.inGroup (String.split "." p.key |> List.head |> Maybe.withDefault p.key)
                )
                roles.permissions
        , permissionKey = identity
        , cell = \role permission -> Matrix.direct (Matrix.fromBool (Dict.get permission held |> Maybe.withDefault [] |> List.member role))
        }


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.rolesTitle l), PageHeader.subtitle (Copy.rolesLead l) ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Matrix.viewRemote MatrixMsg
                [ Matrix.ariaLabel (Copy.rolesAria l), Matrix.onRetry Retry, Matrix.settings ctx.settings ]
                model.matrix
                (Remote.map (toMatrix ctx) model.roles)
            , Layout.stack [ Layout.gap 3 ]
                (RemoteView.view [ RemoteView.id "roles-people", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                    model.roles
                    (\roles -> [ Layout.grid [ Layout.columns 3, Layout.minColumn 240, Layout.gap 3 ] (List.map (people ctx) roles.roles) ])
                )
            ]
    , overlays = []
    }


people : Context -> Admin.RoleRow -> Html Msg
people ctx role =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.peopleOf l (Copy.roleName l role.key) (List.length role.people)) ]
        [ Html.ul [] (List.map (\p -> Html.li [] [ Text.text p.name ]) role.people) ]
