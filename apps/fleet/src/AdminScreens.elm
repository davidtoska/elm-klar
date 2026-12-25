module AdminScreens exposing (Env, Model, Msg, Step, dirty, enter, init, overlays, update, view)

{-| The audit log and the administration screens as Main sees them (plan screens 28 and 29). Main
holds one `Model`, hands it an `Env` and takes back a `Step`, as for the driver screens.
-}

import Api exposing (Failure)
import Api.Admin as Admin
import Context exposing (Context)
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Overlay as Overlay
import Klar.PermissionMatrix as Matrix
import Klar.Remote as Remote exposing (Remote)
import Lists
import Page.Admin.Roles as Roles
import Page.Admin.Rules as Rules
import Page.Admin.Users as Users
import Page.Audit as Audit
import Page.NotFound as NotFound
import Route exposing (Route)


type alias Model =
    { audit : Audit.Model
    , users : Users.Model
    , roles : Remote Admin.Roles
    , matrix : Matrix.State
    , rules : Remote (Dict String Int)
    , depots : Remote (List Admin.Depot)
    , opens : Int
    }


type Msg
    = AuditMsg Audit.Msg
    | UsersMsg Users.Msg
    | GotRoles (Result Failure Admin.Roles)
    | MatrixMsg Matrix.Msg
    | GotRules (Result Failure (Dict String Int))
    | GotDepots (Result Failure (List Admin.Depot))
    | Retry Route


type alias Env =
    { seed : String, place : Lists.Place }


type alias Step =
    { model : Model, cmd : Cmd Msg, out : Lists.Out, expired : Maybe Failure }


init : Model
init =
    { audit = Audit.init
    , users = Users.init ""
    , roles = Remote.NotAsked
    , matrix = Matrix.init "roles-matrix"
    , rules = Remote.NotAsked
    , depots = Remote.NotAsked
    , opens = 0
    }


{-| Whether the open address holds a form with unsaved changes.
-}
dirty : Route -> Model -> Bool
dirty route model =
    route == Route.AdminUsers && Users.dirty model.users


idle : Env -> Model -> Cmd Msg -> Step
idle env model cmd =
    { model = model, cmd = cmd, out = { query = env.place.query, address = Nothing, expired = Nothing }, expired = Nothing }


auditStep : Model -> ( Audit.Model, Cmd Audit.Msg, Audit.Out ) -> Step
auditStep model ( audit, cmd, out ) =
    { model = { model | audit = audit }, cmd = Cmd.map AuditMsg cmd, out = out.list, expired = out.expired }


enter : Env -> Route -> Model -> Step
enter env route model =
    case route of
        Route.Audit ->
            auditStep model (Audit.enter env.place model.audit)

        Route.AdminUsers ->
            let
                ( users, cmd ) =
                    Users.enter (env.seed ++ "-a" ++ String.fromInt model.opens) model.users
            in
            idle env { model | users = users, opens = model.opens + 1 } (Cmd.map UsersMsg cmd)

        Route.AdminRoles ->
            idle env { model | roles = Remote.refresh model.roles } (Api.get "/api/roles" Admin.rolesDecoder GotRoles)

        Route.AdminRules ->
            idle env
                { model | rules = Remote.refresh model.rules, depots = Remote.refresh model.depots }
                (Cmd.batch
                    [ Api.get "/api/rules" Admin.rulesDecoder GotRules
                    , Api.get "/api/depots" Admin.depotsDecoder GotDepots
                    ]
                )

        _ ->
            idle env model Cmd.none


update : Env -> Context -> Msg -> Model -> Step
update env ctx msg model =
    let
        settle old result =
            Remote.settle old (Result.mapError Api.failureProblem result)

        answered result next =
            let
                step =
                    idle env next Cmd.none
            in
            { step
                | expired =
                    case result of
                        Err f ->
                            Just f

                        Ok _ ->
                            Nothing
            }
    in
    case msg of
        AuditMsg inner ->
            auditStep model (Audit.update env.place inner model.audit)

        UsersMsg inner ->
            let
                ( users, cmd ) =
                    Users.update ctx inner model.users

                step =
                    idle env { model | users = users } (Cmd.map UsersMsg cmd)
            in
            { step | expired = Users.failure inner }

        GotRoles result ->
            answered (Result.map (always ()) result) { model | roles = settle model.roles result }

        GotRules result ->
            answered (Result.map (always ()) result) { model | rules = settle model.rules result }

        GotDepots result ->
            answered (Result.map (always ()) result) { model | depots = settle model.depots result }

        MatrixMsg inner ->
            let
                ( matrix, cmd ) =
                    Matrix.update inner model.matrix
            in
            idle env { model | matrix = matrix } (Cmd.map MatrixMsg cmd)

        Retry route ->
            enter env route model


overlays : Context -> Route -> Model -> List (Overlay.Overlay Msg)
overlays ctx route model =
    case route of
        Route.Audit ->
            List.map (Overlay.map AuditMsg) (Audit.overlays ctx model.audit)

        Route.AdminUsers ->
            List.map (Overlay.map UsersMsg) (Users.overlays ctx model.users)

        _ ->
            []


{-| `me` is the signed-in user: nobody deactivates their own account.
-}
view : Context -> Int -> Route -> Model -> Html Msg
view ctx me route model =
    case route of
        Route.Audit ->
            Audit.view ctx model.audit |> Html.map AuditMsg

        Route.AdminUsers ->
            Users.view ctx me model.users |> Html.map UsersMsg

        Route.AdminRoles ->
            Roles.view ctx { toMsg = MatrixMsg, onRetry = Retry Route.AdminRoles } model.matrix model.roles

        Route.AdminRules ->
            Rules.view ctx (Retry Route.AdminRules) model.rules model.depots

        _ ->
            NotFound.view ctx
