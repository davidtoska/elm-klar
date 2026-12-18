module View.Account exposing
    ( AccountProps
    , viewAccountAudit
    , viewAccountRoles
    , viewAccountSecurity
    , viewAccountSupport
    , viewAccountUsers
    , viewCreateApiKeyModal
    , viewInviteUserModal
    , viewMe
    )

import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.ButtonGroup as ButtonGroup
import Klar.Card as Card
import Klar.CopyField as CopyField
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.PinInput as PinInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme exposing (Tone(..))
import PlatformApi exposing (AccessOverviewRow, AccountRole, ApiKeyItem, CreatedApiKey, GroupItem, MeAppAccess, PlatformAuditItem, PlatformSession, SupportRequestItem, TenantPlanUsage, TenantUser, TotpSetup, UserSessionItem)
import Ui exposing (pick)


type alias AccountProps msg =
    { settings : Settings
    , session : PlatformSession
    , meSessions : Remote (List UserSessionItem)
    , meApiKeys : Remote (List ApiKeyItem)
    , meApps : Remote (List MeAppAccess)
    , createdApiKey : Maybe CreatedApiKey
    , copyFieldState : CopyField.State
    , copyFieldMsg : CopyField.Msg -> msg
    , totpSetup : Maybe TotpSetup
    , totpPin : PinInput.State
    , totpPinMsg : PinInput.Msg -> msg
    , totpBusy : Bool
    , onStartTotpSetup : msg
    , onConfirmTotpSetup : msg
    , onCancelTotpSetup : msg
    , users : Remote (List TenantUser)
    , roles : Remote (List AccountRole)
    , groups : Remote (List GroupItem)
    , policy : Remote { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int }
    , policyRequire2FA : Bool
    , policyTTLInput : String
    , policyMinPwInput : String
    , planUsage : Remote TenantPlanUsage
    , supportRequests : Remote (List SupportRequestItem)
    , auditItems : Remote (List PlatformAuditItem)
    , accessOverview : Remote (List AccessOverviewRow)
    , usersTable : Table.State Int
    , rolesTable : Table.State Int
    , sessionsTable : Table.State String
    , keysTable : Table.State Int
    , supportTable : Table.State Int
    , auditTable : Table.State Int
    , overviewTable : Table.State Int
    , tableMsg : String -> Table.Msg -> msg
    , newRoleApp : String
    , newRoleName : String
    , newRolePerms : String
    , onNewRoleApp : String -> msg
    , onNewRoleName : String -> msg
    , onNewRolePerms : String -> msg
    , onCreateRole : msg
    , onOpenNewKey : msg
    , onRevokeKey : Int -> msg
    , onRevokeSession : String -> msg
    , onOpenInvite : msg
    , onPolicyRequire2FA : Bool -> msg
    , onPolicyTTL : String -> msg
    , onPolicyMinPw : String -> msg
    , onSavePolicy : msg
    , onApproveSupport : Int -> msg
    , onDenySupport : Int -> msg
    , onRevokeSupport : Int -> msg
    , onRetry : msg
    , accountError : Maybe Remote.Problem
    , onDismissError : msg
    }


intIds : Ids.Ids Int
intIds =
    Ids.int


strIds : Ids.Ids String
strIds =
    Ids.string


