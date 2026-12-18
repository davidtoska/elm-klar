port module Main exposing (main)

import Browser
import Browser.Navigation as Nav
import Html exposing (Html)
import Invoice
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Alert as Alert
import Klar.Api as Api
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.CopyField as CopyField
import Klar.Date as Date
import Klar.Entity as Entity
import Klar.Form as Form
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.PinInput as PinInput
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme exposing (Tone(..))
import Klar.Toast as Toast
import PlatformApi exposing (..)
import Route exposing (Route(..))
import Task
import Time
import Ui exposing (pick)
import Url exposing (Url)
import View.Account as ViewAccount
import View.Invoices as ViewInvoices
import View.Platform as ViewPlatform


port savePreferences : String -> Cmd msg


port copyToClipboard : String -> Cmd msg


type alias Flags =
    { seed : String
    , language : String
    , preferences : Maybe String
    }


type alias Model =
    { key : Nav.Key
    , url : Url
    , route : Route
    , settings : Settings
    , idempotency : Api.Idempotency
    , shell : AppShell.State String
    , toasts : Toast.State Msg
    , demoInfo : Maybe DemoInfo
    , userEmail : String
    , userPassword : PasswordInput.State
    , userPin : PinInput.State
    , userSigningIn : Bool
    , userAuthError : Maybe Remote.Problem
    , session : Remote PlatformSession
    , invoicesTable : Table.State Int
    , outboxTable : Table.State Int
    , invoices : Remote (Api.Page Invoice.Invoice)
    , outbox : Remote (Api.Page Invoice.OutboxItem)
    , newInvoiceModal : Modal.State
    , newInvoiceForm : Form.State ()
    , newInvoiceCreateKey : Maybe Api.Key
    , detailTabs : Tabs.State String
    , detailInvoice : Remote Invoice.Invoice
    , detailHistory : Remote (List Invoice.HistoryRow)
    , detailComments : Remote (List Invoice.CommentRow)
    , editInvoiceForm : Form.State ()
    , editInvoiceOriginal : Maybe Invoice.Invoice
    , editInvoiceKey : Maybe Api.Key
    , editInvoiceDraft : Maybe Invoice.InvoiceFields
    , invoiceConflict : Maybe { base : Invoice.Invoice, yours : Invoice.InvoiceFields, theirs : Invoice.Invoice }
    , conflictState : ConflictResolver.State
    , transitioning : Bool
    , archiving : Bool
    , commentDraft : String
    , commentSaving : Bool
    , meSessions : Remote (List UserSessionItem)
    , meApiKeys : Remote (List ApiKeyItem)
    , meApps : Remote (List MeAppAccess)
    , createdApiKey : Maybe CreatedApiKey
    , copyField : CopyField.State
    , totpSetup : Maybe TotpSetup
    , meTotpPin : PinInput.State
    , meTotpBusy : Bool
    , apiKeyModal : Modal.State
    , newApiKeyName : String
    , newApiKeyScopes : String
    , apiKeyBusy : Bool
    , users : Remote (List TenantUser)
    , roles : Remote (List AccountRole)
    , groups : Remote (List GroupItem)
    , policy : Remote { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int }
    , policyRequire2FA : Bool
    , policyTTLInput : String
    , policyMinPwInput : String
    , planUsage : Remote TenantPlanUsage
    , supportRequests : Remote (List SupportRequestItem)
    , accountAudit : Remote (List PlatformAuditItem)
    , accessOverview : Remote (List AccessOverviewRow)
    , inviteModal : Modal.State
    , inviteEmail : String
    , inviteBusy : Bool
    , newRoleApp : String
    , newRoleName : String
    , newRolePerms : String
    , accountError : Maybe Remote.Problem
    , usersTable : Table.State Int
    , rolesTable : Table.State Int
    , sessionsTable : Table.State String
    , keysTable : Table.State Int
    , accountSupportTable : Table.State Int
    , accountAuditTable : Table.State Int
    , overviewTable : Table.State Int
    , staffEmail : String
    , staffPassword : PasswordInput.State
    , staffPin : PinInput.State
    , staffSigningIn : Bool
    , staffSession : Remote StaffSession
    , platformOverview : Remote PlatformOverview
    , platformTenants : Remote (List TenantDetail)
    , platformApprovals : Remote (List ApprovalItem)
    , platformDatabases : Remote (List DatabaseStat)
    , platformPlans : Remote (List PlanItem)
    , platformFlags : Remote (List FeatureFlag)
    , platformStaff : Remote (List StaffMember)
    , platformSupport : Remote (List SupportRequestItem)
    , platformAudit : Remote (List PlatformAuditItem)
    , platformError : Maybe Remote.Problem
    , createTenantModal : Modal.State
    , tenantSlugInput : String
    , tenantNameInput : String
    , tenantPlanInput : String
    , tenantBusy : Bool
    , deleteTenantModal : Modal.State
    , deleteTenantId : Maybe Int
    , deleteTenantReason : String
    , deleteTenantBusy : Bool
    , createStaffModal : Modal.State
    , newStaffEmail : String
    , newStaffName : String
    , newStaffPassword : PasswordInput.State
    , newStaffRole : String
    , staffCreateBusy : Bool
    , supportTenantIdInput : String
    , supportReasonInput : String
    , inspectedTenant : Maybe InspectedTenant
    , tenantsTable : Table.State Int
    , approvalsTable : Table.State Int
    , dbsTable : Table.State String
    , plansTable : Table.State String
    , flagsTable : Table.State String
    , staffTable : Table.State Int
    , platformSupportTable : Table.State Int
    , platformAuditTable : Table.State Int
    }


type Msg
    = NoOp
    | ShellMsg AppShell.Msg
    | ToastMsg Toast.Msg
    | GotZone Time.Zone
    | GotNow Time.Posix
    | ToggleLocale
    | ToggleMode
    | GotDemoInfo (Result Remote.Problem DemoInfo)
    | GotSession (Result Remote.Problem PlatformSession)
    | UserEmailInput String
    | UserPasswordMsg PasswordInput.Msg
    | UserSignIn
    | DemoSignIn DemoUser
    | UserPinMsg PinInput.Msg
    | UserVerifyTotp
    | UserSignOut
    | SignedOut (Result Remote.Problem ())
    | SwitchTenant Int
    | DismissUserAuthError
    | InvoicesTableMsg Table.Msg
    | OutboxTableMsg Table.Msg
    | GotInvoices (Result Remote.Problem (Api.Page Invoice.Invoice))
    | GotOutbox (Result Remote.Problem (Api.Page Invoice.OutboxItem))
    | OpenNewInvoiceModal
    | CloseNewInvoiceModal
    | NewInvoiceModalMsg Modal.Msg
    | NewInvoiceFormMsg Form.Msg
    | SubmitNewInvoice
    | CreatedInvoice Submission.Ticket (Result Remote.Problem Invoice.Invoice)
    | DetailTabsMsg (Tabs.Msg String)
    | GotInvoiceDetail (Result Remote.Problem Invoice.Invoice)
    | GotInvoiceHistory (Result Remote.Problem (List Invoice.HistoryRow))
    | GotInvoiceComments (Result Remote.Problem (List Invoice.CommentRow))
    | EditInvoiceFormMsg Form.Msg
    | SubmitEditInvoice
    | UpdatedInvoice Submission.Ticket (Result Remote.Problem Invoice.Invoice)
    | ConflictMsg ConflictResolver.Msg
    | ApplyConflict (List ( String, Maybe String ))
    | DismissConflict
    | TransitionInvoice String
    | TransitionedInvoice (Result Remote.Problem Invoice.Invoice)
    | ArchiveInvoice Int Int
    | RestoreInvoice Int Int
    | ArchivedOrRestoredInvoice (Result Remote.Problem Invoice.Invoice)
    | CommentDraftInput String
    | PostComment
    | PostedComment (Result Remote.Problem Invoice.CommentRow)
    | RetryInvoices
    | RetryOutbox
    | RetryDetail
    | RetryHistory
    | RetryComments
    | CopyFieldMsg CopyField.Msg
    | GotMeSessions (Result Remote.Problem (List UserSessionItem))
    | GotMeApiKeys (Result Remote.Problem (List ApiKeyItem))
    | GotMeApps (Result Remote.Problem (List MeAppAccess))
    | OpenCreateApiKeyModal
    | CloseCreateApiKeyModal
    | ApiKeyModalMsg Modal.Msg
    | ApiKeyNameInput String
    | ApiKeyScopesInput String
    | SubmitCreateApiKey
    | CreatedApiKeyReply (Result Remote.Problem CreatedApiKey)
    | RevokeApiKey Int
    | RevokedApiKey (Result Remote.Problem ())
    | RevokeSession String
    | RevokedSession (Result Remote.Problem ())
    | StartMeTotpSetup
    | GotMeTotpSetup (Result Remote.Problem TotpSetup)
    | MeTotpPinMsg PinInput.Msg
    | ConfirmMeTotpSetup
    | ConfirmedMeTotpSetup (Result Remote.Problem Bool)
    | CancelMeTotpSetup
    | GotUsers (Result Remote.Problem (List TenantUser))
    | GotRoles (Result Remote.Problem (List AccountRole))
    | GotGroups (Result Remote.Problem (List GroupItem))
    | GotPolicy (Result Remote.Problem { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int })
    | GotPlan (Result Remote.Problem TenantPlanUsage)
    | GotAccountSupport (Result Remote.Problem (List SupportRequestItem))
    | GotAccountAudit (Result Remote.Problem (List PlatformAuditItem))
    | GotAccessOverview (Result Remote.Problem (List AccessOverviewRow))
    | OpenInviteModal
    | CloseInviteModal
    | InviteModalMsg Modal.Msg
    | InviteEmailInput String
    | SubmitInvite
    | InvitedUser (Result Remote.Problem String)
    | NewRoleAppInput String
    | NewRoleNameInput String
    | NewRolePermsInput String
    | SubmitCreateRole
    | CreatedRole (Result Remote.Problem AccountRole)
    | PolicyRequire2FACheck Bool
    | PolicyTTLInput String
    | PolicyMinPwInput String
    | SavePolicy
    | SavedPolicy (Result Remote.Problem { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int })
    | ApproveSupport Int
    | DenySupport Int
    | RevokeSupport Int
    | SupportConsentReplied (Result Remote.Problem ())
    | RetryAccount
    | DismissAccountError
    | AccountIntTableMsg String Table.Msg
    | StaffEmailInput String
    | StaffPasswordMsg PasswordInput.Msg
    | FillDemoStaff DemoStaff
    | StaffSignIn
    | GotStaffSession (Result Remote.Problem StaffSession)
    | StaffPinMsg PinInput.Msg
    | StaffConfirmTotp
    | StaffSignOut
    | StaffSignedOut (Result Remote.Problem ())
    | DismissPlatformError
    | RetryPlatform
    | GotPlatformOverview (Result Remote.Problem PlatformOverview)
    | GotPlatformTenants (Result Remote.Problem (List TenantDetail))
    | GotPlatformApprovals (Result Remote.Problem (List ApprovalItem))
    | GotPlatformDatabases (Result Remote.Problem (List DatabaseStat))
    | GotPlatformPlans (Result Remote.Problem (List PlanItem))
    | GotPlatformFlags (Result Remote.Problem (List FeatureFlag))
    | GotPlatformStaff (Result Remote.Problem (List StaffMember))
    | GotPlatformSupport (Result Remote.Problem (List SupportRequestItem))
    | GotPlatformAudit (Result Remote.Problem (List PlatformAuditItem))
    | OpenCreateTenantModal
    | CloseCreateTenantModal
    | CreateTenantModalMsg Modal.Msg
    | TenantSlugInput String
    | TenantNameInput String
    | TenantPlanInput String
    | SubmitCreateTenant
    | CreatedTenant (Result Remote.Problem TenantDetail)
    | SuspendTenant Int
    | ActivateTenant Int
    | CloseTenant Int
    | TransitionedTenant (Result Remote.Problem TenantDetail)
    | OpenDeleteTenantModal Int
    | CloseDeleteTenantModal
    | DeleteTenantModalMsg Modal.Msg
    | DeleteTenantReasonInput String
    | SubmitDeleteTenant
    | RequestedDeleteTenant (Result Remote.Problem ())
    | ApproveApproval Int
    | RejectApproval Int
    | ApprovalReplied (Result Remote.Problem ())
    | OpenCreateStaffModal
    | CloseCreateStaffModal
    | CreateStaffModalMsg Modal.Msg
    | NewStaffEmailInput String
    | NewStaffNameInput String
    | NewStaffPasswordMsg PasswordInput.Msg
    | NewStaffRoleInput String
    | SubmitCreateStaff
    | CreatedStaff (Result Remote.Problem StaffMember)
    | SupportTenantIdInput String
    | SupportReasonInput String
    | SubmitSupportRequest
    | CreatedSupportRequest (Result Remote.Problem ())
    | ToggleFlag FeatureFlag
    | ToggledFlag (Result Remote.Problem FeatureFlag)
    | InspectSupportTenant Int
    | GotInspectedTenant (Result Remote.Problem InspectedTenant)
    | PlatformIntTableMsg String Table.Msg


