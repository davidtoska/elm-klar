module PlatformApi exposing
    ( AccessOverviewRow
    , AccountRole
    , ApiKeyItem
    , ApprovalItem
    , CreatedApiKey
    , DatabaseStat
    , DemoInfo
    , DemoStaff
    , DemoUser
    , FeatureFlag
    , GroupItem
    , InspectedTenant
    , MeAppAccess
    , PlanItem
    , PlatformAuditItem
    , PlatformOverview
    , PlatformSession
    , StaffMember
    , StaffSession
    , SupportRequestItem
    , TenantBrief
    , TenantDetail
    , TenantPlanUsage
    , TenantUser
    , TotpSetup
    , UserSessionItem
    , accountApproveSupport
    , accountCreateInvitation
    , accountCreateRole
    , accountDenySupport
    , accountGetPlan
    , accountGetPolicy
    , accountListAccessOverview
    , accountListAudit
    , accountListGroups
    , accountListRoles
    , accountListSupport
    , accountListUsers
    , accountRevokeSupport
    , accountUpdatePolicy
    , getDemoInfo
    , getSession
    , meApps
    , meCreateApiKey
    , meListApiKeys
    , meListSessions
    , meRevokeApiKey
    , meRevokeSession
    , meTotpConfirm
    , meTotpSetup
    , signIn
    , signOut
    , staffApprove
    , staffConfirmTotp
    , staffCreateStaff
    , staffCreateSupportRequest
    , staffCreateTenant
    , staffInspectTenant
    , staffListApprovals
    , staffListAudit
    , staffListDatabases
    , staffListFlags
    , staffListPlans
    , staffListStaff
    , staffListSupport
    , staffListTenants
    , staffOverview
    , staffReject
    , staffRequestTenantDelete
    , staffSessionGet
    , staffSignIn
    , staffSignOut
    , staffTransitionTenant
    , staffUpsertFlag
    , switchTenant
    , verifyUserTotp
    )

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Api as Api
import Klar.Remote as Remote
import Klar.Settings exposing (Settings)


type alias DemoUser =
    { email : String
    , name : String
    , password : String
    , tenant : String
    , description : String
    }


type alias DemoStaff =
    { email : String
    , name : String
    , password : String
    , role : String
    , code : String
    }


type alias DemoInfo =
    { enabled : Bool
    , users : List DemoUser
    , staff : List DemoStaff
    }


type alias TenantBrief =
    { id : Int
    , slug : String
    , name : String
    , state : String
    , planKey : String
    }


type alias PlatformSession =
    { userId : Int
    , email : String
    , name : String
    , totpEnabled : Bool
    , activeTenant : Maybe TenantBrief
    , tenants : List TenantBrief
    , isTenantAdmin : Bool
    , secondFactorVerified : Bool
    , secondFactorRequired : Bool
    }


type alias StaffMember =
    { id : Int
    , email : String
    , name : String
    , role : String
    , totpEnabled : Bool
    , active : Bool
    }


type alias StaffSession =
    { staff : StaffMember
    , permissions : List String
    , secondFactorVerified : Bool
    , secondFactorRequired : Bool
    }


type alias UserSessionItem =
    { id : String
    , createdAt : String
    , expiresAt : String
    , lastSeenAt : String
    , address : String
    , current : Bool
    }


type alias ApiKeyItem =
    { id : Int
    , name : String
    , prefix : String
    , scopes : List String
    , revokedAt : String
    , createdAt : String
    }


type alias CreatedApiKey =
    { id : Int
    , name : String
    , prefix : String
    , key : String
    , scopes : List String
    }


type alias MeAppAccess =
    { appName : String
    , roles : List String
    }


type alias TenantUser =
    { id : Int
    , email : String
    , name : String
    , totpEnabled : Bool
    , status : String
    , department : String
    , team : String
    }


type alias AccountRole =
    { id : Int
    , appName : String
    , name : String
    , permissions : List String
    , isAdmin : Bool
    }


type alias GroupItem =
    { id : Int
    , name : String
    , description : String
    }


