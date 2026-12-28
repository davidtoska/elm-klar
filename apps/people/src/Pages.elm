module Pages exposing (Msg, Page, empty, init, isDirty, isTab, leaveOwner, overlays, refresh, subscriptions, update, view)

{-| The open screen: which page module is running, its messages and the dispatch to it.
`Main` holds one `Page` and one `Msg` wrapper and knows no page module.
-}

import Context exposing (Context, Out(..))
import Html exposing (Html)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote
import Page.Absence
import Page.AbsenceCalendar
import Page.Audit
import Page.Checklist
import Page.Checklists
import Page.Directory
import Page.Documents
import Page.Employee
import Page.EmployeeChange
import Page.EmployeeEdit
import Page.EmployeeHistory
import Page.Home
import Page.Inbox
import Page.LeaveBalances
import Page.LeaveForm
import Page.LeavePolicies
import Page.LeaveRequest
import Page.LeaveRequests
import Page.MyLeave
import Page.NewHire
import Page.NoAccess
import Page.NotFound
import Page.Org
import Page.Org.State
import Page.Pay
import Page.PayBands
import Page.PayRounds
import Page.PrintConfirmation
import Page.PrintEquality
import Page.ReportAbsence
import Page.ReportEquality
import Page.ReportWorkforce
import Page.Review
import Page.Roles
import Page.Search
import Page.Settings
import Page.Users
import Pages.Rules exposing (requires)
import Route exposing (Route)


type Page
    = None
    | Home Page.Home.Model
    | Directory Page.Directory.Model
    | NewHire Page.NewHire.Model
    | Print Page.PrintConfirmation.Model
    | Detail Page.Employee.Model
    | Form Page.EmployeeEdit.Model
    | Change Page.EmployeeChange.Model
    | History Page.EmployeeHistory.Model
    | MyLeave Page.MyLeave.Model
    | LeaveForm Page.LeaveForm.Model
    | Absence Page.Absence.Model
    | LeaveRequest Page.LeaveRequest.Model
    | LeaveRequests Page.LeaveRequests.Model
    | AbsenceCalendar Page.AbsenceCalendar.Model
    | LeavePolicies Page.LeavePolicies.Model
    | LeaveBalances Page.LeaveBalances.Model
    | Inbox Page.Inbox.Model
    | Checklists Page.Checklists.Model
    | Checklist Page.Checklist.Model
    | Org Page.Org.State.Model
    | Review Page.Review.Model
    | Audit Page.Audit.Model
    | ReportWorkforce Page.ReportWorkforce.Model
    | ReportAbsence Page.ReportAbsence.Model
    | Equality Page.ReportEquality.Model
    | Pay Page.Pay.Model
    | PayBands Page.PayBands.Model
    | PayRounds Page.PayRounds.Model
    | Search Page.Search.Model
    | Users Page.Users.Model
    | Roles Page.Roles.Model
    | Settings Page.Settings.Model
    | Documents Page.Documents.Model


type Msg
    = HomeMsg Page.Home.Msg
    | DirectoryMsg Page.Directory.Msg
    | NewHireMsg Page.NewHire.Msg
    | PrintMsg Page.PrintConfirmation.Msg
    | DetailMsg Page.Employee.Msg
    | FormMsg Page.EmployeeEdit.Msg
    | ChangeMsg Page.EmployeeChange.Msg
    | HistoryMsg Page.EmployeeHistory.Msg
    | MyLeaveMsg Page.MyLeave.Msg
    | LeaveFormMsg Page.LeaveForm.Msg
    | AbsenceMsg Page.Absence.Msg
    | LeaveRequestMsg Page.LeaveRequest.Msg
    | LeaveRequestsMsg Page.LeaveRequests.Msg
    | AbsenceCalendarMsg Page.AbsenceCalendar.Msg
    | LeavePoliciesMsg Page.LeavePolicies.Msg
    | LeaveBalancesMsg Page.LeaveBalances.Msg
    | InboxMsg Page.Inbox.Msg
    | ChecklistsMsg Page.Checklists.Msg
    | ChecklistMsg Page.Checklist.Msg
    | OrgMsg Page.Org.State.Msg
    | ReviewMsg Page.Review.Msg
    | AuditMsg Page.Audit.Msg
    | ReportWorkforceMsg Page.ReportWorkforce.Msg
    | ReportAbsenceMsg Page.ReportAbsence.Msg
    | EqualityMsg Page.ReportEquality.Msg
    | PayMsg Page.Pay.Msg
    | PayBandsMsg Page.PayBands.Msg
    | PayRoundsMsg Page.PayRounds.Msg
    | SearchMsg Page.Search.Msg
    | UsersMsg Page.Users.Msg
    | RolesMsg Page.Roles.Msg
    | SettingsMsg Page.Settings.Msg
    | DocumentsMsg Page.Documents.Msg


