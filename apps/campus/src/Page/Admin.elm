module Page.Admin exposing (Model, Msg, enter, isDirty, overlays, update, view)

{-| The four screens of administration (S22) behind one page of the application: the users, the
roles matrix, the audit log and the school settings. Each is its own module; this one only picks
the screen of the route and hands messages to it.
-}

import Context exposing (Context)
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Settings as Settings
import Page.Audit
import Page.Roles
import Page.School
import Page.Users
import Route exposing (Route)
import Ui exposing (Effect)


type Model
    = UsersScreen Page.Users.Model
    | RolesScreen Page.Roles.Model
    | AuditScreen Page.Audit.Model
    | SchoolScreen Page.School.Model


type Msg
    = UsersMsg Page.Users.Msg
    | RolesMsg Page.Roles.Msg
    | AuditMsg Page.Audit.Msg
    | SchoolMsg Page.School.Msg


{-| Open the screen of a route, keeping the model when the same screen is already open (a list
that rewrites its own address must not start over).
-}
enter : Context -> String -> Route -> String -> Maybe Model -> ( Model, Cmd Msg, Effect )
enter context nonce route query kept =
    case ( route, kept ) of
        ( Route.AdminUsers, Just (UsersScreen page) ) ->
            Page.Users.enter context query page |> usersOf

        ( Route.AdminUsers, _ ) ->
            Page.Users.enter context query (Page.Users.init nonce) |> usersOf

        ( Route.AuditLog, Just (AuditScreen page) ) ->
            Page.Audit.enter context query page |> auditOf

        ( Route.AuditLog, _ ) ->
            Page.Audit.enter context query (Page.Audit.init nonce) |> auditOf

        ( Route.AdminSchool, _ ) ->
            Page.School.init context nonce |> (\( page, cmd ) -> ( SchoolScreen page, Cmd.map SchoolMsg cmd, Ui.NoEffect ))

        _ ->
            Page.Roles.init context |> (\( page, cmd ) -> ( RolesScreen page, Cmd.map RolesMsg cmd, Ui.NoEffect ))


usersOf : ( Page.Users.Model, Cmd Page.Users.Msg, Effect ) -> ( Model, Cmd Msg, Effect )
usersOf ( page, cmd, effect ) =
    ( UsersScreen page, Cmd.map UsersMsg cmd, effect )


auditOf : ( Page.Audit.Model, Cmd Page.Audit.Msg, Effect ) -> ( Model, Cmd Msg, Effect )
auditOf ( page, cmd, effect ) =
    ( AuditScreen page, Cmd.map AuditMsg cmd, effect )


{-| The school settings hold typed values until they are saved; the other screens save in a drawer.
-}
isDirty : Context -> Model -> Bool
isDirty context model =
    case model of
        SchoolScreen page ->
            Page.School.isDirty (Settings.locale context.settings) page

        _ ->
            False


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case ( msg, model ) of
        ( UsersMsg inner, UsersScreen page ) ->
            Page.Users.update context inner page |> usersOf

        ( RolesMsg inner, RolesScreen page ) ->
            Page.Roles.update context inner page |> (\( next, cmd, effect ) -> ( RolesScreen next, Cmd.map RolesMsg cmd, effect ))

        ( AuditMsg inner, AuditScreen page ) ->
            Page.Audit.update context inner page |> auditOf

        ( SchoolMsg inner, SchoolScreen page ) ->
            Page.School.update context inner page |> (\( next, cmd, effect ) -> ( SchoolScreen next, Cmd.map SchoolMsg cmd, effect ))

        _ ->
            ( model, Cmd.none, Ui.NoEffect )


view : Context -> Model -> Html Msg
view context model =
    case model of
        UsersScreen page ->
            Html.map UsersMsg (Page.Users.view context page)

        RolesScreen page ->
            Html.map RolesMsg (Page.Roles.view context page)

        AuditScreen page ->
            Html.map AuditMsg (Page.Audit.view context page)

        SchoolScreen page ->
            Html.map SchoolMsg (Page.School.view context page)


overlays : Context -> Model -> List (Overlay Msg)
overlays context model =
    case model of
        UsersScreen page ->
            List.map (Overlay.map UsersMsg) (Page.Users.overlays context page)

        AuditScreen page ->
            List.map (Overlay.map AuditMsg) (Page.Audit.overlays context page)

        SchoolScreen page ->
            List.map (Overlay.map SchoolMsg) (Page.School.overlays context page)

        RolesScreen _ ->
            []
