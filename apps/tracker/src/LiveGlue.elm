module LiveGlue exposing (apply)

{-| What Main does with what `Live` finds: refresh the page the change touches (a list, the
dashboard, a log) without moving focus or losing a draft, mark a page that must not move by itself
(the board, an issue, a form) as stale, show a toast for a new mention, open an item, end the session.
-}

import Browser.Navigation as Nav
import Driver exposing (endSession, refused, step)
import Events
import Live
import Page.Admin as Admin
import Page.Home as Home
import Page.Issues as Issues
import Page.Logs as Logs
import Route exposing (Route(..))
import Types exposing (Model, Msg(..))


apply : List Live.Event -> Model -> ( Model, Cmd Msg )
apply events model =
    List.foldl
        (\event ( m, cmd ) ->
            let
                ( next, more ) =
                    one event m
            in
            ( next, Cmd.batch [ cmd, more ] )
        )
        ( model, Cmd.none )
        events


one : Live.Event -> Model -> ( Model, Cmd Msg )
one event model =
    case event of
        Live.Changed entities ->
            refresh entities model

        Live.Announce text ->
            ( { model | notice = Just text }, Cmd.none )

        Live.OpenIssue key ->
            ( model, Nav.pushUrl model.key (Route.href (IssueRoute key)) )

        Live.Expired ->
            ( endSession model, Cmd.none )


{-| The entities that say nothing about the page: the person's own preferences and notifications.
-}
quiet : String -> Bool
quiet entity =
    List.member entity [ "user", "preferences", "notification", "notification-settings" ]


refresh : List String -> Model -> ( Model, Cmd Msg )
refresh entities model =
    if List.all quiet entities || refused model /= Nothing then
        ( model, Cmd.none )

    else
        case model.route of
            BacklogRoute ->
                step .issues (\p s -> { s | issues = Just p }) IssuesMsg Issues.update Issues.refreshMsg model

            MyRoute _ ->
                step .my (\p s -> { s | my = Just p }) MyMsg Issues.update Issues.refreshMsg model

            DashboardRoute ->
                step .dashboard (\p s -> { s | dashboard = Just p }) DashboardMsg (\ctx i p -> Events.outs (\_ -> Home.update) ctx i p Events.homeOuts) Home.refreshMsg model

            AdminRoute _ ->
                step .admin (\p s -> { s | admin = Just p }) AdminMsg Admin.update Admin.reload model

            ActivityRoute ->
                step .logs (\p s -> { s | logs = Just p }) LogsMsg (\ctx i p -> Events.outs (\_ -> Logs.update) ctx i p Events.expiredOuts) Logs.reloadMsg model

            SettingsRoute _ ->
                ( model, Cmd.none )

            InboxRoute ->
                ( model, Cmd.none )

            SearchRoute ->
                ( model, Cmd.none )

            NotFoundRoute ->
                ( model, Cmd.none )

            _ ->
                ( { model | live = Live.markStale model.live }, Cmd.none )
