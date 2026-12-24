module Page.Dashboard.Board exposing (Model, Msg, grid, init, rangeBar, setPanels, subscriptions, update, urlChanged)

{-| The panels of a dashboard under one time range (screen 27). Every panel asks for its own numbers and keeps its own
answer, so one that fails shows its failure and "Try again" while the others go on. The page that shows the dashboard and
the editor's preview both use it.
-}

import Api
import Api.Dashboards exposing (Panel)
import Api.Telemetry as Telemetry
import Context exposing (Context, Out(..))
import Copy.Dashboards as Copy
import Copy.Observe as Observe
import Dict exposing (Dict)
import Explore
import Html exposing (Html)
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Route
import Teams
import Time
import TimeRange exposing (Range)
import Ui.PanelChart as PanelChart
import Ui.RangeBar as RangeBar
import Ui.Signals as Signals


type alias Slot =
    { query : Explore.Query, answer : Remote Telemetry.Query }


type alias Model =
    { path : String
    , range : Range
    , bar : RangeBar.State
    , paused : Bool
    , gen : Int
    , slots : Dict Int Slot
    }


type Msg
    = RangeChanged Range
    | BarMsg RangeBar.Msg
    | TogglePause
    | Tick Time.Posix
    | Retry Int
    | Pick Int Int
    | Got Int Int (Result Api.Failure Telemetry.Query)


{-| `path` is the address the range belongs to, without its query.
-}
init : String -> String -> Model
init path query =
    { path = path, range = TimeRange.fromQuery query, bar = RangeBar.init, paused = False, gen = 0, slots = Dict.empty }


{-| The panels that are shown now. Only a panel that is new or whose query changed asks again.
-}
setPanels : Context -> List Panel -> Model -> ( Model, Cmd Msg )
setPanels ctx panels model =
    let
        slot panel =
            case Dict.get panel.id model.slots of
                Just old ->
                    if old.query == panel.query then
                        ( ( panel.id, old ), Nothing )

                    else
                        ( ( panel.id, { query = panel.query, answer = Remote.Loading } ), Just panel.id )

                Nothing ->
                    ( ( panel.id, { query = panel.query, answer = Remote.Loading } ), Just panel.id )

        made =
            List.map slot panels

        next =
            { model | slots = Dict.fromList (List.map Tuple.first made) }
    in
    ( next, Cmd.batch (List.filterMap (Tuple.second >> Maybe.map (fetch ctx next)) made) )


fetch : Context -> Model -> Int -> Cmd Msg
fetch ctx model id =
    case Dict.get id model.slots of
        Just { query } ->
            let
                span =
                    TimeRange.bounds (Signals.nowOf ctx.settings) model.range
            in
            Telemetry.queryBy (Settings.locale ctx.settings)
                { metric = query.metric
                , agg = query.agg
                , groupBy = Explore.groupOf query
                , scope = query.scope
                , since = span.since
                , until = span.until
                , compare = model.range.compare
                }
                (Got model.gen id)

        Nothing ->
            Cmd.none


refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    let
        next =
            { model | gen = model.gen + 1, slots = Dict.map (\_ s -> { s | answer = Remote.refresh s.answer }) model.slots }
    in
    ( next, Cmd.batch (List.map (fetch ctx next) (Dict.keys next.slots)) )


newRange : Context -> Range -> Model -> ( Model, Cmd Msg, List Out )
newRange ctx range model =
    let
        ( next, cmd ) =
            refresh ctx { model | range = range }

        query =
            TimeRange.toQuery range
    in
    ( next
    , cmd
    , [ Replace
            (if query == "" then
                model.path

             else
                model.path ++ "?" ++ query
            )
      ]
    )


{-| The address changed by itself (Back, a link): read the range again.
-}
urlChanged : Context -> String -> Model -> ( Model, Cmd Msg )
urlChanged ctx query model =
    let
        range =
            TimeRange.fromQuery query
    in
    if range == model.range then
        ( model, Cmd.none )

    else
        refresh ctx { model | range = range }


