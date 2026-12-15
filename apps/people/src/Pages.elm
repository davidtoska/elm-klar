module Pages exposing (Msg, Page, empty, init, overlays, update, view)

{-| The open screen: which page module is running, its messages and the dispatch to it.
`Main` holds one `Page` and one `Msg` wrapper and knows no page module.
-}

import Context exposing (Context, Out(..))
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Page.Approvals
import Page.Audit
import Page.Department
import Page.Departments
import Page.Directory
import Page.EmployeeDetail
import Page.EmployeeForm
import Page.Home
import Page.Leave
import Page.NoAccess
import Page.NotFound
import Page.Reviews
import Page.Settings
import Route exposing (Route)


type Page
    = None
    | Home Page.Home.Model
    | Directory Page.Directory.Model
    | Detail Page.EmployeeDetail.Model
    | Form Page.EmployeeForm.Model
    | Department Page.Department.Model
    | Departments Page.Departments.Model
    | Leave Page.Leave.Model
    | Reviews Page.Reviews.Model
    | Approvals Page.Approvals.Model
    | Audit Page.Audit.Model
    | Settings Page.Settings.Model


type Msg
    = HomeMsg Page.Home.Msg
    | DirectoryMsg Page.Directory.Msg
    | DetailMsg Page.EmployeeDetail.Msg
    | FormMsg Page.EmployeeForm.Msg
    | DepartmentMsg Page.Department.Msg
    | DepartmentsMsg Page.Departments.Msg
    | LeaveMsg Page.Leave.Msg
    | ReviewsMsg Page.Reviews.Msg
    | ApprovalsMsg Page.Approvals.Msg
    | AuditMsg Page.Audit.Msg
    | SettingsMsg Page.Settings.Msg


{-| The permission a route needs; a person without it sees No access.
-}
requires : Route -> Maybe String
requires route =
    case route of
        Route.Approvals ->
            Just "leave.approve"

        Route.Audit ->
            Just "audit.view"

        _ ->
            Nothing


empty : Page
empty =
    None


allowed : Context -> Route -> Bool
allowed ctx route =
    requires route |> Maybe.map ctx.can |> Maybe.withDefault True


wrap : (a -> Page) -> (b -> Msg) -> ( a, Cmd b ) -> ( Page, Cmd Msg )
wrap toPage toMsg ( page, cmd ) =
    ( toPage page, Cmd.map toMsg cmd )


init : Context -> Route -> String -> ( Page, Cmd Msg )
init ctx route query =
    if allowed ctx route then
        case route of
            Route.Dashboard ->
                wrap Home HomeMsg (Page.Home.init ctx)

            Route.Directory ->
                wrap Directory DirectoryMsg (Page.Directory.init ctx query)

            Route.Employee id ->
                wrap Detail DetailMsg (Page.EmployeeDetail.init ctx id)

            Route.EmployeeEdit id ->
                wrap Form FormMsg (Page.EmployeeForm.init ctx id)

            Route.Departments ->
                wrap Departments DepartmentsMsg (Page.Departments.init ctx)

            Route.Department id ->
                wrap Department DepartmentMsg (Page.Department.init ctx id)

            Route.Approvals ->
                wrap Approvals ApprovalsMsg (Page.Approvals.init ctx)

            Route.Audit ->
                wrap Audit AuditMsg (Page.Audit.init ctx)

            Route.Leave ->
                wrap Leave LeaveMsg (Page.Leave.init ctx)

            Route.Reviews ->
                wrap Reviews ReviewsMsg (Page.Reviews.init ctx)

            Route.Settings ->
                ( Settings (Page.Settings.init ctx.settings), Cmd.none )

            Route.NotFound ->
                ( None, Cmd.none )

    else
        ( None, Cmd.none )


