module Page.Dashboard exposing (Msg, State, init, open, ticketsRoute, update, view)

{-| The dashboard (screen 2): a scope control, eleven tiles that each load and fail on
their own, charts and two lists. A tile or a chart segment opens the ticket list with the
parameters the server sent with the number, so the count and the list agree.
-}

import Api
import Api.Dashboard as Tile
import Context exposing (Context, Out(..))
import Copy
import Fmt
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Avatar as Avatar
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Theme as Theme
import Route exposing (Route)
import Url


type alias State =
    { scope : Maybe String
    , days : Int
    , counts : Remote Tile.Counts
    , compliance : Remote Tile.Compliance
    , csat : Remote Tile.Csat
    , flow : Remote (List Tile.FlowDay)
    , byQueue : Remote (List Tile.QueueBars)
    , slaStates : Remote (List Tile.SlaSegment)
    , backlogAge : Remote (List Tile.QueueAge)
    , dueNext : Remote (List Tile.DueItem)
    , badRatings : Remote ( List Tile.BadRating, String )
    , agentLoad : Remote (List Tile.AgentRow)
    , mrr : Remote Tile.Mrr
    }


type Msg
    = GotCounts (Result Api.Failure Tile.Counts)
    | GotCompliance (Result Api.Failure Tile.Compliance)
    | GotCsat (Result Api.Failure Tile.Csat)
    | GotFlow (Result Api.Failure (List Tile.FlowDay))
    | GotByQueue (Result Api.Failure (List Tile.QueueBars))
    | GotSlaStates (Result Api.Failure (List Tile.SlaSegment))
    | GotBacklogAge (Result Api.Failure (List Tile.QueueAge))
    | GotDueNext (Result Api.Failure (List Tile.DueItem))
    | GotBadRatings (Result Api.Failure ( List Tile.BadRating, String ))
    | GotAgentLoad (Result Api.Failure (List Tile.AgentRow))
    | GotMrr (Result Api.Failure Tile.Mrr)
    | ScopeChanged String
    | DaysChanged String
    | Retry
    | OpenTickets String
    | OpenOrganisations String
    | OpenTicket Int
    | PickByQueue Int
    | PickSla Int
    | PickAge Int


init : State
init =
    { scope = Nothing
    , days = 30
    , counts = Remote.NotAsked
    , compliance = Remote.NotAsked
    , csat = Remote.NotAsked
    , flow = Remote.NotAsked
    , byQueue = Remote.NotAsked
    , slaStates = Remote.NotAsked
    , backlogAge = Remote.NotAsked
    , dueNext = Remote.NotAsked
    , badRatings = Remote.NotAsked
    , agentLoad = Remote.NotAsked
    , mrr = Remote.NotAsked
    }


{-| Agents and editors start on their own tickets, leads and administrators on their
queues, observers on everything.
-}
defaultScope : String -> String
defaultScope role =
    case role of
        "lead" ->
            "queues"

        "admin" ->
            "queues"

        "observer" ->
            "all"

        _ ->
            "me"


scopeOf : Context -> State -> String
scopeOf context state =
    state.scope |> Maybe.withDefault (defaultScope context.user.role)



-- LOADING


open : Context -> State -> ( State, Cmd Msg )
open context state =
    load context
        { state
            | counts = Remote.refresh state.counts
            , compliance = Remote.refresh state.compliance
            , csat = Remote.refresh state.csat
            , flow = Remote.refresh state.flow
            , byQueue = Remote.refresh state.byQueue
            , slaStates = Remote.refresh state.slaStates
            , backlogAge = Remote.refresh state.backlogAge
            , dueNext = Remote.refresh state.dueNext
            , badRatings = Remote.refresh state.badRatings
            , agentLoad = Remote.refresh state.agentLoad
            , mrr = Remote.refresh state.mrr
        }


