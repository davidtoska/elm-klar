module Answer exposing
    ( followLink
    , following
    , fromAdmin
    , fromAudit
    , fromAutomationRuns
    , fromCustomer
    , fromCustomerForm
    , fromCustomers
    , fromDashboard
    , fromGuard
    , fromInbox
    , fromKb
    , fromMacros
    , fromNewTicket
    , fromOrganisation
    , fromOrganisationForm
    , fromOrganisations
    , fromPrint
    , fromReports
    , fromSearch
    , fromSettings
    , fromSla
    , fromTickets
    , fromViews
    , inboxFollows
    , resetSession
    , setNotificationKind
    , setSingleKeys
    , staying
    , syncGuard
    , unlessExpired
    , withExpiry
    )

{-| What Main does with the answer of a page: end the session, navigate, show a notice.

Split out of Main to keep it small; no behaviour of its own.

-}

import Api
import Browser
import Browser.Navigation as Nav
import Context exposing (Out)
import Copy.Session as Copy
import Json.Decode as D
import Json.Encode as E
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme as Theme
import Live
import Page.Admin
import Page.Audit
import Page.AutomationRuns
import Page.Customer
import Page.CustomerForm
import Page.CustomerImport
import Page.Customers
import Page.Dashboard
import Page.Inbox
import Page.Kb
import Page.Macros
import Page.Organisation
import Page.OrganisationForm
import Page.Organisations
import Page.Print
import Page.Reports
import Page.Search
import Page.Settings
import Page.Shifts
import Page.SignIn
import Page.Sla
import Page.Ticket
import Page.TicketNew
import Page.Tickets
import Page.Views
import Palette
import Process
import Route exposing (Route(..))
import Task
import Types exposing (Model, Msg(..), Session(..), Source(..), freshKey)
import View exposing (currentUser, locale)


{-| The guard knows which forms hold unsaved work: asked after every message of a form page,
and reset to clean when the person gave the work up (see the "Leave" branch).
-}
syncGuard : Model -> Model
syncGuard model =
    { model
        | guard =
            model.guard
                |> LeaveGuard.setDirty TicketFormSource (Page.TicketNew.isDirty model.newTicket)
                |> LeaveGuard.setDirty CustomerFormSource (Page.CustomerForm.isDirty model.customerForm)
                |> LeaveGuard.setDirty OrganisationFormSource (Page.OrganisationForm.isDirty model.organisationForm)
                |> LeaveGuard.setDirty ArticleFormSource (Page.Kb.isDirty model.kb)
                |> LeaveGuard.setDirty SlaFormSource (Page.Sla.isDirty model.sla)
    }


{-| The session is gone: sign-in screen, and the page's own command still runs.
-}
withExpiry : Cmd Msg -> Model -> ( Model, Cmd Msg )
withExpiry cmd model =
    let
        reset =
            resetSession (Just (Copy.signedOutNotice (locale model))) model
    in
    -- What someone was writing is kept: after signing in again it is still there (`signedIn` in
    -- Main lets it go when it is another person).
    ( { reset | draftsOf = currentUser model |> Maybe.map .id, ticket = Page.Ticket.keepDraft (locale model) model.ticket, newTicket = model.newTicket, customerForm = model.customerForm, organisationForm = model.organisationForm, sla = Page.Sla.keepDraft model.sla, kb = Page.Kb.keepDraft (locale model) model.kb }, cmd )


{-| A page of the older kind answers `Stay` or `Expired`.
-}
staying : Bool -> Cmd Msg -> Model -> ( Model, Cmd Msg )
staying expired cmd model =
    if expired then
        withExpiry cmd model

    else
        ( model, cmd )


