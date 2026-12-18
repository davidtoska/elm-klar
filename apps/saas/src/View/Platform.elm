module View.Platform exposing
    ( PlatformProps
    , viewApprovals
    , viewAudit
    , viewCreateStaffModal
    , viewCreateTenantModal
    , viewDatabases
    , viewDeleteTenantModal
    , viewOverview
    , viewPlansAndFlags
    , viewStaffAndSupport
    , viewStaffAuthGate
    , viewTenants
    )

import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ButtonGroup as ButtonGroup
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PasswordInput as PasswordInput
import Klar.PinInput as PinInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme exposing (Tone(..))
import PlatformApi exposing (ApprovalItem, DatabaseStat, DemoStaff, FeatureFlag, InspectedTenant, PlanItem, PlatformAuditItem, PlatformOverview, StaffMember, StaffSession, SupportRequestItem, TenantDetail)
import Ui exposing (pick)


type alias PlatformProps msg =
    { settings : Settings
    , staffSession : Remote StaffSession
    , staffEmail : String
    , staffPassword : PasswordInput.State
    , staffPasswordMsg : PasswordInput.Msg -> msg
    , staffPin : PinInput.State
    , staffPinMsg : PinInput.Msg -> msg
    , demoStaff : List DemoStaff
    , staffSigningIn : Bool
    , overview : Remote PlatformOverview
    , tenants : Remote (List TenantDetail)
    , approvals : Remote (List ApprovalItem)
    , databases : Remote (List DatabaseStat)
    , plans : Remote (List PlanItem)
    , flags : Remote (List FeatureFlag)
    , staffList : Remote (List StaffMember)
    , supportRequests : Remote (List SupportRequestItem)
    , auditItems : Remote (List PlatformAuditItem)
    , tenantsTable : Table.State Int
    , approvalsTable : Table.State Int
    , dbsTable : Table.State String
    , plansTable : Table.State String
    , flagsTable : Table.State String
    , staffTable : Table.State Int
    , supportTable : Table.State Int
    , auditTable : Table.State Int
    , tableMsg : String -> Table.Msg -> msg
    , platformError : Maybe Remote.Problem
    , onDismissError : msg
    , onStaffEmail : String -> msg
    , onFillDemoStaff : DemoStaff -> msg
    , onStaffSignIn : msg
    , onStaffConfirmTotp : msg
    , onStaffSignOut : msg
    , onOpenCreateTenant : msg
    , onSuspendTenant : Int -> msg
    , onActivateTenant : Int -> msg
    , onCloseTenant : Int -> msg
    , onRequestDeleteTenant : Int -> msg
    , onApprove : Int -> msg
    , onReject : Int -> msg
    , onOpenCreateStaff : msg
    , supportTenantIdInput : String
    , supportReasonInput : String
    , inspectedTenant : Maybe InspectedTenant
    , onSupportTenantId : String -> msg
    , onSupportReason : String -> msg
    , onCreateSupportRequest : msg
    , onToggleFlag : FeatureFlag -> msg
    , onInspectTenant : Int -> msg
    , onRetry : msg
    }


intIds : Ids.Ids Int
intIds =
    Ids.int


strIds : Ids.Ids String
strIds =
    Ids.string