viewMe : AccountProps msg -> Html msg
viewMe props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "My Account" "Min konto")
            , PageHeader.subtitle props.session.email
            ]
        , Ui.problemAlert props.settings props.accountError props.onDismissError
        , Card.view [ Card.title (pick props.settings "Profile & 2FA" "Profil og 2FA"), Card.id "me-profile-card" ]
            [ Layout.stack [ Layout.gap 4 ]
                [ DescriptionList.view [ DescriptionList.settings props.settings, DescriptionList.columns 2 ]
                    [ DescriptionList.text (pick props.settings "Name" "Navn") props.session.name
                    , DescriptionList.text (pick props.settings "Email" "E-post") props.session.email
                    , DescriptionList.html (pick props.settings "Two-factor auth" "Tofaktorautentisering")
                        (Ui.boolBadge props.settings
                            props.session.totpEnabled
                            (pick props.settings "Enabled" "Aktivert")
                            (pick props.settings "Not configured" "Ikke satt opp")
                        )
                    , DescriptionList.text (pick props.settings "Active organization" "Aktiv organisasjon")
                        (props.session.activeTenant |> Maybe.map .name |> Maybe.withDefault "-")
                    ]
                , if props.session.totpEnabled then
                    Html.text ""

                  else
                    case props.totpSetup of
                        Nothing ->
                            Layout.row []
                                [ Button.view
                                    [ Button.id "setup-user-totp-btn"
                                    , Button.small
                                    , Button.loading props.totpBusy
                                    , Button.settings props.settings
                                    , Button.onClick props.onStartTotpSetup
                                    ]
                                    (pick props.settings "Set up 2FA (TOTP)" "Sett opp tofaktorautentisering (TOTP)")
                                ]

                        Just setup ->
                            Layout.stack [ Layout.gap 3 ]
                                [ Alert.view [ Alert.settings props.settings, Alert.tone Info ]
                                    (pick props.settings ("Add this TOTP secret to your authenticator app: " ++ setup.secret) ("Legg til denne TOTP-nøkkelen i autentiseringsappen din: " ++ setup.secret))
                                , PinInput.view props.totpPinMsg
                                    [ PinInput.label (pick props.settings "Enter 6-digit verification code" "Skriv inn 6-sifret bekreftelseskode")
                                    , PinInput.settings props.settings
                                    , PinInput.required
                                    ]
                                    props.totpPin
                                , Layout.row [ Layout.gap 2 ]
                                    [ Button.view
                                        [ Button.id "confirm-me-totp-btn"
                                        , Button.primary
                                        , Button.small
                                        , Button.loading props.totpBusy
                                        , Button.disabled (not (PinInput.isComplete props.totpPin))
                                        , Button.settings props.settings
                                        , Button.onClick props.onConfirmTotpSetup
                                        ]
                                        (pick props.settings "Confirm 2FA" "Bekreft 2FA")
                                    , Button.view
                                        [ Button.small
                                        , Button.settings props.settings
                                        , Button.onClick props.onCancelTotpSetup
                                        ]
                                        (pick props.settings "Cancel" "Avbryt")
                                    ]
                                ]
                ]
            ]
        , case props.createdApiKey of
            Nothing ->
                Html.text ""

            Just created ->
                Card.view [ Card.title (pick props.settings "New API Key Created (Shown Once)" "Ny API-nøkkel opprettet (vises én gang)"), Card.id "created-api-key-card" ]
                    [ Layout.stack [ Layout.gap 3 ]
                        [ Alert.view [ Alert.settings props.settings, Alert.tone Success ]
                            (pick props.settings "Copy and store this secret now. You will not be able to see it again." "Kopier og lagre nøkkelen nå. Den vises ikke igjen.")
                        , CopyField.view props.copyFieldMsg
                            [ CopyField.label (pick props.settings "API key secret" "API-nøkkel")
                            , CopyField.settings props.settings
                            ]
                            created.key
                            props.copyFieldState
                        ]
                    ]
        , Card.view
            [ Card.title (pick props.settings "Personal API Keys" "Personlige API-nøkler")
            , Card.id "me-api-keys-card"
            , Card.actions
                [ Button.view
                    [ Button.id "new-me-apikey-btn"
                    , Button.primary
                    , Button.icon Icon.plus
                    , Button.settings props.settings
                    , Button.onClick props.onOpenNewKey
                    ]
                    (pick props.settings "New API key" "Ny API-nøkkel")
                ]
            ]
            [ Table.view (props.tableMsg "keys")
                [ Table.ariaLabel (pick props.settings "Personal API keys" "Personlige API-nøkler")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .name
                , Table.columns
                    [ Table.text (Table.columnId "name") (pick props.settings "Name" "Navn") .name []
                    , Table.text (Table.columnId "prefix") (pick props.settings "Prefix" "Prefiks") .prefix []
                    , Table.text (Table.columnId "scopes") (pick props.settings "Scopes" "Omfang") (\k -> String.join ", " k.scopes) []
                    , Table.actions (Table.columnId "actions")
                        (pick props.settings "Actions" "Handlinger")
                        (\k ->
                            if String.isEmpty k.revokedAt then
                                [ Button.view
                                    [ Button.small
                                    , Button.danger
                                    , Button.settings props.settings
                                    , Button.onClick (props.onRevokeKey k.id)
                                    ]
                                    (pick props.settings "Revoke" "Tilbakekall")
                                ]

                            else
                                [ Text.muted (pick props.settings "Revoked" "Tilbakekalt") ]
                        )
                        [ Table.unsortable ]
                    ]
                , Table.remote props.meApiKeys
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.keysTable
            ]
        , Card.view [ Card.title (pick props.settings "Active Sessions" "Aktive økter"), Card.id "me-sessions-card" ]
            [ Table.view (props.tableMsg "sessions")
                [ Table.ariaLabel (pick props.settings "Active sessions" "Aktive økter")
                , Table.settings props.settings
                , Table.rowId strIds .id
                , Table.rowLabel .id
                , Table.columns
                    [ Table.text (Table.columnId "id") (pick props.settings "Session" "Økt") .id []
                    , Table.text (Table.columnId "address") (pick props.settings "Address" "Adresse") .address []
                    , Table.text (Table.columnId "lastSeen") (pick props.settings "Last seen" "Sist sett") .lastSeenAt []
                    , Table.actions (Table.columnId "actions")
                        (pick props.settings "Actions" "Handlinger")
                        (\s ->
                            if s.current then
                                [ Text.strong (pick props.settings "Current" "Nåværende") ]

                            else
                                [ Button.view
                                    [ Button.small
                                    , Button.danger
                                    , Button.settings props.settings
                                    , Button.onClick (props.onRevokeSession s.id)
                                    ]
                                    (pick props.settings "End" "Avslutt")
                                ]
                        )
                        [ Table.unsortable ]
                    ]
                , Table.remote props.meSessions
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.sessionsTable
            ]
        ]


viewAccountUsers : AccountProps msg -> Html msg
viewAccountUsers props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Users & Invitations" "Brukere og invitasjoner")
            , PageHeader.subtitle (props.session.activeTenant |> Maybe.map .name |> Maybe.withDefault "")
            , PageHeader.actions
                [ Button.view
                    [ Button.id "invite-user-btn"
                    , Button.primary
                    , Button.icon Icon.userPlus
                    , Button.settings props.settings
                    , Button.onClick props.onOpenInvite
                    ]
                    (pick props.settings "Invite user" "Inviter bruker")
                ]
            ]
        , Ui.problemAlert props.settings props.accountError props.onDismissError
        , Card.view [ Card.id "tenant-users-card" ]
            [ Table.view (props.tableMsg "users")
                [ Table.ariaLabel (pick props.settings "Tenant users" "Leietakerbrukere")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .email
                , Table.columns
                    [ Table.text (Table.columnId "name") (pick props.settings "Name" "Navn") .name []
                    , Table.text (Table.columnId "email") (pick props.settings "Email" "E-post") .email []
                    , Table.text (Table.columnId "dept") (pick props.settings "Department" "Avdeling") .department []
                    , Table.text (Table.columnId "team") (pick props.settings "Team" "Team") .team []
                    , Table.status (Table.columnId "status")
                        (pick props.settings "Status" "Status")
                        (\u ->
                            case String.toLower (String.trim u.status) of
                                "active" ->
                                    ( Success, pick props.settings "Active" "Aktiv" )

                                "invited" ->
                                    ( Info, pick props.settings "Invited" "Invitert" )

                                "inactive" ->
                                    ( Neutral, pick props.settings "Inactive" "Inaktiv" )

                                _ ->
                                    ( Danger, u.status )
                        )
                        []
                    ]
                , Table.remote props.users
                , Table.searchable
                , Table.onRetry props.onRetry
                ]
                props.usersTable
            ]
        ]


