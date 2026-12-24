module Page.Month exposing
    ( Ask
    , Model
    , Msg
    , init
    , overlays
    , reload
    , update
    , view
    )

{-| A read-only month of spans, shared by a project's schedule and the calendar over the projects.
It asks only for the days it shows (`TimeGrid.visibleRange`) and asks again when they change. A span
opens a drawer with the facts and the way to the record. The page around it says what to ask for.
-}

import Api exposing (Failure)
import Api.Roadmap exposing (Schedule, Span)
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
import Time


type alias Range =
    { from : Date, to : Date }


{-| The request for the spans of a period.
-}
type alias Ask =
    Range -> (Result Failure Schedule -> Msg) -> Cmd Msg


type alias Model =
    { prefix : String
    , grid : TimeGrid.State
    , range : Range
    , spans : Remote Schedule
    , generation : Int
    , drawer : Drawer.State
    , open : Maybe Span
    }


type Msg
    = Got Int (Result Failure Schedule)
    | GridMsg TimeGrid.Msg
    | Previous
    | Next
    | Today
    | OpenSpan String
    | DrawerMsg Drawer.Msg
    | Reload


{-| The month of today. The prefix starts every DOM id.
-}
init : Context -> String -> Ask -> ( Model, Cmd Msg )
init ctx prefix ask =
    let
        base =
            TimeGrid.init (prefix ++ "-grid") |> TimeGrid.setSpan (TimeGrid.month Time.Mon)

        grid =
            Date.fromIso ctx.today |> Maybe.map (\d -> TimeGrid.showDate d base) |> Maybe.withDefault base
    in
    reload ask
        { prefix = prefix
        , grid = grid
        , range = TimeGrid.visibleRange grid
        , spans = Remote.NotAsked
        , generation = 0
        , drawer = Drawer.init (prefix ++ "-drawer")
        , open = Nothing
        }


reload : Ask -> Model -> ( Model, Cmd Msg )
reload ask model =
    let
        generation =
            model.generation + 1
    in
    ( { model | generation = generation, spans = Remote.refresh model.spans }
    , ask model.range (Got generation)
    )


{-| Another month needs another answer.
-}
moved : Ask -> TimeGrid.State -> Model -> ( Model, Cmd Msg )
moved ask grid model =
    let
        range =
            TimeGrid.visibleRange grid
    in
    if range == model.range then
        ( { model | grid = grid }, Cmd.none )

    else
        reload ask { model | grid = grid, range = range }


{-| The third answer is the failure of a request, for the page to see an ended session.
-}
update : Context -> Ask -> Msg -> Model -> ( Model, Cmd Msg, Maybe Failure )
update ctx ask msg model =
    let
        step grid =
            quiet (moved ask grid model)
    in
    case msg of
        Got generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, Nothing )

            else
                ( { model | spans = Remote.settle model.spans (Result.mapError Api.failureProblem result) }
                , Cmd.none
                , case result of
                    Err failure ->
                        Just failure

                    Ok _ ->
                        Nothing
                )

        GridMsg inner ->
            let
                ( grid, cmd ) =
                    TimeGrid.update inner model.grid

                ( next, request ) =
                    moved ask grid model
            in
            quiet ( next, Cmd.batch [ Cmd.map GridMsg cmd, request ] )

        Previous ->
            step (TimeGrid.showPrevious model.grid)

        Next ->
            step (TimeGrid.showNext model.grid)

        Today ->
            step (Date.fromIso ctx.today |> Maybe.map (\d -> TimeGrid.showDate d model.grid) |> Maybe.withDefault model.grid)

        OpenSpan id ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            quiet ( { model | drawer = drawer, open = spans model |> List.filter (\s -> spanId s == id) |> List.head }, Cmd.map DrawerMsg cmd )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            quiet ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd )

        Reload ->
            quiet (reload ask model)


quiet : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Maybe Failure )
quiet ( model, cmd ) =
    ( model, cmd, Nothing )


spans : Model -> List Span
spans model =
    Remote.toMaybe model.spans |> Maybe.map .items |> Maybe.withDefault []


{-| Epics, sprints, releases and issues are numbered apart, so the kind is part of the id.
-}
spanId : Span -> String
spanId span =
    span.kind ++ "-" ++ String.fromInt span.id


ids : Ids String
ids =
    Ids.string



-- VIEW


{-| The month with its buttons; the label names the grid for a screen reader.
-}
view : Context -> String -> Model -> Html Msg
view ctx label model =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ toolbar ctx.settings model
        , if Remote.toMaybe model.spans |> Maybe.map .truncated |> Maybe.withDefault False then
            Alert.view [ Alert.tone Theme.Info, Alert.id (model.prefix ++ "-truncated"), Alert.settings ctx.settings ] (T.truncatedEvents l)

          else
            Html.text ""
        , TimeGrid.view GridMsg
            [ TimeGrid.readOnly True
            , TimeGrid.ariaLabel label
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
        [ Button.iconOnly [ Button.id (model.prefix ++ "-previous"), Button.onClick Previous, Button.settings settings ] Icon.chevronLeft (T.previousMonth l)
        , Button.iconOnly [ Button.id (model.prefix ++ "-next"), Button.onClick Next, Button.settings settings ] Icon.chevronRight (T.nextMonth l)
        , Button.view [ Button.id (model.prefix ++ "-today"), Button.onClick Today, Button.settings settings ] (T.today l)
        , Text.heading (T.monthTitle l (Date.month middle) (Date.year middle))
        ]


event : Span -> Maybe (TimeGrid.Event String)
event span =
    Maybe.map2
        (\from to ->
            TimeGrid.event (spanId span)
                { title =
                    if span.key == "" then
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

            "overdue" ->
                Theme.Danger

            "stalled" ->
                Theme.Warning

            "done" ->
                Theme.Success

            _ ->
                if span.kind == "epic" then
                    Theme.Primary

                else
                    Theme.Info


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    case model.open of
        Nothing ->
            []

        Just span ->
            [ spanDrawer ctx.settings model span ]


spanDrawer : Settings -> Model -> Span -> Overlay Msg
spanDrawer settings model span =
    let
        l =
            Settings.locale settings

        date iso =
            Date.fromIso iso |> Maybe.map (Format.dateLong l) |> Maybe.withDefault iso

        address =
            case span.kind of
                "sprint" ->
                    "/sprints/" ++ String.fromInt span.id

                "release" ->
                    "/releases/" ++ String.fromInt span.id

                _ ->
                    "/issues/" ++ span.key

        days =
            if span.kind == "release" || span.kind == "issue" then
                [ DescriptionList.text (T.dateLabel l) (date span.startDate) ]

            else
                [ DescriptionList.text (Copy.startDate l) (date span.startDate)
                , DescriptionList.text (Copy.endDate l) (date span.endDate)
                ]
    in
    Drawer.view DrawerMsg
        [ Drawer.settings settings
        , Drawer.right
        , Drawer.footer
            [ Button.view [ Button.id (model.prefix ++ "-open"), Button.primary, Button.href (Link.internal address), Button.settings settings ] (T.openIt l span.kind) ]
        ]
        model.drawer
        (if span.key == "" then
            span.title

         else
            span.key ++ " · " ++ span.title
        )
        [ DescriptionList.view [ DescriptionList.settings settings ]
            (DescriptionList.text (T.kindLabel l) (T.kind l span.kind)
                :: DescriptionList.text (Copy.project l) span.project
                :: days
                ++ [ DescriptionList.html (Copy.status l) (Badge.status (toneOf span) (T.state l span.state)) ]
            )
        ]