{-| A page that answers with a flag for "the server ended the session" gives
`SessionEnded` here.
-}
update : Context -> Msg -> Page -> ( Page, Cmd Msg, List Out )
update ctx msg page =
    case ( msg, page ) of
        ( HomeMsg inner, Home pm ) ->
            step Home HomeMsg (Page.Home.update ctx inner pm)

        ( DirectoryMsg inner, Directory pm ) ->
            let
                ( next, cmd, outs ) =
                    Page.Directory.update ctx inner pm
            in
            ( Directory next, Cmd.map DirectoryMsg cmd, outs )

        ( DetailMsg inner, Detail pm ) ->
            step Detail DetailMsg (Page.EmployeeDetail.update ctx inner pm)

        ( FormMsg inner, Form pm ) ->
            step Form FormMsg (Page.EmployeeForm.update ctx inner pm)

        ( DepartmentMsg inner, Department pm ) ->
            step Department DepartmentMsg (Page.Department.update ctx inner pm)

        ( DepartmentsMsg inner, Departments pm ) ->
            step Departments DepartmentsMsg (Page.Departments.update ctx inner pm)

        ( LeaveMsg inner, Leave pm ) ->
            step Leave LeaveMsg (Page.Leave.update ctx inner pm)

        ( ReviewsMsg inner, Reviews pm ) ->
            step Reviews ReviewsMsg (Page.Reviews.update ctx inner pm)

        ( ApprovalsMsg inner, Approvals pm ) ->
            step Approvals ApprovalsMsg (Page.Approvals.update ctx inner pm)

        ( AuditMsg inner, Audit pm ) ->
            step Audit AuditMsg (Page.Audit.update ctx inner pm)

        ( SettingsMsg inner, Settings pm ) ->
            let
                ( next, cmd, outs ) =
                    Page.Settings.update ctx inner pm
            in
            ( Settings next, Cmd.map SettingsMsg cmd, outs )

        _ ->
            ( page, Cmd.none, [] )


step : (a -> Page) -> (b -> Msg) -> ( a, Cmd b, Bool ) -> ( Page, Cmd Msg, List Out )
step toPage toMsg ( pm, cmd, ended ) =
    ( toPage pm
    , Cmd.map toMsg cmd
    , if ended then
        [ SessionEnded ]

      else
        []
    )


view : Context -> Route -> Page -> Html Msg
view ctx route page =
    case ( requires route, page ) of
        ( Just permission, _ ) ->
            if ctx.can permission then
                draw ctx page

            else
                Page.NoAccess.view ctx.settings permission

        _ ->
            draw ctx page


draw : Context -> Page -> Html Msg
draw ctx page =
    case page of
        None ->
            Page.NotFound.view ctx.settings

        Home pm ->
            Html.map HomeMsg (Page.Home.view ctx pm)

        Directory pm ->
            Html.map DirectoryMsg (Page.Directory.view ctx pm)

        Detail pm ->
            Html.map DetailMsg (Page.EmployeeDetail.view ctx pm)

        Form pm ->
            Html.map FormMsg (Page.EmployeeForm.view ctx pm)

        Department pm ->
            Html.map DepartmentMsg (Page.Department.view ctx pm)

        Departments pm ->
            Html.map DepartmentsMsg (Page.Departments.view ctx pm)

        Leave pm ->
            Html.map LeaveMsg (Page.Leave.view ctx pm)

        Reviews pm ->
            Html.map ReviewsMsg (Page.Reviews.view ctx pm)

        Approvals pm ->
            Html.map ApprovalsMsg (Page.Approvals.view ctx pm)

        Audit pm ->
            Html.map AuditMsg (Page.Audit.view ctx pm)

        Settings pm ->
            Html.map SettingsMsg (Page.Settings.view ctx pm)


{-| The dialogs of the open page.
-}
overlays : Context -> Page -> List (Overlay Msg)
overlays ctx page =
    case page of
        Approvals pm ->
            List.map (Overlay.map ApprovalsMsg) (Page.Approvals.overlays ctx pm)

        _ ->
            []