viewAccountRoles : AccountProps msg -> Html msg
viewAccountRoles props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Roles & Groups" "Roller og grupper")
            , PageHeader.subtitle (props.session.activeTenant |> Maybe.map .name |> Maybe.withDefault "")
            ]
        , Ui.problemAlert props.settings props.accountError props.onDismissError
        , Card.view [ Card.title (pick props.settings "Create Custom Role" "Opprett egendefinert rolle") ]
            [ Layout.row [ Layout.gap 3, Layout.alignEnd, Layout.wrap ]
                [ TextInput.view
                    [ TextInput.id "role-app-input"
                    , TextInput.label (pick props.settings "App name" "App-navn")
                    , TextInput.value props.newRoleApp
                    , TextInput.onInput props.onNewRoleApp
                    , TextInput.settings props.settings
                    ]
                , TextInput.view
                    [ TextInput.id "role-name-input"
                    , TextInput.label (pick props.settings "Role name" "Rollenavn")
                    , TextInput.value props.newRoleName
                    , TextInput.onInput props.onNewRoleName
                    , TextInput.settings props.settings
                    ]
                , TextInput.view
                    [ TextInput.id "role-perms-input"
                    , TextInput.label (pick props.settings "Permissions (comma-separated)" "Rettigheter (kommaseparert)")
                    , TextInput.value props.newRolePerms
                    , TextInput.onInput props.onNewRolePerms
                    , TextInput.settings props.settings
                    ]
                , Button.view
                    [ Button.id "create-role-btn"
                    , Button.primary
                    , Button.settings props.settings
                    , Button.onClick props.onCreateRole
                    ]
                    (pick props.settings "Create role" "Opprett rolle")
                ]
            ]
        , Card.view [ Card.title (pick props.settings "Roles" "Roller"), Card.id "tenant-roles-card" ]
            [ Table.view (props.tableMsg "roles")
                [ Table.ariaLabel (pick props.settings "Tenant roles" "Leietakerroller")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .name
                , Table.columns
                    [ Table.text (Table.columnId "app") (pick props.settings "App" "App") .appName []
                    , Table.text (Table.columnId "name") (pick props.settings "Role" "Rolle") .name []
                    , Table.text (Table.columnId "perms") (pick props.settings "Permissions" "Rettigheter") (\r -> String.join ", " r.permissions) []
                    , Table.bool (Table.columnId "admin") (pick props.settings "Admin" "Admin") .isAdmin []
                    ]
                , Table.remote props.roles
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.rolesTable
            ]
        ]