empty : Page
empty =
    None


allowed : Context -> Route -> Bool
allowed ctx route =
    requires ctx.can route |> Maybe.map ctx.can |> Maybe.withDefault True


wrap : (a -> Page) -> (b -> Msg) -> ( a, Cmd b ) -> ( Page, Cmd Msg )
wrap toPage toMsg ( page, cmd ) =
    ( toPage page, Cmd.map toMsg cmd )


init : Context -> Route -> String -> Page -> ( Page, Cmd Msg )
init ctx route query current =
    if allowed ctx route then
        case route of
            Route.Dashboard ->
                wrap Home HomeMsg (Page.Home.init ctx)

            Route.Directory ->
                wrap Directory DirectoryMsg (Page.Directory.init ctx query)

            Route.NewHire ->
                case current of
                    NewHire _ ->
                        ( current, Cmd.none )

                    _ ->
                        wrap NewHire NewHireMsg (Page.NewHire.init ctx)

            Route.PrintConfirmation id ->
                wrap Print PrintMsg (Page.PrintConfirmation.init ctx id)

            Route.Employee id ->
                employee ctx id Page.Employee.Overview current

            Route.EmployeeJob id ->
                employee ctx id Page.Employee.JobPay current

            Route.EmployeeActivity id ->
                employee ctx id Page.Employee.Activity current

            Route.EmployeeLeave id ->
                employee ctx id Page.Employee.TimeOff current

            Route.EmployeeReviews id ->
                employee ctx id Page.Employee.Reviews current

            Route.EmployeeDocuments id ->
                employee ctx id Page.Employee.Documents current

            Route.Documents ->
                let
                    ( pm, cmd, _ ) =
                        Page.Documents.init ctx query
                in
                ( Documents pm, Cmd.map DocumentsMsg cmd )

            Route.Leave ->
                wrap MyLeave MyLeaveMsg (Page.MyLeave.init ctx)

            Route.LeaveNew ->
                wrap LeaveForm LeaveFormMsg (Page.LeaveForm.init ctx Nothing)

            Route.AbsenceNew person ->
                wrap Absence AbsenceMsg (Page.Absence.init ctx person)

            Route.LeaveEdit id ->
                wrap LeaveForm LeaveFormMsg (Page.LeaveForm.init ctx (Just id))

            Route.LeaveRequest id ->
                wrap LeaveRequest LeaveRequestMsg (Page.LeaveRequest.init ctx id)

            Route.LeaveRequests ->
                let
                    ( pm, cmd, _ ) =
                        Page.LeaveRequests.init ctx query
                in
                ( LeaveRequests pm, Cmd.map LeaveRequestsMsg cmd )

            Route.LeaveCalendar ->
                wrap AbsenceCalendar AbsenceCalendarMsg (Page.AbsenceCalendar.init ctx query)

            Route.LeavePolicies ->
                wrap LeavePolicies LeavePoliciesMsg (Page.LeavePolicies.init ctx)

            Route.LeaveBalances ->
                let
                    ( pm, cmd, _ ) =
                        Page.LeaveBalances.init ctx query
                in
                ( LeaveBalances pm, Cmd.map LeaveBalancesMsg cmd )

            Route.Inbox ->
                wrap Inbox InboxMsg (Page.Inbox.init ctx)

            Route.Checklists ->
                let
                    ( pm, cmd, _ ) =
                        Page.Checklists.init ctx query
                in
                ( Checklists pm, Cmd.map ChecklistsMsg cmd )

            Route.Checklist id ->
                wrap Checklist ChecklistMsg (Page.Checklist.init ctx id)

            Route.EmployeeEdit id ->
                case current of
                    -- the same form after signing in again: the draft stays
                    Form pm ->
                        if pm.id == id then
                            ( current, Cmd.none )

                        else
                            wrap Form FormMsg (Page.EmployeeEdit.init ctx id)

                    _ ->
                        wrap Form FormMsg (Page.EmployeeEdit.init ctx id)

            Route.EmployeeChange id ->
                wrap Change ChangeMsg (Page.EmployeeChange.init ctx id)

            Route.EmployeeHistory id ->
                wrap History HistoryMsg (Page.EmployeeHistory.init ctx id query)

            Route.Org ->
                wrap Org OrgMsg (Page.Org.init ctx Nothing)

            Route.Department id ->
                wrap Org OrgMsg (Page.Org.init ctx (Just id))

            Route.Audit ->
                wrap Audit AuditMsg (Page.Audit.init ctx)

            Route.ReportWorkforce ->
                wrap ReportWorkforce ReportWorkforceMsg (Page.ReportWorkforce.init ctx)

            Route.ReportAbsence ->
                wrap ReportAbsence ReportAbsenceMsg (Page.ReportAbsence.init ctx)

            Route.ReportEquality ->
                wrap Equality EqualityMsg (Page.ReportEquality.init ctx Nothing)

            Route.PrintEquality year ->
                wrap Equality EqualityMsg (Page.ReportEquality.init ctx (Just year))

            Route.Pay ->
                wrap Pay PayMsg (Page.Pay.init ctx query)

            Route.PayBands ->
                wrap PayBands PayBandsMsg (Page.PayBands.init ctx query)

            Route.PayRound round ->
                wrap PayRounds PayRoundsMsg (Page.PayRounds.init ctx round query)

            Route.Search ->
                wrap Search SearchMsg (Page.Search.init ctx query)

            Route.AdminUsers ->
                wrap Users UsersMsg (Page.Users.init ctx)

            Route.AdminRoles employeeId ->
                wrap Roles RolesMsg (Page.Roles.init ctx employeeId)

            Route.Reviews ->
                wrap Review ReviewMsg (Page.Review.init ctx route)

            Route.ReviewCycleNew ->
                wrap Review ReviewMsg (Page.Review.init ctx route)

            Route.ReviewCycle _ ->
                wrap Review ReviewMsg (Page.Review.init ctx route)

            Route.ReviewCycleEdit _ ->
                wrap Review ReviewMsg (Page.Review.init ctx route)

            Route.Calibration _ ->
                wrap Review ReviewMsg (Page.Review.init ctx route)

            Route.ReviewForm _ ->
                wrap Review ReviewMsg (Page.Review.init ctx route)

            Route.Settings ->
                wrap Settings SettingsMsg (Page.Settings.init ctx)

            Route.NotFound ->
                ( None, Cmd.none )

    else
        ( None, Cmd.none )