main : Program Flags Model Msg
main =
    Browser.application
        { init = init
        , view = view
        , update = update
        , subscriptions = subscriptions
        , onUrlChange = AppShell.onUrlChange ShellMsg
        , onUrlRequest = AppShell.onUrlRequest ShellMsg
        }


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none


init : Flags -> Url -> Nav.Key -> ( Model, Cmd Msg )
init flags url key =
    let
        lang =
            Locale.fromCode flags.language |> Maybe.withDefault Locale.default

        baseSettings =
            Settings.default |> Settings.withLocale lang

        settings =
            case flags.preferences of
                Just raw ->
                    Decode.decodeString (Settings.preferencesDecoder baseSettings) raw
                        |> Result.withDefault baseSettings

                Nothing ->
                    baseSettings

        route =
            Route.fromUrl url

        shell =
            AppShell.init { id = "saas-shell", key = key, url = url }

        model =
            { key = key
            , url = url
            , route = route
            , settings = settings
            , idempotency = Api.initIdempotency flags.seed
            , shell = shell
            , toasts = Toast.init "saas-toasts"
            , demoInfo = Nothing
            , userEmail = ""
            , userPassword = PasswordInput.init "user-password-input"
            , userPin = PinInput.init "user-totp-pin"
            , userSigningIn = False
            , userAuthError = Nothing
            , session = Loading
            , invoicesTable = Table.init "invoices-table"
            , outboxTable = Table.init "outbox-table"
            , invoices = Loading
            , outbox = Loading
            , newInvoiceModal = Modal.init "new-invoice-modal"
            , newInvoiceForm = Form.init ViewInvoices.newInvoiceForm
            , newInvoiceCreateKey = Nothing
            , detailTabs = Tabs.init "invoice-detail-tabs" "overview"
            , detailInvoice = NotAsked
            , detailHistory = NotAsked
            , detailComments = NotAsked
            , editInvoiceForm = Form.init ViewInvoices.editInvoiceForm
            , editInvoiceOriginal = Nothing
            , editInvoiceKey = Nothing
            , editInvoiceDraft = Nothing
            , invoiceConflict = Nothing
            , conflictState = ConflictResolver.init "invoice-conflict"
            , transitioning = False
            , archiving = False
            , commentDraft = ""
            , commentSaving = False
            , meSessions = NotAsked
            , meApiKeys = NotAsked
            , meApps = NotAsked
            , createdApiKey = Nothing
            , copyField = CopyField.init "api-key-copy"
            , totpSetup = Nothing
            , meTotpPin = PinInput.init "me-totp-pin"
            , meTotpBusy = False
            , apiKeyModal = Modal.init "create-apikey-modal"
            , newApiKeyName = ""
            , newApiKeyScopes = "invoice.read"
            , apiKeyBusy = False
            , users = NotAsked
            , roles = NotAsked
            , groups = NotAsked
            , policy = NotAsked
            , policyRequire2FA = False
            , policyTTLInput = "0"
            , policyMinPwInput = "8"
            , planUsage = NotAsked
            , supportRequests = NotAsked
            , accountAudit = NotAsked
            , accessOverview = NotAsked
            , inviteModal = Modal.init "invite-user-modal"
            , inviteEmail = ""
            , inviteBusy = False
            , newRoleApp = "invoices"
            , newRoleName = ""
            , newRolePerms = "invoice.read"
            , accountError = Nothing
            , usersTable = Table.init "account-users-table"
            , rolesTable = Table.init "account-roles-table"
            , sessionsTable = Table.init "me-sessions-table"
            , keysTable = Table.init "me-keys-table"
            , accountSupportTable = Table.init "account-support-table"
            , accountAuditTable = Table.init "account-audit-table"
            , overviewTable = Table.init "account-overview-table"
            , staffEmail = ""
            , staffPassword = PasswordInput.init "staff-password-input"
            , staffPin = PinInput.init "staff-totp-pin"
            , staffSigningIn = False
            , staffSession = Loading
            , platformOverview = NotAsked
            , platformTenants = NotAsked
            , platformApprovals = NotAsked
            , platformDatabases = NotAsked
            , platformPlans = NotAsked
            , platformFlags = NotAsked
            , platformStaff = NotAsked
            , platformSupport = NotAsked
            , platformAudit = NotAsked
            , platformError = Nothing
            , createTenantModal = Modal.init "create-tenant-modal"
            , tenantSlugInput = ""
            , tenantNameInput = ""
            , tenantPlanInput = "starter"
            , tenantBusy = False
            , deleteTenantModal = Modal.init "delete-tenant-modal"
            , deleteTenantId = Nothing
            , deleteTenantReason = ""
            , deleteTenantBusy = False
            , createStaffModal = Modal.init "create-staff-modal"
            , newStaffEmail = ""
            , newStaffName = ""
            , newStaffPassword = PasswordInput.init "new-staff-password-input"
            , newStaffRole = "support"
            , staffCreateBusy = False
            , supportTenantIdInput = "1"
            , supportReasonInput = "Inspect customer billing issue"
            , inspectedTenant = Nothing
            , tenantsTable = Table.init "platform-tenants-table"
            , approvalsTable = Table.init "platform-approvals-table"
            , dbsTable = Table.init "platform-dbs-table"
            , plansTable = Table.init "platform-plans-table"
            , flagsTable = Table.init "platform-flags-table"
            , staffTable = Table.init "platform-staff-table"
            , platformSupportTable = Table.init "platform-support-table"
            , platformAuditTable = Table.init "platform-audit-table"
            }
    in
    ( model
    , Cmd.batch
        [ Task.perform GotZone Time.here
        , Task.perform GotNow Time.now
        , PlatformApi.getDemoInfo settings GotDemoInfo
        , PlatformApi.getSession settings GotSession
        , PlatformApi.staffSessionGet settings GotStaffSession
        ]
    )


pushToast : Tone -> String -> Model -> ( Model, Cmd Msg )
pushToast tone msgText model =
    let
        ( nextToasts, cmd ) =
            Toast.push [ Toast.tone tone, Toast.message msgText, Toast.settings model.settings ] model.toasts
    in
    ( { model | toasts = nextToasts }, Cmd.map ToastMsg cmd )


loadRouteData : Route -> Model -> ( Model, Cmd Msg )
loadRouteData route model =
    case route of
        Invoices ->
            if Remote.isLoaded model.session then
                ( { model | invoices = Remote.refresh model.invoices, outbox = Remote.refresh model.outbox }
                , Cmd.batch
                    [ Invoice.list model.settings (Table.query model.invoicesTable) GotInvoices
                    , Invoice.listOutbox model.settings GotOutbox
                    ]
                )

            else
                ( model, Cmd.none )

        InvoiceDetail invId ->
            if Remote.isLoaded model.session then
                ( { model
                    | detailInvoice = Loading
                    , detailHistory = Loading
                    , detailComments = Loading
                    , invoiceConflict = Nothing
                    , editInvoiceDraft = Nothing
                  }
                , Cmd.batch
                    [ Invoice.get model.settings invId GotInvoiceDetail
                    , Invoice.listHistory model.settings invId GotInvoiceHistory
                    , Invoice.listComments model.settings invId GotInvoiceComments
                    ]
                )

            else
                ( model, Cmd.none )

        Me ->
            if Remote.isLoaded model.session then
                ( { model | meSessions = Loading, meApiKeys = Loading, meApps = Loading }
                , Cmd.batch
                    [ PlatformApi.meListSessions model.settings GotMeSessions
                    , PlatformApi.meListApiKeys model.settings GotMeApiKeys
                    , PlatformApi.meApps model.settings GotMeApps
                    ]
                )

            else
                ( model, Cmd.none )

        AccountUsers ->
            ( { model | users = Loading }, PlatformApi.accountListUsers model.settings GotUsers )

        AccountRoles ->
            ( { model | roles = Loading, groups = Loading }
            , Cmd.batch
                [ PlatformApi.accountListRoles model.settings GotRoles
                , PlatformApi.accountListGroups model.settings GotGroups
                ]
            )

        AccountSecurity ->
            ( { model | policy = Loading, planUsage = Loading }
            , Cmd.batch
                [ PlatformApi.accountGetPolicy model.settings GotPolicy
                , PlatformApi.accountGetPlan model.settings GotPlan
                ]
            )

        AccountSupport ->
            ( { model | supportRequests = Loading }, PlatformApi.accountListSupport model.settings GotAccountSupport )

        AccountAudit ->
            ( { model | accountAudit = Loading, accessOverview = Loading }
            , Cmd.batch
                [ PlatformApi.accountListAudit model.settings GotAccountAudit
                , PlatformApi.accountListAccessOverview model.settings GotAccessOverview
                ]
            )

        Route.PlatformOverview ->
            if isStaffReady model.staffSession then
                ( { model | platformOverview = Loading }, PlatformApi.staffOverview model.settings GotPlatformOverview )

            else
                ( model, Cmd.none )

        PlatformTenants ->
            if isStaffReady model.staffSession then
                ( { model | platformTenants = Loading }, PlatformApi.staffListTenants model.settings GotPlatformTenants )

            else
                ( model, Cmd.none )

        PlatformApprovals ->
            if isStaffReady model.staffSession then
                ( { model | platformApprovals = Loading }, PlatformApi.staffListApprovals model.settings GotPlatformApprovals )

            else
                ( model, Cmd.none )

        PlatformDatabases ->
            if isStaffReady model.staffSession then
                ( { model | platformDatabases = Loading }, PlatformApi.staffListDatabases model.settings GotPlatformDatabases )

            else
                ( model, Cmd.none )

        PlatformPlans ->
            if isStaffReady model.staffSession then
                ( { model | platformPlans = Loading, platformFlags = Loading }
                , Cmd.batch
                    [ PlatformApi.staffListPlans model.settings GotPlatformPlans
                    , PlatformApi.staffListFlags model.settings GotPlatformFlags
                    ]
                )

            else
                ( model, Cmd.none )

        PlatformStaff ->
            if isStaffReady model.staffSession then
                ( { model | platformStaff = Loading, platformSupport = Loading }
                , Cmd.batch
                    [ PlatformApi.staffListStaff model.settings GotPlatformStaff
                    , PlatformApi.staffListSupport model.settings GotPlatformSupport
                    ]
                )

            else
                ( model, Cmd.none )

        PlatformAudit ->
            if isStaffReady model.staffSession then
                ( { model | platformAudit = Loading }, PlatformApi.staffListAudit model.settings GotPlatformAudit )

            else
                ( model, Cmd.none )


isStaffReady : Remote StaffSession -> Bool
isStaffReady rem =
    case Remote.toMaybe rem of
        Just s ->
            not s.secondFactorRequired

        Nothing ->
            False