viewAccountSecurity : AccountProps msg -> Html msg
viewAccountSecurity props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Security Policy & Plan" "Sikkerhetspolicy og plan")
            , PageHeader.subtitle (props.session.activeTenant |> Maybe.map .name |> Maybe.withDefault "")
            ]
        , Ui.problemAlert props.settings props.accountError props.onDismissError
        , Card.view [ Card.title (pick props.settings "Plan & Usage" "Plan og bruk"), Card.id "tenant-plan-card" ]
            (RemoteView.view
                [ RemoteView.settings props.settings
                , RemoteView.onRetry props.onRetry
                ]
                props.planUsage
                (\pu ->
                    [ Stat.row
                        [ Stat.view
                            [ Stat.label (pick props.settings "Current plan" "Nåværende plan")
                            , Stat.value pu.planName
                            , Stat.caption pu.planKey
                            , Stat.settings props.settings
                            ]
                        , Stat.view
                            [ Stat.label (pick props.settings "Active users" "Aktive brukere")
                            , Stat.int pu.usersUsed
                            , Stat.settings props.settings
                            ]
                        , Stat.view
                            [ Stat.label (pick props.settings "Database storage" "Database-lagring")
                            , Stat.int (pu.storageBytes // 1024)
                            , Stat.unit "KiB"
                            , Stat.settings props.settings
                            ]
                        ]
                    ]
                )
            )
        , Card.view [ Card.title (pick props.settings "Tenant Security Policy" "Sikkerhetspolicy"), Card.id "tenant-policy-card" ]
            (RemoteView.view
                [ RemoteView.settings props.settings
                , RemoteView.onRetry props.onRetry
                , RemoteView.loadingLabel (pick props.settings "Loading security policy" "Laster sikkerhetspolicy")
                ]
                props.policy
                (\_ ->
                    [ Layout.stack [ Layout.gap 4 ]
                        [ Switch.view
                            [ Switch.id "policy-require-2fa"
                            , Switch.label (pick props.settings "Require TOTP two-factor authentication for all members" "Krev tofaktorautentisering (TOTP) for alle medlemmer")
                            , Switch.checked props.policyRequire2FA
                            , Switch.onCheck props.onPolicyRequire2FA
                            , Switch.settings props.settings
                            ]
                        , Layout.row [ Layout.gap 3, Layout.wrap ]
                            [ TextInput.view
                                [ TextInput.id "policy-ttl-input"
                                , TextInput.label (pick props.settings "Session TTL (minutes, 0 = platform default)" "Øktlengde (minutter, 0 = standard)")
                                , TextInput.value props.policyTTLInput
                                , TextInput.onInput props.onPolicyTTL
                                , TextInput.settings props.settings
                                ]
                            , TextInput.view
                                [ TextInput.id "policy-minpw-input"
                                , TextInput.label (pick props.settings "Minimum password length" "Minste passordlengde")
                                , TextInput.value props.policyMinPwInput
                                , TextInput.onInput props.onPolicyMinPw
                                , TextInput.settings props.settings
                                ]
                            ]
                        , Button.view
                            [ Button.id "save-policy-btn"
                            , Button.primary
                            , Button.settings props.settings
                            , Button.onClick props.onSavePolicy
                            ]
                            (pick props.settings "Save security policy" "Lagre sikkerhetspolicy")
                        ]
                    ]
                )
            )
        ]