{-| Another tab of the employee that is open keeps the page and what it loaded.
-}
employee : Context -> Int -> Page.Employee.Tab -> Page -> ( Page, Cmd Msg )
employee ctx id tab current =
    case current of
        Detail pm ->
            if pm.id == id then
                wrap Detail DetailMsg (Page.Employee.showTab ctx tab pm)

            else
                wrap Detail DetailMsg (Page.Employee.init ctx id tab)

        _ ->
            wrap Detail DetailMsg (Page.Employee.init ctx id tab)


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

        ( NewHireMsg inner, NewHire pm ) ->
            step NewHire NewHireMsg (Page.NewHire.update ctx inner pm)

        ( PrintMsg inner, Print pm ) ->
            let
                ( next, cmd, outs ) =
                    Page.PrintConfirmation.update ctx inner pm
            in
            ( Print next, Cmd.map PrintMsg cmd, outs )

        ( DetailMsg inner, Detail pm ) ->
            step Detail DetailMsg (Page.Employee.update ctx inner pm)

        ( FormMsg inner, Form pm ) ->
            step Form FormMsg (Page.EmployeeEdit.update ctx inner pm)

        ( ChangeMsg inner, Change pm ) ->
            step Change ChangeMsg (Page.EmployeeChange.update ctx inner pm)

        ( HistoryMsg inner, History pm ) ->
            let
                ( next, cmd, outs ) =
                    Page.EmployeeHistory.update ctx inner pm
            in
            ( History next, Cmd.map HistoryMsg cmd, outs )

        ( MyLeaveMsg inner, MyLeave pm ) ->
            step MyLeave MyLeaveMsg (Page.MyLeave.update ctx inner pm)

        ( AbsenceMsg inner, Absence pm ) ->
            step Absence AbsenceMsg (Page.Absence.update ctx inner pm)

        ( LeaveFormMsg inner, LeaveForm pm ) ->
            step LeaveForm LeaveFormMsg (Page.LeaveForm.update ctx inner pm)

        ( LeaveRequestMsg inner, LeaveRequest pm ) ->
            step LeaveRequest LeaveRequestMsg (Page.LeaveRequest.update ctx inner pm)

        ( LeaveRequestsMsg inner, LeaveRequests pm ) ->
            let
                ( next, cmd, outs ) =
                    Page.LeaveRequests.update ctx inner pm
            in
            ( LeaveRequests next, Cmd.map LeaveRequestsMsg cmd, outs )

        ( AbsenceCalendarMsg inner, AbsenceCalendar pm ) ->
            step AbsenceCalendar AbsenceCalendarMsg (Page.AbsenceCalendar.update ctx inner pm)

        ( LeavePoliciesMsg inner, LeavePolicies pm ) ->
            step LeavePolicies LeavePoliciesMsg (Page.LeavePolicies.update ctx inner pm)

        ( LeaveBalancesMsg inner, LeaveBalances pm ) ->
            let
                ( next, cmd, outs ) =
                    Page.LeaveBalances.update ctx inner pm
            in
            ( LeaveBalances next, Cmd.map LeaveBalancesMsg cmd, outs )

        ( InboxMsg inner, Inbox pm ) ->
            let
                ( next, cmd, outs ) =
                    Page.Inbox.update ctx inner pm
            in
            ( Inbox next, Cmd.map InboxMsg cmd, outs )

        ( OrgMsg inner, Org pm ) ->
            step Org OrgMsg (Page.Org.update ctx inner pm)

        ( UsersMsg inner, Users pm ) ->
            step Users UsersMsg (Page.Users.update ctx inner pm)

        ( RolesMsg inner, Roles pm ) ->
            step Roles RolesMsg (Page.Roles.update ctx inner pm)

        ( ChecklistsMsg inner, Checklists pm ) ->
            stepOut Checklists ChecklistsMsg (Page.Checklists.update ctx inner pm)

        ( ChecklistMsg inner, Checklist pm ) ->
            stepOut Checklist ChecklistMsg (Page.Checklist.update ctx inner pm)

        ( ReviewMsg inner, Review pm ) ->
            stepOut Review ReviewMsg (Page.Review.update ctx inner pm)

        ( PayMsg inner, Pay pm ) ->
            stepOut Pay PayMsg (Page.Pay.update ctx inner pm)

        ( PayBandsMsg inner, PayBands pm ) ->
            stepOut PayBands PayBandsMsg (Page.PayBands.update ctx inner pm)

        ( PayRoundsMsg inner, PayRounds pm ) ->
            stepOut PayRounds PayRoundsMsg (Page.PayRounds.update ctx inner pm)

        ( DocumentsMsg inner, Documents pm ) ->
            stepOut Documents DocumentsMsg (Page.Documents.update ctx inner pm)

        ( AuditMsg inner, Audit pm ) ->
            step Audit AuditMsg (Page.Audit.update ctx inner pm)

        ( ReportWorkforceMsg inner, ReportWorkforce pm ) ->
            step ReportWorkforce ReportWorkforceMsg (Page.ReportWorkforce.update ctx inner pm)

        ( ReportAbsenceMsg inner, ReportAbsence pm ) ->
            step ReportAbsence ReportAbsenceMsg (Page.ReportAbsence.update ctx inner pm)

        ( EqualityMsg inner, Equality pm ) ->
            step Equality EqualityMsg (Page.ReportEquality.update ctx inner pm)

        ( SearchMsg inner, Search pm ) ->
            stepOut Search SearchMsg (Page.Search.update ctx inner pm)

        ( SettingsMsg inner, Settings pm ) ->
            stepOut Settings SettingsMsg (Page.Settings.update ctx inner pm)

        _ ->
            ( page, Cmd.none, [] )


