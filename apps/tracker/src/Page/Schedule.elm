module Page.Schedule exposing
    ( Model
    , Msg
    , init
    , overlays
    , update
    , view
    )

{-| The schedule of a roadmap (screen 28): a read-only month with each epic from its start to its
due date (or its projected finish) and each sprint as a span. A span opens a drawer with the facts
and the way to the record.
-}

import Api exposing (Failure, ProjectDetail)
import Api.Roadmap as Roads exposing (Schedule, Span)
import Context exposing (Context)
import Copy
import Copy.Roadmap as T
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DescriptionList as DescriptionList
import Klar.Drawer as Drawer
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme exposing (Tone)
import Klar.TimeGrid as TimeGrid
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Page.Roadmap.Tabs as Tabs
import Route exposing (ProjectsTarget(..))
import Time


type alias Range =
    { from : Date, to : Date }


type alias Model =
    { key : String
    , detail : Remote ProjectDetail
    , grid : TimeGrid.State
    , range : Range
    , spans : Remote Schedule
    , generation : Int
    , drawer : Drawer.State
    , open : Maybe Span
    }


type Msg
    = GotDetail (Result Failure ProjectDetail)
    | GotSpans Int (Result Failure Schedule)
    | GridMsg TimeGrid.Msg
    | Previous
    | Next
    | Today
    | OpenSpan String
    | DrawerMsg Drawer.Msg
    | Switch ProjectsTarget
    | Reload


init : Context -> String -> ( Model, Cmd Msg )
init ctx key =
    let
        base =
            TimeGrid.init "schedule-grid" |> TimeGrid.setSpan (TimeGrid.month Time.Mon)

        grid =
            Date.fromIso ctx.today |> Maybe.map (\d -> TimeGrid.showDate d base) |> Maybe.withDefault base

        ( model, cmd ) =
            loadSpans
                { key = key
                , detail = Remote.Loading
                , grid = grid
                , range = TimeGrid.visibleRange grid
                , spans = Remote.NotAsked
                , generation = 0
                , drawer = Drawer.init "schedule-drawer"
                , open = Nothing
                }
    in
    ( model, Cmd.batch [ cmd, Api.get ("projects/" ++ key) Api.projectDetailDecoder GotDetail ] )


loadSpans : Model -> ( Model, Cmd Msg )
loadSpans model =
    let
        generation =
            model.generation + 1
    in
    ( { model | generation = generation, spans = Remote.refresh model.spans }
    , Roads.schedule model.key model.range (GotSpans generation)
    )


{-| Another month needs another answer.
-}
moved : TimeGrid.State -> Model -> ( Model, Cmd Msg )
moved grid model =
    let
        range =
            TimeGrid.visibleRange grid
    in
    if range == model.range then
        ( { model | grid = grid }, Cmd.none )

    else
        loadSpans { model | grid = grid, range = range }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = settle model.detail result }, Cmd.none, expired result )

        GotSpans generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | spans = settle model.spans result }, Cmd.none, expired result )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                ( next, request ) =
                    moved grid model
            in
            ( next, Cmd.batch [ Cmd.map GridMsg cmd, request ], Nothing )

        Previous ->
            step (TimeGrid.showPrevious model.grid) model

        Next ->
            step (TimeGrid.showNext model.grid) model

        Today ->
            step (Date.fromIso ctx.today |> Maybe.map (\d -> TimeGrid.showDate d model.grid) |> Maybe.withDefault model.grid) model

        OpenSpan id ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, open = spans model |> List.filter (\s -> spanId s == id) |> List.head }, Cmd.map DrawerMsg cmd, Nothing )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, Nothing )

        Switch target ->
            ( model, Cmd.none, Just (Event.GoTo target) )

        Reload ->
            let
                ( next, cmd ) =
                    loadSpans model
            in
            ( next, cmd, Nothing )


step : TimeGrid.State -> Model -> ( Model, Cmd Msg, Maybe Event )
step grid model =
    let
        ( next, cmd ) =
            moved grid model
    in
    ( next, cmd, Nothing )


spans : Model -> List Span
spans model =
    Remote.toMaybe model.spans |> Maybe.map .items |> Maybe.withDefault []