{-| A page with a `Context` answers with at most one `Context.Out`.
-}
following : Maybe Out -> Cmd Msg -> Model -> ( Model, Cmd Msg )
following out cmd model =
    case out of
        Nothing ->
            ( model, cmd )

        Just Context.SessionEnded ->
            withExpiry cmd model

        Just (Context.Go route) ->
            ( model, Cmd.batch [ cmd, Nav.pushUrl model.key (Route.href route) ] )

        Just (Context.Address route) ->
            ( model, Cmd.batch [ cmd, Nav.replaceUrl model.key (Route.href route) ] )

        Just (Context.WriteReply internal) ->
            ( model, Cmd.batch [ cmd, Task.perform (\_ -> TicketMsg (Page.Ticket.Write internal)) (Process.sleep 50) ] )

        Just (Context.Notify tone text) ->
            let
                ( live, toast ) =
                    Live.notify tone text model.live
            in
            ( { model | live = live }, Cmd.batch [ cmd, Cmd.map LiveMsg toast ] )


fromMacros : ( Page.Macros.State, Cmd Page.Macros.Msg, Page.Macros.Out ) -> Model -> ( Model, Cmd Msg )
fromMacros ( state, cmd, out ) model =
    case out of
        Page.Macros.Navigate route ->
            following (Just (Context.Go route)) (Cmd.map MacrosMsg cmd) { model | macroPage = state }

        _ ->
            staying (out == Page.Macros.Expired) (Cmd.map MacrosMsg cmd) { model | macroPage = state }


fromViews : ( Page.Views.State, Cmd Page.Views.Msg, Page.Views.Out ) -> Model -> ( Model, Cmd Msg )
fromViews ( state, cmd, out ) model =
    staying (out == Page.Views.Expired)
        (if out == Page.Views.PinsChanged then
            Cmd.batch [ Cmd.map ViewsMsg cmd, Cmd.map InboxMsg (Page.Inbox.badges (Settings.locale model.settings)) ]

         else
            Cmd.map ViewsMsg cmd
        )
        { model | views = state }


fromSettings : ( Page.Settings.State, Cmd Page.Settings.Msg, Page.Settings.Out ) -> Model -> ( Model, Cmd Msg )
fromSettings ( state, cmd, out ) model =
    let
        next =
            { model | settingsPage = state }

        sent =
            Cmd.map SettingsMsg cmd
    in
    case ( out, model.session ) of
        ( Page.Settings.Saved saved, SignedIn user ) ->
            ( { next | session = SignedIn { user | name = saved.name, signature = saved.signature, availability = saved.availability } }, sent )

        _ ->
            staying (out == Page.Settings.Expired) sent next


{-| The switch "Single-key shortcuts": kept in the session at once, saved with `PUT /api/me`.
-}
setSingleKeys : Bool -> Model -> ( Model, Cmd Msg )
setSingleKeys on model =
    case model.session of
        SignedIn user ->
            let
                ( key, keyed ) =
                    freshKey model
            in
            ( { keyed | session = SignedIn { user | singleKeys = on } }
            , Api.write (Settings.locale model.settings) "PUT" key "/api/me" (E.object [ ( "singleKeyShortcuts", E.bool on ) ]) (D.succeed ()) SettingsSaved
            )

        _ ->
            ( model, Cmd.none )


{-| A switch of the Notifications tab: kept in the session at once, saved with `PUT /api/me`.
-}
setNotificationKind : String -> Bool -> Model -> ( Model, Cmd Msg )
setNotificationKind kind on model =
    case model.session of
        SignedIn user ->
            let
                ( key, keyed ) =
                    freshKey model

                off =
                    if on then
                        List.filter ((/=) kind) user.notificationsOff

                    else if List.member kind user.notificationsOff then
                        user.notificationsOff

                    else
                        user.notificationsOff ++ [ kind ]
            in
            ( { keyed | session = SignedIn { user | notificationsOff = off } }
            , Api.write (Settings.locale model.settings) "PUT" key "/api/me" (E.object [ ( "notificationsOff", E.list E.string off ) ]) (D.succeed ()) SettingsSaved
            )

        _ ->
            ( model, Cmd.none )


fromSla : ( Page.Sla.State, Cmd Page.Sla.Msg, Maybe Out ) -> Model -> ( Model, Cmd Msg )
fromSla ( state, cmd, out ) model =
    following out (Cmd.map SlaMsg cmd) (syncGuard { model | sla = state })


