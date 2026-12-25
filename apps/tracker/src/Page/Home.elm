module Page.Home exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , refreshMsg
    , update
    , view
    )

{-| Home (screen 2): four tiles, what is assigned to me, the burn-down of the current project's
active sprint, created against closed, open issues by status category, and a lead's projects.
Each part is its own request and its own `Remote`, so one failing part shows its own retry and
the rest stay (recipe 3). The numbers on the tiles are the totals of the lists they open.
-}

import Api exposing (Failure, Issue)
import Api.Home as Api exposing (Burn, Mine, Segment, Standing, Tile, Week)
import Context exposing (Context)
import Copy
import Copy.Home as T
import Copy.Issues as Issues
import CopyReports as Text
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as KText
import Klar.Theme as Theme
import Page.Projects.Nav as Nav
import Route exposing (Route(..))
import Ui


type Event
    = Expired
    | Open String


type Which
    = WMine
    | WDue
    | WBlocked
    | WUntriaged
    | WBurn
    | WWeeks
    | WStatus
    | WProjects


type alias Model =
    { mine : Remote Mine
    , due : Remote Tile
    , blocked : Remote Tile
    , untriaged : Remote Tile
    , burn : Remote (Maybe Burn)
    , weeks : Remote (List Week)
    , status : Remote (List Segment)
    , projects : Remote (List Standing)
    }


type Msg
    = MineGot (Result Failure Mine)
    | TileGot Which (Result Failure Tile)
    | BurnGot (Result Failure (Maybe Burn))
    | WeeksGot (Result Failure (List Week))
    | StatusGot (Result Failure (List Segment))
    | ProjectsGot (Result Failure (List Standing))
    | Retry Which
    | RetryAll
    | StatusSelected Int


{-| The live poll names a change: every part asks again and keeps its numbers meanwhile.
-}
refreshMsg : Msg
refreshMsg =
    RetryAll


everything : List Which
everything =
    [ WMine, WDue, WBlocked, WUntriaged, WBurn, WWeeks, WStatus, WProjects ]


init : ( Model, Cmd Msg )
init =
    let
        empty =
            { mine = Remote.NotAsked
            , due = Remote.NotAsked
            , blocked = Remote.NotAsked
            , untriaged = Remote.NotAsked
            , burn = Remote.NotAsked
            , weeks = Remote.NotAsked
            , status = Remote.NotAsked
            , projects = Remote.NotAsked
            }
    in
    loadAll everything empty


loadAll : List Which -> Model -> ( Model, Cmd Msg )
loadAll which model =
    List.foldl
        (\w ( m, cmds ) ->
            let
                ( next, cmd ) =
                    load w m
            in
            ( next, cmd :: cmds )
        )
        ( model, [] )
        which
        |> Tuple.mapSecond Cmd.batch


{-| Ask for one part again. The old numbers stay on the screen while it loads.
-}
load : Which -> Model -> ( Model, Cmd Msg )
load which model =
    case which of
        WMine ->
            ( { model | mine = Remote.refresh model.mine }, Api.get "dashboard/mine" Api.mineDecoder MineGot )

        WDue ->
            ( { model | due = Remote.refresh model.due }, Api.get "dashboard/due" Api.tileDecoder (TileGot WDue) )

        WBlocked ->
            ( { model | blocked = Remote.refresh model.blocked }, Api.get "dashboard/blocked" Api.tileDecoder (TileGot WBlocked) )

        WUntriaged ->
            ( { model | untriaged = Remote.refresh model.untriaged }, Api.get "dashboard/untriaged" Api.tileDecoder (TileGot WUntriaged) )

        WBurn ->
            ( { model | burn = Remote.refresh model.burn }, Api.get "dashboard/burndown" Api.burnDecoder BurnGot )

        WWeeks ->
            ( { model | weeks = Remote.refresh model.weeks }, Api.get "dashboard/created-closed" Api.weeksDecoder WeeksGot )

        WStatus ->
            ( { model | status = Remote.refresh model.status }, Api.get "dashboard/by-status" Api.segmentsDecoder StatusGot )

        WProjects ->
            ( { model | projects = Remote.refresh model.projects }, Api.get "dashboard/my-projects" Api.standingsDecoder ProjectsGot )


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expiredOf : Result Failure a -> Maybe Event
expiredOf result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Expired

            else
                Nothing

        Ok _ ->
            Nothing


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update msg model =
    case msg of
        MineGot result ->
            ( { model | mine = settle model.mine result }, Cmd.none, expiredOf result )

        TileGot WDue result ->
            ( { model | due = settle model.due result }, Cmd.none, expiredOf result )

        TileGot WBlocked result ->
            ( { model | blocked = settle model.blocked result }, Cmd.none, expiredOf result )

        TileGot _ result ->
            ( { model | untriaged = settle model.untriaged result }, Cmd.none, expiredOf result )

        BurnGot result ->
            ( { model | burn = settle model.burn result }, Cmd.none, expiredOf result )

        WeeksGot result ->
            ( { model | weeks = settle model.weeks result }, Cmd.none, expiredOf result )

        StatusGot result ->
            ( { model | status = settle model.status result }, Cmd.none, expiredOf result )

        ProjectsGot result ->
            ( { model | projects = settle model.projects result }, Cmd.none, expiredOf result )

        Retry which ->
            let
                ( next, cmd ) =
                    load which model
            in
            ( next, cmd, Nothing )

        RetryAll ->
            let
                ( next, cmd ) =
                    loadAll everything model
            in
            ( next, cmd, Nothing )

        StatusSelected index ->
            case Remote.toMaybe model.status |> Maybe.andThen (List.drop index >> List.head) of
                Just segment ->
                    ( model, Cmd.none, Just (Open (Route.issuesWhere [ ( "category", segment.category ) ])) )

                Nothing ->
                    ( model, Cmd.none, Nothing )


