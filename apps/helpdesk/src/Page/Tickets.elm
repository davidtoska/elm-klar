module Page.Tickets exposing (fields, view)

{-| The ticket list: filter bar and table over a `ServerList`. The wrapping message is Main's.
-}

import Api
import Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Route


view : Settings -> (ServerList.Msg Api.Ticket -> msg) -> Remote (List Api.QueueInfo) -> ServerList.State Int Api.Ticket -> Html msg
view settings toMsg queueList tickets =
    let
        l =
            Settings.locale settings

        queues =
            Remote.withDefault [] queueList
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.ticketsTitle l)
            , PageHeader.badges
                (ServerList.total tickets
                    |> Maybe.map (\total -> [ Badge.status Theme.Neutral (Format.int l total) ])
                    |> Maybe.withDefault []
                )
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.id "new-ticket", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.NewTicket)), Button.settings settings ] (Copy.newTicketAction l) ]
            ]
        , ServerList.viewFilterBar toMsg
            [ FilterBar.fields (fields l queues), FilterBar.settings settings, FilterBar.ariaLabel (Copy.ticketList l) ]
            tickets
        , ServerList.viewTable toMsg
            [ Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.rowLabel (\t -> "#" ++ String.fromInt t.id ++ " " ++ t.subject)
            , Table.searchable
            , Table.searchPlaceholder (Copy.searchTickets l)
            , Table.ariaLabel (Copy.ticketList l)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings settings
            , Table.emptyState [ EmptyState.title (Locale.pick l { nb = "Ingen saker passer", en = "No tickets match" }), EmptyState.settings settings ]
            ]
            tickets
        ]


choices : List ( String, String ) -> List Rule.Choice
choices =
    List.map (\( value, label ) -> { value = value, label = label })


fields : Locale -> List Api.QueueInfo -> List (Rule.Field Api.Ticket)
fields l queues =
    let
        pick label options accessor id =
            Rule.choiceField id label (choices options) accessor
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ pick (Copy.filterStatus l) (List.map (\s -> ( s, Copy.statusName l s )) [ "new", "open", "pending", "solved", "closed" ]) .status "status"
    , pick (Copy.filterPriority l) (List.map (\s -> ( s, Copy.priorityName l s )) [ "urgent", "high", "normal", "low" ]) .priority "priority"
    , pick (Copy.filterSla l) (List.map (\s -> ( s, Copy.slaName l s )) [ "breached", "atRisk", "ok" ]) .sla "sla"
    , pick (Copy.filterQueue l) (List.map (\q -> ( String.fromInt q.id, q.name )) queues) (.queueId >> String.fromInt) "queue"
    , pick (Copy.filterAssignee l) [ ( "me", Copy.mine l ), ( "none", Copy.unassigned l ) ] (\_ -> "") "assignee"
    ]


columns : Settings -> List (Table.Column Api.Ticket msg)
columns settings =
    let
        l =
            Settings.locale settings

        id name =
            Table.columnId name
    in
    [ Table.custom (id "id")
        "#"
        (\t -> Html.a [ Attr.href (Route.href (Route.Ticket t.id)) ] [ Html.text ("#" ++ String.fromInt t.id) ])
        [ Table.width 90, Table.sortNumber (.id >> toFloat) ]
    , Table.text (id "subject") (Locale.pick l { nb = "Emne", en = "Subject" }) .subject [ Table.minWidth 260 ]
    , Table.status (id "status") (Copy.filterStatus l) (\t -> ( Fmt.statusTone t.status, Copy.statusName l t.status )) [ Table.width 140 ]
    , Table.badge (id "priority") (Copy.priority l) (\t -> ( Fmt.priorityTone t.priority, Copy.priorityName l t.priority )) [ Table.width 110 ]
    , Table.badge (id "sla") (Copy.filterSla l) (\t -> ( Fmt.slaTone t.sla, Copy.slaName l t.sla )) [ Table.width 130, Table.unsortable ]
    , Table.text (id "due") (Locale.pick l { nb = "Frist", en = "Due" }) (Fmt.nextDue settings) [ Table.width 130 ]
    , Table.text (id "queue") (Copy.queue l) .queue [ Table.width 120 ]
    , Table.text (id "assignee") (Copy.filterAssignee l) (\t -> Maybe.withDefault "—" t.assignee) [ Table.width 150 ]
    , Table.text (id "customer") (Copy.customer l) .customer [ Table.width 170 ]
    , Table.text (id "created") (Copy.created l) (.createdAt >> Fmt.dateTime settings) [ Table.width 160 ]
    ]
