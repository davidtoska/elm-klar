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
    , left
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
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.AppShell as AppShell
import Klar.LeaveGuard as LeaveGuard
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
import Page.Inbox.Own as Own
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
import Types exposing (Model, Msg(..), Session(..), Source(..))
import View exposing (locale)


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


{-| The session is gone: sign-in screen, and the page's own command still runs. Where nobody is signed in it
is gone already, and while a sign-out is on its way it is gone because the person asked for it.
-}
withExpiry : Cmd Msg -> Model -> ( Model, Cmd Msg )
withExpiry cmd model =
    case ( model.session, model.leaving ) of
        ( SignedIn _, True ) ->
            left model |> Tuple.mapSecond (\go -> Cmd.batch [ cmd, go ])

        ( SignedIn user, False ) ->
            let
                l =
                    locale model

                reset =
                    resetPages (Just (Copy.signedOutNotice l)) model

                ( keys, part ) =
                    Api.parts reset.keys
            in
            -- What someone was writing is kept: after signing in again it is still there (`signedIn` in
            -- Main lets it go when it is another person).
            ( { reset
                | keys = keys
                , draftsOf = Just user.id
                , ticket = Page.Ticket.keepDraft l model.ticket
                , newTicket = model.newTicket
                , customerForm = model.customerForm
                , organisationForm = model.organisationForm
                , sla = Page.Sla.keepDraft model.sla
                , kb = Page.Kb.keepDraft (part "kb") l model.kb
              }
                |> syncGuard
            , cmd
            )

        _ ->
            ( model, cmd )


{-| The person has signed out: nothing of theirs is left.
-}
left : Model -> ( Model, Cmd Msg )
left model =
    ( resetSession Nothing model, Nav.replaceUrl model.key (Route.href Dashboard) )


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


{-| The switch "Single-key shortcuts": kept in the session at once, saved with `PUT /api/me`. A switch says
how something shall be, so it may be sent twice.
-}
setSingleKeys : Bool -> Model -> ( Model, Cmd Msg )
setSingleKeys on model =
    case model.session of
        SignedIn user ->
            saveMe [ ( "singleKeyShortcuts", E.bool on ) ] { model | session = SignedIn { user | singleKeys = on } }

        _ ->
            ( model, Cmd.none )


{-| A switch of the Notifications tab: kept in the session at once, saved with `PUT /api/me`.
-}
setNotificationKind : String -> Bool -> Model -> ( Model, Cmd Msg )
setNotificationKind kind on model =
    case model.session of
        SignedIn user ->
            let
                off =
                    if on then
                        List.filter ((/=) kind) user.notificationsOff

                    else if List.member kind user.notificationsOff then
                        user.notificationsOff

                    else
                        user.notificationsOff ++ [ kind ]
            in
            saveMe [ ( "notificationsOff", E.list E.string off ) ] { model | session = SignedIn { user | notificationsOff = off } }

        _ ->
            ( model, Cmd.none )


saveMe : List ( String, E.Value ) -> Model -> ( Model, Cmd Msg )
saveMe changes model =
    Api.writeAnew (locale model) { method = "PUT", url = "/api/me", body = Just (E.object changes) } Api.empty SettingsSaved model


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


{-| On the inbox, a change the person made in the detail pane (a status, an assignee, a sent
reply) moves the queue on as the triage keys do: the ticket that left the view leaves the list,
the next one is selected, and a toast says what happened. What others did to the ticket only
shows in its row: somebody may be writing on it.
-}
inboxFollows : Context.Context -> Page.Ticket.Msg -> Page.Ticket.State -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
inboxFollows ctx msg was ( model, cmd ) =
    case ( model.route, Remote.toMaybe was.detail, Remote.toMaybe model.ticket.detail ) of
        ( Inbox _ _, Just old, Just new ) ->
            if old.ticket.id /= new.ticket.id || new.ticket.version <= old.ticket.version then
                ( model, cmd )

            else
                case Own.before ctx.user.id msg was old new of
                    Just before ->
                        fromInbox (Page.Inbox.changed ctx (Page.Ticket.isWriting model.ticket) before new model.inbox) model
                            |> Tuple.mapSecond (\more -> Cmd.batch [ cmd, more ])

                    Nothing ->
                        ( { model | inbox = Page.Inbox.seen new.ticket model.inbox }, cmd )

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
    case ( out, model.route ) of
        ( Page.Customers.Address query, Customers _ ) ->
            -- only on the list: it may answer after the person has left it, and must not pull them back
            following (Just (Context.Address (Customers query))) (Cmd.map CustomersMsg cmd) { model | customers = state }

        _ ->
            staying (out == Page.Customers.Expired) (Cmd.map CustomersMsg cmd) { model | customers = state }


