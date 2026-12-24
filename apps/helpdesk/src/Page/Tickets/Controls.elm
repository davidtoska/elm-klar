module Page.Tickets.Controls exposing (exportLink, mergeTwo, rowMenu, shareControl)

{-| Small controls of the ticket list: the share button of a saved view, the row menu and
the export link.
-}

import Api.Tickets exposing (Ticket)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.SavedViews as SavedViews
import Page.Tickets.Fields as Fields
import Route


shareControl : Context -> (String -> Bool -> msg) -> Maybe SavedViews.SavedView -> List (Html msg)
shareControl context onShare active =
    let
        l =
            Context.locale context
    in
    case active of
        Just v ->
            case ( v.key, v.isLocked, context.can "view.share" ) of
                ( Just key, False, True ) ->
                    [ Button.view
                        [ Button.secondary
                        , Button.small
                        , Button.id "share-view"
                        , Button.onClick (onShare key (not v.isShared))
                        , Button.settings context.settings
                        ]
                        (if v.isShared then
                            Copy.p l "Slutt å dele visningen" "Stop sharing this view"

                         else
                            Copy.p l "Del visningen med teamet" "Share this view with the team"
                        )
                    ]

                _ ->
                    []

        Nothing ->
            []


{-| S31: with exactly two tickets selected, a "Merge" link: the newer into the older one.
-}
mergeTwo : Context -> List Int -> List (Html msg)
mergeTwo context selected =
    case List.sort selected of
        [ older, newer ] ->
            if context.can "ticket.merge" then
                [ Link.view [ Link.id "bulk-merge", Link.settings context.settings ]
                    (Link.internal (Route.href (Route.TicketMerge newer (Just older))))
                    (Copy.p (Context.locale context) "Slå sammen" "Merge")
                ]

            else
                []

        _ ->
            []


rowMenu : Locale -> Ticket -> List (Menu.Item msg)
rowMenu l t =
    [ Menu.link (Copy.p l "Åpne saken" "Open ticket") (Link.internal (Route.href (Route.Ticket t.id)))
    , Menu.link (Copy.p l "Åpne kunden" "Open customer") (Link.internal (Route.href (Route.Customer t.customerId)))
    ]


exportLink : Context -> String -> List (Html msg)
exportLink context lastUrl =
    let
        l =
            Context.locale context
    in
    if context.can "ticket.export" && not (String.isEmpty lastUrl) then
        [ Button.view
            [ Button.secondary
            , Button.small
            , Button.id "export-tickets"
            , Button.icon Icon.download
            , Button.href (Link.serverFile { url = "/api/tickets/export.csv?" ++ Fields.filterOf lastUrl, fileName = "tickets.csv" })
            , Button.settings context.settings
            ]
            (Copy.p l "Eksporter alle (CSV)" "Export all (CSV)")
        ]

    else
        []
