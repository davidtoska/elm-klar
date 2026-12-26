module Ui exposing (kindIcon, navigation, notice, organisationName, places, shellActions, statusTone, userMenu)

{-| View helpers several pages share: the navigation, the account menu, kind icons, status
tones and the notice banner.
-}

import Api exposing (DemoUser)
import Context exposing (Context)
import Copy
import Copy.Admin
import Copy.Shell as Shell
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Link as Link
import Klar.Menu as Menu
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Theme as Theme
import Route exposing (Route)


{-| The side navigation: the areas of `places` with an icon and an address for each page.
-}
navigation : Context -> List (SideNav.Entry String msg)
navigation ctx =
    let
        item kind =
            SideNav.item Ids.string { key = kind, label = Copy.kind ctx.locale kind, href = Route.href (Route.forKind ctx.user.actor.org kind) } |> SideNav.withIcon (kindIcon kind)
    in
    List.map (\( name, kinds ) -> SideNav.section (Copy.area ctx.locale name) (List.map item kinds)) (places ctx)


{-| The pages of the person in six areas, built from what the session lets the person read: a page
whose route needs a permission the person lacks is not there, and neither is an area with no page.
The navigation and the command palette both show these.
-}
places : Context -> List ( String, List String )
places ctx =
    let
        allowed kind =
            case Route.permission (Route.forKind ctx.user.actor.org kind) of
                Nothing ->
                    True

                Just permission ->
                    ctx.can permission

        section name kinds =
            case List.filter allowed kinds of
                [] ->
                    []

                visible ->
                    [ ( name, visible ) ]
    in
    if ctx.user.actor.role == "customer" then
        section "yours" [ "portal", "requests", "invoices", "returns", "documents" ]

    else if ctx.user.actor.role == "supplier" then
        section "yours" [ "home", "rfqs", "offers", "purchases", "documents" ]

    else
        List.concat
            [ section "work"
                ("home"
                    :: (if List.member ctx.user.actor.role [ "auditor", "admin" ] then
                            []

                        else
                            [ "work" ]
                       )
                    ++ [ "notifications", "report-sales", "report-delivery" ]
                    ++ (if ctx.can "finance.read" then
                            [ "report-receivables" ]

                        else
                            []
                       )
                )
            , section "sales" [ "customers", "requests", "quotations", "orders", "order-changes", "invoices", "matching", "credits", "payments" ]
            , section "supply" [ "products", "price-lists", "imports", "suppliers", "rfqs", "offers", "replenishment", "purchases", "receiving", "receipts", "stock", "movements", "transfers", "counts", "warehouses" ]
            , section "delivery" [ "projects", "work-items", "schedule", "bookings", "shipments", "delivery-board", "incidents", "returns" ]
            , section "knowledge" [ "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs" ]
            , section "admin" [ "bulk-jobs", "memberships", "policies", "audit", "connectors", "outbox" ]
            ]


kindIcon : String -> Icon.Icon
kindIcon kind =
    case kind of
        "home" ->
            Icon.dashboard

        "work" ->
            Icon.inbox

        "portal" ->
            Icon.shoppingBag

        "audit" ->
            Icon.history

        "memberships" ->
            Icon.users

        "customers" ->
            Icon.users

        "orders" ->
            Icon.shoppingBag

        "stock" ->
            Icon.warehouse

        "replenishment" ->
            Icon.shoppingCart

        "receiving" ->
            Icon.truck

        "movements" ->
            Icon.history

        "shipments" ->
            Icon.truck

        "policies" ->
            Icon.shieldCheck

        "schedule" ->
            Icon.calendar

        "delivery-board" ->
            Icon.truck

        "documents" ->
            Icon.book

        "ai-runs" ->
            Icon.lightbulb

        "proposals" ->
            Icon.gitBranch

        "report-sales" ->
            Icon.barChart

        "report-delivery" ->
            Icon.barChart

        "report-receivables" ->
            Icon.barChart

        "notifications" ->
            Icon.bell

        "price-lists" ->
            Icon.tag

        "counts" ->
            Icon.clipboardCheck

        "invoices" ->
            Icon.receipt

        "matching" ->
            Icon.listTree

        "work-items" ->
            Icon.clipboardCheck

        "bookings" ->
            Icon.calendar

        "connectors" ->
            Icon.link

        _ ->
            Icon.folder


statusTone : String -> Theme.Tone
statusTone status =
    if List.member status [ "accepted", "approved", "fulfilled", "delivered", "settled", "done", "resolved", "available", "applied", "succeeded", "posted", "committed", "awarded", "published" ] then
        Theme.Success

    else if List.member status [ "declined", "replaced", "closed", "credited", "withdrawn" ] then
        Theme.Neutral

    else if List.member status [ "quarantined", "rejected", "disputed", "failed", "delivery failed", "delayed", "cancelled" ] then
        Theme.Danger

    else if List.member status [ "in review", "awaiting approval", "awaiting input", "blocked", "prepared", "waiting", "counted" ] then
        Theme.Warning

    else
        Theme.Info


organisationName : { a | org : String } -> String
organisationName actor =
    if actor.org == "harbor" then
        "Harbor Supply"

    else
        "Cove Equipment"


{-| The other language and sign-out in the shell's top bar (density and mode are on the
settings page).
-}
shellActions : Settings -> msg -> List (Html msg)
shellActions settings toggleLocale =
    [ Button.view [ Button.ghost, Button.small, Button.onClick toggleLocale, Button.settings settings ] (Copy.languageToggle (Settings.locale settings)) ]


{-| The account menu: the settings page, and with `--demo` "Switch demo user" listing the
demo users of the organisation (the person's own entry is checked). Without `canLogout` nobody can sign out or
switch: what is typed would be lost.
-}
userMenu : Context -> (Menu.Msg -> msg) -> Menu.State -> { switchTo : DemoUser -> msg, users : List DemoUser, logout : msg, canLogout : Bool } -> Html msg
userMenu ctx toMsg state config =
    let
        org =
            ctx.user.actor.org

        whenAllowed item =
            if config.canLogout then
                item

            else
                Menu.disabledItem item

        demoItems =
            if ctx.user.demo && not (List.isEmpty config.users) then
                [ Menu.submenu (Shell.switchDemoUser ctx.locale)
                    (config.users
                        |> List.filter (\user -> user.organisation == org)
                        |> List.map (\user -> Menu.checkItem (user.name ++ " · " ++ Copy.Admin.roleName ctx.locale user.role) (user.email == ctx.user.email) (config.switchTo user))
                    )
                    |> whenAllowed
                ]

            else
                []
    in
    Menu.view toMsg
        [ Menu.kebab (Shell.accountMenu ctx.locale)
        , Menu.alignEnd
        , Menu.settings ctx.settings
        , Menu.items
            (Menu.link (Copy.settings ctx.locale) (Link.internal (Route.href (Route org Route.Settings)))
                :: demoItems
                ++ [ Menu.separator
                   , Menu.item (Copy.signOut ctx.locale) config.logout |> whenAllowed
                   ]
            )
        ]
        state


{-| The dismissable notice above the page, or nothing.
-}
notice : Settings -> msg -> Maybe ( Theme.Tone, String ) -> Html msg
notice settings onDismiss current =
    case current of
        Nothing ->
            Html.text ""

        Just ( tone, message ) ->
            Alert.view [ Alert.tone tone, Alert.onDismiss onDismiss, Alert.polite, Alert.settings settings ] message