stepOut : (a -> Page) -> (b -> Msg) -> ( a, Cmd b, List Out ) -> ( Page, Cmd Msg, List Out )
stepOut toPage toMsg ( pm, cmd, outs ) =
    ( toPage pm, Cmd.map toMsg cmd, outs )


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
    case ( requires ctx.can route, page ) of
        ( Just permission, _ ) ->
            if ctx.can permission then
                draw ctx route page

            else
                Page.NoAccess.view ctx.settings permission

        _ ->
            draw ctx route page


draw : Context -> Route -> Page -> Html Msg
draw ctx route page =
    case page of
        None ->
            Page.NotFound.view ctx.settings

        Home pm ->
            Html.map HomeMsg (Page.Home.view ctx pm)

        Directory pm ->
            Html.map DirectoryMsg (Page.Directory.view ctx pm)

        NewHire pm ->
            Html.map NewHireMsg (Page.NewHire.view ctx pm)

        Print pm ->
            Html.map PrintMsg (Page.PrintConfirmation.view ctx pm)

        Detail pm ->
            Html.map DetailMsg (Page.Employee.view ctx pm)

        Form pm ->
            Html.map FormMsg (Page.EmployeeEdit.view ctx pm)

        Change pm ->
            Html.map ChangeMsg (Page.EmployeeChange.view ctx pm)

        History pm ->
            Html.map HistoryMsg (Page.EmployeeHistory.view ctx pm)

        MyLeave pm ->
            Html.map MyLeaveMsg (Page.MyLeave.view ctx pm)

        Absence pm ->
            Html.map AbsenceMsg (Page.Absence.view ctx pm)

        LeaveForm pm ->
            Html.map LeaveFormMsg (Page.LeaveForm.view ctx pm)

        LeaveRequest pm ->
            Html.map LeaveRequestMsg (Page.LeaveRequest.view ctx pm)

        LeaveRequests pm ->
            Html.map LeaveRequestsMsg (Page.LeaveRequests.view ctx pm)

        AbsenceCalendar pm ->
            Html.map AbsenceCalendarMsg (Page.AbsenceCalendar.view ctx pm)

        LeavePolicies pm ->
            Html.map LeavePoliciesMsg (Page.LeavePolicies.view ctx pm)

        LeaveBalances pm ->
            Html.map LeaveBalancesMsg (Page.LeaveBalances.view ctx pm)

        Inbox pm ->
            Html.map InboxMsg (Page.Inbox.view ctx pm)

        Org pm ->
            Html.map OrgMsg (Page.Org.view ctx pm)

        Users pm ->
            Html.map UsersMsg (Page.Users.view ctx pm)

        Roles pm ->
            Html.map RolesMsg (Page.Roles.view ctx pm)

        Checklists pm ->
            Html.map ChecklistsMsg (Page.Checklists.view ctx pm)

        Checklist pm ->
            Html.map ChecklistMsg (Page.Checklist.view ctx pm)

        Review pm ->
            Html.map ReviewMsg (Page.Review.view ctx pm)

        Pay pm ->
            Html.map PayMsg (Page.Pay.view ctx pm)

        PayBands pm ->
            Html.map PayBandsMsg (Page.PayBands.view ctx pm)

        PayRounds pm ->
            Html.map PayRoundsMsg (Page.PayRounds.view ctx pm)

        Documents pm ->
            Html.map DocumentsMsg (Page.Documents.view ctx pm)

        Audit pm ->
            Html.map AuditMsg (Page.Audit.view ctx pm)

        ReportWorkforce pm ->
            Html.map ReportWorkforceMsg (Page.ReportWorkforce.view ctx pm)

        ReportAbsence pm ->
            Html.map ReportAbsenceMsg (Page.ReportAbsence.view ctx pm)

        Equality pm ->
            Html.map EqualityMsg
                (if Route.isPrint route then
                    Page.PrintEquality.view ctx pm

                 else
                    Page.ReportEquality.view ctx pm
                )

        Search pm ->
            Html.map SearchMsg (Page.Search.view ctx pm)

        Settings pm ->
            Html.map SettingsMsg (Page.Settings.view ctx pm)