viewStaffAuthGate : PlatformProps msg -> Html msg
viewStaffAuthGate props =
    case Remote.toMaybe props.staffSession of
        Just sess ->
            if sess.secondFactorRequired then
                let
                    matchingDemoCode =
                        props.demoStaff
                            |> List.filter (\d -> d.email == sess.staff.email)
                            |> List.head
                            |> Maybe.map .code
                            |> Maybe.withDefault ""
                in
                Layout.container [ Layout.maxWidth 520, Layout.padding 6 ]
                    [ Layout.stack [ Layout.gap 4 ]
                        [ PageHeader.view
                            [ PageHeader.title (pick props.settings "Staff Two-Factor Verification" "Tofaktorbekreftelse for plattformansatte")
                            , PageHeader.subtitle sess.staff.email
                            ]
                        , Ui.problemAlert props.settings props.platformError props.onDismissError
                        , Card.view [ Card.id "staff-totp-card" ]
                            [ Layout.stack [ Layout.gap 4 ]
                                [ if String.isEmpty matchingDemoCode then
                                    Text.paragraph (pick props.settings "Enter the 6-digit TOTP code from your authenticator." "Skriv inn den 6-sifrede TOTP-koden.")

                                  else
                                    Alert.view [ Alert.settings props.settings, Alert.tone Info ]
                                        (pick props.settings ("Demo TOTP code: " ++ matchingDemoCode) ("Demo TOTP-kode: " ++ matchingDemoCode))
                                , PinInput.view props.staffPinMsg
                                    [ PinInput.label (pick props.settings "Verification code" "Bekreftelseskode")
                                    , PinInput.settings props.settings
                                    , PinInput.required
                                    ]
                                    props.staffPin
                                , Layout.row [ Layout.gap 2 ]
                                    [ Button.view
                                        [ Button.id "confirm-staff-totp-btn"
                                        , Button.primary
                                        , Button.loading props.staffSigningIn
                                        , Button.disabled (not (PinInput.isComplete props.staffPin))
                                        , Button.settings props.settings
                                        , Button.onClick props.onStaffConfirmTotp
                                        ]
                                        (pick props.settings "Verify & continue" "Bekreft og fortsett")
                                    , Button.view
                                        [ Button.settings props.settings
                                        , Button.onClick props.onStaffSignOut
                                        ]
                                        (pick props.settings "Sign out" "Logg ut")
                                    ]
                                ]
                            ]
                        ]
                    ]

            else
                Html.text ""

        Nothing ->
            Layout.container [ Layout.maxWidth 560, Layout.padding 6 ]
                [ Layout.stack [ Layout.gap 4 ]
                    [ PageHeader.view
                        [ PageHeader.title (pick props.settings "Platform Owner Console" "Plattform-konsoll")
                        , PageHeader.subtitle (pick props.settings "Sign in with a separate platform staff account and mandatory 2FA." "Logg inn med egen plattform-konto og påkrevd 2FA.")
                        ]
                    , Ui.problemAlert props.settings props.platformError props.onDismissError
                    , Card.view [ Card.id "staff-signin-card" ]
                        [ Layout.stack [ Layout.gap 4 ]
                            [ TextInput.view
                                [ TextInput.id "staff-email-input"
                                , TextInput.label (pick props.settings "Staff email" "E-post (plattformansatt)")
                                , TextInput.email
                                , TextInput.required
                                , TextInput.value props.staffEmail
                                , TextInput.onInput props.onStaffEmail
                                , TextInput.settings props.settings
                                ]
                            , PasswordInput.view props.staffPasswordMsg
                                [ PasswordInput.label (pick props.settings "Password" "Passord")
                                , PasswordInput.required
                                , PasswordInput.settings props.settings
                                ]
                                props.staffPassword
                            , Button.view
                                [ Button.id "staff-signin-btn"
                                , Button.primary
                                , Button.loading props.staffSigningIn
                                , Button.settings props.settings
                                , Button.onClick props.onStaffSignIn
                                ]
                                (pick props.settings "Sign in as staff" "Logg inn som plattformansatt")
                            , if List.isEmpty props.demoStaff then
                                Html.text ""

                              else
                                Layout.stack [ Layout.gap 2 ]
                                    (Text.muted (pick props.settings "Demo staff accounts (two owners for dual approval):" "Demo ansattkontoer (to eiere for to-persons godkjenning):")
                                        :: List.map
                                            (\d ->
                                                Button.view
                                                    [ Button.id ("demo-staff-" ++ (d.email |> String.replace "@" "-" |> String.replace "." "-"))
                                                    , Button.settings props.settings
                                                    , Button.onClick (props.onFillDemoStaff d)
                                                    ]
                                                    (d.name ++ " (" ++ d.email ++ " · TOTP " ++ d.code ++ ")")
                                            )
                                            props.demoStaff
                                    )
                            , Link.view [ Link.settings props.settings ] (Link.internal "#/invoices") (pick props.settings "← Back to Workspace" "← Tilbake til arbeidsområde")
                            ]
                        ]
                    ]
                ]


