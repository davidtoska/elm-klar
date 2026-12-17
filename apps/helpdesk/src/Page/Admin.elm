module Page.Admin exposing (Msg, Out(..), State, init, open, overlays, update, view)

{-| The administration of people (screens 27 to 29): the users, one user and the roles.
One state and one message for the three routes, so `Main` wires them once.
-}

import Html exposing (Html)
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Page.Admin.Roles as Roles
import Page.Admin.UserEdit as UserEdit
import Page.Admin.Users as Users
import Route exposing (Route)


type Out
    = Stay
    | Expired


type alias State =
    { users : Users.State
    , edit : UserEdit.State
    , roles : Roles.State
    }


type Msg
    = UsersMsg Users.Msg
    | EditMsg UserEdit.Msg
    | RolesMsg Roles.Msg


init : Locale -> State
init l =
    { users = Users.init l, edit = UserEdit.init l, roles = Roles.init }


open : Locale -> Route -> State -> ( State, Cmd Msg, Out )
open l route state =
    case route of
        Route.Users ->
            let
                ( users, cmd, expired ) =
                    Users.open l state.users
            in
            ( { state | users = users }, Cmd.map UsersMsg cmd, out expired )

        Route.UserEdit id ->
            let
                ( edit, cmd ) =
                    UserEdit.open l id state.edit
            in
            ( { state | edit = edit }, Cmd.map EditMsg cmd, Stay )

        Route.Roles ->
            let
                ( roles, cmd ) =
                    Roles.open l state.roles
            in
            ( { state | roles = roles }, Cmd.map RolesMsg cmd, Stay )

        _ ->
            ( state, Cmd.none, Stay )


out : Bool -> Out
out expired =
    if expired then
        Expired

    else
        Stay


update : Locale -> String -> Msg -> State -> ( State, Cmd Msg, Out )
update l seed msg state =
    case msg of
        UsersMsg inner ->
            let
                ( users, cmd, expired ) =
                    Users.update l seed inner state.users
            in
            ( { state | users = users }, Cmd.map UsersMsg cmd, out expired )

        EditMsg inner ->
            let
                ( edit, cmd, expired ) =
                    UserEdit.update l seed inner state.edit
            in
            ( { state | edit = edit }, Cmd.map EditMsg cmd, out expired )

        RolesMsg inner ->
            let
                ( roles, cmd, expired ) =
                    Roles.update l inner state.roles
            in
            ( { state | roles = roles }, Cmd.map RolesMsg cmd, out expired )


view : Settings -> Int -> Route -> State -> Html Msg
view settings selfId route state =
    case route of
        Route.UserEdit _ ->
            UserEdit.view settings selfId state.edit |> Html.map EditMsg

        Route.Roles ->
            Roles.view settings state.roles |> Html.map RolesMsg

        _ ->
            Users.view settings state.users |> Html.map UsersMsg


overlays : Settings -> Route -> State -> List (Overlay Msg)
overlays settings route state =
    case route of
        Route.Users ->
            Users.overlays settings state.users |> List.map (Overlay.map UsersMsg)

        Route.UserEdit _ ->
            UserEdit.overlays settings state.edit |> List.map (Overlay.map EditMsg)

        _ ->
            []