load : Context -> State -> ( State, Cmd Msg )
load context state =
    let
        l =
            Context.locale context

        get tile days decoder toMsg =
            Api.get l ("/api/dashboard/" ++ tile ++ "?scope=" ++ scopeOf context state ++ "&days=" ++ String.fromInt days) decoder toMsg
    in
    ( state
    , Cmd.batch
        [ get "counts" 30 Tile.counts GotCounts
        , get "compliance" 7 Tile.compliance GotCompliance
        , get "csat" 30 Tile.csat GotCsat
        , get "flow" state.days Tile.flow GotFlow
        , get "byQueue" 30 Tile.byQueue GotByQueue
        , get "slaStates" 30 Tile.slaStates GotSlaStates
        , get "backlogAge" 30 Tile.backlogAge GotBacklogAge
        , get "dueNext" 30 Tile.dueNext GotDueNext
        , get "badRatings" 30 Tile.badRatings GotBadRatings
        , get "agentLoad" 30 Tile.agentLoad GotAgentLoad
        , if context.can "organisation.write" then
            get "mrrAtRisk" 30 Tile.mrr GotMrr

          else
            Cmd.none
        ]
    )



-- UPDATE


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        go route =
            ( state, Cmd.none, Just (Go route) )

        pick list index =
            Remote.toMaybe list |> Maybe.andThen (List.drop index >> List.head)

        reload next =
            let
                ( loaded, cmd ) =
                    open context next
            in
            ( loaded, cmd, Nothing )
    in
    case msg of
        GotCounts result ->
            fill (\r -> { state | counts = Remote.settle state.counts r }) result

        GotCompliance result ->
            fill (\r -> { state | compliance = Remote.settle state.compliance r }) result

        GotCsat result ->
            fill (\r -> { state | csat = Remote.settle state.csat r }) result

        GotFlow result ->
            fill (\r -> { state | flow = Remote.settle state.flow r }) result

        GotByQueue result ->
            fill (\r -> { state | byQueue = Remote.settle state.byQueue r }) result

        GotSlaStates result ->
            fill (\r -> { state | slaStates = Remote.settle state.slaStates r }) result

        GotBacklogAge result ->
            fill (\r -> { state | backlogAge = Remote.settle state.backlogAge r }) result

        GotDueNext result ->
            fill (\r -> { state | dueNext = Remote.settle state.dueNext r }) result

        GotBadRatings result ->
            fill (\r -> { state | badRatings = Remote.settle state.badRatings r }) result

        GotAgentLoad result ->
            fill (\r -> { state | agentLoad = Remote.settle state.agentLoad r }) result

        GotMrr result ->
            fill (\r -> { state | mrr = Remote.settle state.mrr r }) result

        ScopeChanged scope ->
            reload { state | scope = Just scope }

        DaysChanged days ->
            reload { state | days = String.toInt days |> Maybe.withDefault 30 }

        Retry ->
            reload state

        OpenTickets query ->
            go (ticketsRoute query)

        OpenOrganisations query ->
            go (Route.Organisations query)

        OpenTicket id ->
            go (Route.Ticket id)

        PickByQueue index ->
            pick state.byQueue index |> Maybe.map (\q -> go (ticketsRoute q.query)) |> Maybe.withDefault ( state, Cmd.none, Nothing )

        PickSla index ->
            pick state.slaStates index |> Maybe.map (\s -> go (ticketsRoute s.query)) |> Maybe.withDefault ( state, Cmd.none, Nothing )

        PickAge index ->
            pick state.backlogAge index |> Maybe.map (\q -> go (ticketsRoute q.query)) |> Maybe.withDefault ( state, Cmd.none, Nothing )