viewOverview : PlatformProps msg -> Html msg
viewOverview props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Platform Overview" "Plattformoversikt")
            , PageHeader.subtitle (pick props.settings "Multi-tenant runtime KPIs & pending governance actions." "Sanntidsnøkkeltall for alle leietakere og apper.")
            ]
        , Ui.problemAlert props.settings props.platformError props.onDismissError
        , Card.view [ Card.id "platform-overview-card" ]
            (RemoteView.view
                [ RemoteView.settings props.settings
                , RemoteView.onRetry props.onRetry
                , RemoteView.loadingLabel (pick props.settings "Loading overview" "Laster oversikt")
                ]
                props.overview
                (\ov ->
                    [ Stat.row
                        [ Stat.view [ Stat.label (pick props.settings "Active tenants" "Aktive leietakere"), Stat.int ov.activeTenants, Stat.settings props.settings ]
                        , Stat.view [ Stat.label (pick props.settings "Active users" "Aktive brukere"), Stat.int ov.activeUsers, Stat.settings props.settings ]
                        , Stat.view [ Stat.label (pick props.settings "Monthly MRR" "Månedlig MRR"), Stat.money (Money.fromMinor Money.nok ov.mrrMinor |> Maybe.withDefault (Money.zero Money.nok)), Stat.settings props.settings ]
                        , Stat.view [ Stat.label (pick props.settings "Mounted apps" "Monterte apper"), Stat.int ov.mountedApps, Stat.settings props.settings ]
                        , Stat.view [ Stat.label (pick props.settings "Pending approvals" "Ventende godkjenninger"), Stat.int ov.pendingApprovals, Stat.settings props.settings ]
                        , Stat.view [ Stat.label (pick props.settings "Support requests" "Supportforespørsler"), Stat.int ov.pendingSupport, Stat.settings props.settings ]
                        ]
                    ]
                )
            )
        ]


viewTenants : PlatformProps msg -> Html msg
viewTenants props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Tenants" "Leietakere")
            , PageHeader.actions
                [ Button.view
                    [ Button.id "new-tenant-btn"
                    , Button.primary
                    , Button.icon Icon.plus
                    , Button.settings props.settings
                    , Button.onClick props.onOpenCreateTenant
                    ]
                    (pick props.settings "New tenant" "Ny leietaker")
                ]
            ]
        , Ui.problemAlert props.settings props.platformError props.onDismissError
        , Card.view [ Card.id "platform-tenants-card" ]
            [ Table.view (props.tableMsg "tenants")
                [ Table.ariaLabel (pick props.settings "Tenants" "Leietakere")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .slug
                , Table.columns
                    [ Table.text (Table.columnId "slug") (pick props.settings "Slug" "Slug") .slug []
                    , Table.text (Table.columnId "name") (pick props.settings "Name" "Navn") .name []
                    , Table.text (Table.columnId "plan") (pick props.settings "Plan" "Plan") .planKey []
                    , Table.custom (Table.columnId "state")
                        (pick props.settings "State" "Tilstand")
                        (\t -> Ui.tenantStateBadge props.settings t.state)
                        []
                    , Table.actions (Table.columnId "actions")
                        (pick props.settings "Actions" "Handlinger")
                        (\t ->
                            case String.toLower t.state of
                                "trial" ->
                                    [ ButtonGroup.view []
                                        (pick props.settings "Tenant actions" "Leietakerhandlinger")
                                        [ Button.view
                                            [ Button.small
                                            , Button.settings props.settings
                                            , Button.onClick (props.onSuspendTenant t.id)
                                            ]
                                            (pick props.settings "Suspend" "Suspender")
                                        , Button.view
                                            [ Button.id ("close-tenant-" ++ t.slug)
                                            , Button.small
                                            , Button.settings props.settings
                                            , Button.onClick (props.onCloseTenant t.id)
                                            ]
                                            (pick props.settings "Close" "Steng")
                                        ]
                                    ]

                                "active" ->
                                    [ ButtonGroup.view []
                                        (pick props.settings "Tenant actions" "Leietakerhandlinger")
                                        [ Button.view
                                            [ Button.small
                                            , Button.settings props.settings
                                            , Button.onClick (props.onSuspendTenant t.id)
                                            ]
                                            (pick props.settings "Suspend" "Suspender")
                                        , Button.view
                                            [ Button.id ("close-tenant-" ++ t.slug)
                                            , Button.small
                                            , Button.settings props.settings
                                            , Button.onClick (props.onCloseTenant t.id)
                                            ]
                                            (pick props.settings "Close" "Steng")
                                        ]
                                    ]

                                "suspended" ->
                                    [ ButtonGroup.view []
                                        (pick props.settings "Tenant actions" "Leietakerhandlinger")
                                        [ Button.view
                                            [ Button.small
                                            , Button.primary
                                            , Button.settings props.settings
                                            , Button.onClick (props.onActivateTenant t.id)
                                            ]
                                            (pick props.settings "Activate" "Aktiver")
                                        , Button.view
                                            [ Button.id ("close-tenant-" ++ t.slug)
                                            , Button.small
                                            , Button.settings props.settings
                                            , Button.onClick (props.onCloseTenant t.id)
                                            ]
                                            (pick props.settings "Close" "Steng")
                                        ]
                                    ]

                                "closed" ->
                                    [ ButtonGroup.view []
                                        (pick props.settings "Tenant actions" "Leietakerhandlinger")
                                        [ Button.view
                                            [ Button.small
                                            , Button.primary
                                            , Button.settings props.settings
                                            , Button.onClick (props.onActivateTenant t.id)
                                            ]
                                            (pick props.settings "Activate" "Aktiver")
                                        , Button.view
                                            [ Button.id ("delete-tenant-" ++ t.slug)
                                            , Button.small
                                            , Button.danger
                                            , Button.settings props.settings
                                            , Button.onClick (props.onRequestDeleteTenant t.id)
                                            ]
                                            (pick props.settings "Request delete" "Be om sletting")
                                        ]
                                    ]

                                _ ->
                                    []
                        )
                        [ Table.unsortable ]
                    ]
                , Table.remote props.tenants
                , Table.searchable
                , Table.onRetry props.onRetry
                ]
                props.tenantsTable
            ]
        ]