subscriptions : Model -> Sub Msg
subscriptions model =
    case ( model.paused, TimeRange.refreshMillis model.range.refresh ) of
        ( False, Just ms ) ->
            Time.every ms Tick

        _ ->
            Sub.none


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        RangeChanged range ->
            newRange ctx range model

        BarMsg inner ->
            let
                ( bar, barCmd, picked ) =
                    RangeBar.update ctx.settings model.range inner model.bar

                shown =
                    { model | bar = bar }
            in
            case picked of
                Just range ->
                    newRange ctx range shown |> (\( m, c, outs ) -> ( m, Cmd.batch [ c, Cmd.map BarMsg barCmd ], outs ))

                Nothing ->
                    ( shown, Cmd.map BarMsg barCmd, [] )

        TogglePause ->
            ( { model | paused = not model.paused }, Cmd.none, [] )

        Tick _ ->
            if model.paused || List.any (.answer >> Remote.isRefreshing) (Dict.values model.slots) then
                ( model, Cmd.none, [] )

            else
                refresh ctx model |> (\( m, c ) -> ( m, c, [] ))

        Retry id ->
            ( { model | slots = Dict.update id (Maybe.map (\s -> { s | answer = Remote.refresh s.answer })) model.slots }, fetch ctx model id, [] )

        Pick id index ->
            case
                Dict.get id model.slots
                    |> Maybe.andThen (\s -> Signals.pickedAt s.answer index)
                    |> Maybe.andThen (\centre -> TimeRange.narrow (Signals.nowOf ctx.settings) centre model.range)
            of
                Just range ->
                    newRange ctx range model

                Nothing ->
                    ( model, Cmd.none, [] )

        Got gen id result ->
            case ( gen == model.gen, Dict.get id model.slots ) of
                ( True, Just s ) ->
                    ( { model | slots = Dict.insert id { s | answer = Api.settle s.answer result |> Tuple.first } model.slots }
                    , Cmd.none
                    , case result of
                        Err failure ->
                            Teams.ended failure

                        Ok _ ->
                            []
                    )

                _ ->
                    ( model, Cmd.none, [] )



-- VIEW


rangeBar : Context -> Model -> Html Msg
rangeBar ctx model =
    Layout.stack [ Layout.gap 2 ]
        [ RangeBar.view ctx.settings { range = model.range, paused = model.paused, state = model.bar, onRange = RangeChanged, onPause = TogglePause, onBar = BarMsg }
        , if model.paused then
            Text.caption (Observe.pausedNote (Settings.locale ctx.settings))

          else
            Html.text ""
        ]


{-| The panels in three columns. A wide one takes fewer where the screen has fewer.
-}
grid : Context -> List Panel -> Model -> Html Msg
grid ctx panels model =
    Layout.grid [ Layout.columns 3, Layout.minColumn 300, Layout.gap 5, Layout.id "panels" ] (List.map (panelView ctx model) panels)


panelView : Context -> Model -> Panel -> Html Msg
panelView ctx model panel =
    let
        l =
            Settings.locale ctx.settings

        answer =
            Dict.get panel.id model.slots |> Maybe.map .answer |> Maybe.withDefault Remote.Loading

        total =
            Remote.toMaybe answer |> Maybe.map (.series >> List.length) |> Maybe.withDefault 0

        most =
            Explore.limit panel.query.kind

        address =
            Route.href Route.Explore ++ "?" ++ Explore.params (Explore.toParams panel.query ++ TimeRange.toParams model.range)
    in
    Layout.stack [ Layout.gap 1, Layout.columnSpan panel.span, Layout.id ("panel-" ++ String.fromInt panel.id) ]
        [ PanelChart.view ctx.settings
            { id = "panel-chart-" ++ String.fromInt panel.id, title = panel.title, height = 220, narrow = panel.span == 1, query = panel.query, retry = Retry panel.id, onPick = Pick panel.id }
            answer
        , Layout.row [ Layout.gap 2, Layout.alignCenter ]
            [ if total > most then
                Text.caption (Copy.shownOf l most total)

              else
                Html.text ""
            , Layout.spacer
            , Button.view
                [ Button.ghost, Button.small, Button.icon Icon.search, Button.href (Link.internal address), Button.ariaLabel (Copy.openPanel l panel.title), Button.settings ctx.settings ]
                (Copy.explore l)
            ]
        ]