type alias TenantPlanUsage =
    { planName : String
    , planKey : String
    , usersUsed : Int
    , storageBytes : Int
    }


type alias SupportRequestItem =
    { id : Int
    , staffName : String
    , staffEmail : String
    , tenantId : Int
    , reason : String
    , durationMinutes : Int
    , status : String
    , createdAt : String
    }


type alias PlatformAuditItem =
    { id : Int
    , at : String
    , actorKind : String
    , actorName : String
    , action : String
    , entity : String
    , entityId : String
    , reason : String
    }


type alias AccessOverviewRow =
    { userId : Int
    , email : String
    , name : String
    , appName : String
    , roles : List String
    }


type alias PlatformOverview =
    { activeTenants : Int
    , trialTenants : Int
    , suspendedTenants : Int
    , activeUsers : Int
    , mrrMinor : Int
    , mountedApps : Int
    , pendingApprovals : Int
    , pendingSupport : Int
    }


type alias TenantDetail =
    { id : Int
    , slug : String
    , name : String
    , state : String
    , planKey : String
    , createdAt : String
    }


type alias ApprovalItem =
    { id : Int
    , kind : String
    , targetTenantId : Int
    , targetApp : String
    , reason : String
    , requestedBy : Int
    , status : String
    , createdAt : String
    }


type alias DatabaseStat =
    { appName : String
    , tenantId : Int
    , sizeBytes : Int
    , schemaVersion : Int
    , open : Bool
    }


type alias PlanItem =
    { key : String
    , name : String
    , apps : List String
    , priceMinor : Int
    , currency : String
    }


type alias TotpSetup =
    { secret : String
    , uri : String
    }


type alias InspectedTenant =
    { tenant : TenantDetail
    , supportAccess : Bool
    }


type alias FeatureFlag =
    { appName : String
    , key : String
    , description : String
    , rolloutPct : Int
    , defaultOn : Bool
    }


apiClient : Settings -> Api.Client
apiClient settings =
    Api.defaultClient
        |> Api.withBasePath "/api"
        |> Api.withSettings settings


accountClient : Settings -> Api.Client
accountClient settings =
    Api.defaultClient
        |> Api.withBasePath "/account-api"
        |> Api.withSettings settings


platformClient : Settings -> Api.Client
platformClient settings =
    Api.defaultClient
        |> Api.withBasePath "/platform-api"
        |> Api.withSettings settings


getDemoInfo : Settings -> (Result Remote.Problem DemoInfo -> msg) -> Cmd msg
getDemoInfo settings msg =
    Api.get (apiClient settings) "/demo-info" demoInfoDecoder msg


getSession : Settings -> (Result Remote.Problem PlatformSession -> msg) -> Cmd msg
getSession settings msg =
    Api.get (apiClient settings) "/session" sessionDecoder msg


signIn : Settings -> Api.Key -> String -> String -> (Result Remote.Problem PlatformSession -> msg) -> Cmd msg
signIn settings key email password msg =
    let
        body =
            Encode.object
                [ ( "email", Encode.string email )
                , ( "password", Encode.string password )
                ]
    in
    Api.post (apiClient settings) key "/session" body sessionDecoder msg


signOut : Settings -> Api.Key -> (Result Remote.Problem () -> msg) -> Cmd msg
signOut settings key msg =
    Api.deleteNoContent (apiClient settings) key "/session" msg


verifyUserTotp : Settings -> Api.Key -> String -> (Result Remote.Problem PlatformSession -> msg) -> Cmd msg
verifyUserTotp settings key code msg =
    Api.post (apiClient settings) key "/session/totp" (Encode.object [ ( "code", Encode.string code ) ]) sessionDecoder msg


switchTenant : Settings -> Api.Key -> Int -> (Result Remote.Problem PlatformSession -> msg) -> Cmd msg
switchTenant settings key tenantId msg =
    Api.post (apiClient settings) key "/session/tenant" (Encode.object [ ( "tenantId", Encode.int tenantId ) ]) sessionDecoder msg