viewApprovals : PlatformProps msg -> Html msg
viewApprovals props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Two-Person Approvals" "To-persons godkjenninger")
            , PageHeader.subtitle (pick props.settings "Dangerous actions such as tenant deletion and database restore require approval from a second staff member." "Kritiske handlinger som sletting av leietaker og gjenoppretting krever godkjenning av en annen ansatt.")
            ]
        , Ui.problemAlert props.settings props.platformError props.onDismissError
        , Card.view [ Card.id "platform-approvals-card" ]
            [ Table.view (props.tableMsg "approvals")
                [ Table.ariaLabel (pick props.settings "Pending approvals" "Godkjenninger")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .kind
                , Table.columns
                    [ Table.text (Table.columnId "kind") (pick props.settings "Action" "Handling") .kind []
                    , Table.int (Table.columnId "tenant") (pick props.settings "Tenant ID" "Leietaker-ID") .targetTenantId []
                    , Table.text (Table.columnId "reason") (pick props.settings "Reason" "Begrunnelse") .reason []
                    , Table.custom (Table.columnId "status")
                        (pick props.settings "Status" "Status")
                        (\a -> Ui.approvalStatusBadge props.settings a.status)
                        []
                    , Table.actions (Table.columnId "actions")
                        (pick props.settings "Decision" "Beslutning")
                        (\a ->
                            if String.toLower a.status == "pending" then
                                [ ButtonGroup.view []
                                    (pick props.settings "Approval decision" "Godkjenningsvalg")
                                    [ Button.view
                                        [ Button.id ("approve-item-" ++ String.fromInt a.id)
                                        , Button.small
                                        , Button.primary
                                        , Button.settings props.settings
                                        , Button.onClick (props.onApprove a.id)
                                        ]
                                        (pick props.settings "Approve" "Godkjenn")
                                    , Button.view
                                        [ Button.small
                                        , Button.danger
                                        , Button.settings props.settings
                                        , Button.onClick (props.onReject a.id)
                                        ]
                                        (pick props.settings "Reject" "Avvis")
                                    ]
                                ]

                            else
                                []
                        )
                        [ Table.unsortable ]
                    ]
                , Table.remote props.approvals
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.approvalsTable
            ]
        ]