{-| The ticker named the entities that changed on the server (`leave`, `employee`,
`notification` ...): a page that shows them asks again and keeps what it shows meanwhile. A
form, a request page with a draft and every page the entities do not touch stay as they are.
-}
refresh : Context -> List String -> Page -> ( Page, Cmd Msg )
refresh ctx entities page =
    let
        has names =
            List.any (\name -> List.member name entities) names
    in
    case page of
        Home pm ->
            if has [ "leave", "employee", "checklist" ] then
                wrap Home HomeMsg (Page.Home.refresh ctx pm)

            else
                ( page, Cmd.none )

        Directory pm ->
            if has [ "employee" ] then
                wrap Directory DirectoryMsg (Page.Directory.refresh ctx pm)

            else
                ( page, Cmd.none )

        LeaveRequests pm ->
            if has [ "leave" ] then
                wrap LeaveRequests LeaveRequestsMsg (Page.LeaveRequests.refresh ctx pm)

            else
                ( page, Cmd.none )

        Documents pm ->
            if has [ "document" ] then
                wrap Documents DocumentsMsg (Page.Documents.refresh ctx pm)

            else
                ( page, Cmd.none )

        Inbox pm ->
            if has [ "leave", "change", "payround" ] then
                wrap Inbox InboxMsg (Page.Inbox.refresh ctx pm)

            else
                ( page, Cmd.none )

        Checklists pm ->
            if has [ "checklist", "employee" ] then
                wrap Checklists ChecklistsMsg (Page.Checklists.refresh ctx pm)

            else
                ( page, Cmd.none )

        Checklist pm ->
            if has [ "checklist" ] then
                wrap Checklist ChecklistMsg (Page.Checklist.refresh ctx pm)

            else
                ( page, Cmd.none )

        _ ->
            ( page, Cmd.none )