viewAccountSupport : AccountProps msg -> Html msg
viewAccountSupport props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Support Consent" "Supportsamtykke")
            , PageHeader.subtitle (pick props.settings "Approve or revoke temporary platform staff access to inspect your tenant." "Godkjenn eller trekk tilbake midlertidig plattform-tilgang til din leietaker.")
            ]
        , Ui.problemAlert props.settings props.accountError props.onDismissError
        , Card.view [ Card.id "tenant-support-card" ]
            [ Table.view (props.tableMsg "support")
                [ Table.ariaLabel (pick props.settings "Support access requests" "Supportforespørsler")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .staffName
                , Table.columns
                    [ Table.text (Table.columnId "staff") (pick props.settings "Staff" "Ansatt") .staffName []
                    , Table.text (Table.columnId "reason") (pick props.settings "Reason" "Begrunnelse") .reason []
                    , Table.int (Table.columnId "duration") (pick props.settings "Minutes" "Minutter") .durationMinutes []
                    , Table.custom (Table.columnId "status")
                        (pick props.settings "Status" "Status")
                        (\row -> Ui.approvalStatusBadge props.settings row.status)
                        []
                    , Table.actions (Table.columnId "actions")
                        (pick props.settings "Actions" "Handlinger")
                        (\row ->
                            case String.toLower row.status of
                                "pending" ->
                                    [ ButtonGroup.view []
                                        (pick props.settings "Consent actions" "Samtykkehandlinger")
                                        [ Button.view
                                            [ Button.id ("approve-support-" ++ String.fromInt row.id)
                                            , Button.small
                                            , Button.primary
                                            , Button.settings props.settings
                                            , Button.onClick (props.onApproveSupport row.id)
                                            ]
                                            (pick props.settings "Approve" "Godkjenn")
                                        , Button.view
                                            [ Button.small
                                            , Button.danger
                                            , Button.settings props.settings
                                            , Button.onClick (props.onDenySupport row.id)
                                            ]
                                            (pick props.settings "Deny" "Avslå")
                                        ]
                                    ]

                                "approved" ->
                                    [ Button.view
                                        [ Button.small
                                        , Button.danger
                                        , Button.settings props.settings
                                        , Button.onClick (props.onRevokeSupport row.id)
                                        ]
                                        (pick props.settings "Revoke" "Trekk tilbake")
                                    ]

                                _ ->
                                    []
                        )
                        [ Table.unsortable ]
                    ]
                , Table.remote props.supportRequests
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.supportTable
            ]
        ]


viewAccountAudit : AccountProps msg -> Html msg
viewAccountAudit props =
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (pick props.settings "Audit & Access Overview" "Revisjon og tilgangsoversikt")
            , PageHeader.actions
                [ Link.view
                    [ Link.settings props.settings
                    , Link.icon Icon.download
                    ]
                    (Link.serverFile { url = "/account-api/audit/export", fileName = "tenant-audit.csv" })
                    (pick props.settings "Export audit CSV" "Eksporter revisjons-CSV")
                ]
            ]
        , Ui.problemAlert props.settings props.accountError props.onDismissError
        , Card.view [ Card.title (pick props.settings "Access Overview" "Tilgangsoversikt"), Card.id "tenant-access-overview-card" ]
            [ Table.view (props.tableMsg "overview")
                [ Table.ariaLabel (pick props.settings "Access overview" "Tilgangsoversikt")
                , Table.settings props.settings
                , Table.rowId intIds .userId
                , Table.rowLabel .email
                , Table.columns
                    [ Table.text (Table.columnId "name") (pick props.settings "User" "Bruker") .name []
                    , Table.text (Table.columnId "email") (pick props.settings "Email" "E-post") .email []
                    , Table.text (Table.columnId "app") (pick props.settings "App" "App") .appName []
                    , Table.text (Table.columnId "roles") (pick props.settings "Roles" "Roller") (\r -> String.join ", " r.roles) []
                    ]
                , Table.remote props.accessOverview
                , Table.unpaged
                , Table.onRetry props.onRetry
                ]
                props.overviewTable
            ]
        , Card.view [ Card.title (pick props.settings "Tenant Audit Log" "Leietaker-revisjonslogg"), Card.id "tenant-audit-card" ]
            [ Table.view (props.tableMsg "audit")
                [ Table.ariaLabel (pick props.settings "Tenant audit log" "Leietaker-revisjonslogg")
                , Table.settings props.settings
                , Table.rowId intIds .id
                , Table.rowLabel .action
                , Table.columns
                    [ Table.text (Table.columnId "at") (pick props.settings "At" "Tidspunkt") .at []
                    , Table.text (Table.columnId "actor") (pick props.settings "Actor" "Aktør") .actorName []
                    , Table.text (Table.columnId "action") (pick props.settings "Action" "Handling") .action []
                    , Table.text (Table.columnId "entity") (pick props.settings "Entity" "Entitet") .entity []
                    ]
                , Table.remote props.auditItems
                , Table.searchable
                , Table.onRetry props.onRetry
                ]
                props.auditTable
            ]
        ]