viewDatabases : PlatformProps msg -> Html msg
viewDatabases props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Per-Tenant SQLite Databases" "SQLite-databaser per leietaker")
            , PageHeader.subtitle (pick props.settings "Physical isolation: tenants/<app>/tenant_<id>.sqlite with online VACUUM INTO export." "Fysisk isolasjon per (app, leietaker) med VACUUM INTO-eksport.")
            ]
        , Ui.problemAlert props.settings props.platformError props.onDismissError
        , Card.view [ Card.id "platform-databases-card" ]
            [ Table.view (props.tableMsg "dbs")
                [ Table.ariaLabel (pick props.settings "Tenant databases" "Leietakerdatabaser")
                , Table.settings props.settings
                , Table.rowId strIds (\d -> d.appName ++ "-" ++ String.fromInt d.tenantId)
                , Table.rowLabel .appName
                , Table.columns
                    [ Table.text (Table.columnId "app") (pick props.settings "App" "App") .appName []
                    , Table.int (Table.columnId "tenant") (pick props.settings "Tenant ID" "Leietaker-ID") .tenantId []
                    , Table.int (Table.columnId "size") (pick props.settings "Bytes" "Byte") .sizeBytes []
                    , Table.int (Table.columnId "schema") (pick props.settings "Schema" "Skjema") .schemaVersion []
                    , Table.bool (Table.columnId "open") (pick props.settings "Pooled" "Åpen") .open []
                    , Table.custom (Table.columnId "export")
                        (pick props.settings "Snapshot" "Sikkerhetskopi")
                        (\d ->
                            Link.view [ Link.settings props.settings, Link.icon Icon.download ]
                                (Link.serverFile
                                    { url = "/platform-api/databases/" ++ d.appName ++ "/" ++ String.fromInt d.tenantId ++ "/export"
                                    , fileName = d.appName ++ "_tenant_" ++ String.fromInt d.tenantId ++ ".sqlite"
                                    }
                                )
                                (pick props.settings "Export SQLite" "Eksporter SQLite")
                        )
                        [ Table.unsortable ]
                    ]
                , Table.remote props.databases
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.dbsTable
            ]
        ]


