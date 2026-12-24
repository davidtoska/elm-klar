module Navigation exposing (current, entries)

{-| The side navigation: only screens that are built, and only those the person may open.
Staff see the platform (dashboard, tenants); a member sees the own organisation. Everyone has
the settings.
-}

import Api.Session exposing (Session)
import Copy
import Copy.Reports as ReportTexts
import Klar.Icon as Icon
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Route exposing (Route)


{-| The entry a route belongs to: for staff the pages of one tenant belong to Tenants.
-}
current : Maybe Session -> Route -> Route
current maybeSession route =
    case ( maybeSession, route ) of
        ( Just session, Route.Tenant _ ) ->
            staffOr session Route.Tenants route

        ( Just session, Route.TenantMembers _ ) ->
            staffOr session Route.Tenants route

        ( Just session, Route.TenantInvitations id ) ->
            staffOr session Route.Tenants (Route.TenantInvitations id)

        ( Just session, Route.TenantInviteNew id ) ->
            staffOr session Route.Tenants (Route.TenantInvitations id)

        ( Just session, Route.TenantApiKeys id ) ->
            staffOr session Route.Tenants (Route.TenantApiKeys id)

        ( Just session, Route.TenantApiKeyNew id ) ->
            staffOr session Route.Tenants (Route.TenantApiKeys id)

        ( Just session, Route.TenantFeatures id ) ->
            staffOr session Route.Tenants (Route.TenantFeatures id)

        ( Just session, Route.TenantUsage id ) ->
            staffOr session Route.Tenants (Route.TenantUsage id)

        ( Just session, Route.TenantApiRequests id ) ->
            staffOr session Route.Tenants (Route.TenantApiRequests id)

        ( Just session, Route.TenantWebhooks id ) ->
            staffOr session Route.Tenants (Route.TenantWebhooks id)

        ( Just session, Route.TenantRoles id ) ->
            staffOr session Route.Tenants (Route.TenantRoles id)

        ( Just session, Route.TenantRole id _ ) ->
            staffOr session Route.Tenants (Route.TenantRoles id)

        ( Just session, Route.TenantSupport id ) ->
            staffOr session Route.Tenants (Route.TenantSupport id)

        ( Just session, Route.TenantSecurity id ) ->
            staffOr session Route.Tenants (Route.TenantSecurity id)

        ( Just session, Route.TenantSso id ) ->
            staffOr session Route.Tenants (Route.TenantSecurity id)

        ( Just session, Route.TenantAudit id ) ->
            staffOr session Route.Tenants (Route.TenantAudit id)

        ( Just session, Route.TenantOutbox id ) ->
            staffOr session Route.Tenants (Route.TenantOutbox id)

        ( Just _, Route.TenantNotes id ) ->
            Route.Tenants

        ( Just session, Route.Rollouts ) ->
            staffOr session Route.Flags Route.Rollouts

        ( Just session, Route.TenantEndpoint id _ ) ->
            staffOr session Route.Tenants (Route.TenantWebhooks id)

        ( Just session, Route.TenantDelivery id _ ) ->
            staffOr session Route.Tenants (Route.TenantWebhooks id)

        ( Just _, Route.Delivery _ ) ->
            Route.Deliveries

        ( Just _, Route.Invoice _ ) ->
            Route.Invoices

        ( Just session, Route.TenantInvoice id _ ) ->
            staffOr session Route.Invoices (Route.TenantBilling id)

        ( Just session, Route.TenantBilling id ) ->
            staffOr session Route.Tenants (Route.TenantBilling id)

        ( Just _, Route.Flag _ ) ->
            Route.Flags

        ( Just session, Route.TenantNew ) ->
            staffOr session Route.Tenants route

        ( Just session, Route.TenantMember id _ ) ->
            staffOr session Route.Tenants (Route.TenantMembers id)

        ( Just session, Route.TenantEdit id ) ->
            staffOr session Route.Tenants (Route.Tenant id)

        _ ->
            route


