module Page.Project exposing
    ( Model
    , Msg
    , init
    , update
    , view
    )

{-| The overview of one project (`/projects/WEB`): the numbers, the created-versus-closed
chart of the last 30 days, the people, the description and the newest activity.
-}

import Api exposing (Failure, Page, ProjectDetail)
import Context exposing (Context)
import Copy
import Copy.ProjectPages as T
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Reports exposing (FeedRow)
import Route exposing (ProjectsTarget(..))


type alias Numbers =
    { open : Int, done : Int, overdue : Int, unassigned : Int, openPoints : Int }


type alias Day =
    { date : String, created : Int, closed : Int }


type alias Overview =
    { numbers : Numbers
    , sprint : Maybe { id : Int, name : String, endDate : String }
    , series : List Day
    }


type alias Model =
    { key : String
    , detail : Remote ProjectDetail
    , overview : Remote Overview
    , feed : Remote (Page FeedRow)
    , tabs : Nav.State
    }


type Msg
    = GotDetail (Result Failure ProjectDetail)
    | GotOverview (Result Failure Overview)
    | GotFeed (Result Failure (Page FeedRow))
    | TabsMsg Nav.Msg
    | Reload


init : Context -> String -> ( Model, Cmd Msg )
init _ key =
    load
        { key = key
        , detail = Remote.NotAsked
        , overview = Remote.NotAsked
        , feed = Remote.NotAsked
        , tabs = Nav.init (ProjectsOverview key)
        }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | detail = Remote.refresh model.detail, overview = Remote.refresh model.overview, feed = Remote.refresh model.feed }
    , Cmd.batch
        [ Api.get ("projects/" ++ model.key) Api.projectDetailDecoder GotDetail
        , Api.get ("projects/" ++ model.key ++ "/overview") overviewDecoder GotOverview
        , Api.get ("projects/" ++ model.key ++ "/activity?pageSize=8") Reports.feedPageDecoder GotFeed
        ]
    )


overviewDecoder : Decoder Overview
overviewDecoder =
    D.map3 Overview
        (D.field "numbers"
            (D.map5 Numbers (D.field "open" D.int) (D.field "done" D.int) (D.field "overdue" D.int) (D.field "unassigned" D.int) (D.field "openPoints" D.int))
        )
        (D.field "sprint"
            (D.nullable
                (D.map3 (\i n e -> { id = i, name = n, endDate = e }) (D.field "id" D.int) (D.field "name" D.string) (D.field "endDate" D.string))
            )
        )
        (D.field "series" (D.list (D.map3 Day (D.field "date" D.string) (D.field "created" D.int) (D.field "closed" D.int))))


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update _ msg model =
    case msg of
        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        GotDetail result ->
            ( { model | detail = settle model.detail result }, Cmd.none, expired result )

        GotOverview result ->
            ( { model | overview = settle model.overview result }, Cmd.none, expired result )

        GotFeed result ->
            ( { model | feed = settle model.feed result }, Cmd.none, expired result )

        TabsMsg inner ->
            let
                ( tabs, cmd, target ) =
                    Nav.update model.key inner model.tabs
            in
            ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, Maybe.map Event.GoTo target )


settle : Remote a -> Result Failure a -> Remote a
settle remote result =
    Remote.settle remote (Result.mapError Api.failureProblem result)


expired : Result Failure a -> Maybe Event
expired result =
    case result of
        Err failure ->
            if failure.status == 401 then
                Just Event.Expired

            else
                Nothing

        Ok _ ->
            Nothing



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    Nav.view ctx.settings (ctx.can "project.manage") model.key (Remote.toMaybe model.detail) TabsMsg model.tabs (body ctx.settings model)


body : Settings -> Model -> Html Msg
body settings model =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "project-overview", RemoteView.onRetry Reload, RemoteView.settings settings ]
            (Remote.map2 Tuple.pair model.detail model.overview)
            (\( detail, overview ) -> content settings detail overview)
            ++ [ activityCard settings l model ]
        )