meListSessions : Settings -> (Result Remote.Problem (List UserSessionItem) -> msg) -> Cmd msg
meListSessions settings msg =
    Api.get (accountClient settings) "/me/sessions" (itemsDecoder userSessionItemDecoder) msg


meRevokeSession : Settings -> Api.Key -> String -> (Result Remote.Problem () -> msg) -> Cmd msg
meRevokeSession settings key sid msg =
    Api.deleteNoContent (accountClient settings) key ("/me/sessions/" ++ sid) msg


meListApiKeys : Settings -> (Result Remote.Problem (List ApiKeyItem) -> msg) -> Cmd msg
meListApiKeys settings msg =
    Api.get (accountClient settings) "/me/api-keys" (itemsDecoder apiKeyDecoder) msg


meCreateApiKey : Settings -> Api.Key -> String -> String -> (Result Remote.Problem CreatedApiKey -> msg) -> Cmd msg
meCreateApiKey settings key name scopeStr msg =
    let
        scopes =
            scopeStr
                |> String.split ","
                |> List.map String.trim
                |> List.filter (not << String.isEmpty)

        body =
            Encode.object
                [ ( "name", Encode.string name )
                , ( "scopes", Encode.list Encode.string scopes )
                , ( "expiresInDays", Encode.int 90 )
                ]
    in
    Api.post (accountClient settings) key "/me/api-keys" body createdApiKeyDecoder msg


meRevokeApiKey : Settings -> Api.Key -> Int -> (Result Remote.Problem () -> msg) -> Cmd msg
meRevokeApiKey settings key keyId msg =
    Api.deleteNoContent (accountClient settings) key ("/me/api-keys/" ++ String.fromInt keyId) msg


meTotpSetup : Settings -> Api.Key -> (Result Remote.Problem TotpSetup -> msg) -> Cmd msg
meTotpSetup settings key msg =
    Api.post (accountClient settings) key "/me/totp/setup" (Encode.object []) totpSetupDecoder msg


meTotpConfirm : Settings -> Api.Key -> String -> (Result Remote.Problem Bool -> msg) -> Cmd msg
meTotpConfirm settings key code msg =
    Api.post (accountClient settings) key "/me/totp/confirm" (Encode.object [ ( "code", Encode.string code ) ]) (Decode.field "totpEnabled" Decode.bool) msg


meApps : Settings -> (Result Remote.Problem (List MeAppAccess) -> msg) -> Cmd msg
meApps settings msg =
    Api.get (accountClient settings) "/me/apps" (itemsDecoder meAppDecoder) msg


accountListUsers : Settings -> (Result Remote.Problem (List TenantUser) -> msg) -> Cmd msg
accountListUsers settings msg =
    Api.get (accountClient settings) "/users" (itemsDecoder tenantUserDecoder) msg


accountCreateInvitation : Settings -> Api.Key -> String -> List Int -> (Result Remote.Problem String -> msg) -> Cmd msg
accountCreateInvitation settings key email roleIds msg =
    let
        body =
            Encode.object
                [ ( "email", Encode.string email )
                , ( "roleIds", Encode.list Encode.int roleIds )
                ]
    in
    Api.post (accountClient settings) key "/invitations" body (Decode.field "email" Decode.string) msg


accountListRoles : Settings -> (Result Remote.Problem (List AccountRole) -> msg) -> Cmd msg
accountListRoles settings msg =
    Api.get (accountClient settings) "/roles" (itemsDecoder accountRoleDecoder) msg


accountCreateRole : Settings -> Api.Key -> String -> String -> String -> (Result Remote.Problem AccountRole -> msg) -> Cmd msg
accountCreateRole settings key appName roleName permsCsv msg =
    let
        perms =
            permsCsv
                |> String.split ","
                |> List.map String.trim
                |> List.filter (not << String.isEmpty)

        scopes =
            Encode.object (List.map (\p -> ( p, Encode.string "all" )) perms)

        body =
            Encode.object
                [ ( "appName", Encode.string appName )
                , ( "name", Encode.string roleName )
                , ( "permissions", Encode.list Encode.string perms )
                , ( "scopes", scopes )
                , ( "isAdmin", Encode.bool False )
                ]
    in
    Api.post (accountClient settings) key "/roles" body accountRoleDecoder msg