viewPlansAndFlags : PlatformProps msg -> Html msg
viewPlansAndFlags props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Plans & Feature Flags" "Planer og funksjonsflagg")
            ]
        , Ui.problemAlert props.settings props.platformError props.onDismissError
        , Card.view [ Card.title (pick props.settings "Subscription Plans" "Abonnementsplaner"), Card.id "platform-plans-card" ]
            [ Table.view (props.tableMsg "plans")
                [ Table.ariaLabel (pick props.settings "Plans" "Planer")
                , Table.settings props.settings
                , Table.rowId strIds .key
                , Table.rowLabel .name
                , Table.columns
                    [ Table.text (Table.columnId "key") (pick props.settings "Key" "Nøkkel") .key []
                    , Table.text (Table.columnId "name") (pick props.settings "Name" "Navn") .name []
                    , Table.text (Table.columnId "apps") (pick props.settings "Allowed apps" "Tillatte apper") (\pl -> String.join ", " pl.apps) []
                    , Table.money (Table.columnId "price")
                        (pick props.settings "Monthly" "Månedspris")
                        (\pl ->
                            let
                                cur =
                                    Money.currency pl.currency |> Maybe.withDefault Money.nok
                            in
                            Money.fromMinor cur pl.priceMinor |> Maybe.withDefault (Money.zero cur)
                        )
                        []
                    ]
                , Table.remote props.plans
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.plansTable
            ]
        , Card.view [ Card.title (pick props.settings "Feature Flags" "Funksjonsflagg"), Card.id "platform-flags-card" ]
            [ Table.view (props.tableMsg "flags")
                [ Table.ariaLabel (pick props.settings "Feature flags" "Funksjonsflagg")
                , Table.settings props.settings
                , Table.rowId strIds (\fl -> fl.appName ++ ":" ++ fl.key)
                , Table.rowLabel .key
                , Table.columns
                    [ Table.text (Table.columnId "app") (pick props.settings "App" "App") .appName []
                    , Table.text (Table.columnId "key") (pick props.settings "Flag" "Flagg") .key []
                    , Table.text (Table.columnId "desc") (pick props.settings "Description" "Beskrivelse") .description []
                    , Table.int (Table.columnId "pct") (pick props.settings "Rollout %" "Utrulling %") .rolloutPct []
                    , Table.bool (Table.columnId "def") (pick props.settings "Default on" "På som standard") .defaultOn []
                    , Table.actions (Table.columnId "flagActions")
                        (pick props.settings "Toggle" "Endre")
                        (\fl ->
                            [ Button.view
                                [ Button.id ("toggle-flag-" ++ fl.appName ++ "-" ++ fl.key)
                                , Button.small
                                , Button.settings props.settings
                                , Button.onClick (props.onToggleFlag fl)
                                ]
                                (if fl.defaultOn then
                                    pick props.settings "Disable" "Slå av"

                                 else
                                    pick props.settings "Enable" "Slå på"
                                )
                            ]
                        )
                        [ Table.unsortable ]
                    ]
                , Table.remote props.flags
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.flagsTable
            ]
        ]


viewStaffAndSupport : PlatformProps msg -> Html msg
viewStaffAndSupport props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Staff & Support Access" "Plattformansatte og supporttilgang")
            , PageHeader.actions
                [ Button.view
                    [ Button.id "new-staff-btn"
                    , Button.primary
                    , Button.icon Icon.userPlus
                    , Button.settings props.settings
                    , Button.onClick props.onOpenCreateStaff
                    ]
                    (pick props.settings "Add staff member" "Legg til ansatt")
                ]
            ]
        , Ui.problemAlert props.settings props.platformError props.onDismissError
        , Card.view [ Card.title (pick props.settings "Platform Staff Roster" "Plattformansatte"), Card.id "platform-staff-card" ]
            [ Table.view (props.tableMsg "staff")
                [ Table.ariaLabel (pick props.settings "Platform staff" "Plattformansatte")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .email
                , Table.columns
                    [ Table.text (Table.columnId "name") (pick props.settings "Name" "Navn") .name []
                    , Table.text (Table.columnId "email") (pick props.settings "Email" "E-post") .email []
                    , Table.text (Table.columnId "role") (pick props.settings "Role" "Rolle") .role []
                    , Table.bool (Table.columnId "totp") "2FA" .totpEnabled []
                    , Table.bool (Table.columnId "active") (pick props.settings "Active" "Aktiv") .active []
                    ]
                , Table.remote props.staffList
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.staffTable
            ]
        , Card.view [ Card.title (pick props.settings "Request Tenant Support Access" "Be om supporttilgang"), Card.id "platform-support-card" ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
                    [ TextInput.view
                        [ TextInput.id "support-tenant-input"
                        , TextInput.label (pick props.settings "Tenant ID" "Leietaker-ID")
                        , TextInput.value props.supportTenantIdInput
                        , TextInput.onInput props.onSupportTenantId
                        , TextInput.settings props.settings
                        ]
                    , TextInput.view
                        [ TextInput.id "support-reason-input"
                        , TextInput.label (pick props.settings "Reason" "Begrunnelse")
                        , TextInput.value props.supportReasonInput
                        , TextInput.onInput props.onSupportReason
                        , TextInput.settings props.settings
                        ]
                    , Button.view
                        [ Button.id "request-support-btn"
                        , Button.primary
                        , Button.settings props.settings
                        , Button.onClick props.onCreateSupportRequest
                        ]
                        (pick props.settings "Request access" "Be om tilgang")
                    ]
                , Table.view (props.tableMsg "support")
                    [ Table.ariaLabel (pick props.settings "Support requests" "Supportforespørsler")
                    , Table.settings props.settings
                    , Table.rowId intIds .id
                    , Table.rowLabel .reason
                    , Table.columns
                        [ Table.int (Table.columnId "tenant") (pick props.settings "Tenant ID" "Leietaker-ID") .tenantId []
                        , Table.text (Table.columnId "staff") (pick props.settings "Staff" "Ansatt") .staffName []
                        , Table.text (Table.columnId "reason") (pick props.settings "Reason" "Begrunnelse") .reason []
                        , Table.custom (Table.columnId "status")
                            (pick props.settings "Status" "Status")
                            (\s -> Ui.approvalStatusBadge props.settings s.status)
                            []
                        , Table.actions (Table.columnId "inspect")
                            (pick props.settings "Inspect" "Inspiser")
                            (\s ->
                                let
                                    viewerEmail =
                                        Remote.toMaybe props.staffSession
                                            |> Maybe.map (.staff >> .email)
                                            |> Maybe.withDefault ""
                                in
                                if String.toLower s.status == "approved" && String.toLower s.staffEmail == String.toLower viewerEmail then
                                    [ Button.view
                                        [ Button.id ("inspect-support-" ++ String.fromInt s.tenantId)
                                        , Button.small
                                        , Button.primary
                                        , Button.settings props.settings
                                        , Button.onClick (props.onInspectTenant s.tenantId)
                                        ]
                                        (pick props.settings "Inspect tenant" "Inspiser leietaker")
                                    ]

                                else
                                    []
                            )
                            [ Table.unsortable ]
                        ]
                    , Table.remote props.supportRequests
                    , Table.unpaged
                    , Table.onRetry props.onRetry
                    ]
                    props.supportTable
                , case props.inspectedTenant of
                    Nothing ->
                        Html.text ""

                    Just insp ->
                        Card.view [ Card.title (pick props.settings ("Inspected Tenant: " ++ insp.tenant.name) ("Inspisert leietaker: " ++ insp.tenant.name)), Card.id "support-inspect-card" ]
                            [ DescriptionList.view [ DescriptionList.settings props.settings, DescriptionList.columns 2 ]
                                [ DescriptionList.text (pick props.settings "Slug" "Slug") insp.tenant.slug
                                , DescriptionList.text (pick props.settings "Plan" "Plan") insp.tenant.planKey
                                , DescriptionList.html (pick props.settings "State" "Tilstand") (Ui.tenantStateBadge props.settings insp.tenant.state)
                                , DescriptionList.text (pick props.settings "Created" "Opprettet") insp.tenant.createdAt
                                ]
                            ]
                ]
            ]
        ]