fromAdmin : ( Page.Admin.State, Cmd Page.Admin.Msg, Page.Admin.Out ) -> Model -> ( Model, Cmd Msg )
fromAdmin ( state, cmd, out ) model =
    staying (out == Page.Admin.Expired) (Cmd.map AdminMsg cmd) { model | admin = state }


fromAudit : ( Page.Audit.State, Cmd Page.Audit.Msg, Page.Audit.Out ) -> Model -> ( Model, Cmd Msg )
fromAudit ( state, cmd, out ) model =
    staying (out == Page.Audit.Expired) (Cmd.map AuditMsg cmd) { model | audit = state }


fromAutomationRuns : ( Page.AutomationRuns.State, Cmd Page.AutomationRuns.Msg, Page.AutomationRuns.Out ) -> Model -> ( Model, Cmd Msg )
fromAutomationRuns ( state, cmd, out ) model =
    case out of
        Page.AutomationRuns.Navigate route ->
            following (Just (Context.Go route)) (Cmd.map AutomationRunsMsg cmd) { model | automationRuns = state }

        _ ->
            staying (out == Page.AutomationRuns.Expired) (Cmd.map AutomationRunsMsg cmd) { model | automationRuns = state }


fromTickets : ( Page.Tickets.State, Cmd Page.Tickets.Msg, Maybe Out ) -> Model -> ( Model, Cmd Msg )
fromTickets ( state, cmd, out ) model =
    let
        -- the list may answer after the person has left it: it must not pull them back
        onTheList =
            case model.route of
                Tickets _ ->
                    True

                _ ->
                    False

        safe =
            case out of
                Just (Context.Address _) ->
                    if onTheList then
                        out

                    else
                        Nothing

                _ ->
                    out
    in
    following safe (Cmd.map TicketsMsg cmd) { model | tickets = state }


{-| On the inbox, a change made in the detail pane (a status, an assignee, a sent reply)
moves the queue on as the triage keys do: the ticket that left the view leaves the list,
the next one is selected, and a toast says what happened.
-}
inboxFollows : Context.Context -> Page.Ticket.State -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
inboxFollows ctx was ( model, cmd ) =
    let
        replies detail =
            List.length (List.filter (\m -> not m.internal && m.authorKind == "agent") detail.messages)
    in
    case ( model.route, Remote.toMaybe was.detail, Remote.toMaybe model.ticket.detail ) of
        ( Inbox _ _, Just before, Just after ) ->
            if
                (before.ticket.id == after.ticket.id)
                    && (after.ticket.version > before.ticket.version)
                    && (before.ticket.status /= after.ticket.status || before.ticket.assigneeId /= after.ticket.assigneeId || replies after > replies before)
            then
                let
                    ( next, more ) =
                        fromInbox (Page.Inbox.changed ctx (Page.Inbox.beforeOf before.ticket) after model.inbox) model
                in
                ( next, Cmd.batch [ cmd, more ] )

            else
                ( model, cmd )

        _ ->
            ( model, cmd )


{-| An inbox answer may come after the person has left the inbox: it must not pull them back.
-}
fromInbox : ( Page.Inbox.State, Cmd Page.Inbox.Msg, Maybe Context.Out ) -> Model -> ( Model, Cmd Msg )
fromInbox ( state, cmd, out ) model =
    let
        safe =
            case ( out, model.route ) of
                ( Just (Context.Address _), Inbox _ _ ) ->
                    out

                ( Just (Context.Address _), _ ) ->
                    Nothing

                _ ->
                    out
    in
    following safe (Cmd.map InboxMsg cmd) { model | inbox = state }


fromCustomers : ( Page.Customers.State, Cmd Page.Customers.Msg, Page.Customers.Out ) -> Model -> ( Model, Cmd Msg )
fromCustomers ( state, cmd, out ) model =
    case out of
        Page.Customers.Address query ->
            following (Just (Context.Address (Customers query))) (Cmd.map CustomersMsg cmd) { model | customers = state }

        _ ->
            staying (out == Page.Customers.Expired) (Cmd.map CustomersMsg cmd) { model | customers = state }