hydrateEditForm : Invoice.Invoice -> Form.State ()
hydrateEditForm inv =
    let
        spec =
            ViewInvoices.editInvoiceForm

        f =
            Form.fields spec
    in
    Form.init spec
        |> Form.set f.customer inv.fields.customer
        |> Form.set f.notes (Maybe.withDefault "" inv.fields.notes)
        |> Form.set f.total (Just inv.fields.total)
        |> Form.set f.dueDate inv.fields.dueDate
        |> Form.markClean


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        ShellMsg inner ->
            let
                ( nextShell, cmd, maybeUrl ) =
                    AppShell.update inner model.shell
            in
            case maybeUrl of
                Just newUrl ->
                    let
                        newRoute =
                            Route.fromUrl newUrl

                        menu =
                            activeMenu { model | route = newRoute }

                        settledShell =
                            AppShell.setPage menu (Route.key newRoute) nextShell

                        ( loadedModel, loadCmd ) =
                            loadRouteData newRoute { model | shell = settledShell, url = newUrl, route = newRoute }
                    in
                    ( loadedModel, Cmd.batch [ Cmd.map ShellMsg cmd, loadCmd ] )

                Nothing ->
                    ( { model | shell = nextShell }, Cmd.map ShellMsg cmd )

        ToastMsg inner ->
            let
                ( next, cmd ) =
                    Toast.update inner model.toasts
            in
            ( { model | toasts = next }, Cmd.map ToastMsg cmd )

        GotZone zone ->
            ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

        GotNow posix ->
            ( { model | settings = Settings.withNow posix model.settings }, Cmd.none )

        ToggleLocale ->
            let
                nextLoc =
                    if Settings.locale model.settings == Locale.nb then
                        Locale.en

                    else
                        Locale.nb

                nextSettings =
                    Settings.withLocale nextLoc model.settings
            in
            ( { model | settings = nextSettings }, savePreferences (Settings.encodePreferences nextSettings |> Encode.encode 0) )

        ToggleMode ->
            let
                nextMode =
                    case Settings.mode model.settings of
                        Theme.Dark ->
                            Theme.Light

                        _ ->
                            Theme.Dark

                nextSettings =
                    Settings.withMode nextMode model.settings
            in
            ( { model | settings = nextSettings }, savePreferences (Settings.encodePreferences nextSettings |> Encode.encode 0) )

        GotDemoInfo (Ok info) ->
            ( { model | demoInfo = Just info }, Cmd.none )

        GotDemoInfo (Err _) ->
            ( model, Cmd.none )

        GotSession res ->
            let
                nextSession =
                    Remote.fromResult res
            in
            case res of
                Ok sess ->
                    let
                        ( m2, routeCmd ) =
                            if not sess.secondFactorRequired && not (Ui.isPlatformRoute model.route) then
                                loadRouteData model.route { model | session = nextSession, userSigningIn = False, userAuthError = Nothing }

                            else
                                ( { model | session = nextSession, userSigningIn = False, userAuthError = Nothing }, Cmd.none )
                    in
                    ( m2, routeCmd )

                Err err ->
                    let
                        keepTotpSession =
                            case Remote.toMaybe model.session of
                                Just s ->
                                    s.secondFactorRequired && model.userSigningIn && not (Api.hasCode "unauthenticated" err)

                                Nothing ->
                                    False
                    in
                    ( { model
                        | session =
                            if keepTotpSession then
                                model.session

                            else
                                Remote.Failed err
                        , userSigningIn = False
                        , userAuthError =
                            if model.userSigningIn then
                                Just err

                            else
                                model.userAuthError
                      }
                    , Cmd.none
                    )

        UserEmailInput val ->
            ( { model | userEmail = val }, Cmd.none )

        UserPasswordMsg inner ->
            let
                ( next, cmd ) =
                    PasswordInput.update inner model.userPassword
            in
            ( { model | userPassword = next }, Cmd.map UserPasswordMsg cmd )

        UserSignIn ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, userSigningIn = True, userAuthError = Nothing }
            , PlatformApi.signIn model.settings key model.userEmail (PasswordInput.value model.userPassword) GotSession
            )

        DemoSignIn d ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model
                | idempotency = idemp
                , userEmail = d.email
                , userPassword = PasswordInput.setValue d.password model.userPassword
                , userSigningIn = True
                , userAuthError = Nothing
              }
            , PlatformApi.signIn model.settings key d.email d.password GotSession
            )

        UserPinMsg inner ->
            let
                ( next, cmd ) =
                    PinInput.update inner model.userPin
            in
            ( { model | userPin = next }, Cmd.map UserPinMsg cmd )

        UserVerifyTotp ->
            case PinInput.value model.userPin of
                Just code ->
                    let
                        ( key, idemp ) =
                            Api.nextKey model.idempotency
                    in
                    ( { model | idempotency = idemp, userSigningIn = True, userAuthError = Nothing }
                    , PlatformApi.verifyUserTotp model.settings key code GotSession
                    )

                Nothing ->
                    ( model, Cmd.none )

        UserSignOut ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, userPassword = PasswordInput.clear model.userPassword }, PlatformApi.signOut model.settings key SignedOut )

        SignedOut _ ->
            ( { model
                | session = Failed (Remote.problem Remote.unauthorized)
                , userPin = PinInput.clear model.userPin
                , userAuthError = Nothing
                , accountError = Nothing
                , createdApiKey = Nothing
                , totpSetup = Nothing
                , meTotpPin = PinInput.clear model.meTotpPin
                , meTotpBusy = False
                , invoices = NotAsked
                , outbox = NotAsked
                , detailInvoice = NotAsked
                , detailHistory = NotAsked
                , detailComments = NotAsked
                , meSessions = NotAsked
                , meApiKeys = NotAsked
                , meApps = NotAsked
                , users = NotAsked
                , roles = NotAsked
                , groups = NotAsked
                , policy = NotAsked
                , planUsage = NotAsked
                , supportRequests = NotAsked
                , accountAudit = NotAsked
                , accessOverview = NotAsked
              }
            , PlatformApi.getDemoInfo model.settings GotDemoInfo
            )

        SwitchTenant tid ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model
                | idempotency = idemp
                , accountError = Nothing
                , createdApiKey = Nothing
                , totpSetup = Nothing
                , meTotpPin = PinInput.clear model.meTotpPin
                , meTotpBusy = False
                , invoices = Loading
                , outbox = Loading
                , detailInvoice = NotAsked
                , detailHistory = NotAsked
                , detailComments = NotAsked
                , meSessions = NotAsked
                , meApiKeys = NotAsked
                , meApps = NotAsked
                , users = NotAsked
                , roles = NotAsked
                , groups = NotAsked
                , policy = NotAsked
                , planUsage = NotAsked
                , supportRequests = NotAsked
                , accountAudit = NotAsked
                , accessOverview = NotAsked
              }
            , PlatformApi.switchTenant model.settings key tid GotSession
            )

        DismissUserAuthError ->
            ( { model | userAuthError = Nothing }, Cmd.none )

        InvoicesTableMsg inner ->
            let
                prevQ =
                    Table.query model.invoicesTable

                ( nextTable, cmd ) =
                    Table.update inner model.invoicesTable

                nextQ =
                    Table.query nextTable
            in
            if prevQ /= nextQ then
                ( { model | invoicesTable = nextTable, invoices = Remote.refresh model.invoices }
                , Cmd.batch [ Cmd.map InvoicesTableMsg cmd, Invoice.list model.settings nextQ GotInvoices ]
                )

            else
                ( { model | invoicesTable = nextTable }, Cmd.map InvoicesTableMsg cmd )

        OutboxTableMsg inner ->
            let
                ( nextTable, cmd ) =
                    Table.update inner model.outboxTable
            in
            ( { model | outboxTable = nextTable }, Cmd.map OutboxTableMsg cmd )

        GotInvoices res ->
            ( { model | invoices = Remote.settle model.invoices res }, Cmd.none )

        GotOutbox res ->
            ( { model | outbox = Remote.settle model.outbox res }, Cmd.none )

        OpenNewInvoiceModal ->
            let
                ( m, cmd ) =
                    Modal.open "new-invoice-btn" model.newInvoiceModal

                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model
                | newInvoiceModal = m
                , newInvoiceForm = Form.init ViewInvoices.newInvoiceForm
                , newInvoiceCreateKey = Just key
                , idempotency = idemp
              }
            , Cmd.map NewInvoiceModalMsg cmd
            )

        CloseNewInvoiceModal ->
            let
                ( m, cmd ) =
                    Modal.close model.newInvoiceModal
            in
            ( { model | newInvoiceModal = m }, Cmd.map NewInvoiceModalMsg cmd )

        NewInvoiceModalMsg inner ->
            let
                ( m, cmd ) =
                    Modal.update inner model.newInvoiceModal
            in
            ( { model | newInvoiceModal = m }, Cmd.map NewInvoiceModalMsg cmd )

        NewInvoiceFormMsg inner ->
            let
                ( nextForm, cmd ) =
                    Form.update ViewInvoices.newInvoiceForm inner model.newInvoiceForm
            in
            ( { model | newInvoiceForm = nextForm }, Cmd.map NewInvoiceFormMsg cmd )

        SubmitNewInvoice ->
            let
                locale =
                    Settings.locale model.settings

                attempted =
                    Form.submit locale ViewInvoices.newInvoiceForm model.newInvoiceForm
            in
            case attempted.request of
                Just req ->
                    let
                        ( key, idemp ) =
                            case model.newInvoiceCreateKey of
                                Just k ->
                                    ( k, model.idempotency )

                                Nothing ->
                                    Api.nextKey model.idempotency

                        fields : Invoice.InvoiceFields
                        fields =
                            { number = ""
                            , customer = req.values.customer
                            , notes = req.values.notes
                            , total = Maybe.withDefault (Money.zero Money.nok) req.values.total
                            , dueDate = req.values.dueDate
                            }
                    in
                    ( { model | newInvoiceForm = attempted.state, newInvoiceCreateKey = Just key, idempotency = idemp }
                    , Cmd.batch
                        [ Cmd.map NewInvoiceFormMsg attempted.cmd
                        , Invoice.create model.settings key fields (CreatedInvoice req.ticket)
                        ]
                    )

                Nothing ->
                    ( { model | newInvoiceForm = attempted.state }, Cmd.map NewInvoiceFormMsg attempted.cmd )

        CreatedInvoice ticket res ->
            case res of
                Ok created ->
                    let
                        ( nextForm, fCmd ) =
                            Form.finish ticket (Ok created.fields.number) ViewInvoices.newInvoiceForm model.newInvoiceForm

                        ( nextModal, mCmd ) =
                            Modal.close model.newInvoiceModal

                        ( mToasted, tCmd ) =
                            pushToast Success (pick model.settings ("Created " ++ created.fields.number) ("Opprettet " ++ created.fields.number)) model
                    in
                    ( { mToasted
                        | newInvoiceForm = nextForm
                        , newInvoiceModal = nextModal
                        , newInvoiceCreateKey = Nothing
                        , invoices = Remote.refresh mToasted.invoices
                      }
                    , Cmd.batch
                        [ Cmd.map NewInvoiceFormMsg fCmd
                        , Cmd.map NewInvoiceModalMsg mCmd
                        , tCmd
                        , Invoice.list model.settings (Table.query model.invoicesTable) GotInvoices
                        ]
                    )

                Err prob ->
                    let
                        ( nextForm, fCmd ) =
                            Form.finish ticket (Err (Api.toSubmissionError prob)) ViewInvoices.newInvoiceForm model.newInvoiceForm
                    in
                    ( { model | newInvoiceForm = nextForm }, Cmd.map NewInvoiceFormMsg fCmd )

        DetailTabsMsg inner ->
            let
                ( next, cmd ) =
                    Tabs.update inner model.detailTabs
            in
            ( { model | detailTabs = next }, Cmd.map DetailTabsMsg cmd )

        GotInvoiceDetail res ->
            case res of
                Ok inv ->
                    ( { model
                        | detailInvoice = Loaded inv
                        , editInvoiceOriginal = Just inv
                        , editInvoiceForm = hydrateEditForm inv
                        , editInvoiceKey = Nothing
                        , invoiceConflict = Nothing
                      }
                    , Cmd.none
                    )

                Err prob ->
                    ( { model | detailInvoice = Failed prob }, Cmd.none )

        GotInvoiceHistory res ->
            ( { model | detailHistory = Remote.settle model.detailHistory res }, Cmd.none )

        GotInvoiceComments res ->
            ( { model | detailComments = Remote.settle model.detailComments res }, Cmd.none )

        EditInvoiceFormMsg inner ->
            let
                ( nextForm, cmd ) =
                    Form.update ViewInvoices.editInvoiceForm inner model.editInvoiceForm
            in
            ( { model | editInvoiceForm = nextForm }, Cmd.map EditInvoiceFormMsg cmd )

        SubmitEditInvoice ->
            let
                locale =
                    Settings.locale model.settings

                attempted =
                    Form.submit locale ViewInvoices.editInvoiceForm model.editInvoiceForm
            in
            case ( attempted.request, Remote.toMaybe model.detailInvoice ) of
                ( Just req, Just curInv ) ->
                    let
                        ( key, idemp ) =
                            case model.editInvoiceKey of
                                Just k ->
                                    ( k, model.idempotency )

                                Nothing ->
                                    Api.nextKey model.idempotency

                        fields : Invoice.InvoiceFields
                        fields =
                            { number = curInv.fields.number
                            , customer = req.values.customer
                            , notes = req.values.notes
                            , total = Maybe.withDefault curInv.fields.total req.values.total
                            , dueDate = req.values.dueDate
                            }
                    in
                    ( { model
                        | editInvoiceForm = attempted.state
                        , editInvoiceKey = Just key
                        , editInvoiceDraft = Just fields
                        , idempotency = idemp
                      }
                    , Cmd.batch
                        [ Cmd.map EditInvoiceFormMsg attempted.cmd
                        , Invoice.update model.settings key curInv.meta.id curInv.meta.version fields (UpdatedInvoice req.ticket)
                        ]
                    )

                _ ->
                    ( { model | editInvoiceForm = attempted.state }, Cmd.map EditInvoiceFormMsg attempted.cmd )

        UpdatedInvoice ticket res ->
            case res of
                Ok updated ->
                    let
                        ( nextForm, fCmd ) =
                            Form.finish ticket (Ok updated.fields.number) ViewInvoices.editInvoiceForm model.editInvoiceForm

                        ( mToasted, tCmd ) =
                            pushToast Success (pick model.settings "Invoice saved" "Faktura lagret") model
                    in
                    ( { mToasted
                        | detailInvoice = Loaded updated
                        , editInvoiceOriginal = Just updated
                        , editInvoiceForm = hydrateEditForm updated
                        , editInvoiceKey = Nothing
                        , editInvoiceDraft = Nothing
                        , invoiceConflict = Nothing
                        , detailHistory = Remote.refresh mToasted.detailHistory
                      }
                    , Cmd.batch
                        [ Cmd.map EditInvoiceFormMsg fCmd
                        , tCmd
                        , Invoice.listHistory model.settings updated.meta.id GotInvoiceHistory
                        ]
                    )

                Err prob ->
                    let
                        clearKey =
                            Api.isConflict prob || Api.isValidation prob
                    in
                    case ( Api.conflictCurrent Invoice.decoder prob, model.editInvoiceOriginal, model.editInvoiceDraft ) of
                        ( Just theirs, Just base, Just yours ) ->
                            let
                                ( nextForm, fCmd ) =
                                    Form.finish ticket (Err (Api.toSubmissionError prob)) ViewInvoices.editInvoiceForm model.editInvoiceForm
                            in
                            ( { model
                                | editInvoiceForm = nextForm
                                , editInvoiceKey = Nothing
                                , invoiceConflict = Just { base = base, yours = yours, theirs = theirs }
                                , conflictState = ConflictResolver.reset model.conflictState
                              }
                            , Cmd.map EditInvoiceFormMsg fCmd
                            )

                        _ ->
                            let
                                ( nextForm, fCmd ) =
                                    Form.finish ticket (Err (Api.toSubmissionError prob)) ViewInvoices.editInvoiceForm model.editInvoiceForm
                            in
                            ( { model
                                | editInvoiceForm = nextForm
                                , editInvoiceKey =
                                    if clearKey then
                                        Nothing

                                    else
                                        model.editInvoiceKey
                              }
                            , Cmd.map EditInvoiceFormMsg fCmd
                            )

        ConflictMsg inner ->
            let
                ( next, cmd ) =
                    ConflictResolver.update inner model.conflictState
            in
            ( { model | conflictState = next }, Cmd.map ConflictMsg cmd )

        ApplyConflict pairs ->
            case model.invoiceConflict of
                Nothing ->
                    ( model, Cmd.none )

                Just c ->
                    let
                        dictGet fid defaultVal =
                            pairs
                                |> List.filter (\( k, _ ) -> k == fid)
                                |> List.head
                                |> Maybe.andThen Tuple.second
                                |> Maybe.withDefault defaultVal

                        resolvedTotal =
                            ConflictResolver.resolvedValue Ids.string
                                (Money.toString (Settings.locale model.settings))
                                "total"
                                { base = Just c.base.fields.total
                                , yours = Just c.yours.total
                                , theirs = Just c.theirs.fields.total
                                }
                                model.conflictState
                                |> Maybe.andThen identity
                                |> Maybe.withDefault c.theirs.fields.total

                        resolvedDueDate =
                            pairs
                                |> List.filter (\( k, _ ) -> k == "dueDate")
                                |> List.head
                                |> Maybe.map (Tuple.second >> Maybe.andThen Date.fromIso)
                                |> Maybe.withDefault c.theirs.fields.dueDate

                        mergedFields : Invoice.InvoiceFields
                        mergedFields =
                            { number = c.theirs.fields.number
                            , customer = dictGet "customer" c.theirs.fields.customer
                            , dueDate = resolvedDueDate
                            , notes =
                                pairs
                                    |> List.filter (\( k, _ ) -> k == "notes")
                                    |> List.head
                                    |> Maybe.map Tuple.second
                                    |> Maybe.withDefault c.theirs.fields.notes
                            , total = resolvedTotal
                            }

                        ( key, idemp ) =
                            Api.nextKey model.idempotency

                        locale =
                            Settings.locale model.settings

                        hydrated =
                            hydrateEditForm { meta = c.theirs.meta, fields = mergedFields }

                        attempted =
                            Form.submit locale ViewInvoices.editInvoiceForm hydrated
                    in
                    case attempted.request of
                        Just req ->
                            ( { model
                                | idempotency = idemp
                                , editInvoiceForm = attempted.state
                                , editInvoiceOriginal = Just c.theirs
                                , editInvoiceKey = Just key
                                , editInvoiceDraft = Just mergedFields
                              }
                            , Cmd.batch
                                [ Cmd.map EditInvoiceFormMsg attempted.cmd
                                , Invoice.update model.settings key c.theirs.meta.id c.theirs.meta.version mergedFields (UpdatedInvoice req.ticket)
                                ]
                            )

                        Nothing ->
                            ( { model | editInvoiceForm = attempted.state }, Cmd.map EditInvoiceFormMsg attempted.cmd )

        DismissConflict ->
            ( { model | invoiceConflict = Nothing }, Cmd.none )

        TransitionInvoice eventName ->
            case Remote.toMaybe model.detailInvoice of
                Nothing ->
                    ( model, Cmd.none )

                Just inv ->
                    let
                        ( key, idemp ) =
                            Api.nextKey model.idempotency
                    in
                    ( { model | idempotency = idemp, transitioning = True }
                    , Invoice.transition model.settings key inv.meta.id inv.meta.version eventName TransitionedInvoice
                    )

        TransitionedInvoice res ->
            case res of
                Ok updated ->
                    let
                        ( mToasted, tCmd ) =
                            pushToast Success (pick model.settings "Invoice status updated" "Fakturastatus oppdatert") model
                    in
                    ( { mToasted
                        | transitioning = False
                        , detailInvoice = Loaded updated
                        , editInvoiceOriginal = Just updated
                        , editInvoiceForm = hydrateEditForm updated
                        , detailHistory = Remote.refresh mToasted.detailHistory
                        , outbox = Remote.refresh mToasted.outbox
                      }
                    , Cmd.batch
                        [ tCmd
                        , Invoice.listHistory model.settings updated.meta.id GotInvoiceHistory
                        , Invoice.listOutbox model.settings GotOutbox
                        ]
                    )

                Err prob ->
                    pushToast Danger (Remote.title (Settings.locale model.settings) prob) { model | transitioning = False }

        ArchiveInvoice invId ver ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, archiving = True }
            , Invoice.archive model.settings key invId ver ArchivedOrRestoredInvoice
            )

        RestoreInvoice invId ver ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, archiving = True }
            , Invoice.restore model.settings key invId ver ArchivedOrRestoredInvoice
            )

        ArchivedOrRestoredInvoice res ->
            case res of
                Ok updated ->
                    let
                        notice =
                            if Entity.isArchived updated then
                                pick model.settings "Invoice archived" "Faktura arkivert"

                            else
                                pick model.settings "Invoice restored" "Faktura gjenopprettet"

                        ( mToasted, tCmd ) =
                            pushToast Success notice model
                    in
                    ( { mToasted
                        | archiving = False
                        , detailInvoice = Loaded updated
                        , editInvoiceOriginal = Just updated
                        , editInvoiceForm = hydrateEditForm updated
                        , detailHistory = Remote.refresh mToasted.detailHistory
                      }
                    , Cmd.batch
                        [ tCmd
                        , Invoice.listHistory model.settings updated.meta.id GotInvoiceHistory
                        ]
                    )

                Err prob ->
                    pushToast Danger (Remote.title (Settings.locale model.settings) prob) { model | archiving = False }

        CommentDraftInput val ->
            ( { model | commentDraft = val }, Cmd.none )

        PostComment ->
            case ( Remote.toMaybe model.detailInvoice, String.trim model.commentDraft ) of
                ( Just inv, trimmed ) ->
                    if String.isEmpty trimmed then
                        ( model, Cmd.none )

                    else
                        let
                            ( key, idemp ) =
                                Api.nextKey model.idempotency
                        in
                        ( { model | idempotency = idemp, commentSaving = True }
                        , Invoice.postComment model.settings key inv.meta.id trimmed PostedComment
                        )

                _ ->
                    ( model, Cmd.none )

        PostedComment res ->
            case ( res, Remote.toMaybe model.detailInvoice ) of
                ( Ok _, Just inv ) ->
                    ( { model | commentSaving = False, commentDraft = "" }
                    , Invoice.listComments model.settings inv.meta.id GotInvoiceComments
                    )

                ( Err prob, _ ) ->
                    pushToast Danger (Remote.title (Settings.locale model.settings) prob) { model | commentSaving = False }

                _ ->
                    ( { model | commentSaving = False }, Cmd.none )

        RetryInvoices ->
            loadRouteData Invoices model

        RetryOutbox ->
            ( { model | outbox = Remote.refresh model.outbox }, Invoice.listOutbox model.settings GotOutbox )

        RetryDetail ->
            loadRouteData model.route model

        RetryHistory ->
            case model.route of
                InvoiceDetail n ->
                    ( { model | detailHistory = Remote.refresh model.detailHistory }, Invoice.listHistory model.settings n GotInvoiceHistory )

                _ ->
                    ( model, Cmd.none )

        RetryComments ->
            case model.route of
                InvoiceDetail n ->
                    ( { model | detailComments = Remote.refresh model.detailComments }, Invoice.listComments model.settings n GotInvoiceComments )

                _ ->
                    ( model, Cmd.none )

        CopyFieldMsg inner ->
            let
                ( next, cmd ) =
                    CopyField.update copyToClipboard inner model.copyField
            in
            ( { model | copyField = next }, Cmd.map CopyFieldMsg cmd )

        GotMeSessions res ->
            ( { model | meSessions = Remote.fromResult res }, Cmd.none )

        GotMeApiKeys res ->
            ( { model | meApiKeys = Remote.fromResult res }, Cmd.none )

        GotMeApps res ->
            ( { model | meApps = Remote.fromResult res }, Cmd.none )

        OpenCreateApiKeyModal ->
            let
                ( m, cmd ) =
                    Modal.open "new-me-apikey-btn" model.apiKeyModal
            in
            ( { model | apiKeyModal = m, newApiKeyName = "", newApiKeyScopes = "invoice.read", accountError = Nothing }, Cmd.map ApiKeyModalMsg cmd )

        CloseCreateApiKeyModal ->
            let
                ( m, cmd ) =
                    Modal.close model.apiKeyModal
            in
            ( { model | apiKeyModal = m }, Cmd.map ApiKeyModalMsg cmd )

        ApiKeyModalMsg inner ->
            let
                ( m, cmd ) =
                    Modal.update inner model.apiKeyModal
            in
            ( { model | apiKeyModal = m }, Cmd.map ApiKeyModalMsg cmd )

        ApiKeyNameInput val ->
            ( { model | newApiKeyName = val }, Cmd.none )

        ApiKeyScopesInput val ->
            ( { model | newApiKeyScopes = val }, Cmd.none )

        SubmitCreateApiKey ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, apiKeyBusy = True, accountError = Nothing }
            , PlatformApi.meCreateApiKey model.settings key model.newApiKeyName model.newApiKeyScopes CreatedApiKeyReply
            )

        CreatedApiKeyReply res ->
            case res of
                Ok created ->
                    let
                        ( m, cmd ) =
                            Modal.close model.apiKeyModal
                    in
                    ( { model | apiKeyBusy = False, createdApiKey = Just created, apiKeyModal = m }
                    , Cmd.batch [ Cmd.map ApiKeyModalMsg cmd, PlatformApi.meListApiKeys model.settings GotMeApiKeys ]
                    )

                Err prob ->
                    ( { model | apiKeyBusy = False, accountError = Just prob }, Cmd.none )

        RevokeApiKey keyId ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, accountError = Nothing }
            , PlatformApi.meRevokeApiKey model.settings key keyId RevokedApiKey
            )

        RevokedApiKey res ->
            case res of
                Ok _ ->
                    ( model, PlatformApi.meListApiKeys model.settings GotMeApiKeys )

                Err prob ->
                    ( { model | accountError = Just prob }, Cmd.none )

        RevokeSession sid ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, accountError = Nothing }
            , PlatformApi.meRevokeSession model.settings key sid RevokedSession
            )

        RevokedSession res ->
            case res of
                Ok _ ->
                    ( model, PlatformApi.meListSessions model.settings GotMeSessions )

                Err prob ->
                    ( { model | accountError = Just prob }, Cmd.none )

        StartMeTotpSetup ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, meTotpBusy = True, accountError = Nothing }
            , PlatformApi.meTotpSetup model.settings key GotMeTotpSetup
            )

        GotMeTotpSetup res ->
            case res of
                Ok setup ->
                    ( { model
                        | meTotpBusy = False
                        , totpSetup = Just setup
                        , meTotpPin = PinInput.clear model.meTotpPin
                      }
                    , Cmd.none
                    )

                Err prob ->
                    ( { model | meTotpBusy = False, accountError = Just prob }, Cmd.none )

        MeTotpPinMsg inner ->
            let
                ( next, cmd ) =
                    PinInput.update inner model.meTotpPin
            in
            ( { model | meTotpPin = next }, Cmd.map MeTotpPinMsg cmd )

        ConfirmMeTotpSetup ->
            case PinInput.value model.meTotpPin of
                Just code ->
                    let
                        ( key, idemp ) =
                            Api.nextKey model.idempotency
                    in
                    ( { model | idempotency = idemp, meTotpBusy = True, accountError = Nothing }
                    , PlatformApi.meTotpConfirm model.settings key code ConfirmedMeTotpSetup
                    )

                Nothing ->
                    ( model, Cmd.none )

        ConfirmedMeTotpSetup res ->
            case res of
                Ok _ ->
                    let
                        ( m2, tCmd ) =
                            pushToast Success
                                (pick model.settings "Two-factor authentication enabled" "Tofaktorautentisering aktivert")
                                { model
                                    | meTotpBusy = False
                                    , totpSetup = Nothing
                                    , meTotpPin = PinInput.clear model.meTotpPin
                                }
                    in
                    ( m2, Cmd.batch [ tCmd, PlatformApi.getSession model.settings GotSession ] )

                Err prob ->
                    ( { model | meTotpBusy = False, accountError = Just prob }, Cmd.none )

        CancelMeTotpSetup ->
            ( { model | totpSetup = Nothing, meTotpPin = PinInput.clear model.meTotpPin }, Cmd.none )

        GotUsers res ->
            ( { model | users = Remote.fromResult res }, Cmd.none )

        GotRoles res ->
            ( { model | roles = Remote.fromResult res }, Cmd.none )

        GotGroups res ->
            ( { model | groups = Remote.fromResult res }, Cmd.none )

        GotPolicy res ->
            case res of
                Ok p ->
                    ( { model
                        | policy = Loaded p
                        , policyRequire2FA = p.require2FA
                        , policyTTLInput = String.fromInt p.sessionTTLMinutes
                        , policyMinPwInput = String.fromInt p.minPasswordLength
                      }
                    , Cmd.none
                    )

                Err prob ->
                    ( { model | policy = Failed prob }, Cmd.none )

        GotPlan res ->
            ( { model | planUsage = Remote.fromResult res }, Cmd.none )

        GotAccountSupport res ->
            ( { model | supportRequests = Remote.fromResult res }, Cmd.none )

        GotAccountAudit res ->
            ( { model | accountAudit = Remote.fromResult res }, Cmd.none )

        GotAccessOverview res ->
            ( { model | accessOverview = Remote.fromResult res }, Cmd.none )

        OpenInviteModal ->
            let
                ( m, cmd ) =
                    Modal.open "invite-user-btn" model.inviteModal
            in
            ( { model | inviteModal = m, inviteEmail = "", accountError = Nothing }, Cmd.map InviteModalMsg cmd )

        CloseInviteModal ->
            let
                ( m, cmd ) =
                    Modal.close model.inviteModal
            in
            ( { model | inviteModal = m }, Cmd.map InviteModalMsg cmd )

        InviteModalMsg inner ->
            let
                ( m, cmd ) =
                    Modal.update inner model.inviteModal
            in
            ( { model | inviteModal = m }, Cmd.map InviteModalMsg cmd )

        InviteEmailInput val ->
            ( { model | inviteEmail = val }, Cmd.none )

        SubmitInvite ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, inviteBusy = True, accountError = Nothing }
            , PlatformApi.accountCreateInvitation model.settings key model.inviteEmail [] InvitedUser
            )

        InvitedUser res ->
            case res of
                Ok email ->
                    let
                        ( m, mCmd ) =
                            Modal.close model.inviteModal

                        ( m2, tCmd ) =
                            pushToast Success (pick model.settings ("Invitation created for " ++ email) ("Invitasjon opprettet for " ++ email)) { model | inviteBusy = False, inviteModal = m }
                    in
                    ( m2, Cmd.batch [ Cmd.map InviteModalMsg mCmd, tCmd, PlatformApi.accountListUsers model.settings GotUsers ] )

                Err prob ->
                    ( { model | inviteBusy = False, accountError = Just prob }, Cmd.none )

        NewRoleAppInput val ->
            ( { model | newRoleApp = val }, Cmd.none )

        NewRoleNameInput val ->
            ( { model | newRoleName = val }, Cmd.none )

        NewRolePermsInput val ->
            ( { model | newRolePerms = val }, Cmd.none )

        SubmitCreateRole ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, accountError = Nothing }
            , PlatformApi.accountCreateRole model.settings key model.newRoleApp model.newRoleName model.newRolePerms CreatedRole
            )

        CreatedRole res ->
            case res of
                Ok role ->
                    let
                        ( m2, tCmd ) =
                            pushToast Success (pick model.settings ("Role created: " ++ role.name) ("Rolle opprettet: " ++ role.name)) { model | newRoleName = "" }
                    in
                    ( m2, Cmd.batch [ tCmd, PlatformApi.accountListRoles model.settings GotRoles ] )

                Err prob ->
                    ( { model | accountError = Just prob }, Cmd.none )

        PolicyRequire2FACheck b ->
            ( { model | policyRequire2FA = b }, Cmd.none )

        PolicyTTLInput val ->
            ( { model | policyTTLInput = val }, Cmd.none )

        PolicyMinPwInput val ->
            ( { model | policyMinPwInput = val }, Cmd.none )

        SavePolicy ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency

                ttl =
                    String.toInt (String.trim model.policyTTLInput) |> Maybe.withDefault 0

                minPw =
                    String.toInt (String.trim model.policyMinPwInput) |> Maybe.withDefault 8
            in
            ( { model | idempotency = idemp, accountError = Nothing }
            , PlatformApi.accountUpdatePolicy model.settings key { require2FA = model.policyRequire2FA, sessionTTLMinutes = ttl, minPasswordLength = minPw } SavedPolicy
            )

        SavedPolicy res ->
            case res of
                Ok p ->
                    let
                        ( m2, tCmd ) =
                            pushToast Success (pick model.settings "Security policy saved" "Sikkerhetspolicy lagret") { model | policy = Loaded p }
                    in
                    ( m2, tCmd )

                Err prob ->
                    ( { model | accountError = Just prob }, Cmd.none )

        ApproveSupport reqId ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, accountError = Nothing }, PlatformApi.accountApproveSupport model.settings key reqId SupportConsentReplied )

        DenySupport reqId ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, accountError = Nothing }, PlatformApi.accountDenySupport model.settings key reqId SupportConsentReplied )

        RevokeSupport reqId ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, accountError = Nothing }, PlatformApi.accountRevokeSupport model.settings key reqId SupportConsentReplied )

        SupportConsentReplied res ->
            case res of
                Ok _ ->
                    ( model, PlatformApi.accountListSupport model.settings GotAccountSupport )

                Err prob ->
                    ( { model | accountError = Just prob }, Cmd.none )

        RetryAccount ->
            loadRouteData model.route model

        DismissAccountError ->
            ( { model | accountError = Nothing }, Cmd.none )

        AccountIntTableMsg which inner ->
            case which of
                "users" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.usersTable
                    in
                    ( { model | usersTable = t }, Cmd.map (AccountIntTableMsg which) cmd )

                "roles" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.rolesTable
                    in
                    ( { model | rolesTable = t }, Cmd.map (AccountIntTableMsg which) cmd )

                "keys" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.keysTable
                    in
                    ( { model | keysTable = t }, Cmd.map (AccountIntTableMsg which) cmd )

                "support" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.accountSupportTable
                    in
                    ( { model | accountSupportTable = t }, Cmd.map (AccountIntTableMsg which) cmd )

                "audit" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.accountAuditTable
                    in
                    ( { model | accountAuditTable = t }, Cmd.map (AccountIntTableMsg which) cmd )

                "sessions" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.sessionsTable
                    in
                    ( { model | sessionsTable = t }, Cmd.map (AccountIntTableMsg which) cmd )

                _ ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.overviewTable
                    in
                    ( { model | overviewTable = t }, Cmd.map (AccountIntTableMsg which) cmd )

        StaffEmailInput val ->
            ( { model | staffEmail = val }, Cmd.none )

        StaffPasswordMsg inner ->
            let
                ( next, cmd ) =
                    PasswordInput.update inner model.staffPassword
            in
            ( { model | staffPassword = next }, Cmd.map StaffPasswordMsg cmd )

        FillDemoStaff d ->
            ( { model
                | staffEmail = d.email
                , staffPassword = PasswordInput.setValue d.password model.staffPassword
                , staffPin = PinInput.clear model.staffPin
              }
            , Cmd.none
            )

        StaffSignIn ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, staffSigningIn = True, platformError = Nothing }
            , PlatformApi.staffSignIn model.settings key model.staffEmail (PasswordInput.value model.staffPassword) GotStaffSession
            )

        GotStaffSession res ->
            case res of
                Ok sess ->
                    let
                        m2 =
                            { model | staffSession = Loaded sess, staffSigningIn = False, platformError = Nothing }
                    in
                    if not sess.secondFactorRequired && Ui.isPlatformRoute model.route then
                        loadRouteData model.route m2

                    else
                        ( m2, Cmd.none )

                Err prob ->
                    let
                        keepTotpSession =
                            case Remote.toMaybe model.staffSession of
                                Just s ->
                                    s.secondFactorRequired && model.staffSigningIn && not (Api.hasCode "unauthenticated" prob)

                                Nothing ->
                                    False
                    in
                    ( { model
                        | staffSession =
                            if keepTotpSession then
                                model.staffSession

                            else
                                Failed prob
                        , staffSigningIn = False
                        , platformError =
                            if model.staffSigningIn then
                                Just prob

                            else if Remote.kind prob == Remote.unauthorized then
                                model.platformError

                            else
                                Just prob
                      }
                    , Cmd.none
                    )

        StaffPinMsg inner ->
            let
                ( next, cmd ) =
                    PinInput.update inner model.staffPin
            in
            ( { model | staffPin = next }, Cmd.map StaffPinMsg cmd )

        StaffConfirmTotp ->
            case PinInput.value model.staffPin of
                Just code ->
                    let
                        ( key, idemp ) =
                            Api.nextKey model.idempotency
                    in
                    ( { model | idempotency = idemp, staffSigningIn = True, platformError = Nothing }
                    , PlatformApi.staffConfirmTotp model.settings key code GotStaffSession
                    )

                Nothing ->
                    ( model, Cmd.none )

        StaffSignOut ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp }, PlatformApi.staffSignOut model.settings key StaffSignedOut )

        StaffSignedOut _ ->
            ( { model
                | staffSession = Failed (Remote.problem Remote.unauthorized)
                , staffPassword = PasswordInput.clear model.staffPassword
                , staffPin = PinInput.clear model.staffPin
                , platformError = Nothing
                , inspectedTenant = Nothing
                , platformOverview = NotAsked
                , platformTenants = NotAsked
                , platformApprovals = NotAsked
                , platformDatabases = NotAsked
                , platformPlans = NotAsked
                , platformFlags = NotAsked
                , platformStaff = NotAsked
                , platformSupport = NotAsked
                , platformAudit = NotAsked
              }
            , PlatformApi.getDemoInfo model.settings GotDemoInfo
            )

        DismissPlatformError ->
            ( { model | platformError = Nothing }, Cmd.none )

        RetryPlatform ->
            loadRouteData model.route model

        GotPlatformOverview res ->
            ( { model | platformOverview = Remote.fromResult res }, Cmd.none )

        GotPlatformTenants res ->
            ( { model | platformTenants = Remote.fromResult res }, Cmd.none )

        GotPlatformApprovals res ->
            ( { model | platformApprovals = Remote.fromResult res }, Cmd.none )

        GotPlatformDatabases res ->
            ( { model | platformDatabases = Remote.fromResult res }, Cmd.none )

        GotPlatformPlans res ->
            ( { model | platformPlans = Remote.fromResult res }, Cmd.none )

        GotPlatformFlags res ->
            ( { model | platformFlags = Remote.fromResult res }, Cmd.none )

        GotPlatformStaff res ->
            ( { model | platformStaff = Remote.fromResult res }, Cmd.none )

        GotPlatformSupport res ->
            ( { model | platformSupport = Remote.fromResult res }, Cmd.none )

        GotPlatformAudit res ->
            ( { model | platformAudit = Remote.fromResult res }, Cmd.none )

        OpenCreateTenantModal ->
            let
                ( m, cmd ) =
                    Modal.open "new-tenant-btn" model.createTenantModal
            in
            ( { model | createTenantModal = m, tenantSlugInput = "", tenantNameInput = "", tenantPlanInput = "starter", platformError = Nothing }, Cmd.map CreateTenantModalMsg cmd )

        CloseCreateTenantModal ->
            let
                ( m, cmd ) =
                    Modal.close model.createTenantModal
            in
            ( { model | createTenantModal = m }, Cmd.map CreateTenantModalMsg cmd )

        CreateTenantModalMsg inner ->
            let
                ( m, cmd ) =
                    Modal.update inner model.createTenantModal
            in
            ( { model | createTenantModal = m }, Cmd.map CreateTenantModalMsg cmd )

        TenantSlugInput val ->
            ( { model | tenantSlugInput = val }, Cmd.none )

        TenantNameInput val ->
            ( { model | tenantNameInput = val }, Cmd.none )

        TenantPlanInput val ->
            ( { model | tenantPlanInput = val }, Cmd.none )

        SubmitCreateTenant ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, tenantBusy = True, platformError = Nothing }
            , PlatformApi.staffCreateTenant model.settings key model.tenantSlugInput model.tenantNameInput model.tenantPlanInput CreatedTenant
            )

        CreatedTenant res ->
            case res of
                Ok t ->
                    let
                        ( m, mCmd ) =
                            Modal.close model.createTenantModal

                        ( m2, tCmd ) =
                            pushToast Success (pick model.settings ("Tenant created: " ++ t.name) ("Leietaker opprettet: " ++ t.name)) { model | tenantBusy = False, createTenantModal = m }
                    in
                    ( m2, Cmd.batch [ Cmd.map CreateTenantModalMsg mCmd, tCmd, PlatformApi.staffListTenants model.settings GotPlatformTenants ] )

                Err prob ->
                    ( { model | tenantBusy = False, platformError = Just prob }, Cmd.none )

        SuspendTenant tid ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, platformError = Nothing }
            , PlatformApi.staffTransitionTenant model.settings key tid "suspended" "Suspended from Platform Console" TransitionedTenant
            )

        ActivateTenant tid ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, platformError = Nothing }
            , PlatformApi.staffTransitionTenant model.settings key tid "active" "Reactivated from Platform Console" TransitionedTenant
            )

        CloseTenant tid ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, platformError = Nothing }
            , PlatformApi.staffTransitionTenant model.settings key tid "closed" "Closed from Platform Console" TransitionedTenant
            )

        TransitionedTenant res ->
            case res of
                Ok _ ->
                    ( model, PlatformApi.staffListTenants model.settings GotPlatformTenants )

                Err prob ->
                    ( { model | platformError = Just prob }, Cmd.none )

        OpenDeleteTenantModal tid ->
            let
                ( m, cmd ) =
                    Modal.open "" model.deleteTenantModal
            in
            ( { model | deleteTenantModal = m, deleteTenantId = Just tid, deleteTenantReason = "", platformError = Nothing }, Cmd.map DeleteTenantModalMsg cmd )

        CloseDeleteTenantModal ->
            let
                ( m, cmd ) =
                    Modal.close model.deleteTenantModal
            in
            ( { model | deleteTenantModal = m, deleteTenantId = Nothing }, Cmd.map DeleteTenantModalMsg cmd )

        DeleteTenantModalMsg inner ->
            let
                ( m, cmd ) =
                    Modal.update inner model.deleteTenantModal
            in
            ( { model | deleteTenantModal = m }, Cmd.map DeleteTenantModalMsg cmd )

        DeleteTenantReasonInput val ->
            ( { model | deleteTenantReason = val }, Cmd.none )

        SubmitDeleteTenant ->
            case model.deleteTenantId of
                Just tid ->
                    let
                        ( key, idemp ) =
                            Api.nextKey model.idempotency
                    in
                    ( { model | idempotency = idemp, deleteTenantBusy = True, platformError = Nothing }
                    , PlatformApi.staffRequestTenantDelete model.settings key tid model.deleteTenantReason RequestedDeleteTenant
                    )

                Nothing ->
                    ( model, Cmd.none )

        RequestedDeleteTenant res ->
            case res of
                Ok _ ->
                    let
                        ( m, mCmd ) =
                            Modal.close model.deleteTenantModal

                        ( m2, tCmd ) =
                            pushToast Success (pick model.settings "Deletion approval requested" "Godkjenning for sletting forespurt") { model | deleteTenantBusy = False, deleteTenantModal = m, deleteTenantId = Nothing }
                    in
                    ( m2, Cmd.batch [ Cmd.map DeleteTenantModalMsg mCmd, tCmd, PlatformApi.staffListApprovals model.settings GotPlatformApprovals ] )

                Err prob ->
                    ( { model | deleteTenantBusy = False, platformError = Just prob }, Cmd.none )

        ApproveApproval aid ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, platformError = Nothing }
            , PlatformApi.staffApprove model.settings key aid ApprovalReplied
            )

        RejectApproval aid ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, platformError = Nothing }
            , PlatformApi.staffReject model.settings key aid "Rejected from console" ApprovalReplied
            )

        ApprovalReplied res ->
            case res of
                Ok _ ->
                    let
                        ( m2, tCmd ) =
                            pushToast Success (pick model.settings "Approval decision recorded" "Godkjenningsbeslutning lagret") model
                    in
                    ( m2
                    , Cmd.batch
                        [ tCmd
                        , PlatformApi.staffListApprovals model.settings GotPlatformApprovals
                        , PlatformApi.staffListTenants model.settings GotPlatformTenants
                        ]
                    )

                Err prob ->
                    ( { model | platformError = Just prob }, Cmd.none )

        OpenCreateStaffModal ->
            let
                ( m, cmd ) =
                    Modal.open "new-staff-btn" model.createStaffModal
            in
            ( { model | createStaffModal = m, newStaffEmail = "", newStaffName = "", newStaffPassword = PasswordInput.clear model.newStaffPassword, newStaffRole = "support", platformError = Nothing }, Cmd.map CreateStaffModalMsg cmd )

        CloseCreateStaffModal ->
            let
                ( m, cmd ) =
                    Modal.close model.createStaffModal
            in
            ( { model | createStaffModal = m }, Cmd.map CreateStaffModalMsg cmd )

        CreateStaffModalMsg inner ->
            let
                ( m, cmd ) =
                    Modal.update inner model.createStaffModal
            in
            ( { model | createStaffModal = m }, Cmd.map CreateStaffModalMsg cmd )

        NewStaffEmailInput val ->
            ( { model | newStaffEmail = val }, Cmd.none )

        NewStaffNameInput val ->
            ( { model | newStaffName = val }, Cmd.none )

        NewStaffPasswordMsg inner ->
            let
                ( p, cmd ) =
                    PasswordInput.update inner model.newStaffPassword
            in
            ( { model | newStaffPassword = p }, Cmd.map NewStaffPasswordMsg cmd )

        NewStaffRoleInput val ->
            ( { model | newStaffRole = val }, Cmd.none )

        SubmitCreateStaff ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, staffCreateBusy = True, platformError = Nothing }
            , PlatformApi.staffCreateStaff model.settings key model.newStaffEmail model.newStaffName (PasswordInput.value model.newStaffPassword) model.newStaffRole CreatedStaff
            )

        CreatedStaff res ->
            case res of
                Ok _ ->
                    let
                        ( m, mCmd ) =
                            Modal.close model.createStaffModal
                    in
                    ( { model | staffCreateBusy = False, createStaffModal = m }
                    , Cmd.batch [ Cmd.map CreateStaffModalMsg mCmd, PlatformApi.staffListStaff model.settings GotPlatformStaff ]
                    )

                Err prob ->
                    ( { model | staffCreateBusy = False, platformError = Just prob }, Cmd.none )

        SupportTenantIdInput val ->
            ( { model | supportTenantIdInput = val }, Cmd.none )

        SupportReasonInput val ->
            ( { model | supportReasonInput = val }, Cmd.none )

        SubmitSupportRequest ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency

                tid =
                    String.toInt (String.trim model.supportTenantIdInput) |> Maybe.withDefault 1
            in
            ( { model | idempotency = idemp, platformError = Nothing }
            , PlatformApi.staffCreateSupportRequest model.settings key tid model.supportReasonInput CreatedSupportRequest
            )

        CreatedSupportRequest res ->
            case res of
                Ok _ ->
                    ( model, PlatformApi.staffListSupport model.settings GotPlatformSupport )

                Err prob ->
                    ( { model | platformError = Just prob }, Cmd.none )

        ToggleFlag fl ->
            let
                ( key, idemp ) =
                    Api.nextKey model.idempotency
            in
            ( { model | idempotency = idemp, platformError = Nothing }
            , PlatformApi.staffUpsertFlag model.settings key fl.appName fl.key fl.description fl.rolloutPct (not fl.defaultOn) ToggledFlag
            )

        ToggledFlag res ->
            case res of
                Ok fl ->
                    let
                        ( m2, tCmd ) =
                            pushToast Success
                                (pick model.settings ("Flag updated: " ++ fl.key) ("Flagg oppdatert: " ++ fl.key))
                                model
                    in
                    ( m2, Cmd.batch [ tCmd, PlatformApi.staffListFlags model.settings GotPlatformFlags ] )

                Err prob ->
                    ( { model | platformError = Just prob }, Cmd.none )

        InspectSupportTenant tid ->
            ( { model | platformError = Nothing }
            , PlatformApi.staffInspectTenant model.settings tid GotInspectedTenant
            )

        GotInspectedTenant res ->
            case res of
                Ok insp ->
                    ( { model | inspectedTenant = Just insp }, Cmd.none )

                Err prob ->
                    ( { model | inspectedTenant = Nothing, platformError = Just prob }, Cmd.none )

        PlatformIntTableMsg which inner ->
            case which of
                "tenants" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.tenantsTable
                    in
                    ( { model | tenantsTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )

                "approvals" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.approvalsTable
                    in
                    ( { model | approvalsTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )

                "staff" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.staffTable
                    in
                    ( { model | staffTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )

                "support" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.platformSupportTable
                    in
                    ( { model | platformSupportTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )

                "dbs" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.dbsTable
                    in
                    ( { model | dbsTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )

                "plans" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.plansTable
                    in
                    ( { model | plansTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )

                "flags" ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.flagsTable
                    in
                    ( { model | flagsTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )

                _ ->
                    let
                        ( t, cmd ) =
                            Table.update inner model.platformAuditTable
                    in
                    ( { model | platformAuditTable = t }, Cmd.map (PlatformIntTableMsg which) cmd )


activeMenu : Model -> List (SideNav.Entry String Msg)
activeMenu model =
    if Ui.isPlatformRoute model.route then
        [ SideNav.section (pick model.settings "Platform Owner" "Plattformeier")
            [ SideNav.item Ids.string { key = "platform-overview", label = pick model.settings "Overview" "Oversikt", href = "#/platform" }
                |> SideNav.withIcon Icon.activity
            , SideNav.item Ids.string { key = "platform-tenants", label = pick model.settings "Tenants" "Leietakere", href = "#/platform/tenants" }
                |> SideNav.withIcon Icon.building
            , SideNav.item Ids.string { key = "platform-approvals", label = pick model.settings "Approvals" "Godkjenninger", href = "#/platform/approvals" }
                |> SideNav.withIcon Icon.check
            , SideNav.item Ids.string { key = "platform-databases", label = pick model.settings "Databases" "Databaser", href = "#/platform/databases" }
                |> SideNav.withIcon Icon.database
            , SideNav.item Ids.string { key = "platform-plans", label = pick model.settings "Plans & Flags" "Planer og flagg", href = "#/platform/plans" }
                |> SideNav.withIcon Icon.sliders
            , SideNav.item Ids.string { key = "platform-staff", label = pick model.settings "Staff & Support" "Ansatte og support", href = "#/platform/staff" }
                |> SideNav.withIcon Icon.users
            , SideNav.item Ids.string { key = "platform-audit", label = pick model.settings "Platform Audit" "Plattformlogg", href = "#/platform/audit" }
                |> SideNav.withIcon Icon.shield
            ]
        , SideNav.section (pick model.settings "Switch" "Bytt")
            [ SideNav.item Ids.string { key = "invoices", label = pick model.settings "Back to Workspace" "Til arbeidsområde", href = "#/invoices" }
                |> SideNav.withIcon Icon.fileText
            ]
        ]

    else
        let
            isAdmin =
                model.session |> Remote.toMaybe |> Maybe.map .isTenantAdmin |> Maybe.withDefault False

            adminSection =
                if isAdmin then
                    [ SideNav.section (pick model.settings "Tenant Admin" "Leietaker-admin")
                        [ SideNav.item Ids.string { key = "account-users", label = pick model.settings "Users" "Brukere", href = "#/account/users" }
                            |> SideNav.withIcon Icon.users
                        , SideNav.item Ids.string { key = "account-roles", label = pick model.settings "Roles & Groups" "Roller og grupper", href = "#/account/roles" }
                            |> SideNav.withIcon Icon.key
                        , SideNav.item Ids.string { key = "account-security", label = pick model.settings "Security & Plan" "Sikkerhet og plan", href = "#/account/security" }
                            |> SideNav.withIcon Icon.lock
                        , SideNav.item Ids.string { key = "account-support", label = pick model.settings "Support Consent" "Supportsamtykke", href = "#/account/support" }
                            |> SideNav.withIcon Icon.shield
                        , SideNav.item Ids.string { key = "account-audit", label = pick model.settings "Audit & Access" "Revisjon og tilgang", href = "#/account/audit" }
                            |> SideNav.withIcon Icon.activity
                        ]
                    ]

                else
                    []
        in
        [ SideNav.section (pick model.settings "Workspace" "Arbeidsområde")
            [ SideNav.item Ids.string { key = "invoices", label = pick model.settings "Invoices" "Fakturaer", href = "#/invoices" }
                |> SideNav.withIcon Icon.fileText
            ]
        , SideNav.section (pick model.settings "Personal" "Personlig")
            [ SideNav.item Ids.string { key = "me", label = pick model.settings "My Account" "Min konto", href = "#/me" }
                |> SideNav.withIcon Icon.settings
            ]
        ]
            ++ adminSection
            ++ [ SideNav.section (pick model.settings "Platform" "Plattform")
                    [ SideNav.item Ids.string { key = "platform-overview", label = pick model.settings "Platform Console" "Plattform-konsoll", href = "#/platform" }
                        |> SideNav.withIcon Icon.shield
                    ]
               ]


view : Model -> Browser.Document Msg
view model =
    { title = pick model.settings "Klar SaaS Suite" "Klar SaaS-pakke"
    , body =
        [ Klar.stylesheetFor model.settings
        , if Ui.isPlatformRoute model.route then
            viewPlatformRoot model

          else
            viewWorkspaceRoot model
        ]
    }


pageTitleFor : Settings -> Route -> String
pageTitleFor settings route =
    case route of
        Invoices ->
            pick settings "Invoices" "Fakturaer"

        InvoiceDetail invId ->
            pick settings ("Invoice #" ++ String.fromInt invId) ("Faktura #" ++ String.fromInt invId)

        Me ->
            pick settings "My Account" "Min konto"

        AccountUsers ->
            pick settings "Users & Invitations" "Brukere og invitasjoner"

        AccountRoles ->
            pick settings "Roles & Groups" "Roller og grupper"

        AccountSecurity ->
            pick settings "Security Policy & Plan" "Sikkerhetspolicy og plan"

        AccountSupport ->
            pick settings "Support Consent" "Supportsamtykke"

        AccountAudit ->
            pick settings "Audit & Access Overview" "Revisjon og tilgangsoversikt"

        Route.PlatformOverview ->
            pick settings "Platform Overview" "Plattformoversikt"

        PlatformTenants ->
            pick settings "Tenants" "Leietakere"

        PlatformApprovals ->
            pick settings "Two-Person Approvals" "To-persons godkjenninger"

        PlatformDatabases ->
            pick settings "Per-Tenant Databases" "Databaser per leietaker"

        PlatformPlans ->
            pick settings "Plans & Feature Flags" "Planer og funksjonsflagg"

        PlatformStaff ->
            pick settings "Staff & Support Access" "Plattformansatte og supporttilgang"

        PlatformAudit ->
            pick settings "Platform Audit Log" "Plattform-revisjonslogg"


shellActions : Model -> List (Html Msg)
shellActions model =
    let
        isNb =
            Settings.locale model.settings == Locale.nb

        isDark =
            Settings.mode model.settings == Theme.Dark
    in
    [ Button.view
        [ Button.id "toggle-locale-btn"
        , Button.small
        , Button.ghost
        , Button.ariaLabel
            (if isNb then
                "Switch language to English"

             else
                "Bytt språk til norsk"
            )
        , Button.settings model.settings
        , Button.onClick ToggleLocale
        ]
        (if isNb then
            "EN"

         else
            "NB"
        )
    , Button.iconOnly
        [ Button.id "toggle-mode-btn"
        , Button.small
        , Button.ghost
        , Button.settings model.settings
        , Button.onClick ToggleMode
        ]
        (if isDark then
            Icon.sun

         else
            Icon.moon
        )
        (if isDark then
            pick model.settings "Switch to light mode" "Bytt til lyst tema"

         else
            pick model.settings "Switch to dark mode" "Bytt til mørkt tema"
        )
    ]


allOverlays : Model -> List (Overlay.Overlay Msg)
allOverlays model =
    [ Toast.view ToastMsg [ Toast.settings model.settings ] model.toasts
    , ViewInvoices.viewNewModal
        { settings = model.settings
        , modal = model.newInvoiceModal
        , modalMsg = NewInvoiceModalMsg
        , form = model.newInvoiceForm
        , formMsg = NewInvoiceFormMsg
        , onSubmit = SubmitNewInvoice
        , onCancel = CloseNewInvoiceModal
        }
    , ViewAccount.viewCreateApiKeyModal
        { settings = model.settings
        , modal = model.apiKeyModal
        , modalMsg = ApiKeyModalMsg
        , name = model.newApiKeyName
        , scopes = model.newApiKeyScopes
        , busy = model.apiKeyBusy
        , error = model.accountError
        , onDismissError = DismissAccountError
        , onName = ApiKeyNameInput
        , onScopes = ApiKeyScopesInput
        , onSubmit = SubmitCreateApiKey
        , onCancel = CloseCreateApiKeyModal
        }
    , ViewAccount.viewInviteUserModal
        { settings = model.settings
        , modal = model.inviteModal
        , modalMsg = InviteModalMsg
        , email = model.inviteEmail
        , busy = model.inviteBusy
        , error = model.accountError
        , onDismissError = DismissAccountError
        , onEmail = InviteEmailInput
        , onSubmit = SubmitInvite
        , onCancel = CloseInviteModal
        }
    , ViewPlatform.viewCreateTenantModal
        { settings = model.settings
        , modal = model.createTenantModal
        , modalMsg = CreateTenantModalMsg
        , slug = model.tenantSlugInput
        , name = model.tenantNameInput
        , planKey = model.tenantPlanInput
        , busy = model.tenantBusy
        , error = model.platformError
        , onDismissError = DismissPlatformError
        , onSlug = TenantSlugInput
        , onName = TenantNameInput
        , onPlanKey = TenantPlanInput
        , onSubmit = SubmitCreateTenant
        , onCancel = CloseCreateTenantModal
        }
    , ViewPlatform.viewDeleteTenantModal
        { settings = model.settings
        , modal = model.deleteTenantModal
        , modalMsg = DeleteTenantModalMsg
        , reason = model.deleteTenantReason
        , busy = model.deleteTenantBusy
        , error = model.platformError
        , onDismissError = DismissPlatformError
        , onReason = DeleteTenantReasonInput
        , onSubmit = SubmitDeleteTenant
        , onCancel = CloseDeleteTenantModal
        }
    , ViewPlatform.viewCreateStaffModal
        { settings = model.settings
        , modal = model.createStaffModal
        , modalMsg = CreateStaffModalMsg
        , email = model.newStaffEmail
        , name = model.newStaffName
        , password = model.newStaffPassword
        , passwordMsg = NewStaffPasswordMsg
        , role = model.newStaffRole
        , busy = model.staffCreateBusy
        , error = model.platformError
        , onDismissError = DismissPlatformError
        , onEmail = NewStaffEmailInput
        , onName = NewStaffNameInput
        , onRole = NewStaffRoleInput
        , onSubmit = SubmitCreateStaff
        , onCancel = CloseCreateStaffModal
        }
    ]


viewWorkspaceRoot : Model -> Html Msg
viewWorkspaceRoot model =
    case Remote.toMaybe model.session of
        Nothing ->
            Overlay.host
                { attributes = []
                , page = [ viewUserSignIn model ]
                , overlays = allOverlays model
                }

        Just sess ->
            if sess.secondFactorRequired then
                Overlay.host
                    { attributes = []
                    , page = [ viewUserTotpChallenge model sess ]
                    , overlays = allOverlays model
                    }

            else
                let
                    activeTenantName =
                        sess.activeTenant |> Maybe.map .name |> Maybe.withDefault "-"

                    activeTenantId =
                        sess.activeTenant |> Maybe.map .id |> Maybe.withDefault 0

                    tenantSwitchButtons =
                        if List.length sess.tenants > 1 then
                            List.map
                                (\t ->
                                    Button.view
                                        ([ Button.id ("switch-tenant-" ++ t.slug)
                                         , Button.small
                                         , Button.settings model.settings
                                         , Button.onClick (SwitchTenant t.id)
                                         ]
                                            ++ (if t.id == activeTenantId then
                                                    [ Button.primary ]

                                                else
                                                    []
                                               )
                                        )
                                        t.name
                                )
                                sess.tenants

                        else
                            []

                    tenantSwitcherBar =
                        if List.isEmpty tenantSwitchButtons then
                            []

                        else
                            [ Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignCenter ]
                                (Text.muted (pick model.settings "Organization:" "Organisasjon:") :: tenantSwitchButtons)
                            ]

                    signOutBtn =
                        Button.view
                            [ Button.id "user-signout-btn"
                            , Button.small
                            , Button.icon Icon.logOut
                            , Button.settings model.settings
                            , Button.onClick UserSignOut
                            ]
                            (pick model.settings "Sign out" "Logg ut")
                in
                AppShell.view
                    [ AppShell.state ShellMsg model.shell
                    , AppShell.settings model.settings
                    , AppShell.pageKey (Route.toHref model.route)
                    , AppShell.pageTitle (pageTitleFor model.settings model.route)
                    , AppShell.onStrayDrop NoOp
                    , AppShell.brand (AppShell.brandLink { name = "Klar SaaS", href = "#/invoices", logo = Just (Icon.view Icon.shield) })
                    , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (activeMenu model), SideNav.settings model.settings ] model.shell)
                    , AppShell.userName sess.name
                    , AppShell.userRole activeTenantName
                    , AppShell.actions (shellActions model ++ [ signOutBtn ])
                    , AppShell.overlays (allOverlays model)
                    ]
                    (if List.isEmpty tenantSwitcherBar then
                        [ viewWorkspacePage model sess activeTenantName ]

                     else
                        [ Layout.stack [ Layout.gap 4 ] (tenantSwitcherBar ++ [ viewWorkspacePage model sess activeTenantName ]) ]
                    )


viewPlatformRoot : Model -> Html Msg
viewPlatformRoot model =
    let
        props =
            platformProps model
    in
    case Remote.toMaybe model.staffSession of
        Nothing ->
            Overlay.host
                { attributes = []
                , page = [ ViewPlatform.viewStaffAuthGate props ]
                , overlays = allOverlays model
                }

        Just sess ->
            if sess.secondFactorRequired then
                Overlay.host
                    { attributes = []
                    , page = [ ViewPlatform.viewStaffAuthGate props ]
                    , overlays = allOverlays model
                    }

            else
                let
                    signOutBtn =
                        Button.view
                            [ Button.id "staff-signout-btn"
                            , Button.small
                            , Button.icon Icon.logOut
                            , Button.settings model.settings
                            , Button.onClick StaffSignOut
                            ]
                            (pick model.settings "Sign out" "Logg ut")
                in
                AppShell.view
                    [ AppShell.state ShellMsg model.shell
                    , AppShell.settings model.settings
                    , AppShell.pageKey (Route.toHref model.route)
                    , AppShell.pageTitle (pageTitleFor model.settings model.route)
                    , AppShell.onStrayDrop NoOp
                    , AppShell.brand (AppShell.brandLink { name = "Klar Platform Admin", href = "#/platform", logo = Just (Icon.view Icon.shield) })
                    , AppShell.sidebar (AppShell.sideNav ShellMsg [ SideNav.entries (activeMenu model), SideNav.settings model.settings ] model.shell)
                    , AppShell.userName sess.staff.name
                    , AppShell.userRole sess.staff.role
                    , AppShell.actions (shellActions model ++ [ signOutBtn ])
                    , AppShell.overlays (allOverlays model)
                    ]
                    [ viewPlatformPage model props ]


viewUserSignIn : Model -> Html Msg
viewUserSignIn model =
    let
        demoUsers =
            model.demoInfo |> Maybe.map .users |> Maybe.withDefault []
    in
    Layout.container [ Layout.maxWidth 560, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view
                [ PageHeader.title (pick model.settings "Sign in to Klar SaaS" "Logg inn i Klar SaaS")
                , PageHeader.subtitle (pick model.settings "Multi-tenant Invoices + Tenant Admin + Platform Owner Console." "Flerbruker faktura, leietaker-admin og plattform-konsoll.")
                ]
            , Ui.problemAlert model.settings model.userAuthError DismissUserAuthError
            , Card.view [ Card.id "user-signin-card" ]
                [ Layout.stack [ Layout.gap 4 ]
                    [ TextInput.view
                        [ TextInput.id "user-email-input"
                        , TextInput.label (pick model.settings "Email" "E-post")
                        , TextInput.email
                        , TextInput.required
                        , TextInput.value model.userEmail
                        , TextInput.onInput UserEmailInput
                        , TextInput.settings model.settings
                        ]
                    , PasswordInput.view UserPasswordMsg
                        [ PasswordInput.label (pick model.settings "Password" "Passord")
                        , PasswordInput.required
                        , PasswordInput.settings model.settings
                        ]
                        model.userPassword
                    , Button.view
                        [ Button.id "user-signin-btn"
                        , Button.primary
                        , Button.loading model.userSigningIn
                        , Button.settings model.settings
                        , Button.onClick UserSignIn
                        ]
                        (pick model.settings "Sign in" "Logg inn")
                    , if List.isEmpty demoUsers then
                        Html.text ""

                      else
                        Layout.stack [ Layout.gap 2 ]
                            (Text.muted (pick model.settings "Demo tenant accounts:" "Demo leietakerkontoer:")
                                :: List.map
                                    (\d ->
                                        Button.view
                                            [ Button.id ("demo-user-" ++ (d.email |> String.replace "@" "-" |> String.replace "." "-"))
                                            , Button.settings model.settings
                                            , Button.onClick (DemoSignIn d)
                                            ]
                                            (d.name ++ " — " ++ d.description)
                                    )
                                    demoUsers
                            )
                    , Link.view [ Link.settings model.settings ] (Link.internal "#/platform") (pick model.settings "Open Platform Owner Console →" "Åpne plattform-konsoll →")
                    ]
                ]
            ]
        ]


viewUserTotpChallenge : Model -> PlatformSession -> Html Msg
viewUserTotpChallenge model sess =
    Layout.container [ Layout.maxWidth 520, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 4 ]
            [ PageHeader.view
                [ PageHeader.title (pick model.settings "Two-Factor Verification" "Tofaktorbekreftelse")
                , PageHeader.subtitle sess.email
                ]
            , Ui.problemAlert model.settings model.userAuthError DismissUserAuthError
            , Card.view [ Card.id "user-totp-card" ]
                [ Layout.stack [ Layout.gap 4 ]
                    [ PinInput.view UserPinMsg
                        [ PinInput.label (pick model.settings "Verification code" "Bekreftelseskode")
                        , PinInput.settings model.settings
                        , PinInput.required
                        ]
                        model.userPin
                    , Layout.row [ Layout.gap 2 ]
                        [ Button.view
                            [ Button.id "confirm-user-totp-btn"
                            , Button.primary
                            , Button.loading model.userSigningIn
                            , Button.disabled (not (PinInput.isComplete model.userPin))
                            , Button.settings model.settings
                            , Button.onClick UserVerifyTotp
                            ]
                            (pick model.settings "Verify" "Bekreft")
                        , Button.view [ Button.settings model.settings, Button.onClick UserSignOut ] (pick model.settings "Sign out" "Logg ut")
                        ]
                    ]
                ]
            ]
        ]


viewWorkspacePage : Model -> PlatformSession -> String -> Html Msg
viewWorkspacePage model sess tenantName =
    let
        accProps =
            accountProps model sess
    in
    case model.route of
        Invoices ->
            ViewInvoices.viewList
                { settings = model.settings
                , tenantName = tenantName
                , table = model.invoicesTable
                , tableMsg = InvoicesTableMsg
                , outboxTable = model.outboxTable
                , outboxTableMsg = OutboxTableMsg
                , invoices = model.invoices
                , outbox = model.outbox
                , onOpenNew = OpenNewInvoiceModal
                , onRetryInvoices = RetryInvoices
                , onRetryOutbox = RetryOutbox
                }

        InvoiceDetail invId ->
            ViewInvoices.viewDetail
                { settings = model.settings
                , invoiceId = invId
                , invoice = model.detailInvoice
                , history = model.detailHistory
                , comments = model.detailComments
                , editForm = model.editInvoiceForm
                , editFormMsg = EditInvoiceFormMsg
                , tabs = model.detailTabs
                , tabsMsg = DetailTabsMsg
                , conflict = model.invoiceConflict
                , conflictState = model.conflictState
                , conflictMsg = ConflictMsg
                , commentDraft = model.commentDraft
                , commentSaving = model.commentSaving
                , transitioning = model.transitioning
                , archiving = model.archiving
                , onTransition = TransitionInvoice
                , onArchive = ArchiveInvoice
                , onRestore = RestoreInvoice
                , onSaveEdit = SubmitEditInvoice
                , onApplyConflict = ApplyConflict
                , onDismissConflict = DismissConflict
                , onCommentInput = CommentDraftInput
                , onPostComment = PostComment
                , onRetryDetail = RetryDetail
                , onRetryHistory = RetryHistory
                , onRetryComments = RetryComments
                }

        Me ->
            ViewAccount.viewMe accProps

        AccountUsers ->
            ViewAccount.viewAccountUsers accProps

        AccountRoles ->
            ViewAccount.viewAccountRoles accProps

        AccountSecurity ->
            ViewAccount.viewAccountSecurity accProps

        AccountSupport ->
            ViewAccount.viewAccountSupport accProps

        AccountAudit ->
            ViewAccount.viewAccountAudit accProps

        _ ->
            Html.text ""


viewPlatformPage : Model -> ViewPlatform.PlatformProps Msg -> Html Msg
viewPlatformPage model props =
    case model.route of
        Route.PlatformOverview ->
            ViewPlatform.viewOverview props

        PlatformTenants ->
            ViewPlatform.viewTenants props

        PlatformApprovals ->
            ViewPlatform.viewApprovals props

        PlatformDatabases ->
            ViewPlatform.viewDatabases props

        PlatformPlans ->
            ViewPlatform.viewPlansAndFlags props

        PlatformStaff ->
            ViewPlatform.viewStaffAndSupport props

        PlatformAudit ->
            ViewPlatform.viewAudit props

        _ ->
            ViewPlatform.viewOverview props


accountProps : Model -> PlatformSession -> ViewAccount.AccountProps Msg
accountProps model sess =
    { settings = model.settings
    , session = sess
    , meSessions = model.meSessions
    , meApiKeys = model.meApiKeys
    , meApps = model.meApps
    , createdApiKey = model.createdApiKey
    , copyFieldState = model.copyField
    , copyFieldMsg = CopyFieldMsg
    , totpSetup = model.totpSetup
    , totpPin = model.meTotpPin
    , totpPinMsg = MeTotpPinMsg
    , totpBusy = model.meTotpBusy
    , onStartTotpSetup = StartMeTotpSetup
    , onConfirmTotpSetup = ConfirmMeTotpSetup
    , onCancelTotpSetup = CancelMeTotpSetup
    , users = model.users
    , roles = model.roles
    , groups = model.groups
    , policy = model.policy
    , policyRequire2FA = model.policyRequire2FA
    , policyTTLInput = model.policyTTLInput
    , policyMinPwInput = model.policyMinPwInput
    , planUsage = model.planUsage
    , supportRequests = model.supportRequests
    , auditItems = model.accountAudit
    , accessOverview = model.accessOverview
    , usersTable = model.usersTable
    , rolesTable = model.rolesTable
    , sessionsTable = model.sessionsTable
    , keysTable = model.keysTable
    , supportTable = model.accountSupportTable
    , auditTable = model.accountAuditTable
    , overviewTable = model.overviewTable
    , tableMsg = AccountIntTableMsg
    , newRoleApp = model.newRoleApp
    , newRoleName = model.newRoleName
    , newRolePerms = model.newRolePerms
    , onNewRoleApp = NewRoleAppInput
    , onNewRoleName = NewRoleNameInput
    , onNewRolePerms = NewRolePermsInput
    , onCreateRole = SubmitCreateRole
    , onOpenNewKey = OpenCreateApiKeyModal
    , onRevokeKey = RevokeApiKey
    , onRevokeSession = RevokeSession
    , onOpenInvite = OpenInviteModal
    , onPolicyRequire2FA = PolicyRequire2FACheck
    , onPolicyTTL = PolicyTTLInput
    , onPolicyMinPw = PolicyMinPwInput
    , onSavePolicy = SavePolicy
    , onApproveSupport = ApproveSupport
    , onDenySupport = DenySupport
    , onRevokeSupport = RevokeSupport
    , onRetry = RetryAccount
    , accountError = model.accountError
    , onDismissError = DismissAccountError
    }


platformProps : Model -> ViewPlatform.PlatformProps Msg
platformProps model =
    { settings = model.settings
    , staffSession = model.staffSession
    , staffEmail = model.staffEmail
    , staffPassword = model.staffPassword
    , staffPasswordMsg = StaffPasswordMsg
    , staffPin = model.staffPin
    , staffPinMsg = StaffPinMsg
    , demoStaff = model.demoInfo |> Maybe.map .staff |> Maybe.withDefault []
    , staffSigningIn = model.staffSigningIn
    , overview = model.platformOverview
    , tenants = model.platformTenants
    , approvals = model.platformApprovals
    , databases = model.platformDatabases
    , plans = model.platformPlans
    , flags = model.platformFlags
    , staffList = model.platformStaff
    , supportRequests = model.platformSupport
    , auditItems = model.platformAudit
    , tenantsTable = model.tenantsTable
    , approvalsTable = model.approvalsTable
    , dbsTable = model.dbsTable
    , plansTable = model.plansTable
    , flagsTable = model.flagsTable
    , staffTable = model.staffTable
    , supportTable = model.platformSupportTable
    , auditTable = model.platformAuditTable
    , tableMsg = PlatformIntTableMsg
    , platformError = model.platformError
    , onDismissError = DismissPlatformError
    , onStaffEmail = StaffEmailInput
    , onFillDemoStaff = FillDemoStaff
    , onStaffSignIn = StaffSignIn
    , onStaffConfirmTotp = StaffConfirmTotp
    , onStaffSignOut = StaffSignOut
    , onOpenCreateTenant = OpenCreateTenantModal
    , onSuspendTenant = SuspendTenant
    , onActivateTenant = ActivateTenant
    , onCloseTenant = CloseTenant
    , onRequestDeleteTenant = OpenDeleteTenantModal
    , onApprove = ApproveApproval
    , onReject = RejectApproval
    , onOpenCreateStaff = OpenCreateStaffModal
    , supportTenantIdInput = model.supportTenantIdInput
    , supportReasonInput = model.supportReasonInput
    , inspectedTenant = model.inspectedTenant
    , onSupportTenantId = SupportTenantIdInput
    , onSupportReason = SupportReasonInput
    , onCreateSupportRequest = SubmitSupportRequest
    , onToggleFlag = ToggleFlag
    , onInspectTenant = InspectSupportTenant
    , onRetry = RetryPlatform
    }