{-| Epics and sprints are numbered apart, so the kind is part of the id.
-}
spanId : Span -> String
spanId span =
    span.kind ++ "-" ++ String.fromInt span.id


ids : Ids String
ids =
    Ids.string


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
    let
        l =
            Settings.locale ctx.settings
    in
    Nav.view ctx.settings (Nav.rights ctx (Remote.toMaybe model.detail)) model.key (Remote.toMaybe model.detail) (ProjectsSchedule model.key) <|
        Layout.stack [ Layout.gap 4 ]
            [ Tabs.view ctx.settings Switch model.key (ProjectsSchedule model.key)
            , Text.muted (T.scheduleHint l)
            , toolbar ctx.settings model
            , if Remote.toMaybe model.spans |> Maybe.map .truncated |> Maybe.withDefault False then
                Alert.view [ Alert.tone Theme.Info, Alert.id "schedule-truncated", Alert.settings ctx.settings ] (T.truncatedEvents l)

              else
                Html.text ""
            , TimeGrid.view GridMsg
                [ TimeGrid.readOnly True
                , TimeGrid.ariaLabel (T.asSchedule l ++ " " ++ model.key)
                , TimeGrid.remote ids model.range (Remote.map (.items >> List.filterMap event) model.spans)
                , TimeGrid.onOpen OpenSpan
                , TimeGrid.onRetry Reload
                , TimeGrid.settings ctx.settings
                ]
                model.grid
            ]


toolbar : Settings -> Model -> Html Msg
toolbar settings model =
    let
        l =
            Settings.locale settings

        -- The middle of the shown weeks is always inside the month.
        middle =
            Date.addDays 14 model.range.from
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        [ Button.iconOnly [ Button.id "schedule-previous", Button.onClick Previous, Button.settings settings ] Icon.chevronLeft (T.previousMonth l)
        , Button.iconOnly [ Button.id "schedule-next", Button.onClick Next, Button.settings settings ] Icon.chevronRight (T.nextMonth l)
        , Button.view [ Button.id "schedule-today", Button.onClick Today, Button.settings settings ] (T.today l)
        , Text.heading (T.monthTitle l (Date.month middle) (Date.year middle))
        ]


event : Span -> Maybe (TimeGrid.Event String)
event span =
    Maybe.map2
        (\from to ->
            TimeGrid.event (spanId span)
                { title =
                    if span.kind == "sprint" then
                        span.title

                    else
                        span.key ++ " " ++ span.title
                , when = TimeGrid.AllDay { from = from, to = to }
                }
                [ TimeGrid.tone (toneOf span) ]
        )
        (Date.fromIso span.startDate)
        (Date.fromIso span.endDate)


toneOf : Span -> Tone
toneOf span =
    if span.kind == "sprint" then
        Theme.Neutral

    else
        case span.state of
            "atRisk" ->
                Theme.Danger

            "stalled" ->
                Theme.Warning

            "done" ->
                Theme.Success

            _ ->
                Theme.Primary


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model.open of
        Nothing ->
            []

        Just span ->
            [ spanDrawer ctx.settings model.drawer span ]


spanDrawer : Settings -> Drawer.State -> Span -> Overlay Msg
spanDrawer settings drawer span =
    let
        l =
            Settings.locale settings

        date iso =
            Date.fromIso iso |> Maybe.map (Format.dateLong l) |> Maybe.withDefault iso

        address =
            if span.kind == "sprint" then
                "/sprints/" ++ String.fromInt span.id

            else
                "/issues/" ++ span.key
    in
    Drawer.view DrawerMsg
        [ Drawer.settings settings
        , Drawer.right
        , Drawer.footer
            [ Button.view [ Button.id "schedule-open", Button.primary, Button.href (Link.internal address), Button.settings settings ] (T.openIt l span.kind) ]
        ]
        drawer
        (if span.key == "" then
            span.title

         else
            span.key ++ " · " ++ span.title
        )
        [ DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.text (T.kindLabel l) (T.kind l span.kind)
            , DescriptionList.text (Copy.startDate l) (date span.startDate)
            , DescriptionList.text (Copy.endDate l) (date span.endDate)
            , DescriptionList.html (T.risk l) (Badge.status (toneOf span) (T.state l span.state))
            ]
        ]