accountListGroups : Settings -> (Result Remote.Problem (List GroupItem) -> msg) -> Cmd msg
accountListGroups settings msg =
    Api.get (accountClient settings) "/groups" (itemsDecoder groupDecoder) msg


accountGetPolicy : Settings -> (Result Remote.Problem { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int } -> msg) -> Cmd msg
accountGetPolicy settings msg =
    Api.get (accountClient settings) "/security-policy" policyDecoder msg


accountUpdatePolicy : Settings -> Api.Key -> { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int } -> (Result Remote.Problem { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int } -> msg) -> Cmd msg
accountUpdatePolicy settings key pol msg =
    let
        body =
            Encode.object
                [ ( "require2FA", Encode.bool pol.require2FA )
                , ( "sessionTTLMinutes", Encode.int pol.sessionTTLMinutes )
                , ( "minPasswordLength", Encode.int pol.minPasswordLength )
                ]
    in
    Api.put (accountClient settings) key "/security-policy" body policyDecoder msg


accountGetPlan : Settings -> (Result Remote.Problem TenantPlanUsage -> msg) -> Cmd msg
accountGetPlan settings msg =
    Api.get (accountClient settings) "/plan" tenantPlanUsageDecoder msg


accountListSupport : Settings -> (Result Remote.Problem (List SupportRequestItem) -> msg) -> Cmd msg
accountListSupport settings msg =
    Api.get (accountClient settings) "/support-requests" (itemsDecoder supportRequestDecoder) msg


accountApproveSupport : Settings -> Api.Key -> Int -> (Result Remote.Problem () -> msg) -> Cmd msg
accountApproveSupport settings key reqId msg =
    Api.post (accountClient settings) key ("/support-requests/" ++ String.fromInt reqId ++ "/approve") (Encode.object []) (Decode.succeed ()) msg


accountDenySupport : Settings -> Api.Key -> Int -> (Result Remote.Problem () -> msg) -> Cmd msg
accountDenySupport settings key reqId msg =
    Api.post (accountClient settings) key ("/support-requests/" ++ String.fromInt reqId ++ "/deny") (Encode.object []) (Decode.succeed ()) msg


accountRevokeSupport : Settings -> Api.Key -> Int -> (Result Remote.Problem () -> msg) -> Cmd msg
accountRevokeSupport settings key reqId msg =
    Api.post (accountClient settings) key ("/support-requests/" ++ String.fromInt reqId ++ "/revoke") (Encode.object []) (Decode.succeed ()) msg


accountListAudit : Settings -> (Result Remote.Problem (List PlatformAuditItem) -> msg) -> Cmd msg
accountListAudit settings msg =
    Api.get (accountClient settings) "/audit" (itemsDecoder auditItemDecoder) msg


accountListAccessOverview : Settings -> (Result Remote.Problem (List AccessOverviewRow) -> msg) -> Cmd msg
accountListAccessOverview settings msg =
    Api.get (accountClient settings) "/access-overview" (itemsDecoder accessOverviewDecoder) msg


staffSessionGet : Settings -> (Result Remote.Problem StaffSession -> msg) -> Cmd msg
staffSessionGet settings msg =
    Api.get (platformClient settings) "/session" staffSessionDecoder msg


staffSignIn : Settings -> Api.Key -> String -> String -> (Result Remote.Problem StaffSession -> msg) -> Cmd msg
staffSignIn settings key email password msg =
    let
        body =
            Encode.object
                [ ( "email", Encode.string email )
                , ( "password", Encode.string password )
                ]
    in
    Api.post (platformClient settings) key "/session" body staffSessionDecoder msg


staffSignOut : Settings -> Api.Key -> (Result Remote.Problem () -> msg) -> Cmd msg
staffSignOut settings key msg =
    Api.deleteNoContent (platformClient settings) key "/session" msg


staffConfirmTotp : Settings -> Api.Key -> String -> (Result Remote.Problem StaffSession -> msg) -> Cmd msg
staffConfirmTotp settings key code msg =
    Api.post (platformClient settings) key "/totp/confirm" (Encode.object [ ( "code", Encode.string code ) ]) staffSessionDecoder msg


