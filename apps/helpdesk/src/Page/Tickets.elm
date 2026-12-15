module Page.Tickets exposing (Msg, State, fields, init, open, query, update, view)

{-| The ticket list: filter bar and table over a `ServerList`, its query in the address.
-}

import Api
import Api.Tickets as Tickets exposing (QueueInfo, Ticket)
import Context exposing (Context, Out(..))
import Copy
import Copy.Topic
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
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
import Ui


type alias State =
    { list : ServerList.State Int Ticket
    , queues : Remote (List QueueInfo)
    , topics : Remote (List Tickets.Topic)
    }


type Msg
    = ListMsg (ServerList.Msg Ticket)
    | GotList ServerList.Request (Result Api.Failure (ServerList.Answer Ticket))
    | GotQueues (Result Api.Failure (List QueueInfo))
    | GotTopics (Result Api.Failure (List Tickets.Topic))


init : State
init =
    { list = (ServerList.init "tickets" []).state, queues = Remote.NotAsked, topics = Remote.NotAsked }


{-| The list's query, for the back link of a ticket and the start of a saved view.
-}
query : State -> String
query state =
    ServerList.toQueryString state.list


{-| Open the list at the query of the address. The same query with rows already shown
refreshes them; another query (a reload, a pasted address) starts from the address.
-}
open : Context -> String -> State -> ( State, Cmd Msg, Maybe Out )
open context address state =
    let
        plan =
            if query state == address && not (Remote.isFailed (ServerList.rows state.list)) && Remote.toMaybe (ServerList.rows state.list) /= Nothing then
                ServerList.refresh state.list

            else
                let
                    fromAddress =
                        ServerList.fromQueryString address state.list
                in
                if List.isEmpty fromAddress.requests then
                    ServerList.refresh fromAddress.state

                else
                    fromAddress

        ( next, cmd, out ) =
            follow context address plan { state | queues = Remote.refresh state.queues, topics = Remote.refresh state.topics }
    in
    ( next
    , Cmd.batch
        [ cmd
        , Api.get (Context.locale context) "/api/queues" Tickets.queue GotQueues
        , Api.get (Context.locale context) "/api/topics" Tickets.topics GotTopics
        ]
    , out
    )


update : Context -> String -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context address msg state =
    case msg of
        ListMsg inner ->
            follow context address (ServerList.update inner state.list) state

        GotList request (Ok answer) ->
            follow context address (ServerList.update (ServerList.got request (Ok answer)) state.list) state

        GotList request (Err error) ->
            if Api.expired error then
                ( state, Cmd.none, Just SessionEnded )

            else
                follow context address (ServerList.update (ServerList.got request (Err error.problem)) state.list) state

        GotQueues result ->
            ( { state | queues = Remote.settle state.queues (Result.mapError .problem result) }
            , Cmd.none
            , case result of
                Err error ->
                    if Api.expired error then
                        Just SessionEnded

                    else
                        Nothing

                Ok _ ->
                    Nothing
            )

        GotTopics result ->
            ( { state | topics = Remote.settle state.topics (Result.mapError .problem result) }
            , Cmd.none
            , case result of
                Err error ->
                    if Api.expired error then
                        Just SessionEnded

                    else
                        Nothing

                Ok _ ->
                    Nothing
            )


{-| The one place that turns what the list asks for into requests and the address.
-}
follow : Context -> String -> ServerList.Step Int Ticket -> State -> ( State, Cmd Msg, Maybe Out )
follow context address plan state =
    let
        next =
            ServerList.toQueryString plan.state
    in
    ( { state | list = plan.state }
    , Cmd.batch (Cmd.map ListMsg plan.cmd :: List.map (fetch context (Remote.withDefault [] state.queues) (Remote.withDefault [] state.topics)) plan.requests)
    , if next /= address then
        Just (Address (Route.Tickets next))

      else
        Nothing
    )


fetch : Context -> List QueueInfo -> List Tickets.Topic -> ServerList.Request -> Cmd Msg
fetch context queues topics request =
    let
        l =
            Context.locale context
    in
    Api.get l
        (Api.listUrl "tickets" (fields l queues topics) [ "status", "priority", "sla", "queue", "assignee", "topic" ] [] request)
        (D.map2 ServerList.Answer (D.field "items" (D.list Tickets.ticket)) (D.map Just (D.field "total" D.int)))
        (GotList request)


{-| `canCreate` is the permission `ticket.create`: without it the button is not drawn.
-}
view : Settings -> Bool -> State -> Html Msg
view settings canCreate state =
    let
        l =
            Settings.locale settings

        toMsg =
            ListMsg

        tickets =
            state.list

        queues =
            Remote.withDefault [] state.queues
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
                (if canCreate then
                    [ Button.view [ Button.primary, Button.id "new-ticket", Button.icon Icon.plus, Button.href (Link.internal (Route.href Route.NewTicket)), Button.settings settings ] (Copy.newTicketAction l) ]

                 else
                    []
                )
            ]
        , ServerList.viewFilterBar toMsg
            [ FilterBar.fields (fields l queues (Remote.withDefault [] state.topics)), FilterBar.settings settings, FilterBar.ariaLabel (Copy.ticketList l) ]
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


fields : Locale -> List QueueInfo -> List Tickets.Topic -> List (Rule.Field Ticket)
fields l queues topics =
    let
        pick label options accessor id =
            Rule.choiceField id label (choices options) accessor
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ pick (Copy.filterStatus l) (List.map (\s -> ( s, Copy.statusName l s )) [ "new", "open", "pending", "solved", "closed" ]) .status "status"
    , pick (Copy.filterPriority l) (List.map (\s -> ( s, Copy.priorityName l s )) [ "urgent", "high", "normal", "low" ]) .priority "priority"
    , pick (Copy.filterSla l) (List.map (\s -> ( s, Copy.slaName l s )) [ "breached", "atRisk", "paused", "ok" ]) .sla "sla"
    , pick (Copy.filterQueue l) (List.map (\q -> ( String.fromInt q.id, q.name )) queues) (.queueId >> String.fromInt) "queue"
    , pick (Copy.filterAssignee l) [ ( "me", Copy.mine l ), ( "none", Copy.unassigned l ) ] (\_ -> "") "assignee"
    , pick (Copy.Topic.reason l)
        (topics |> List.filter (\t -> t.parentId /= Nothing) |> List.map (\t -> ( String.fromInt t.id, Copy.Topic.name l t )))
        (.topicId >> Maybe.map String.fromInt >> Maybe.withDefault "")
        "topic"
    ]


columns : Settings -> List (Table.Column Ticket msg)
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
    , Table.badge (id "sla") (Copy.filterSla l) (Ui.slaCell settings) [ Table.width 200, Table.unsortable ]
    , Table.text (id "due") (Locale.pick l { nb = "Frist", en = "Due" }) (\t -> t.slaInfo.dueAt |> Maybe.map (Fmt.due settings) |> Maybe.withDefault "—") [ Table.width 130 ]
    , Table.text (id "queue") (Copy.queue l) .queue [ Table.width 120 ]
    , Table.text (id "assignee") (Copy.filterAssignee l) (\t -> Maybe.withDefault "—" t.assignee) [ Table.width 150 ]
    , Table.text (id "topic") (Copy.Topic.reason l) (\t -> Maybe.withDefault "—" (Copy.Topic.ofTicket l t)) [ Table.width 190, Table.hiddenByDefault ]
    , Table.text (id "customer") (Copy.customer l) .customer [ Table.width 170 ]
    , Table.text (id "created") (Copy.created l) (.createdAt >> Fmt.dateTime settings) [ Table.width 160 ]
    ]
