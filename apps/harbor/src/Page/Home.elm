module Page.Home exposing (view)

{-| "My work" and "Reports": the record counts of the workspace and the next step per role.
-}

import Api.Records exposing (Workspace)
import Context exposing (Context)
import Copy
import Copy.Shell as Shell
import Dict
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Route exposing (Route)
import Ui


{-| `kind` is "work" or "reports".
-}
view : Context -> { refresh : msg } -> Route -> Remote Workspace -> Html msg
view ctx config route workspace =
    let
        settings =
            ctx.settings

        locale =
            ctx.locale

        actor =
            ctx.user.actor

        kind =
            Route.kind route

        href k record =
            Link.internal (Route.href (Route.forRecord actor.org k record))
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title
                (if kind == "reports" then
                    Copy.kind locale "reports"

                 else
                    Shell.welcome locale actor.name
                )
            , PageHeader.subtitle
                (if kind == "reports" then
                    "Current authorized record counts. Open a metric to inspect the records in its scope."

                 else
                    "Your commitments, decisions and next steps — across the whole operation."
                )
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick config.refresh, Button.settings settings ] (Copy.refresh locale) ]
            ]
        , Layout.stack []
            (RemoteView.view [ RemoteView.id "workspace-data", RemoteView.onRetry config.refresh, RemoteView.settings settings ]
                workspace
                (\loaded ->
                    let
                        kinds =
                            if actor.role == "customer" then
                                [ "quotations", "orders", "order-changes", "shipments", "returns" ]

                            else if actor.role == "supplier" then
                                [ "purchases", "documents" ]

                            else
                                [ "requests", "quotations", "orders", "work-items" ]
                    in
                    [ Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
                        (List.map (\k -> Card.view [ Card.accent Theme.Primary ] [ Stat.view [ Stat.label (Copy.kind locale k), Stat.int (Dict.get k loaded.counts |> Maybe.withDefault 0), Stat.icon (Ui.kindIcon k), Stat.caption "Authorized records · current snapshot", Stat.settings settings ], Link.view [ Link.settings settings ] (href k "") (Copy.open locale) ]) kinds)
                    , if kind == "reports" then
                        Card.view [ Card.title "Record counts by operational area", Card.subtitle ("Snapshot: " ++ loaded.snapshot) ]
                            [ DescriptionList.view [ DescriptionList.columns 3, DescriptionList.settings settings ] (Dict.toList loaded.counts |> List.map (\( k, count ) -> DescriptionList.html (Copy.kind locale k) (Link.view [ Link.settings settings ] (href k "") (String.fromInt count)))) ]

                      else
                        Layout.grid [ Layout.minColumn 300, Layout.gap 6 ]
                            [ if List.member actor.role [ "customer", "supplier" ] then
                                Card.view [ Card.title "Your shared records", Card.subtitle "Only explicitly shared work appears in this portal." ]
                                    [ Text.paragraph "Review the terms and progress visible to your organization. Internal planning, competing offers and supplier costs are kept in the staff workspace." ]

                              else
                                Card.view [ Card.title "The twelve-location commitment", Card.subtitle "Beacon Offices · REQ-1042", Card.accent Theme.Info ]
                                    [ Text.paragraph "120 Dock Pro kits. Twelve delivery sites. NOK 228,000 after the agreed 5% discount. Opening stock covers 80 units; procurement must bridge the remaining 40."
                                    , Text.paragraph "Start by confirming the missing contact at location 12. Prepare an offer as Morgan, approve as Noor, then accept as Riley."
                                    , Button.view [ Button.primary, Button.settings settings, Button.href (href "requests" (actor.org ++ "-request-beacon")) ] "Open customer request"
                                    ]
                            , Card.view [ Card.title (Copy.nextAction locale), Card.subtitle "The right decision, with the right authority." ]
                                [ Text.paragraph (roleBrief actor.role)
                                , Link.view [ Link.icon Icon.arrowRight, Link.settings settings ] (href (roleWork actor.role) "") (Copy.kind locale (roleWork actor.role))
                                , Layout.divider
                                , Text.caption "Changes persist across restarts. Polling refreshes active records every five seconds. Unsaved form values stay in your editor."
                                ]
                            ]
                    ]
                )
            )
        ]


roleWork : String -> String
roleWork role =
    case role of
        "commercial" ->
            "quotations"

        "customer" ->
            "quotations"

        "procurement" ->
            "orders"

        "supplier" ->
            "purchases"

        "warehouse" ->
            "purchases"

        "planner" ->
            "work-items"

        "quality" ->
            "incidents"

        "finance" ->
            "invoices"

        "manager" ->
            "purchases"

        "admin" ->
            "connectors"

        _ ->
            "requests"


roleBrief : String -> String
roleBrief role =
    case role of
        "sales" ->
            "Clarify requirements, prepare quotations and share independently approved offers."

        "commercial" ->
            "Review the exact commercial terms. Changes after review need a new decision."

        "customer" ->
            "Review shared offers, accept your company's terms and follow delivery progress."

        "procurement" ->
            "Resolve order shortages, request independent purchase approval and place approved purchases."

        "warehouse" ->
            "Receive goods, isolate damage, allocate eligible stock and record delivery evidence."

        "finance" ->
            "Match invoices to accepted terms and physical evidence before recording settlement."

        _ ->
            "Open the work for your role. Every action is validated against current permissions and record revisions."