fromCustomer : ( Page.Customer.State, Cmd Page.Customer.Msg, Page.Customer.Out ) -> Model -> ( Model, Cmd Msg )
fromCustomer ( state, cmd, out ) model =
    staying (out == Page.Customer.Expired) (Cmd.map CustomerMsg cmd) { model | customer = state }


fromOrganisations : ( Page.Organisations.State, Cmd Page.Organisations.Msg, Page.Organisations.Out ) -> Model -> ( Model, Cmd Msg )
fromOrganisations ( state, cmd, out ) model =
    case ( out, model.route ) of
        ( Page.Organisations.Address query, Organisations _ ) ->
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


{-| The person is somebody else from here (or nobody): nothing of the one before is left, and what still
comes back to them is let go (`Main.update`).
-}
resetSession : Maybe String -> Model -> Model
resetSession notice model =
    resetPages notice { model | person = model.person + 1 } |> syncGuard


{-| Every page as it was before it was opened, each with keys of its own.
-}
resetPages : Maybe String -> Model -> Model
resetPages notice model =
    let
        l =
            locale model

        ( keys, part ) =
            Api.parts model.keys
    in
    { model
        | session = SignedOut notice
        , leaving = False
        , draftsOf = Nothing
        , keys = keys
        , signIn = Page.SignIn.empty
        , dashboard = Page.Dashboard.init
        , reports = Page.Reports.init
        , live = Live.init (part "live")
        , tickets = Page.Tickets.init (part "tickets")
        , ticket = Page.Ticket.init (part "ticket") l
        , customers = Page.Customers.init
        , customer = Page.Customer.init (part "customer")
        , inbox = Page.Inbox.init (part "inbox")
        , macroPage = Page.Macros.init (part "macro")
        , sla = Page.Sla.init (part "sla")
        , views = Page.Views.init (part "views")
        , audit = Page.Audit.init
        , admin = Page.Admin.init (part "admin") l
        , print = Page.Print.init
        , automationRuns = Page.AutomationRuns.init (part "auto")
        , search = Page.Search.init
        , kb = Page.Kb.init (part "kb") l
        , settingsPage = Page.Settings.init (part "settings")
        , palette = Palette.init
        , organisations = Page.Organisations.init
        , organisation = Page.Organisation.init
        , organisationForm = Page.OrganisationForm.init (part "org")
        , newTicket = Page.TicketNew.init (part "new") l
        , customerForm = Page.CustomerForm.init (part "person") l
        , customerImport = Page.CustomerImport.init (part "import")
        , shifts = Page.Shifts.init (part "shift") l
    }


{-| A failed answer Main asked for itself: a 401 while signed in ends the session, else `otherwise`.
-}
unlessExpired : Remote.Problem -> Model -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg )
unlessExpired error model otherwise =
    if KlarApi.sessionEnded error then
        withExpiry Cmd.none model

    else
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

        ( keys, part ) =
            Api.parts model.keys
    in
    case decision of
        Just answer ->
            ( { next
                | keys = keys
                , newTicket =
                    if List.member TicketFormSource givenUp then
                        Page.TicketNew.init (part "new") l

                    else
                        next.newTicket
                , customerForm =
                    if List.member CustomerFormSource givenUp then
                        Page.CustomerForm.init (part "person") l

                    else
                        next.customerForm
                , organisationForm =
                    if List.member OrganisationFormSource givenUp then
                        Page.OrganisationForm.init (part "org")

                    else
                        next.organisationForm
                , sla =
                    if List.member SlaFormSource givenUp then
                        Page.Sla.init (part "sla")

                    else
                        next.sla
                , kb =
                    if List.member ArticleFormSource givenUp then
                        Page.Kb.init (part "kb") l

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