fromCustomer : ( Page.Customer.State, Cmd Page.Customer.Msg, Page.Customer.Out ) -> Model -> ( Model, Cmd Msg )
fromCustomer ( state, cmd, out ) model =
    staying (out == Page.Customer.Expired) (Cmd.map CustomerMsg cmd) { model | customer = state }


fromOrganisations : ( Page.Organisations.State, Cmd Page.Organisations.Msg, Page.Organisations.Out ) -> Model -> ( Model, Cmd Msg )
fromOrganisations ( state, cmd, out ) model =
    case out of
        Page.Organisations.Address query ->
            following (Just (Context.Address (Organisations query))) (Cmd.map OrganisationsMsg cmd) { model | organisations = state }

        _ ->
            staying (out == Page.Organisations.Expired) (Cmd.map OrganisationsMsg cmd) { model | organisations = state }


fromOrganisation : ( Page.Organisation.State, Cmd Page.Organisation.Msg, Maybe Out ) -> Model -> ( Model, Cmd Msg )
fromOrganisation ( state, cmd, out ) model =
    following out (Cmd.map OrganisationMsg cmd) { model | organisation = state }


fromOrganisationForm : ( Page.OrganisationForm.State, Cmd Page.OrganisationForm.Msg, Maybe Out ) -> Model -> ( Model, Cmd Msg )
fromOrganisationForm ( state, cmd, out ) model =
    following out (Cmd.map OrganisationFormMsg cmd) (syncGuard { model | organisationForm = state })


fromNewTicket : ( Page.TicketNew.State, Cmd Page.TicketNew.Msg, Page.TicketNew.Out ) -> Model -> ( Model, Cmd Msg )
fromNewTicket ( state, cmd, out ) model0 =
    let
        model =
            syncGuard { model0 | newTicket = state }
    in
    case out of
        Page.TicketNew.Created id ->
            following (Just (Context.Go (Ticket id))) (Cmd.map NewTicketMsg cmd) model

        _ ->
            staying (out == Page.TicketNew.Expired) (Cmd.map NewTicketMsg cmd) model


fromCustomerForm : ( Page.CustomerForm.State, Cmd Page.CustomerForm.Msg, Page.CustomerForm.Out ) -> Model -> ( Model, Cmd Msg )
fromCustomerForm ( state, cmd, out ) model0 =
    let
        model =
            syncGuard { model0 | customerForm = state }
    in
    case out of
        Page.CustomerForm.Done customer ->
            following (Just (Context.Go (Customer customer.id))) (Cmd.map CustomerFormMsg cmd) model

        Page.CustomerForm.Expired ->
            staying True (Cmd.map CustomerFormMsg cmd) model

        _ ->
            ( model, Cmd.map CustomerFormMsg cmd )


resetSession : Maybe String -> Model -> Model
resetSession notice model =
    { model
        | session = SignedOut notice
        , signIn = Page.SignIn.empty
        , dashboard = Page.Dashboard.init
        , reports = Page.Reports.init
        , live = Live.init
        , tickets = Page.Tickets.init
        , ticket = Page.Ticket.init (locale model)
        , customers = Page.Customers.init
        , customer = Page.Customer.init
        , inbox = Page.Inbox.init
        , macroPage = Page.Macros.init
        , sla = Page.Sla.init (locale model)
        , views = Page.Views.init
        , audit = Page.Audit.init
        , admin = Page.Admin.init (locale model)
        , print = Page.Print.init
        , automationRuns = Page.AutomationRuns.init
        , search = Page.Search.init
        , kb = Page.Kb.init (locale model)
        , palette = Palette.init
        , organisations = Page.Organisations.init
        , organisation = Page.Organisation.init
        , organisationForm = Page.OrganisationForm.init
        , draftsOf = Nothing
        , writes = model.writes + 1
        , newTicket = Page.TicketNew.init (locale model)
        , customerForm = Page.CustomerForm.init (locale model)
        , customerImport = Page.CustomerImport.init
        , shifts = Page.Shifts.init (locale model)
    }