staffOverview : Settings -> (Result Remote.Problem PlatformOverview -> msg) -> Cmd msg
staffOverview settings msg =
    Api.get (platformClient settings) "/overview" platformOverviewDecoder msg


staffListTenants : Settings -> (Result Remote.Problem (List TenantDetail) -> msg) -> Cmd msg
staffListTenants settings msg =
    Api.get (platformClient settings) "/tenants" (itemsDecoder tenantDetailDecoder) msg


staffCreateTenant : Settings -> Api.Key -> String -> String -> String -> (Result Remote.Problem TenantDetail -> msg) -> Cmd msg
staffCreateTenant settings key slug name planKey msg =
    let
        body =
            Encode.object
                [ ( "slug", Encode.string slug )
                , ( "name", Encode.string name )
                , ( "planKey", Encode.string planKey )
                , ( "state", Encode.string "active" )
                , ( "apps", Encode.list Encode.string [ "invoices" ] )
                ]
    in
    Api.post (platformClient settings) key "/tenants" body tenantDetailDecoder msg


staffTransitionTenant : Settings -> Api.Key -> Int -> String -> String -> (Result Remote.Problem TenantDetail -> msg) -> Cmd msg
staffTransitionTenant settings key tenantId nextState reason msg =
    let
        body =
            Encode.object
                [ ( "state", Encode.string nextState )
                , ( "reason", Encode.string reason )
                ]
    in
    Api.post (platformClient settings) key ("/tenants/" ++ String.fromInt tenantId ++ "/state") body tenantDetailDecoder msg


staffRequestTenantDelete : Settings -> Api.Key -> Int -> String -> (Result Remote.Problem () -> msg) -> Cmd msg
staffRequestTenantDelete settings key tenantId reason msg =
    Api.post (platformClient settings) key ("/tenants/" ++ String.fromInt tenantId ++ "/delete-request") (Encode.object [ ( "reason", Encode.string reason ) ]) (Decode.succeed ()) msg


staffListApprovals : Settings -> (Result Remote.Problem (List ApprovalItem) -> msg) -> Cmd msg
staffListApprovals settings msg =
    Api.get (platformClient settings) "/approvals" (itemsDecoder approvalDecoder) msg


staffApprove : Settings -> Api.Key -> Int -> (Result Remote.Problem () -> msg) -> Cmd msg
staffApprove settings key approvalId msg =
    Api.post (platformClient settings) key ("/approvals/" ++ String.fromInt approvalId ++ "/approve") (Encode.object []) (Decode.succeed ()) msg


staffReject : Settings -> Api.Key -> Int -> String -> (Result Remote.Problem () -> msg) -> Cmd msg
staffReject settings key approvalId reason msg =
    Api.post (platformClient settings) key ("/approvals/" ++ String.fromInt approvalId ++ "/reject") (Encode.object [ ( "reason", Encode.string reason ) ]) (Decode.succeed ()) msg


staffListDatabases : Settings -> (Result Remote.Problem (List DatabaseStat) -> msg) -> Cmd msg
staffListDatabases settings msg =
    Api.get (platformClient settings) "/databases" (itemsDecoder databaseStatDecoder) msg


staffListPlans : Settings -> (Result Remote.Problem (List PlanItem) -> msg) -> Cmd msg
staffListPlans settings msg =
    Api.get (platformClient settings) "/plans" (itemsDecoder planItemDecoder) msg


staffListFlags : Settings -> (Result Remote.Problem (List FeatureFlag) -> msg) -> Cmd msg
staffListFlags settings msg =
    Api.get (platformClient settings) "/flags" (itemsDecoder featureFlagDecoder) msg