staffOr : Session -> Route -> Route -> Route
staffOr session staffEntry route =
    if session.user.kind == "staff" then
        staffEntry

    else
        route


entries : Settings -> Maybe Session -> List (SideNav.Entry Route msg)
entries settings maybeSession =
    let
        locale =
            Settings.locale settings

        item route icon =
            SideNav.item Route.ids { key = route, label = Route.title locale route, href = Route.href route }
                |> SideNav.withIcon icon

        allowed permission session =
            List.member permission session.permissions

        section label list =
            if List.isEmpty list then
                []

            else
                [ SideNav.section label list ]
    in
    case maybeSession of
        Nothing ->
            []

        Just session ->
            let
                scoped =
                    case ( session.user.kind, session.tenantId ) of
                        ( "staff", _ ) ->
                            section (Copy.navPlatform locale)
                                ((if allowed "report.read" session then
                                    [ item Route.Home Icon.home ]

                                  else
                                    []
                                 )
                                    ++ (if allowed "tenant.read" session then
                                            [ item Route.Tenants Icon.building ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "flag.read" session then
                                            [ item Route.Flags Icon.flag, item Route.Rollouts Icon.layers ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "delivery.read" session then
                                            [ item Route.Deliveries Icon.send, item Route.Events Icon.list ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "invoice.read" session then
                                            [ item Route.Invoices Icon.fileText ]

                                        else
                                            []
                                       )
                                    ++ [ item Route.Plans Icon.creditCard ]
                                    ++ (if allowed "audit.read" session then
                                            [ item Route.Impersonations Icon.eye, item Route.Audit Icon.history ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "delivery.read" session then
                                            [ item Route.Outbox Icon.mail ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "staff.read" session then
                                            [ item Route.Staff Icon.users ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "platform.settings" session then
                                            [ item Route.PlatformSettings Icon.sliders ]

                                        else
                                            []
                                       )
                                )
                                ++ section (ReportTexts.navTitle locale)
                                    (if allowed "report.read" session then
                                        [ item Route.ReportRevenue Icon.barChart, item Route.ReportUsage Icon.activity ]

                                     else
                                        []
                                    )

                        ( _, Just tenantId ) ->
                            section (Copy.navOrganisation locale)
                                (item Route.Home Icon.home
                                    :: item (Route.Tenant tenantId) Icon.building
                                    :: (if allowed "member.read" session then
                                            [ item (Route.TenantMembers tenantId) Icon.users
                                            , item (Route.TenantInvitations tenantId) Icon.mail
                                            ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "apikey.read" session then
                                            [ item (Route.TenantApiKeys tenantId) Icon.key, item (Route.TenantApiRequests tenantId) Icon.activity ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "webhook.read" session then
                                            [ item (Route.TenantWebhooks tenantId) Icon.send ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "usage.read" session then
                                            [ item (Route.TenantUsage tenantId) Icon.barChart, item Route.Plans Icon.creditCard ]

                                        else
                                            [ item Route.Plans Icon.creditCard ]
                                       )
                                    ++ (if allowed "billing.read" session then
                                            [ item (Route.TenantBilling tenantId) Icon.creditCard ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "entitlement.read" session || allowed "flag.read" session then
                                            [ item (Route.TenantFeatures tenantId) Icon.flag ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "role.read" session then
                                            [ item (Route.TenantRoles tenantId) Icon.shield ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "security.read" session then
                                            [ item (Route.TenantSupport tenantId) Icon.lock, item (Route.TenantSecurity tenantId) Icon.shield ]

                                        else
                                            []
                                       )
                                    ++ (if allowed "org.audit" session then
                                            [ item (Route.TenantAudit tenantId) Icon.history, item (Route.TenantOutbox tenantId) Icon.mail ]

                                        else
                                            []
                                       )
                                )

                        _ ->
                            []
            in
            scoped
                ++ section (Copy.navSettings locale)
                    ((if session.impersonation == Nothing then
                        [ item Route.Profile Icon.user ]

                      else
                        []
                     )
                        ++ [ item Route.Appearance Icon.settings ]
                    )