{-| The ticket list that holds the tickets of a tile: its parameters (`sla=breached&assignee=me`)
become a rule in the address, the way the list keeps its own filters.
-}
ticketsRoute : String -> Route
ticketsRoute params =
    let
        condition part =
            case String.split "=" part of
                [ name, value ] ->
                    case String.split "," value of
                        [ one ] ->
                            Just (Rule.is name one)

                        many ->
                            Just (Rule.isAnyOf name many)

                _ ->
                    Nothing

        pairs =
            String.split "&" params
                |> List.filterMap
                    (\part ->
                        case String.split "=" part of
                            [ name, value ] ->
                                Just ( name, value )

                            _ ->
                                Nothing
                    )

        period =
            case ( List.filter (\( n, _ ) -> n == "from") pairs, List.filter (\( n, _ ) -> n == "to") pairs ) of
                ( ( _, from ) :: _, ( _, to ) :: _ ) ->
                    [ Rule.when "created" Rule.Between [ from, to ] ]

                _ ->
                    []

        rule =
            String.split "&" params |> List.filter (\part -> not (String.startsWith "from=" part || String.startsWith "to=" part)) |> List.filterMap condition |> (\conditions -> conditions ++ period) |> Rule.allOf
    in
    Route.Tickets ("rule=" ++ Url.percentEncode (Encode.encode 0 (Rule.encode rule)))


fill : (Result Remote.Problem a -> State) -> Result Api.Failure a -> ( State, Cmd Msg, Maybe Out )
fill apply result =
    case result of
        Err failure ->
            ( apply (Err failure.problem), Cmd.none, sessionEnd failure )

        Ok value ->
            ( apply (Ok value), Cmd.none, Nothing )


sessionEnd : Api.Failure -> Maybe Out
sessionEnd failure =
    if Api.expired failure then
        Just SessionEnded

    else
        Nothing



-- VIEW


view : Context -> State -> Html Msg
view context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        scope =
            scopeOf context state
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.dashboardTitle l)
            , PageHeader.subtitle (Copy.welcome l context.user.name)
            , PageHeader.actions
                [ SegmentedControl.view
                    [ SegmentedControl.id "dashboard-scope"
                    , SegmentedControl.settings settings
                    , SegmentedControl.label (Copy.p l "Omfang" "Scope")
                    , SegmentedControl.labelHidden
                    , SegmentedControl.options
                        [ SegmentedControl.option "me" (Copy.p l "Meg" "Me")
                        , SegmentedControl.option "queues" (Copy.p l "Mine køer" "My queues")
                        , SegmentedControl.option "all" (Copy.p l "Alle" "All")
                        ]
                    , SegmentedControl.selected scope
                    , SegmentedControl.onChange ScopeChanged
                    ]
                ]
            ]
        , Layout.stack [ Layout.gap 4, Layout.id "dashboard-body" ]
            [ stats context state scope
            , Layout.grid [ Layout.minColumn 360, Layout.gap 4 ]
                [ flowCard settings state
                , Card.view [ Card.title (Copy.p l "Åpne saker per kø" "Open tickets by queue"), Card.id "card-by-queue" ] [ byQueueChart settings state ]
                , Card.view [ Card.title (Copy.p l "SLA-tilstand" "SLA state"), Card.id "card-sla" ] [ slaChart settings state ]
                , Card.view [ Card.title (Copy.p l "Alder på restansen" "Backlog by age"), Card.id "card-age" ] [ ageChart settings state ]
                ]
            , Layout.grid [ Layout.minColumn 360, Layout.gap 4 ]
                [ Card.view [ Card.title (Copy.p l "Neste frister" "Due next"), Card.id "card-due" ] [ dueList settings state ]
                , Card.view [ Card.title (Copy.p l "Nylige dårlige vurderinger" "Recent bad ratings"), Card.id "card-ratings" ] [ ratingList settings state ]
                ]
            , if scope /= "me" then
                Card.view [ Card.title (Copy.p l "Belastning per agent" "Agent load"), Card.id "card-agents" ] [ agentList settings state ]

              else
                Html.text ""
            ]
        ]


