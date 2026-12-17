module Page.Admin exposing
    ( Model
    , Msg
    , init
    , overlays
    , reload
    , update
    , view
    )

{-| Administration: Users, Roles and the Audit log, one page model for the three routes. A person
without the permission of the screen sees the forbidden page, named with the permission.
-}

import Context exposing (Context, Out)
import Copy.Admin as Text
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Settings as Settings
import Klar.StatusPage as StatusPage
import Page.Audit as Audit
import Page.Roles as Roles
import Page.Users as Users
import Route exposing (AdminTab(..))


type Model
    = UsersPage Users.Model
    | RolesPage Roles.Model
    | AuditPage Audit.Model


type Msg
    = UsersMsg Users.Msg
    | RolesMsg Roles.Msg
    | AuditMsg Audit.Msg


init : Context -> AdminTab -> ( Model, Cmd Msg )
init ctx tab =
    case tab of
        AdminUsers ->
            Users.init ctx.keySeed |> Tuple.mapBoth UsersPage (Cmd.map UsersMsg)

        AdminRoles ->
            Roles.init |> Tuple.mapBoth RolesPage (Cmd.map RolesMsg)

        AdminAudit ->
            Audit.init |> Tuple.mapBoth AuditPage (Cmd.map AuditMsg)


{-| The live poll named a change: the audit log asks again.
-}
reload : Msg
reload =
    AuditMsg Audit.reloadMsg


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case ( msg, model ) of
        ( UsersMsg inner, UsersPage page ) ->
            lift UsersPage UsersMsg (Users.update ctx inner page)

        ( RolesMsg inner, RolesPage page ) ->
            lift RolesPage RolesMsg (Roles.update ctx inner page)

        ( AuditMsg inner, AuditPage page ) ->
            lift AuditPage AuditMsg (Audit.update ctx inner page)

        _ ->
            ( model, Cmd.none, [] )


lift : (a -> Model) -> (am -> Msg) -> ( a, Cmd am, List Out ) -> ( Model, Cmd Msg, List Out )
lift wrap toMsg ( page, cmd, outs ) =
    ( wrap page, Cmd.map toMsg cmd, outs )


permissionOf : AdminTab -> String
permissionOf tab =
    case tab of
        AdminUsers ->
            "user.manage"

        AdminRoles ->
            "role.read"

        AdminAudit ->
            "audit.read"


view : Context -> AdminTab -> Model -> Html Msg
view ctx tab model =
    let
        l =
            Settings.locale ctx.settings

        permission =
            permissionOf tab
    in
    if ctx.can permission then
        case model of
            UsersPage page ->
                Users.view ctx page |> Html.map UsersMsg

            RolesPage page ->
                Roles.view ctx page |> Html.map RolesMsg

            AuditPage page ->
                Audit.view ctx page |> Html.map AuditMsg

    else
        Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view [ PageHeader.title (Route.title l (Route.AdminRoute tab)) ]
            , StatusPage.view
                [ StatusPage.title (Text.noAccessTitle l)
                , StatusPage.description (Text.needs l permission)
                , StatusPage.reference permission
                , StatusPage.settings ctx.settings
                ]
                StatusPage.forbidden
            ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model of
        UsersPage page ->
            List.map (Overlay.map UsersMsg) (Users.overlays ctx page)

        AuditPage page ->
            List.map (Overlay.map AuditMsg) (Audit.overlays ctx page)

        RolesPage _ ->
            []
