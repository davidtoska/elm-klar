module Ui exposing (kindIcon, navigation, notice, organisationName, shellActions, statusTone)

{-| View helpers several pages share: the navigation, kind icons, status tones and the
notice banner.
-}

import Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.SideNav as SideNav
import Klar.Theme as Theme
import Route


{-| The side navigation for a role in an organisation.
-}
navigation : Locale -> String -> String -> List (SideNav.Entry String msg)
navigation locale org role =
    let
        item kind =
            SideNav.item Ids.string { key = kind, label = Copy.text locale (Copy.label kind), href = Route.href (Route.Route org kind "") } |> SideNav.withIcon (kindIcon kind)

        section title kinds =
            SideNav.section (Copy.text locale title) (List.map item kinds)
    in
    if role == "customer" then
        [ section "Your workspace" [ "work", "requests", "quotations", "orders", "order-changes", "shipments", "returns", "incidents", "documents" ] ]

    else if role == "supplier" then
        [ section "Your workspace" [ "work", "rfqs", "offers", "purchases", "documents" ] ]

    else
        [ section "My work" [ "work", "notifications", "reports" ]
        , section "Customers and sales" [ "customers", "requests", "quotations", "orders", "order-changes", "invoices", "credits", "payments" ]
        , section "Supply and inventory" [ "products", "suppliers", "rfqs", "offers", "purchases", "receipts", "stock", "transfers", "warehouses" ]
        , section "Delivery and projects" [ "projects", "work-items", "bookings", "shipments", "incidents", "returns" ]
        , section "Knowledge and AI" [ "documents", "ai-runs", "proposals", "workflow-definitions", "workflow-runs" ]
        , section "Administration" [ "imports", "bulk-jobs", "memberships", "connectors", "outbox" ]
        ]


kindIcon : String -> Icon.Icon
kindIcon kind =
    case kind of
        "work" ->
            Icon.dashboard

        "customers" ->
            Icon.users

        "orders" ->
            Icon.shoppingBag

        "stock" ->
            Icon.warehouse

        "shipments" ->
            Icon.truck

        "documents" ->
            Icon.book

        "ai-runs" ->
            Icon.lightbulb

        "proposals" ->
            Icon.gitBranch

        "reports" ->
            Icon.barChart

        "notifications" ->
            Icon.bell

        "invoices" ->
            Icon.receipt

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


{-| Language, density and sign-out in the shell's top bar.
-}
shellActions : Settings -> { toggleLocale : msg, toggleDensity : msg, logout : msg, canLogout : Bool } -> List (Html msg)
shellActions settings config =
    [ Button.view [ Button.ghost, Button.small, Button.onClick config.toggleLocale ]
        (if Locale.toCode (Settings.locale settings) == "en" then
            "Norsk"

         else
            "English"
        )
    , Button.iconOnly [ Button.ghost, Button.small, Button.onClick config.toggleDensity ]
        Icon.rows
        (Copy.text (Settings.locale settings)
            (if Settings.density settings == Theme.Compact then
                "Comfortable"

             else
                "Compact"
            )
        )
    , Button.view [ Button.ghost, Button.small, Button.onClick config.logout, Button.disabled (not config.canLogout) ] (Copy.text (Settings.locale settings) "Sign out")
    ]


{-| The dismissable notice above the page, or nothing.
-}
notice : msg -> Maybe ( Theme.Tone, String ) -> Html msg
notice onDismiss current =
    case current of
        Nothing ->
            Html.text ""

        Just ( tone, message ) ->
            Alert.view [ Alert.tone tone, Alert.onDismiss onDismiss, Alert.polite ] message