stats : Context -> State -> String -> Html Msg
stats context state scope =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        tile id label pick =
            Stat.view
                [ Stat.id id
                , Stat.label label
                , Stat.settings settings
                , Stat.onRetry Retry
                , Stat.remote state.counts (\c -> [ Stat.int (pick c).count, Stat.onClick (OpenTickets (pick c).query) ])
                ]

        percent value =
            Format.percent l 0 (value / 100)
    in
    Layout.grid [ Layout.minColumn 190, Layout.gap 4 ]
        (List.filterMap identity
            [ Just (tile "stat-needs-reply" (Copy.p l "Trenger svar" "Needs reply") .needsReply)
            , Just (tile "stat-at-risk" (Copy.atRiskTickets l) .atRisk)
            , Just (tile "stat-breached" (Copy.breachedTickets l) .breached)
            , if scope /= "me" then
                Just (tile "stat-unassigned" (Copy.unassignedTickets l) .unassigned)

              else
                Nothing
            , Just (tile "stat-solved-today" (Copy.p l "Løst i dag" "Solved today") .solvedToday)
            , Just
                (Stat.view
                    [ Stat.id "stat-csat"
                    , Stat.label (Copy.p l "Kundetilfredshet, 30 dager" "CSAT, 30 days")
                    , Stat.settings settings
                    , Stat.onRetry Retry
                    , Stat.remote state.csat
                        (\c ->
                            [ Stat.value
                                (if c.ratings == 0 then
                                    "–"

                                 else
                                    percent c.goodPercent
                                )
                            , Stat.caption (Copy.p l "Svarprosent " "Response rate " ++ percent c.responseRate ++ " (" ++ String.fromInt c.ratings ++ "/" ++ String.fromInt c.requests ++ ")")
                            ]
                                ++ (if scope == "all" then
                                        -- The report counts every ticket the person may see, so only this scope has its number.
                                        [ Stat.href (Link.internal (Route.href (Route.ReportCsat c.query))) ]

                                    else
                                        []
                                   )
                        )
                    ]
                )
            , if context.can "organisation.write" then
                Just
                    (Stat.view
                        [ Stat.id "stat-mrr"
                        , Stat.label (Copy.p l "MRR hos kunder med brutt SLA" "MRR of organisations with a breached ticket")
                        , Stat.settings settings
                        , Stat.onRetry Retry
                        , Stat.remote state.mrr
                            (\m ->
                                [ money m
                                , Stat.caption (String.fromInt m.organisations ++ " " ++ Copy.p l "organisasjoner" "organisations")
                                , Stat.onClick (OpenOrganisations m.query)
                                ]
                            )
                        ]
                    )

              else
                Nothing
            , Just (complianceCard settings state)
            ]
        )


money : Tile.Mrr -> Stat.Attribute msg
money m =
    let
        currency =
            Money.currency m.currency |> Maybe.withDefault Money.nok
    in
    Money.fromMinor currency m.mrrMinor |> Maybe.map Stat.money |> Maybe.withDefault (Stat.int m.mrrMinor)


complianceCard : Settings -> State -> Html Msg
complianceCard settings state =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (Copy.p l "Første svar i tide, 7 dager" "First response on time, 7 days"), Card.subtitle (Copy.p l "Av sakene som er besvart eller over fristen" "Of the tickets answered or past due"), Card.id "card-compliance" ]
        [ Chart.gaugeRemote
            [ Chart.id "chart-compliance"
            , Chart.ariaLabel (Copy.p l "Første svar i tide" "First response on time")
            , Chart.settings settings
            , Chart.onRetry Retry
            , Chart.range 0 100
            , Chart.height 120
            , Chart.centerCaption "%"
            , Chart.emptyText (Copy.p l "Ingen svar ennå" "No replies yet")
            , Chart.thresholds
                [ { upTo = 90, label = Copy.p l "Under målet (90 %)" "Below target (90 %)", tone = Theme.Danger }
                , { upTo = 100, label = Copy.p l "På målet" "On target", tone = Theme.Success }
                ]
            ]
            (Remote.map
                (\c ->
                    -- Nothing answered or overdue is no measurement, not 0 %.
                    if c.counted == 0 then
                        0 / 0

                    else
                        toFloat (round c.percent)
                )
                state.compliance
            )
        ]