viewAudit : PlatformProps msg -> Html msg
viewAudit props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Platform Audit Log" "Plattform-revisjonslogg")
            , PageHeader.subtitle (pick props.settings "Append-only SQLite trigger-protected log of all platform & tenant governance events." "Skrivebeskyttet logg beskyttet mot endring og sletting i SQLite.")
            ]
        , Ui.problemAlert props.settings props.platformError props.onDismissError
        , Card.view [ Card.id "platform-audit-card" ]
            [ Table.view (props.tableMsg "audit")
                [ Table.ariaLabel (pick props.settings "Platform audit log" "Plattform-revisjonslogg")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .action
                , Table.columns
                    [ Table.text (Table.columnId "at") (pick props.settings "At" "Tidspunkt") .at []
                    , Table.text (Table.columnId "actor") (pick props.settings "Actor" "Aktør") .actorName []
                    , Table.text (Table.columnId "action") (pick props.settings "Action" "Handling") .action []
                    , Table.text (Table.columnId "entity") (pick props.settings "Entity" "Entitet") .entity []
                    , Table.text (Table.columnId "reason") (pick props.settings "Reason" "Begrunnelse") .reason []
                    ]
                , Table.remote props.auditItems
                , Table.searchable
                , Table.onRetry props.onRetry
                ]
                props.auditTable
            ]
        ]


viewCreateTenantModal :
    { settings : Settings
    , modal : Modal.State
    , modalMsg : Modal.Msg -> msg
    , slug : String
    , name : String
    , planKey : String
    , busy : Bool
    , error : Maybe Remote.Problem
    , onDismissError : msg
    , onSlug : String -> msg
    , onName : String -> msg
    , onPlanKey : String -> msg
    , onSubmit : msg
    , onCancel : msg
    }
    -> Overlay.Overlay msg
viewCreateTenantModal props =
    Modal.view props.modalMsg
        [ Modal.settings props.settings
        , Modal.medium
        , Modal.busy props.busy
        , Modal.onRequestClose props.onCancel
        , Modal.footer
            [ Button.view [ Button.settings props.settings, Button.disabled props.busy, Button.onClick props.onCancel ] (pick props.settings "Cancel" "Avbryt")
            , Button.view [ Button.id "save-tenant-btn", Button.primary, Button.loading props.busy, Button.settings props.settings, Button.onClick props.onSubmit ] (pick props.settings "Create tenant" "Opprett leietaker")
            ]
        ]
        props.modal
        (pick props.settings "Create Tenant" "Opprett leietaker")
        [ Layout.stack [ Layout.gap 3 ]
            [ Ui.problemAlert props.settings props.error props.onDismissError
            , TextInput.view
                [ TextInput.id "tenant-slug-input"
                , TextInput.label (pick props.settings "Slug (lowercase, digits, hyphens)" "Slug (små bokstaver, tall, bindestrek)")
                , TextInput.required
                , TextInput.value props.slug
                , TextInput.onInput props.onSlug
                , TextInput.settings props.settings
                ]
            , TextInput.view
                [ TextInput.id "tenant-name-input"
                , TextInput.label (pick props.settings "Organization name" "Organisasjonsnavn")
                , TextInput.required
                , TextInput.value props.name
                , TextInput.onInput props.onName
                , TextInput.settings props.settings
                ]
            , TextInput.view
                [ TextInput.id "tenant-plan-input"
                , TextInput.label (pick props.settings "Plan key (starter / pro)" "Plannøkkel (starter / pro)")
                , TextInput.value props.planKey
                , TextInput.onInput props.onPlanKey
                , TextInput.settings props.settings
                ]
            ]
        ]