viewCreateApiKeyModal :
    { settings : Settings
    , modal : Modal.State
    , modalMsg : Modal.Msg -> msg
    , name : String
    , scopes : String
    , busy : Bool
    , error : Maybe Remote.Problem
    , onDismissError : msg
    , onName : String -> msg
    , onScopes : String -> msg
    , onSubmit : msg
    , onCancel : msg
    }
    -> Overlay.Overlay msg
viewCreateApiKeyModal props =
    Modal.view props.modalMsg
        [ Modal.settings props.settings
        , Modal.medium
        , Modal.busy props.busy
        , Modal.onRequestClose props.onCancel
        , Modal.footer
            [ Button.view [ Button.settings props.settings, Button.disabled props.busy, Button.onClick props.onCancel ] (pick props.settings "Cancel" "Avbryt")
            , Button.view [ Button.id "save-apikey-btn", Button.primary, Button.loading props.busy, Button.settings props.settings, Button.onClick props.onSubmit ] (pick props.settings "Create key" "Opprett nøkkel")
            ]
        ]
        props.modal
        (pick props.settings "New Personal API Key" "Ny personlig API-nøkkel")
        [ Layout.stack [ Layout.gap 3 ]
            [ Ui.problemAlert props.settings props.error props.onDismissError
            , TextInput.view
                [ TextInput.id "apikey-name-input"
                , TextInput.label (pick props.settings "Key name" "Nøkkelnavn")
                , TextInput.required
                , TextInput.value props.name
                , TextInput.onInput props.onName
                , TextInput.settings props.settings
                ]
            , TextInput.view
                [ TextInput.id "apikey-scopes-input"
                , TextInput.label (pick props.settings "Scopes (e.g. invoice.read)" "Omfang (f.eks. invoice.read)")
                , TextInput.required
                , TextInput.value props.scopes
                , TextInput.onInput props.onScopes
                , TextInput.settings props.settings
                ]
            ]
        ]


viewInviteUserModal :
    { settings : Settings
    , modal : Modal.State
    , modalMsg : Modal.Msg -> msg
    , email : String
    , busy : Bool
    , error : Maybe Remote.Problem
    , onDismissError : msg
    , onEmail : String -> msg
    , onSubmit : msg
    , onCancel : msg
    }
    -> Overlay.Overlay msg
viewInviteUserModal props =
    Modal.view props.modalMsg
        [ Modal.settings props.settings
        , Modal.medium
        , Modal.busy props.busy
        , Modal.onRequestClose props.onCancel
        , Modal.footer
            [ Button.view [ Button.settings props.settings, Button.disabled props.busy, Button.onClick props.onCancel ] (pick props.settings "Cancel" "Avbryt")
            , Button.view [ Button.id "send-invite-btn", Button.primary, Button.loading props.busy, Button.settings props.settings, Button.onClick props.onSubmit ] (pick props.settings "Send invitation" "Send invitasjon")
            ]
        ]
        props.modal
        (pick props.settings "Invite user to tenant" "Inviter bruker")
        [ Layout.stack [ Layout.gap 3 ]
            [ Ui.problemAlert props.settings props.error props.onDismissError
            , TextInput.view
                [ TextInput.id "invite-email-input"
                , TextInput.label (pick props.settings "Email address" "E-postadresse")
                , TextInput.email
                , TextInput.required
                , TextInput.value props.email
                , TextInput.onInput props.onEmail
                , TextInput.settings props.settings
                ]
            ]
        ]