flowCard : Settings -> State -> Html Msg
flowCard settings state =
    let
        l =
            Settings.locale settings
    in
    Card.view
        [ Card.title (Copy.p l "Opprettet og løst per dag" "Created and solved per day")
        , Card.id "card-flow"
        , Card.actions
            [ SegmentedControl.view
                [ SegmentedControl.id "dashboard-days"
                , SegmentedControl.settings settings
                , SegmentedControl.label (Copy.p l "Dager" "Days")
                , SegmentedControl.labelHidden
                , SegmentedControl.options (List.map (\d -> SegmentedControl.option (String.fromInt d) (String.fromInt d ++ " " ++ Copy.p l "d" "d")) [ 7, 30, 90 ])
                , SegmentedControl.selected (String.fromInt state.days)
                , SegmentedControl.onChange DaysChanged
                ]
            ]
        ]
        [ Chart.comboRemote
            [ Chart.id "chart-flow"
            , Chart.ariaLabel (Copy.p l "Opprettet, løst og restanse per dag" "Created, solved and backlog per day")
            , Chart.settings settings
            , Chart.onRetry Retry
            , Chart.legend
            ]
            (Remote.map
                (\days ->
                    Chart.byCategory (List.map (.day >> String.dropLeft 5) days)
                        [ Chart.series (Copy.p l "Opprettet" "Created") (List.map (.created >> toFloat) days) |> Chart.asBars
                        , Chart.series (Copy.p l "Løst" "Solved") (List.map (.solved >> toFloat) days) |> Chart.asBars
                        , Chart.series (Copy.p l "Restanse" "Backlog") (List.map (.backlog >> toFloat) days) |> Chart.secondaryAxis
                        ]
                )
                state.flow
            )
        ]


byQueueChart : Settings -> State -> Html Msg
byQueueChart settings state =
    let
        l =
            Settings.locale settings
    in
    Chart.barRemote
        [ Chart.id "chart-by-queue"
        , Chart.ariaLabel (Copy.p l "Åpne saker per kø og prioritet" "Open tickets by queue and priority")
        , Chart.settings settings
        , Chart.onRetry Retry
        , Chart.stacked
        , Chart.legend
        , Chart.emptyText (Copy.p l "Ingen åpne saker." "No open tickets.")
        , Chart.onSelect PickByQueue
        ]
        (Remote.map
            (\queues ->
                Chart.byCategory (List.map .name queues)
                    [ Chart.series (Copy.priorityName l "low") (List.map (.low >> toFloat) queues)
                    , Chart.series (Copy.priorityName l "normal") (List.map (.normal >> toFloat) queues)
                    , Chart.series (Copy.priorityName l "high") (List.map (.high >> toFloat) queues)
                    , Chart.series (Copy.priorityName l "urgent") (List.map (.urgent >> toFloat) queues)
                    ]
            )
            state.byQueue
        )


slaChart : Settings -> State -> Html Msg
slaChart settings state =
    let
        l =
            Settings.locale settings
    in
    Chart.donutRemote
        [ Chart.id "chart-sla"
        , Chart.ariaLabel (Copy.p l "SLA-tilstand for åpne saker" "SLA state of active tickets")
        , Chart.settings settings
        , Chart.onRetry Retry
        , Chart.emptyText (Copy.p l "Ingen åpne saker." "No open tickets.")
        , Chart.onSelect PickSla
        ]
        (Remote.map (List.map (\s -> Chart.segment (Copy.slaName l s.state) (toFloat s.count) |> Chart.segmentTone (Fmt.slaTone s.state))) state.slaStates)


ageChart : Settings -> State -> Html Msg
ageChart settings state =
    let
        l =
            Settings.locale settings

        bucket index queues =
            queues |> List.map (\q -> q.buckets |> List.drop index |> List.head |> Maybe.withDefault 0 |> toFloat)
    in
    Chart.barRemote
        [ Chart.id "chart-age"
        , Chart.ariaLabel (Copy.p l "Restanse etter alder og kø" "Backlog by age and queue")
        , Chart.settings settings
        , Chart.onRetry Retry
        , Chart.stacked
        , Chart.legend
        , Chart.emptyText (Copy.p l "Ingen åpne saker." "No open tickets.")
        , Chart.onSelect PickAge
        ]
        (Remote.map
            (\queues ->
                Chart.byCategory (List.map .name queues)
                    [ Chart.series (Copy.p l "Under 1 dag" "Under 1 day") (bucket 0 queues)
                    , Chart.series (Copy.p l "1-3 dager" "1-3 days") (bucket 1 queues)
                    , Chart.series (Copy.p l "3-7 dager" "3-7 days") (bucket 2 queues)
                    , Chart.series (Copy.p l "Over 7 dager" "Over 7 days") (bucket 3 queues)
                    ]
            )
            state.backlogAge
        )


