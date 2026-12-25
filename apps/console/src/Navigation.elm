module Navigation exposing (current, entries, tenantPages)

{-| The side navigation: only screens that are built, and only those the person may open.
Staff see the platform (dashboard, tenants) and, on a page of one organisation, that organisation's
pages under its name; a member sees the own organisation. Everyone has the settings.
-}

import Api.Session exposing (Session)
import Context
import Copy
import Copy.Reports as ReportTexts
import Klar.Icon as Icon
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Route exposing (Route)


{-| The entry a route belongs to. The pages of one tenant have their own entries, for staff too.
-}
current : Route -> Route
current route =
    case route of
        Route.TenantNew ->
            Route.Tenants

        Route.TenantEdit id ->
            Route.Tenant id

        Route.TenantMember id _ ->
            Route.TenantMembers id

        Route.TenantInviteNew id ->
            Route.TenantInvitations id

        Route.TenantApiKeyNew id ->
            Route.TenantApiKeys id

        Route.TenantRole id _ ->
            Route.TenantRoles id

        Route.TenantSso id ->
            Route.TenantSecurity id

        Route.TenantEndpoint id _ ->
            Route.TenantWebhooks id

        Route.TenantDelivery id _ ->
            Route.TenantWebhooks id

        Route.TenantInvoice id _ ->
            Route.TenantBilling id

        Route.Delivery _ ->
            Route.Deliveries

        Route.Invoice _ ->
            Route.Invoices

        Route.Flag _ ->
            Route.Flags

        Route.PlanEdit _ ->
            Route.Plans

        _ ->
            route


{-| The pages of one organisation that these permissions open, in the order of the navigation: the
side navigation and the command palette show the same ones.
-}
tenantPages : (String -> Bool) -> Int -> List ( Route, Icon.Icon )
tenantPages allowed id =
    [ ( allowed "org.read", ( Route.Tenant id, Icon.building ) )
    , ( allowed "member.read", ( Route.TenantMembers id, Icon.users ) )
    , ( allowed "member.read", ( Route.TenantInvitations id, Icon.mail ) )
    , ( allowed "apikey.read", ( Route.TenantApiKeys id, Icon.key ) )
    , ( allowed "apikey.read", ( Route.TenantApiRequests id, Icon.activity ) )
    , ( allowed "webhook.read", ( Route.TenantWebhooks id, Icon.send ) )
    , ( allowed "usage.read", ( Route.TenantUsage id, Icon.barChart ) )
    , ( allowed "billing.read", ( Route.TenantBilling id, Icon.creditCard ) )
    , ( allowed "entitlement.read", ( Route.TenantFeatures id, Icon.flag ) )
    , ( allowed "role.read", ( Route.TenantRoles id, Icon.shield ) )
    , ( allowed "security.read", ( Route.TenantSupport id, Icon.lock ) )
    , ( allowed "security.read", ( Route.TenantSecurity id, Icon.shield ) )
    , ( allowed "org.audit", ( Route.TenantAudit id, Icon.history ) )
    , ( allowed "org.audit", ( Route.TenantOutbox id, Icon.mail ) )
    ]
        |> List.filter Tuple.first
        |> List.map Tuple.second


entries : Settings -> Maybe Context.Place -> Maybe Session -> List (SideNav.Entry Route msg)
entries settings place maybeSession =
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
                            (case place of
                                Just tenant ->
                                    section
                                        (if String.isEmpty tenant.name then
                                            Copy.navOrganisation locale

                                         else
                                            tenant.name
                                        )
                                        (List.map (\( route, icon ) -> item route icon) (tenantPages (\p -> List.member p session.tenantPermissions) tenant.id)
                                            ++ (if allowed "tenant.read" session then
                                                    [ item (Route.TenantNotes tenant.id) Icon.fileText ]

                                                else
                                                    []
                                               )
                                        )

                                Nothing ->
                                    []
                            )
                                ++ section (Copy.navPlatform locale)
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
                                    :: List.map (\( route, icon ) -> item route icon) (tenantPages (\p -> allowed p session) tenantId)
                                    ++ [ item Route.Plans Icon.creditCard ]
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