view : Context -> Model -> Html Msg
view ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (Text.dashboardTitle l), PageHeader.subtitle (T.homeHint l) ]
        , Alert.stale [ Alert.settings settings ]
            RetryAll
            (List.concat
                [ Remote.staleIn (T.mineLabel l) model.mine
                , Remote.staleIn (T.dueLabel l) model.due
                , Remote.staleIn (T.blockedLabel l) model.blocked
                , Remote.staleIn (T.untriagedLabel l) model.untriaged
                , Remote.staleIn (Text.burndownTitle l) model.burn
                , Remote.staleIn (T.createdClosedTitle l) model.weeks
                , Remote.staleIn (T.statusTitle l) model.status
                ]
            )
        , tiles settings model
        , Layout.grid [ Layout.columns 2, Layout.minColumn 360, Layout.gap 4 ]
            (List.filterMap identity
                [ Just (assigned ctx model)
                , burndownCard settings model
                , Just (card "home-weeks" (T.createdClosedTitle l) (weeksChart settings model))
                , Just (card "home-status" (T.statusTitle l) (statusChart settings model))
                , projectsCard settings model
                ]
            )
        ]


tiles : Settings -> Model -> Html Msg
tiles settings model =
    let
        l =
            Settings.locale settings

        tile id label which remote =
            Stat.view
                [ Stat.id id
                , Stat.label label
                , Stat.onRetry (Retry which)
                , Stat.remote remote (\t -> [ Stat.int t.total, Stat.href (Link.internal (Route.issuesRule t.conditions)) ])
                , Stat.settings settings
                ]

        blockedLabel =
            case Remote.toMaybe model.blocked of
                Just t ->
                    if t.scope == "projects" then
                        T.blockedLeadLabel l

                    else
                        T.blockedLabel l

                Nothing ->
                    T.blockedLabel l
    in
    Stat.row
        [ tile "tile-mine" (T.mineLabel l) WMine (Remote.map .tile model.mine)
        , tile "tile-due" (T.dueLabel l) WDue model.due
        , tile "tile-blocked" blockedLabel WBlocked model.blocked
        , tile "tile-untriaged" (T.untriagedLabel l) WUntriaged model.untriaged
        ]


card : String -> String -> Html msg -> Html msg
card id title body =
    Card.view [ Card.id id, Card.title title ] [ body ]


assigned : Context -> Model -> Html Msg
assigned ctx model =
    let
        settings =
            ctx.settings

        l =
            Settings.locale settings

        creates =
            ctx.can "issue.create"

        row issue =
            ( issue.key
            , ListItem.view
                [ ListItem.href (Route.href (IssueRoute issue.key))
                , ListItem.meta issue.key
                , ListItem.secondary (secondary settings issue)
                , ListItem.id ("home-issue-" ++ issue.key)
                ]
                issue.title
            )
    in
    card "home-assigned"
        (T.assignedTitle l)
        (ListItem.viewRemote
            [ ListItem.ariaLabel (T.assignedTitle l)
            , ListItem.onRetry (Retry WMine)
            , ListItem.emptyState
                [ EmptyState.title (T.emptyAssigned l)
                , EmptyState.description
                    (if creates then
                        T.emptyAssignedHint l

                     else
                        T.emptyAssignedReadOnly l
                    )
                , EmptyState.actions
                    [ if creates then
                        Button.view [ Button.primary, Button.href (Link.internal "/issues/new"), Button.settings settings ] (Copy.newIssue l)

                      else
                        Html.text ""
                    , Button.view [ Button.secondary, Button.href (Link.internal "/issues"), Button.settings settings ] (T.openAllIssues l)
                    ]
                , EmptyState.settings settings
                ]
            , ListItem.settings settings
            ]
            (Remote.map (\m -> List.map row m.items) model.mine)
        )


