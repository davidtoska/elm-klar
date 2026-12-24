module Page.Dashboard exposing (Model, Msg, init, subscriptions, update, urlChanged, view)

{-| Screen 27, one dashboard: its panels in three columns under one time range, the person's own star, and Edit for
those whose team it belongs to.
-}

import Api
import Api.Dashboards as Dashboards exposing (Dashboard)
import Context exposing (Context, Out(..))
import Copy.Dashboards as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Theme as Theme
import Page.Dashboard.Board as Board
import Route
import Teams


type alias Model =
    { id : Int, dashboard : Remote Dashboard, board : Board.Model, counter : Int }


type Msg
    = Got (Result Api.Failure Dashboard)
    | Reload
    | BoardMsg Board.Msg
    | Star Bool
    | GotStar (Result Api.Failure Bool)


init : Context -> Int -> String -> ( Model, Cmd Msg, List Out )
init ctx id query =
    ( { id = id, dashboard = Remote.Loading, board = Board.init (Route.href (Route.Dashboard id)) query, counter = 0 }
    , Dashboards.get (Settings.locale ctx.settings) id Got
    , []
    )


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    Board.urlChanged ctx query model.board |> (\( board, cmd ) -> ( { model | board = board }, Cmd.map BoardMsg cmd, [] ))


subscriptions : Model -> Sub Msg
subscriptions model =
    Sub.map BoardMsg (Board.subscriptions model.board)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Got (Ok dashboard) ->
            Board.setPanels ctx dashboard.panels model.board
                |> (\( board, cmd ) -> ( { model | dashboard = Remote.Loaded dashboard, board = board }, Cmd.map BoardMsg cmd, [] ))

        Got (Err failure) ->
            ( { model | dashboard = Remote.settle model.dashboard (Err (Api.toProblem failure)) }, Cmd.none, Teams.ended failure )

        Reload ->
            ( { model | dashboard = Remote.refresh model.dashboard }, Dashboards.get l model.id Got, [] )

        BoardMsg inner ->
            Board.update ctx inner model.board |> (\( board, cmd, outs ) -> ( { model | board = board }, Cmd.map BoardMsg cmd, outs ))

        Star on ->
            ( { model | dashboard = Remote.map (starred on) model.dashboard, counter = model.counter + 1 }
            , Dashboards.star l (ctx.keySeed ++ "-star-" ++ String.fromInt model.counter) model.id on GotStar
            , []
            )

        GotStar (Ok on) ->
            ( { model | dashboard = Remote.map (starred on) model.dashboard }, Cmd.none, [] )

        GotStar (Err failure) ->
            ( model, Dashboards.get l model.id Got, Teams.ended failure ++ [ Notify Theme.Danger failure.message ] )


starred : Bool -> Dashboard -> Dashboard
starred on dashboard =
    let
        row =
            dashboard.row
    in
    { dashboard | row = { row | starred = on } }


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        back =
            PageHeader.backLink { href = Route.href Route.Dashboards, label = Copy.back l }
    in
    { header =
        case Remote.toMaybe model.dashboard of
            Just d ->
                PageHeader.view
                    [ PageHeader.title d.row.title
                    , PageHeader.subtitle d.row.description
                    , back
                    , PageHeader.badges [ Badge.view [ Badge.tone Theme.Neutral, Badge.outline, Badge.settings ctx.settings ] d.row.teamName ]
                    , PageHeader.actions
                        (Button.view
                            [ Button.id "dashboard-star", Button.icon Icon.star, Button.pressed d.row.starred, Button.ariaLabel (Copy.star l d.row.title), Button.onClick (Star (not d.row.starred)), Button.settings ctx.settings ]
                            (if d.row.starred then
                                Copy.starred l

                             else
                                Copy.starShort l
                            )
                            :: (if ctx.can "dashboard.edit" && Teams.owns ctx d.row.teamId then
                                    [ Button.view [ Button.primary, Button.id "dashboard-edit", Button.href (Link.internal (Route.href (Route.DashboardEdit model.id))), Button.settings ctx.settings ] (Copy.edit l) ]

                                else
                                    []
                               )
                        )
                    ]

            Nothing ->
                PageHeader.view [ PageHeader.title (Route.title l Route.Dashboards), back ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "dashboard", RemoteView.onRetry Reload, RemoteView.settings ctx.settings ]
                model.dashboard
                (\d ->
                    if List.isEmpty d.panels then
                        [ empty ctx ]

                    else
                        [ Html.map BoardMsg (Board.rangeBar ctx model.board), Html.map BoardMsg (Board.grid ctx d.panels model.board) ]
                )
            )
    , overlays = []
    }


empty : Context -> Html msg
empty ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    EmptyState.view
        [ EmptyState.icon Icon.barChart
        , EmptyState.title (Copy.empty l)
        , EmptyState.description (Copy.emptyBody l)
        , EmptyState.actions [ Button.view [ Button.href (Link.internal (Route.href Route.Explore)), Button.settings ctx.settings ] (Copy.openExplorer l) ]
        , EmptyState.settings ctx.settings
        ]