viewCreateStaffModal :
    { settings : Settings
    , modal : Modal.State
    , modalMsg : Modal.Msg -> msg
    , email : String
    , name : String
    , password : PasswordInput.State
    , passwordMsg : PasswordInput.Msg -> msg
    , role : String
    , busy : Bool
    , error : Maybe Remote.Problem
    , onDismissError : msg
    , onEmail : String -> msg
    , onName : String -> msg
    , onRole : String -> msg
    , onSubmit : msg
    , onCancel : msg
    }
    -> Overlay.Overlay msg
viewCreateStaffModal props =
    Modal.view props.modalMsg
        [ Modal.settings props.settings
        , Modal.medium
        , Modal.busy props.busy
        , Modal.onRequestClose props.onCancel
        , Modal.footer
            [ Button.view [ Button.settings props.settings, Button.disabled props.busy, Button.onClick props.onCancel ] (pick props.settings "Cancel" "Avbryt")
            , Button.view [ Button.id "save-staff-btn", Button.primary, Button.loading props.busy, Button.settings props.settings, Button.onClick props.onSubmit ] (pick props.settings "Create staff member" "Opprett ansatt")
            ]
        ]
        props.modal
        (pick props.settings "Add Platform Staff" "Legg til plattformansatt")
        [ Layout.stack [ Layout.gap 3 ]
            [ Ui.problemAlert props.settings props.error props.onDismissError
            , TextInput.view
                [ TextInput.id "new-staff-email-input"
                , TextInput.label (pick props.settings "Email" "E-post")
                , TextInput.email
                , TextInput.required
                , TextInput.value props.email
                , TextInput.onInput props.onEmail
                , TextInput.settings props.settings
                ]
            , TextInput.view
                [ TextInput.id "new-staff-name-input"
                , TextInput.label (pick props.settings "Name" "Navn")
                , TextInput.required
                , TextInput.value props.name
                , TextInput.onInput props.onName
                , TextInput.settings props.settings
                ]
            , PasswordInput.view props.passwordMsg
                [ PasswordInput.label (pick props.settings "Password (min 12 chars)" "Passord (minst 12 tegn)")
                , PasswordInput.required
                , PasswordInput.settings props.settings
                ]
                props.password
            , TextInput.view
                [ TextInput.id "new-staff-role-input"
                , TextInput.label (pick props.settings "Role (read / support / operations / finance / owner)" "Rolle (read / support / operations / finance / owner)")
                , TextInput.value props.role
                , TextInput.onInput props.onRole
                , TextInput.settings props.settings
                ]
            ]
        ]


viewDeleteTenantModal :
    { settings : Settings
    , modal : Modal.State
    , modalMsg : Modal.Msg -> msg
    , reason : String
    , busy : Bool
    , error : Maybe Remote.Problem
    , onDismissError : msg
    , onReason : String -> msg
    , onSubmit : msg
    , onCancel : msg
    }
    -> Overlay.Overlay msg
viewDeleteTenantModal props =
    Modal.view props.modalMsg
        [ Modal.settings props.settings
        , Modal.medium
        , Modal.busy props.busy
        , Modal.onRequestClose props.onCancel
        , Modal.footer
            [ Button.view [ Button.settings props.settings, Button.disabled props.busy, Button.onClick props.onCancel ] (pick props.settings "Cancel" "Avbryt")
            , Button.view [ Button.id "confirm-delete-tenant-btn", Button.danger, Button.loading props.busy, Button.settings props.settings, Button.onClick props.onSubmit ] (pick props.settings "Request deletion" "Be om sletting")
            ]
        ]
        props.modal
        (pick props.settings "Request Tenant Deletion" "Be om sletting av leietaker")
        [ Layout.stack [ Layout.gap 3 ]
            [ Ui.problemAlert props.settings props.error props.onDismissError
            , Alert.view [ Alert.settings props.settings, Alert.tone Warning ]
                (pick props.settings "Deleting a tenant requires a written reason and approval from a second staff owner." "Sletting av en leietaker krever skriftlig begrunnelse og godkjenning av en annen ansatt.")
            , TextInput.view
                [ TextInput.id "delete-reason-input"
                , TextInput.label (pick props.settings "Written reason" "Skriftlig begrunnelse")
                , TextInput.required
                , TextInput.value props.reason
                , TextInput.onInput props.onReason
                , TextInput.settings props.settings
                ]
            ]
        ]
