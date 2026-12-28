module Page.ErrorGroup exposing (Model, Msg, init, reload, update, view)

{-| Screen 29, one error group: where it came from (the deploy that introduced it, the one it came back in), the stack
trace with the service's own line marked, its events by hour, host and version, the newest one whole, and what to do
about it.
-}

import Api
import Api.Errors as Errors exposing (Detail, Frame, Share)
import Api.Postmortems as People
import Context exposing (Context, Out(..))
import Copy.Errors as Copy
import Copy.Incidents as Incidents
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.CodeBlock as CodeBlock
import Klar.Format as Format
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.SplitButton as SplitButton
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Errors as List_
import Route
import Teams
import Ui
import Url


type alias Model =
    { id : Int
    , detail : Remote Detail
    , people : Remote (List (Select.Option Int))
    , assignee : Select.State Int
    , split : SplitButton.State
    , viewer : JsonViewer.State
    , busy : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem Detail)
    | GotPeople (Result Remote.Problem (List (Select.Option Int)))
    | Retry
    | RetryPeople
    | SplitMsg SplitButton.Msg
    | Decide String Bool
    | Decided String String (KlarApi.Reply Detail)
    | AssigneeMsg (Select.Msg Int)
    | Assigned (KlarApi.Reply Detail)
    | ViewerMsg JsonViewer.Msg
    | Focused


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    let
        l =
            Settings.locale ctx.settings
    in
    ( { id = id
      , detail = Remote.Loading
      , people = Remote.Loading
      , assignee = Select.init "error-assignee"
      , split = SplitButton.init "error-decide"
      , viewer = JsonViewer.init "error-event" |> JsonViewer.expandAll
      , busy = False
      , keys = KlarApi.keys ctx.keySeed
      }
    , Cmd.batch
        [ Errors.get l id Got
        , if ctx.can "error.triage" then
            People.activePeople l GotPeople

          else
            Cmd.none
        ]
    , []
    )


reload : Context -> Model -> ( Model, Cmd Msg, List Out )
reload ctx model =
    ( { model | detail = Remote.refresh model.detail }, Errors.get (Settings.locale ctx.settings) model.id Got, [] )


show : Detail -> Model -> Model
show detail model =
    { model
        | detail = Remote.Loaded detail
        , busy = False
        , assignee =
            case detail.row.assignee of
                Just ( id, name ) ->
                    Select.setOption (Select.option id name) model.assignee

                Nothing ->
                    Select.clear model.assignee
    }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Got (Ok detail) ->
            ( show detail model, Cmd.none, [] )

        Got (Err failure) ->
            ( { model | detail = Remote.settle model.detail (Err failure) }, Cmd.none, Teams.ended failure )

        GotPeople result ->
            Api.settle model.people result
                |> (\( people, over ) ->
                        ( { model | people = people }
                        , Cmd.none
                        , if over then
                            [ SessionEnded ]

                          else
                            []
                        )
                   )

        Retry ->
            reload ctx model

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, People.activePeople l GotPeople, [] )

        SplitMsg inner ->
            SplitButton.update inner model.split |> (\( split, cmd ) -> ( { model | split = split }, Cmd.map SplitMsg cmd, [] ))

        Decide status inNext ->
            case Remote.toMaybe model.detail of
                Just d ->
                    if model.busy then
                        ( model, Cmd.none, [] )

                    else
                        let
                            ( keys, cmd ) =
                                Errors.patch l d.row [ ( "status", E.string status ), ( "inNextDeploy", E.bool inNext ) ] (Decided d.row.status status) model.keys
                        in
                        ( { model | busy = True, keys = keys }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Decided before status reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> decided ctx l before status result { model | keys = keys })

        AssigneeMsg inner ->
            let
                ( assignee, cmd ) =
                    Select.update inner model.assignee

                next =
                    { model | assignee = assignee }

                now =
                    Select.value assignee
            in
            case Remote.toMaybe model.detail of
                Just d ->
                    if now == Maybe.map Tuple.first d.row.assignee || model.busy then
                        ( next, Cmd.map AssigneeMsg cmd, [] )

                    else
                        let
                            ( keys, sent ) =
                                Errors.patch l d.row [ ( "assigneeId", E.int (Maybe.withDefault 0 now) ) ] Assigned model.keys
                        in
                        ( { next | busy = True, keys = keys }, Cmd.batch [ Cmd.map AssigneeMsg cmd, sent ], [] )

                Nothing ->
                    ( next, Cmd.map AssigneeMsg cmd, [] )

        Assigned reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> assigned ctx l result { model | keys = keys })

        Focused ->
            ( model, Cmd.none, [] )

        ViewerMsg inner ->
            JsonViewer.update inner model.viewer |> (\( viewer, cmd ) -> ( { model | viewer = viewer }, Cmd.map ViewerMsg cmd, [] ))


