module Route exposing (Route(..), fromUrl, key, toHref)

import Url exposing (Url)


type Route
    = Invoices
    | InvoiceDetail Int
    | Me
    | AccountUsers
    | AccountRoles
    | AccountSecurity
    | AccountSupport
    | AccountAudit
    | PlatformOverview
    | PlatformTenants
    | PlatformApprovals
    | PlatformDatabases
    | PlatformPlans
    | PlatformStaff
    | PlatformAudit


fromUrl : Url -> Route
fromUrl url =
    let
        raw =
            url.fragment
                |> Maybe.withDefault ""
                |> String.split "?"
                |> List.head
                |> Maybe.withDefault ""

        parts =
            raw
                |> String.split "/"
                |> List.filter (not << String.isEmpty)
    in
    case parts of
        [] ->
            Invoices

        [ "invoices" ] ->
            Invoices

        [ "invoices", idStr ] ->
            case String.toInt idStr of
                Just n ->
                    InvoiceDetail n

                Nothing ->
                    Invoices

        [ "me" ] ->
            Me

        [ "account", "users" ] ->
            AccountUsers

        [ "account", "roles" ] ->
            AccountRoles

        [ "account", "security" ] ->
            AccountSecurity

        [ "account", "support" ] ->
            AccountSupport

        [ "account", "audit" ] ->
            AccountAudit

        [ "platform" ] ->
            PlatformOverview

        [ "platform", "overview" ] ->
            PlatformOverview

        [ "platform", "tenants" ] ->
            PlatformTenants

        [ "platform", "approvals" ] ->
            PlatformApprovals

        [ "platform", "databases" ] ->
            PlatformDatabases

        [ "platform", "plans" ] ->
            PlatformPlans

        [ "platform", "staff" ] ->
            PlatformStaff

        [ "platform", "audit" ] ->
            PlatformAudit

        _ ->
            Invoices


toHref : Route -> String
toHref route =
    case route of
        Invoices ->
            "#/invoices"

        InvoiceDetail n ->
            "#/invoices/" ++ String.fromInt n

        Me ->
            "#/me"

        AccountUsers ->
            "#/account/users"

        AccountRoles ->
            "#/account/roles"

        AccountSecurity ->
            "#/account/security"

        AccountSupport ->
            "#/account/support"

        AccountAudit ->
            "#/account/audit"

        PlatformOverview ->
            "#/platform"

        PlatformTenants ->
            "#/platform/tenants"

        PlatformApprovals ->
            "#/platform/approvals"

        PlatformDatabases ->
            "#/platform/databases"

        PlatformPlans ->
            "#/platform/plans"

        PlatformStaff ->
            "#/platform/staff"

        PlatformAudit ->
            "#/platform/audit"


key : Route -> String
key route =
    case route of
        Invoices ->
            "invoices"

        InvoiceDetail _ ->
            "invoices"

        Me ->
            "me"

        AccountUsers ->
            "account-users"

        AccountRoles ->
            "account-roles"

        AccountSecurity ->
            "account-security"

        AccountSupport ->
            "account-support"

        AccountAudit ->
            "account-audit"

        PlatformOverview ->
            "platform-overview"

        PlatformTenants ->
            "platform-tenants"

        PlatformApprovals ->
            "platform-approvals"

        PlatformDatabases ->
            "platform-databases"

        PlatformPlans ->
            "platform-plans"

        PlatformStaff ->
            "platform-staff"

        PlatformAudit ->
            "platform-audit"