staffUpsertFlag : Settings -> Api.Key -> String -> String -> String -> Int -> Bool -> (Result Remote.Problem FeatureFlag -> msg) -> Cmd msg
staffUpsertFlag settings key appName flagKey desc pct defOn msg =
    let
        body =
            Encode.object
                [ ( "description", Encode.string desc )
                , ( "rolloutPct", Encode.int pct )
                , ( "defaultOn", Encode.bool defOn )
                ]
    in
    Api.put (platformClient settings) key ("/flags/" ++ appName ++ "/" ++ flagKey) body featureFlagDecoder msg


staffInspectTenant : Settings -> Int -> (Result Remote.Problem InspectedTenant -> msg) -> Cmd msg
staffInspectTenant settings tenantId msg =
    Api.get (platformClient settings) ("/support/tenants/" ++ String.fromInt tenantId) inspectedTenantDecoder msg


totpSetupDecoder : Decoder TotpSetup
totpSetupDecoder =
    Decode.map2 TotpSetup
        (Decode.field "secret" Decode.string)
        (Decode.field "uri" Decode.string)


inspectedTenantDecoder : Decoder InspectedTenant
inspectedTenantDecoder =
    Decode.map2 InspectedTenant
        (Decode.field "tenant" tenantDetailDecoder)
        (optBool "supportAccess")


staffListStaff : Settings -> (Result Remote.Problem (List StaffMember) -> msg) -> Cmd msg
staffListStaff settings msg =
    Api.get (platformClient settings) "/staff" (itemsDecoder staffMemberDecoder) msg


staffCreateStaff : Settings -> Api.Key -> String -> String -> String -> String -> (Result Remote.Problem StaffMember -> msg) -> Cmd msg
staffCreateStaff settings key email name password role msg =
    let
        body =
            Encode.object
                [ ( "email", Encode.string email )
                , ( "name", Encode.string name )
                , ( "password", Encode.string password )
                , ( "role", Encode.string role )
                ]
    in
    Api.post (platformClient settings) key "/staff" body staffMemberDecoder msg


staffListSupport : Settings -> (Result Remote.Problem (List SupportRequestItem) -> msg) -> Cmd msg
staffListSupport settings msg =
    Api.get (platformClient settings) "/support/requests" (itemsDecoder supportRequestDecoder) msg


staffCreateSupportRequest : Settings -> Api.Key -> Int -> String -> (Result Remote.Problem () -> msg) -> Cmd msg
staffCreateSupportRequest settings key tenantId reason msg =
    let
        body =
            Encode.object
                [ ( "tenantId", Encode.int tenantId )
                , ( "reason", Encode.string reason )
                , ( "durationMinutes", Encode.int 60 )
                ]
    in
    Api.post (platformClient settings) key "/support/requests" body (Decode.succeed ()) msg


staffListAudit : Settings -> (Result Remote.Problem (List PlatformAuditItem) -> msg) -> Cmd msg
staffListAudit settings msg =
    Api.get (platformClient settings) "/audit" (itemsDecoder auditItemDecoder) msg



-- DECODERS


itemsDecoder : Decoder a -> Decoder (List a)
itemsDecoder item =
    Decode.field "items" (Decode.list item)


optString : String -> Decoder String
optString name =
    Decode.oneOf [ Decode.field name Decode.string, Decode.succeed "" ]


optBool : String -> Decoder Bool
optBool name =
    Decode.oneOf [ Decode.field name Decode.bool, Decode.succeed False ]


optInt : String -> Decoder Int
optInt name =
    Decode.oneOf [ Decode.field name Decode.int, Decode.succeed 0 ]


demoInfoDecoder : Decoder DemoInfo
demoInfoDecoder =
    Decode.map3 DemoInfo
        (optBool "enabled")
        (Decode.oneOf [ Decode.field "users" (Decode.list demoUserDecoder), Decode.succeed [] ])
        (Decode.oneOf [ Decode.field "staff" (Decode.list demoStaffDecoder), Decode.succeed [] ])


demoUserDecoder : Decoder DemoUser
demoUserDecoder =
    Decode.map5 DemoUser
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "password" Decode.string)
        (Decode.field "tenant" Decode.string)
        (optString "description")


demoStaffDecoder : Decoder DemoStaff
demoStaffDecoder =
    Decode.map5 DemoStaff
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "password" Decode.string)
        (Decode.field "role" Decode.string)
        (optString "code")