content : Settings -> ProjectDetail -> Overview -> List (Html Msg)
content settings d o =
    let
        l =
            Settings.locale settings

        n =
            o.numbers
    in
    [ healthAlert settings d
    , Stat.row
        [ Stat.view [ Stat.label (T.openIssues l), Stat.int n.open, Stat.id "stat-open", Stat.settings settings ]
        , Stat.view [ Stat.label (T.doneIssues l), Stat.int n.done, Stat.id "stat-done", Stat.settings settings ]
        , Stat.view [ Stat.label (T.overdue l), Stat.int n.overdue, Stat.id "stat-overdue", Stat.settings settings ]
        , Stat.view [ Stat.label (T.unassigned l), Stat.int n.unassigned, Stat.id "stat-unassigned", Stat.settings settings ]
        , Stat.view [ Stat.label (T.openPoints l), Stat.int n.openPoints, Stat.id "stat-points", Stat.settings settings ]
        ]
    , Chart.lineRemote [ Chart.title (T.flowTitle l), Chart.ariaLabel (T.flowTitle l), Chart.height 260, Chart.showTable, Chart.settings settings ] (Remote.Loaded (chartData o.series))
    , Layout.grid [ Layout.columns 2, Layout.gap 4, Layout.minColumn 360 ]
        [ Card.view [ Card.title (Copy.description l) ]
            [ if d.project.description == "" then
                Text.muted "-"

              else
                Markdown.view [ Markdown.headingOffset 2, Markdown.settings settings ] d.project.description
            ]
        , Card.view [ Card.title (T.members l ++ " (" ++ String.fromInt (List.length d.members) ++ ")") ]
            [ Avatar.group [ Avatar.settings settings ] (List.map (.name >> Avatar.entry) d.members)
            , membersList settings d
            ]
        ]
    ]


healthAlert : Settings -> ProjectDetail -> Html Msg
healthAlert settings d =
    let
        l =
            Settings.locale settings
    in
    case d.project.health of
        "offTrack" ->
            Alert.view [ Alert.tone Theme.Danger, Alert.id "health-alert", Alert.settings settings ] (T.offTrackWhy l)

        "atRisk" ->
            Alert.view [ Alert.tone Theme.Warning, Alert.id "health-alert", Alert.settings settings ] (T.atRiskWhy l)

        _ ->
            Html.text ""


membersList : Settings -> ProjectDetail -> Html Msg
membersList settings d =
    ListItem.list [ ListItem.ariaLabel (T.members (Settings.locale settings)), ListItem.undivided ]
        (List.map
            (\u ->
                ListItem.view
                    ([ ListItem.avatar u.name, ListItem.secondary u.role ]
                        ++ (if u.active then
                                []

                            else
                                [ ListItem.meta (T.deactivated (Settings.locale settings)), ListItem.disabled True ]
                           )
                    )
                    u.name
            )
            d.members
        )


chartData : List Day -> Chart.Data
chartData days =
    let
        rows =
            List.filterMap (\day -> Date.fromIso day.date |> Maybe.map (\d -> ( d, day ))) days
    in
    Chart.byDate (List.map Tuple.first rows)
        [ Chart.series "created" (List.map (Tuple.second >> .created >> toFloat) rows)
        , Chart.series "closed" (List.map (Tuple.second >> .closed >> toFloat) rows)
        ]


activityCard : Settings -> Locale -> Model -> Html Msg
activityCard settings l model =
    Card.view [ Card.title (T.activity l) ]
        [ ListItem.viewRemote [ ListItem.ariaLabel (T.activity l), ListItem.listId "project-activity", ListItem.onRetry Reload, ListItem.settings settings ]
            (Remote.map
                (\page ->
                    List.map
                        (\r ->
                            ( String.fromInt r.id
                            , ListItem.view
                                [ ListItem.secondary (Copy.activityLine l { actor = r.actorName, kind = r.kind, field = r.field, old = r.oldValue, new = r.newValue })
                                , ListItem.meta (Settings.dateTime settings r.at)
                                , ListItem.href ("/issues/" ++ r.issueKey)
                                ]
                                (r.issueKey ++ " " ++ r.issueTitle)
                            )
                        )
                        page.items
                )
                model.feed
            )
        ]
