module Ui exposing (kindIcon, navigation, notice, organisationName, shellActions, statusTone, userMenu)

{-| View helpers several pages share: the navigation, the account menu, kind icons, status
tones and the notice banner.
-}

import Api exposing (DemoUser)
import Context exposing (Context)
import Copy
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


{-| The side navigation in six areas, built from what the session lets the person read: an
entry whose route needs a permission the person lacks is not drawn, and an area with no entry
is not drawn either.
-}
navigation : Context -> List (SideNav.Entry String msg)
navigation ctx =
    let
        org =
            ctx.user.actor.org

        allowed kind =
            case Route.permission (Route.forKind org kind) of
                Nothing ->
                    True

                Just permission ->
                    ctx.can permission

        item kind =
            SideNav.item Ids.string { key = kind, label = Copy.kind ctx.locale kind, href = Route.href (Route.forKind org kind) } |> SideNav.withIcon (kindIcon kind)

        section name kinds =
            case List.filter allowed kinds of
                [] ->
                    []

                visible ->
                    [ SideNav.section (Copy.area ctx.locale name) (List.map item visible) ]
    in
    if ctx.user.actor.role == "customer" then
        section "yours" [ "portal", "requests", "documents" ]

    else if ctx.user.actor.role == "supplier" then
        section "yours" [ "home", "rfqs", "offers", "purchases", "documents" ]

    else
        List.concat
            [ section "work"
                ([ "home", "notifications", "report-sales", "report-delivery" ]
                    ++ (if ctx.can "finance.read" then
                            [ "report-receivables" ]

                        else
                            []
                       )
                )
            , section "sales" [ "customers", "requests", "quotations", "orders", "order-changes", "invoices", "matching", "credits", "payments" ]
            , section "supply" [ "products", "suppliers", "rfqs", "offers", "replenishment", "purchases", "receiving", "receipts", "stock", "movements", "transfers", "warehouses" ]
            , section "delivery" [ "projects", "work-items", "bookings", "shipments", "delivery-board", "incidents", "returns" ]
            , section "knowledge" [ "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs" ]
            , section "admin" [ "imports", "bulk-jobs", "memberships", "connectors", "outbox" ]
            ]


kindIcon : String -> Icon.Icon
kindIcon kind =
    case kind of
        "home" ->
            Icon.dashboard

        "portal" ->
            Icon.shoppingBag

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
    if List.member status [ "accepted", "approved", "fulfilled", "delivered", "settled", "done", "resolved", "available", "applied", "succeeded", "posted", "committed" ] then
        Theme.Success

    else if List.member status [ "quarantined", "rejected", "disputed", "failed", "delivery failed", "delayed", "cancelled" ] then
        Theme.Danger

    else if List.member status [ "in review", "awaiting approval", "awaiting input", "blocked", "prepared", "waiting" ] then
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
shellActions : Settings -> { toggleLocale : msg, logout : msg, canLogout : Bool } -> List (Html msg)
shellActions settings config =
    [ Button.view [ Button.ghost, Button.small, Button.onClick config.toggleLocale, Button.settings settings ] (Copy.languageToggle (Settings.locale settings))
    , Button.view [ Button.ghost, Button.small, Button.onClick config.logout, Button.disabled (not config.canLogout), Button.settings settings ] (Copy.signOut (Settings.locale settings))
    ]


{-| The account menu: the settings page, and with `--demo` "Switch demo user" listing the
demo users of the organisation (the person's own entry is checked).
-}
userMenu : Context -> (Menu.Msg -> msg) -> Menu.State -> { switchTo : DemoUser -> msg, users : List DemoUser } -> Html msg
userMenu ctx toMsg state config =
    let
        org =
            ctx.user.actor.org

        demoItems =
            if ctx.user.demo && not (List.isEmpty config.users) then
                [ Menu.submenu (Shell.switchDemoUser ctx.locale)
                    (config.users
                        |> List.filter (\user -> user.organisation == org)
                        |> List.map (\user -> Menu.checkItem (user.name ++ " · " ++ user.role) (user.email == ctx.user.email) (config.switchTo user))
                    )
                ]

            else
                []
    in
    Menu.view toMsg
        [ Menu.kebab (Shell.accountMenu ctx.locale)
        , Menu.alignEnd
        , Menu.settings ctx.settings
        , Menu.items (Menu.link (Copy.settings ctx.locale) (Link.internal (Route.href (Route org Route.Settings))) :: demoItems)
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