tenantBriefDecoder : Decoder TenantBrief
tenantBriefDecoder =
    Decode.map5 TenantBrief
        (Decode.field "id" Decode.int)
        (Decode.field "slug" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "state" Decode.string)
        (optString "planKey")


sessionDecoder : Decoder PlatformSession
sessionDecoder =
    Decode.map6
        (\u a t ia v req ->
            { userId = u.id
            , email = u.email
            , name = u.name
            , totpEnabled = u.totpEnabled
            , activeTenant = a
            , tenants = t
            , isTenantAdmin = ia
            , secondFactorVerified = v
            , secondFactorRequired = req
            }
        )
        (Decode.field "user"
            (Decode.map4
                (\id email name totp -> { id = id, email = email, name = name, totpEnabled = totp })
                (Decode.field "id" Decode.int)
                (Decode.field "email" Decode.string)
                (Decode.field "name" Decode.string)
                (optBool "totpEnabled")
            )
        )
        (Decode.oneOf [ Decode.field "activeTenant" (Decode.nullable tenantBriefDecoder), Decode.succeed Nothing ])
        (Decode.oneOf [ Decode.field "tenants" (Decode.list tenantBriefDecoder), Decode.succeed [] ])
        (optBool "isTenantAdmin")
        (optBool "secondFactorVerified")
        (optBool "secondFactorRequired")


staffMemberDecoder : Decoder StaffMember
staffMemberDecoder =
    Decode.map6 StaffMember
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (optString "role")
        (optBool "totpEnabled")
        (optBool "active")


staffSessionDecoder : Decoder StaffSession
staffSessionDecoder =
    Decode.map4 StaffSession
        (Decode.field "staff" staffMemberDecoder)
        (Decode.oneOf [ Decode.field "permissions" (Decode.list Decode.string), Decode.succeed [] ])
        (optBool "secondFactorVerified")
        (optBool "secondFactorRequired")


userSessionItemDecoder : Decoder UserSessionItem
userSessionItemDecoder =
    Decode.map6 UserSessionItem
        (Decode.field "id" Decode.string)
        (Decode.field "createdAt" Decode.string)
        (Decode.field "expiresAt" Decode.string)
        (optString "lastSeenAt")
        (optString "address")
        (optBool "current")


apiKeyDecoder : Decoder ApiKeyItem
apiKeyDecoder =
    Decode.map6 ApiKeyItem
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "prefix" Decode.string)
        (Decode.oneOf [ Decode.field "scopes" (Decode.list Decode.string), Decode.succeed [] ])
        (optString "revokedAt")
        (optString "createdAt")


createdApiKeyDecoder : Decoder CreatedApiKey
createdApiKeyDecoder =
    Decode.map5 CreatedApiKey
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (Decode.field "prefix" Decode.string)
        (Decode.field "key" Decode.string)
        (Decode.oneOf [ Decode.field "scopes" (Decode.list Decode.string), Decode.succeed [] ])


meAppDecoder : Decoder MeAppAccess
meAppDecoder =
    Decode.map2 MeAppAccess
        (Decode.field "appName" Decode.string)
        (Decode.oneOf [ Decode.field "roles" (Decode.list Decode.string), Decode.succeed [] ])