assigned : Context -> Locale -> Result Remote.Problem Detail -> Model -> ( Model, Cmd Msg, List Out )
assigned ctx l result model =
    case result of
        Ok detail ->
            ( show detail model
            , Cmd.none
            , [ Notify Theme.Success (Maybe.map (Tuple.second >> Copy.assigned l) detail.row.assignee |> Maybe.withDefault (Copy.unassigned l)) ]
            )

        Err failure ->
            refused ctx failure model


decided : Context -> Locale -> String -> String -> Result Remote.Problem Detail -> Model -> ( Model, Cmd Msg, List Out )
decided ctx l before status result model =
    case result of
        Ok detail ->
            ( show detail model
              -- a choice in the menu takes the arrow of the button with it: only Reopen is left
            , Klar.focus "error-decide-main" Focused
            , [ Undoable (Copy.done l status 1)
                    { path = "/errors/bulk", body = E.object [ ( "status", E.string before ), ( "ids", E.list E.int [ model.id ] ) ] }
              ]
            )

        Err failure ->
            refused ctx failure model


{-| After a conflict the group is shown as the other person left it, so a second press decides about that.
-}
refused : Context -> Remote.Problem -> Model -> ( Model, Cmd Msg, List Out )
refused ctx failure model =
    case Remote.extension "current" Errors.detailDecoder failure of
        Just detail ->
            ( show detail model, Cmd.none, [ Notify Theme.Warning (Copy.changed (Settings.locale ctx.settings)) ] )

        Nothing ->
            ( { model | busy = False }, Cmd.none, Teams.ended failure ++ [ Notify Theme.Danger (Api.explain (Settings.locale ctx.settings) failure) ] )



-- VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        back =
            PageHeader.backLink { href = Route.href Route.Errors, label = Copy.back l }
    in
    { header =
        case Remote.toMaybe model.detail of
            Just { row } ->
                PageHeader.view
                    [ PageHeader.title row.title
                    , PageHeader.subtitle row.culprit
                    , back
                    , PageHeader.badges
                        (Badge.view [ Badge.tone (List_.statusTone row.status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l row.status)
                            :: Badge.view [ Badge.tone Theme.Neutral, Badge.outline, Badge.settings ctx.settings ] (Copy.levelName l row.level)
                            :: (if row.regressed then
                                    [ Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (Copy.regressed l) ]

                                else
                                    []
                               )
                        )
                    , PageHeader.actions
                        (if ctx.can "error.triage" then
                            [ decide ctx model row.status ]

                         else
                            []
                        )
                    ]

            Nothing ->
                PageHeader.view [ PageHeader.title (Route.title l (Route.Error model.id)), back ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "error", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ] model.detail (sections ctx model))
    , overlays = []
    }


decide : Context -> Model -> String -> Html Msg
decide ctx model status =
    let
        l =
            Settings.locale ctx.settings

        ignore =
            Menu.item (Copy.ignore l) (Decide "ignored" False)
    in
    SplitButton.view SplitMsg
        [ SplitButton.primary, SplitButton.loading model.busy, SplitButton.settings ctx.settings ]
        (if status == "unresolved" then
            { label = Copy.resolve l
            , onClick = Decide "resolved" False
            , items = [ Menu.item (Copy.resolveNext l) (Decide "resolved" True), ignore ]
            }

         else
            { label = Copy.reopen l, onClick = Decide "unresolved" False, items = [] }
        )
        model.split


sections : Context -> Model -> Detail -> List (Html Msg)
sections ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    [ facts ctx model d
    , Layout.grid [ Layout.columns 2, Layout.minColumn 320, Layout.gap 4, Layout.alignStart ]
        [ Layout.stack [ Layout.gap 2 ]
            [ CodeBlock.view
                [ CodeBlock.lineNumbers True
                , CodeBlock.highlightLines (List.indexedMap Tuple.pair d.frames |> List.filter (Tuple.second >> .inApp) |> List.map (Tuple.first >> (+) 2))
                , CodeBlock.settings ctx.settings
                ]
                { id = "error-trace", label = Copy.trace l, source = trace d }
            , Text.caption (Copy.ownCode l)
            ]
        , Layout.stack [ Layout.gap 4 ]
            [ Chart.combo
                [ Chart.id "error-hours"
                , Chart.title (Copy.perHour l)
                , Chart.ariaLabel (Copy.perHour l)
                , Chart.height 200
                , Chart.times (List.map .at d.hours)
                , Chart.secondaryYMin 0
                , Chart.yMin 0
                , Chart.settings ctx.settings
                ]
                [ Chart.series (Copy.events l) (List.map .events d.hours)
                , Chart.series (Copy.deploys l) (List.map .deploys d.hours) |> Chart.asBars |> Chart.secondaryAxis
                ]
            , Layout.grid [ Layout.columns 2, Layout.minColumn 220, Layout.gap 4, Layout.alignStart ]
                [ shares ctx "error-hosts" (Copy.byHost l) d.byHost
                , shares ctx "error-versions" (Copy.byVersion l) d.byVersion
                ]
            ]
        ]
    , Card.view [ Card.title (Copy.newest l), Card.headingLevel 2 ]
        [ case d.newest of
            Just ( message, value ) ->
                Layout.stack [ Layout.gap 2 ]
                    [ Text.paragraph message
                    , JsonViewer.view ViewerMsg [ JsonViewer.ariaLabel (Copy.newest l), JsonViewer.maxHeight 360, JsonViewer.settings ctx.settings ] model.viewer value
                    ]

            Nothing ->
                Text.caption (Copy.noEvents l)
        ]
    ]