{-| The progress of the uploads of the open page.
-}
subscriptions : Page -> Sub Msg
subscriptions page =
    case page of
        Documents pm ->
            Sub.map DocumentsMsg (Page.Documents.subscriptions pm)

        Detail pm ->
            Sub.map DetailMsg (Page.Employee.subscriptions pm)

        LeaveRequest pm ->
            Sub.map LeaveRequestMsg (Page.LeaveRequest.subscriptions pm)

        _ ->
            Sub.none


{-| Unsaved work on the open page, for the leave guard.
-}
isDirty : Page -> Bool
isDirty page =
    case page of
        Form pm ->
            Page.EmployeeEdit.isDirty pm

        Change pm ->
            Page.EmployeeChange.isDirty pm

        NewHire pm ->
            Page.NewHire.isDirty pm

        Absence pm ->
            Page.Absence.isDirty pm

        LeaveForm pm ->
            Page.LeaveForm.isDirty pm

        Review pm ->
            Page.Review.isDirty pm

        PayBands pm ->
            Page.PayBands.isDirty pm

        PayRounds pm ->
            Page.PayRounds.isDirty pm

        Roles pm ->
            Page.Roles.isDirty pm

        _ ->
            False


{-| Whether a message is of the employee page, which stays open from one of its addresses to another.
-}
isTab : Msg -> Bool
isTab msg =
    case msg of
        DetailMsg _ ->
            True

        _ ->
            False


{-| Whose leave request is open, once it is loaded: the navigation marks another person's
request under Leave requests and one's own under My time off.
-}
leaveOwner : Page -> Maybe Int
leaveOwner page =
    case page of
        LeaveRequest pm ->
            Remote.toMaybe pm.detail |> Maybe.map (.request >> .employeeId)

        _ ->
            Nothing


{-| The dialogs of the open page.
-}
overlays : Context -> Page -> List (Overlay Msg)
overlays ctx page =
    case page of
        Detail pm ->
            List.map (Overlay.map DetailMsg) (Page.Employee.overlays ctx pm)

        Change pm ->
            List.map (Overlay.map ChangeMsg) (Page.EmployeeChange.overlays ctx pm)

        LeaveRequest pm ->
            List.map (Overlay.map LeaveRequestMsg) (Page.LeaveRequest.overlays ctx pm)

        AbsenceCalendar pm ->
            List.map (Overlay.map AbsenceCalendarMsg) (Page.AbsenceCalendar.overlays ctx pm)

        PayRounds pm ->
            List.map (Overlay.map PayRoundsMsg) (Page.PayRounds.overlays ctx pm)

        LeavePolicies pm ->
            List.map (Overlay.map LeavePoliciesMsg) (Page.LeavePolicies.overlays ctx pm)

        LeaveBalances pm ->
            List.map (Overlay.map LeaveBalancesMsg) (Page.LeaveBalances.overlays ctx pm)

        Inbox pm ->
            List.map (Overlay.map InboxMsg) (Page.Inbox.overlays ctx pm)

        Checklist pm ->
            List.map (Overlay.map ChecklistMsg) (Page.Checklist.overlays ctx pm)

        Review pm ->
            List.map (Overlay.map ReviewMsg) (Page.Review.overlays ctx pm)

        Users pm ->
            List.map (Overlay.map UsersMsg) (Page.Users.overlays ctx pm)

        Documents pm ->
            List.map (Overlay.map DocumentsMsg) (Page.Documents.overlays ctx pm)

        Audit pm ->
            List.map (Overlay.map AuditMsg) (Page.Audit.overlays ctx pm)

        Org pm ->
            List.map (Overlay.map OrgMsg) (Page.Org.overlays ctx pm)

        Directory pm ->
            List.map (Overlay.map DirectoryMsg) (Page.Directory.overlays ctx pm)

        _ ->
            []