tenantUserDecoder : Decoder TenantUser
tenantUserDecoder =
    Decode.map7 TenantUser
        (Decode.field "id" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (optBool "totpEnabled")
        (optString "status")
        (optString "department")
        (optString "team")


accountRoleDecoder : Decoder AccountRole
accountRoleDecoder =
    Decode.map5 AccountRole
        (Decode.field "id" Decode.int)
        (Decode.field "appName" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.oneOf [ Decode.field "permissions" (Decode.list Decode.string), Decode.succeed [] ])
        (optBool "isAdmin")


groupDecoder : Decoder GroupItem
groupDecoder =
    Decode.map3 GroupItem
        (Decode.field "id" Decode.int)
        (Decode.field "name" Decode.string)
        (optString "description")


policyDecoder : Decoder { require2FA : Bool, sessionTTLMinutes : Int, minPasswordLength : Int }
policyDecoder =
    Decode.map3
        (\req ttl minLen -> { require2FA = req, sessionTTLMinutes = ttl, minPasswordLength = minLen })
        (optBool "require2FA")
        (optInt "sessionTTLMinutes")
        (optInt "minPasswordLength")


tenantPlanUsageDecoder : Decoder TenantPlanUsage
tenantPlanUsageDecoder =
    Decode.map4 TenantPlanUsage
        (Decode.oneOf [ Decode.at [ "plan", "name" ] Decode.string, Decode.succeed "Standard" ])
        (Decode.oneOf [ Decode.at [ "plan", "key" ] Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.at [ "usage", "users" ] Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.at [ "usage", "storageBytes" ] Decode.int, Decode.succeed 0 ])


supportRequestDecoder : Decoder SupportRequestItem
supportRequestDecoder =
    Decode.map8 SupportRequestItem
        (Decode.field "id" Decode.int)
        (optString "staffName")
        (optString "staffEmail")
        (optInt "tenantId")
        (optString "reason")
        (optInt "durationMinutes")
        (optString "status")
        (optString "createdAt")


auditItemDecoder : Decoder PlatformAuditItem
auditItemDecoder =
    Decode.map8 PlatformAuditItem
        (Decode.field "id" Decode.int)
        (optString "at")
        (optString "actorKind")
        (optString "actorName")
        (optString "action")
        (optString "entity")
        (optString "entityId")
        (optString "reason")


accessOverviewDecoder : Decoder AccessOverviewRow
accessOverviewDecoder =
    Decode.map5 AccessOverviewRow
        (Decode.field "userId" Decode.int)
        (Decode.field "email" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "appName" Decode.string)
        (Decode.oneOf [ Decode.field "roles" (Decode.list Decode.string), Decode.succeed [] ])


platformOverviewDecoder : Decoder PlatformOverview
platformOverviewDecoder =
    Decode.map8 PlatformOverview
        (Decode.oneOf [ Decode.at [ "tenantsByState", "active" ] Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.at [ "tenantsByState", "trial" ] Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.at [ "tenantsByState", "suspended" ] Decode.int, Decode.succeed 0 ])
        (optInt "activeUsers")
        (optInt "mrrMinor")
        (optInt "mountedApps")
        (optInt "pendingApprovals")
        (optInt "pendingSupport")


tenantDetailDecoder : Decoder TenantDetail
tenantDetailDecoder =
    Decode.map6 TenantDetail
        (Decode.field "id" Decode.int)
        (Decode.field "slug" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.field "state" Decode.string)
        (optString "planKey")
        (optString "createdAt")


approvalDecoder : Decoder ApprovalItem
approvalDecoder =
    Decode.map8 ApprovalItem
        (Decode.field "id" Decode.int)
        (Decode.field "kind" Decode.string)
        (Decode.field "targetTenantId" Decode.int)
        (optString "targetApp")
        (optString "reason")
        (Decode.field "requestedBy" Decode.int)
        (Decode.field "status" Decode.string)
        (optString "createdAt")


databaseStatDecoder : Decoder DatabaseStat
databaseStatDecoder =
    Decode.map5 DatabaseStat
        (Decode.field "appName" Decode.string)
        (Decode.field "tenantId" Decode.int)
        (optInt "sizeBytes")
        (optInt "schemaVersion")
        (optBool "open")


planItemDecoder : Decoder PlanItem
planItemDecoder =
    Decode.map5 PlanItem
        (Decode.field "key" Decode.string)
        (Decode.field "name" Decode.string)
        (Decode.oneOf [ Decode.field "apps" (Decode.list Decode.string), Decode.succeed [] ])
        (optInt "priceMinor")
        (optString "currency")


featureFlagDecoder : Decoder FeatureFlag
featureFlagDecoder =
    Decode.map5 FeatureFlag
        (Decode.field "appName" Decode.string)
        (Decode.field "key" Decode.string)
        (optString "description")
        (optInt "rolloutPct")
        (optBool "defaultOn")