{-| A failed answer Main asked for itself: a 401 while signed in ends the session, else `otherwise`.
-}
unlessExpired : Api.Failure -> Model -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
unlessExpired error model otherwise =
    case ( Api.expired error, model.session ) of
        ( True, SignedIn _ ) ->
            withExpiry Cmd.none model

        _ ->
            otherwise


followLink : Browser.UrlRequest -> Model -> ( Model, Cmd Msg )
followLink request model =
    let
        ( shell, cmd ) =
            AppShell.follow request model.shell
    in
    ( { model | shell = shell }, Cmd.map ShellMsg cmd )


{-| The leave guard answered: when the person gives the work up ("Leave"), the form that held it
is emptied and the page they chose is shown.
-}
fromGuard : LeaveGuard.Msg -> Model -> ( Model, Cmd Msg )
fromGuard inner model =
    let
        l =
            locale model

        givenUp =
            LeaveGuard.dirtySources model.guard

        ( guard, cmd, decision ) =
            LeaveGuard.update inner model.guard

        next =
            { model | guard = guard }
    in
    case decision of
        Just answer ->
            ( { next
                | writes =
                    -- The emptied forms count their writes from zero: a new seed keeps their keys new.
                    next.writes + 1
                , newTicket =
                    if List.member TicketFormSource givenUp then
                        Page.TicketNew.init l

                    else
                        next.newTicket
                , customerForm =
                    if List.member CustomerFormSource givenUp then
                        Page.CustomerForm.init l

                    else
                        next.customerForm
                , organisationForm =
                    if List.member OrganisationFormSource givenUp then
                        Page.OrganisationForm.init

                    else
                        next.organisationForm
                , sla =
                    if List.member SlaFormSource givenUp then
                        Page.Sla.init l

                    else
                        next.sla
                , kb =
                    if List.member ArticleFormSource givenUp then
                        Page.Kb.init l

                    else
                        next.kb
              }
            , Cmd.batch [ Cmd.map GuardMsg cmd, LeaveGuard.follow Route.href answer guard ]
            )

        Nothing ->
            ( next, Cmd.map GuardMsg cmd )


{-| The print page answered; `printNow` is the port's command, sent when Print was pressed.
-}
fromPrint : Cmd Msg -> ( Page.Print.State, Maybe Out, Bool ) -> Model -> ( Model, Cmd Msg )
fromPrint printNow ( state, out, pressed ) model =
    following out
        (if pressed then
            printNow

         else
            Cmd.none
        )
        { model | print = state }


fromReports : ( Page.Reports.State, Cmd Page.Reports.Msg, Maybe Out ) -> Model -> ( Model, Cmd Msg )
fromReports ( state, cmd, out ) model =
    following out (Cmd.map ReportsMsg cmd) { model | reports = state }


fromKb : ( Page.Kb.State, Cmd Page.Kb.Msg, Maybe Out ) -> Model -> ( Model, Cmd Msg )
fromKb ( kb, cmd, out ) model =
    following out (Cmd.map KbMsg cmd) (syncGuard { model | kb = kb })


fromSearch : ( Page.Search.State, Cmd Page.Search.Msg, Page.Search.Out ) -> Model -> ( Model, Cmd Msg )
fromSearch ( search, cmd, out ) model0 =
    let
        model =
            { model0 | search = search }
    in
    case out of
        Page.Search.Stay ->
            ( model, Cmd.map SearchMsg cmd )

        Page.Search.Expired ->
            withExpiry (Cmd.map SearchMsg cmd) model

        Page.Search.Replace route ->
            ( model, Cmd.batch [ Cmd.map SearchMsg cmd, Nav.replaceUrl model.key (Route.href route) ] )


fromDashboard : ( Page.Dashboard.State, Cmd Page.Dashboard.Msg, Maybe Out ) -> Model -> ( Model, Cmd Msg )
fromDashboard ( state, cmd, out ) model =
    following out (Cmd.map DashboardMsg cmd) { model | dashboard = state }