secondary : Settings -> Issue -> String
secondary settings issue =
    String.join " · "
        (List.filter (not << String.isEmpty)
            [ issue.statusName
            , Copy.priorityName (Settings.locale settings) issue.priority
            , Ui.dayText settings issue.dueDate
            ]
        )


burndownCard : Settings -> Model -> Maybe (Html Msg)
burndownCard settings model =
    let
        l =
            Settings.locale settings

        caption =
            case model.burn of
                Remote.Loaded (Just b) ->
                    KText.caption (b.project ++ " · " ++ b.sprint.name ++ " · " ++ Ui.periodText settings b.sprint)

                _ ->
                    Html.text ""

        data =
            Remote.map
                (\found ->
                    case found of
                        Just b ->
                            Chart.byCategory (List.map (.date >> Ui.dayText settings) b.days.days)
                                [ Chart.seriesMaybe (Text.remainingLabel l) (List.map (.remaining >> Maybe.map toFloat) b.days.days)
                                , Chart.series (Text.idealLabel l) (List.map (.ideal >> toFloat) b.days.days) |> Chart.dashed |> Chart.withTone Theme.Neutral
                                ]

                        Nothing ->
                            Chart.byCategory [] []
                )
                model.burn
    in
    case model.burn of
        Remote.Loaded Nothing ->
            Nothing

        _ ->
            Just
                (Card.view [ Card.id "home-burndown", Card.title (Text.burndownTitle l) ]
                    [ Layout.stack [ Layout.gap 3 ]
                        [ caption
                        , Chart.lineRemote
                            [ Chart.title (Text.burndownTitle l), Chart.legend, Chart.includeZero, Chart.onRetry (Retry WBurn), Chart.settings settings ]
                            data
                        ]
                    ]
                )


weeksChart : Settings -> Model -> Html Msg
weeksChart settings model =
    let
        l =
            Settings.locale settings
    in
    Chart.barRemote
        [ Chart.title (T.createdClosedTitle l), Chart.legend, Chart.includeZero, Chart.onRetry (Retry WWeeks), Chart.settings settings ]
        (Remote.map
            (\weeks ->
                Chart.byCategory (List.map (.start >> Ui.dayText settings) weeks)
                    [ Chart.series (Text.createdLabel l) (List.map (.created >> toFloat) weeks)
                    , Chart.series (Text.closedLabel l) (List.map (.closed >> toFloat) weeks) |> Chart.withSlot 3
                    ]
            )
            model.weeks
        )


statusChart : Settings -> Model -> Html Msg
statusChart settings model =
    let
        l =
            Settings.locale settings
    in
    Chart.donutRemote
        [ Chart.title (T.statusTitle l)
        , Chart.centerCaption (Text.openLabel l)
        , Chart.onSelect StatusSelected
        , Chart.onRetry (Retry WStatus)
        , Chart.settings settings
        ]
        (Remote.map (List.map (\s -> Chart.segment (Issues.categoryName l s.category) (toFloat s.count))) model.status)


{-| A lead's projects with health and where the sprint stands. Others have none, and no card.
-}
projectsCard : Settings -> Model -> Maybe (Html Msg)
projectsCard settings model =
    let
        l =
            Settings.locale settings

        row s =
            ( s.key
            , ListItem.view
                [ ListItem.href (Route.href (ProjectsRoute (Route.ProjectsOverview s.key)))
                , ListItem.trailing [ Nav.healthBadge settings s.health ]
                , ListItem.secondary
                    (case s.sprint of
                        Just ( _, name ) ->
                            name ++ " · " ++ T.daysLeft l s.daysLeft ++ " · " ++ T.idealRemaining l s.remaining s.ideal

                        Nothing ->
                            ""
                    )
                , ListItem.id ("home-project-" ++ s.key)
                ]
                (s.key ++ " · " ++ s.name)
            )
    in
    case model.projects of
        Remote.Loaded [] ->
            Nothing

        Remote.NotAsked ->
            Nothing

        Remote.Loading ->
            Nothing

        _ ->
            Just
                (card "home-projects"
                    (T.myProjectsTitle l)
                    (ListItem.viewRemote
                        [ ListItem.ariaLabel (T.myProjectsTitle l), ListItem.onRetry (Retry WProjects), ListItem.settings settings ]
                        (Remote.map (List.map row) model.projects)
                    )
                )