{-| The exception as a console writes it: its name, then a line per frame.
-}
trace : Detail -> String
trace d =
    let
        line : Frame -> String
        line f =
            "    at " ++ f.function ++ " (" ++ f.file ++ ":" ++ String.fromInt f.line ++ ")"
    in
    String.join "\n" (d.row.title :: List.map line d.frames)


shares : Context -> String -> String -> List Share -> Html Msg
shares ctx id title list =
    Chart.bar
        [ Chart.id id
        , Chart.title title
        , Chart.ariaLabel title
        , Chart.categories (List.map .name list)
        , Chart.horizontal
        , Chart.valueLabels
        , Chart.hideLegend
        , Chart.height (40 + 26 * List.length list)
        , Chart.emptyText (Copy.noEvents (Settings.locale ctx.settings))
        , Chart.settings ctx.settings
        ]
        [ Chart.series (Copy.events (Settings.locale ctx.settings)) (List.map .n list) ]


facts : Context -> Model -> Detail -> Html Msg
facts ctx model d =
    let
        l =
            Settings.locale ctx.settings

        time =
            Ui.timeText ctx.settings

        row =
            d.row

        logs =
            Route.href Route.Logs ++ "?range=7d&rule=" ++ Url.percentEncode (E.encode 0 (Rule.encode (Rule.allOf [ Rule.is "service" row.service.key, Rule.isAnyOf "level" [ "error", "fatal" ] ])))
    in
    Layout.grid [ Layout.columns 3, Layout.minColumn 260, Layout.gap 4, Layout.alignStart ]
        [ Layout.stack [ Layout.gap 2, Layout.id "error-facts" ]
            (List.filterMap identity
                [ Just (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service row.service.key))) row.service.name)
                , Just
                    (Text.paragraph
                        (case d.introduced of
                            Just by ->
                                Copy.introduced l by.versionTag by.authorName (time by.at)

                            Nothing ->
                                Copy.introducedUnknown l
                        )
                    )
                , case ( d.regressedBy, d.regressedAt ) of
                    ( Just by, Just at ) ->
                        Just (Text.paragraph (Copy.cameBack l by.versionTag (time at)))

                    ( Nothing, Just at ) ->
                        Just (Text.paragraph (Copy.cameBackAt l (time at)))

                    _ ->
                        Nothing
                , if row.inNextDeploy then
                    Just (Text.caption (Copy.waiting l))

                  else
                    Nothing
                , Just (Link.view [ Link.settings ctx.settings ] (Link.internal logs) (Copy.openLogs l))
                ]
            )
        , Layout.stack [ Layout.gap 2 ]
            [ Text.paragraph (Copy.eventsColumn l ++ ": " ++ Format.int l row.events)
            , Text.paragraph (Copy.firstColumn l ++ ": " ++ time row.firstSeen)
            , Text.paragraph (Copy.lastColumn l ++ ": " ++ time row.lastSeen)
            ]
        , Layout.stack [ Layout.gap 3 ]
            [ if ctx.can "error.triage" then
                Select.view AssigneeMsg
                    [ Select.label (Copy.assigneeColumn l)
                    , Select.placeholder (Copy.nobody l)
                    , Select.remote model.people
                    , Select.onRetry RetryPeople
                    , Select.clearable
                    , Select.disabled model.busy
                    , Select.settings ctx.settings
                    ]
                    model.assignee

              else
                Text.paragraph (Copy.assigneeColumn l ++ ": " ++ (Maybe.map Tuple.second row.assignee |> Maybe.withDefault (Copy.nobody l)))
            , Layout.stack [ Layout.gap 1 ]
                (Text.caption (Copy.incidents l)
                    :: (if List.isEmpty d.incidents then
                            [ Text.paragraph (Copy.noIncidents l) ]

                        else
                            List.map
                                (\i ->
                                    ListItem.view [ ListItem.href (Route.href (Route.Incident i.number)), ListItem.secondary (Incidents.severityName l i.severity ++ " · " ++ Incidents.statusName l i.status) ]
                                        (Incidents.label i.number ++ " " ++ i.title)
                                )
                                d.incidents
                       )
                )
            ]
        ]