dueList : Settings -> State -> Html Msg
dueList settings state =
    let
        l =
            Settings.locale settings

        row item =
            ( String.fromInt item.id
            , ListItem.view
                [ ListItem.id ("due-" ++ String.fromInt item.id)
                , ListItem.secondary (item.queue ++ " · " ++ Copy.p l "Frist " "Due " ++ Fmt.dateTime settings item.dueAt)
                , ListItem.accent
                    (if item.breached then
                        Theme.Danger

                     else
                        Theme.Neutral
                    )
                , ListItem.onClick (OpenTicket item.id)
                ]
                ("#" ++ String.fromInt item.id ++ " " ++ item.subject)
            )
    in
    ListItem.viewRemote
        [ ListItem.listId "list-due"
        , ListItem.ariaLabel (Copy.p l "Neste frister" "Due next")
        , ListItem.settings settings
        , ListItem.onRetry Retry
        , ListItem.emptyState [ EmptyState.title (Copy.p l "Ingenting forfaller." "Nothing is due."), EmptyState.description (Copy.p l "Nye saker vises her." "New tickets appear here."), EmptyState.compact ]
        ]
        (Remote.map (List.map row) state.dueNext)


ratingList : Settings -> State -> Html Msg
ratingList settings state =
    let
        l =
            Settings.locale settings

        row item =
            ( String.fromInt item.id
            , ListItem.view
                [ ListItem.id ("rating-" ++ String.fromInt item.id)
                , ListItem.secondary
                    (item.customer
                        ++ " · "
                        ++ String.fromInt item.score
                        ++ "/5"
                        ++ (if item.comment == "" then
                                ""

                            else
                                " · " ++ item.comment
                           )
                    )
                , ListItem.onClick (OpenTicket item.id)
                ]
                ("#" ++ String.fromInt item.id ++ " " ++ item.subject)
            )
    in
    ListItem.viewRemote
        [ ListItem.listId "list-ratings"
        , ListItem.ariaLabel (Copy.p l "Nylige dårlige vurderinger" "Recent bad ratings")
        , ListItem.settings settings
        , ListItem.onRetry Retry
        , ListItem.emptyState [ EmptyState.title (Copy.p l "Ingen dårlige vurderinger." "No bad ratings."), EmptyState.compact ]
        ]
        (Remote.map (Tuple.first >> List.map row) state.badRatings)


agentList : Settings -> State -> Html Msg
agentList settings state =
    let
        l =
            Settings.locale settings

        status availability =
            case availability of
                "away" ->
                    Avatar.away

                "offline" ->
                    Avatar.offline

                _ ->
                    Avatar.online

        row a =
            ( String.fromInt a.id
            , ListItem.view
                [ ListItem.id ("agent-" ++ String.fromInt a.id)
                , ListItem.leading (Avatar.view [ Avatar.status (status a.availability), Avatar.decorative, Avatar.settings settings ] a.name)
                , ListItem.secondary (String.fromInt a.open ++ " / " ++ String.fromInt a.capacity ++ " " ++ Copy.p l "aktive saker" "active tickets")
                , ListItem.onClick (OpenTickets a.query)
                ]
                a.name
            )
    in
    ListItem.viewRemote
        [ ListItem.listId "list-agents"
        , ListItem.ariaLabel (Copy.p l "Belastning per agent" "Agent load")
        , ListItem.settings settings
        , ListItem.onRetry Retry
        , ListItem.emptyState [ EmptyState.title (Copy.p l "Ingen aktive saker." "No active tickets."), EmptyState.compact ]
        ]
        (Remote.map (List.map row) state.agentLoad)
