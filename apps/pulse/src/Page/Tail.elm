module Page.Tail exposing (Model, Msg, init, shortcuts, subscriptions, update, urlChanged, view)

{-| Screen 8, `/logs/live`: the explorer's query as a stream. The server is asked every two seconds for what is newer
than the last line; the newest 500 are kept. Pausing goes on asking, so the page can say how many wait. A line that is
opened pauses and shows the explorer's own pane. Leaving the page ends the asking, since it is a subscription.
-}

import Api
import Api.Logs as Logs exposing (Line)
import Array
import Context exposing (Context, Out(..))
import Copy.Logs as LogCopy
import Copy.Tail as Copy
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Rule as Rule exposing (Rule)
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Klar.Switch as Switch
import Klar.Tag as Tag
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.ToggleGroup as ToggleGroup
import Klar.VirtualList as VirtualList
import Page.Logs.Detail as Detail
import Page.Logs.Filter as Filter
import Route
import Time
import Ui
import Url
import Url.Builder
import Url.Parser
import Url.Parser.Query


type alias Model =
    { search : String
    , rule : Rule
    , after : Maybe Int
    , lines : List Line
    , waiting : List Line
    , asking : Bool
    , gen : Int
    , paused : Bool
    , follow : Bool
    , levels : List String
    , problem : Maybe Problem
    , list : VirtualList.State
    , detail : Detail.Model
    }


type Problem
    = Refused String
    | Unreachable


type Msg
    = Tick Time.Posix
    | Got Int (Result Remote.Problem { lines : List Line, last : Int })
    | TogglePause
    | Follow Bool
    | Levels (List String)
    | ListMsg VirtualList.Msg
    | Pick Int
    | DetailMsg Detail.Msg


{-| How many lines are kept, on the page and waiting.
-}
keep : Int
keep =
    500


allLevels : List String
allLevels =
    [ "debug", "info", "warn", "error", "fatal" ]


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        asked name =
            Url.Parser.parse (Url.Parser.query (Url.Parser.Query.string name)) { protocol = Url.Https, host = "", port_ = Nothing, path = "", query = Just query, fragment = Nothing }
                |> Maybe.andThen identity

        model =
            { search = Maybe.withDefault "" (asked "search")
            , rule = asked "rule" |> Maybe.andThen (D.decodeString Rule.decoder >> Result.toMaybe) |> Maybe.withDefault Rule.emptyGroup
            , after = Nothing
            , lines = []
            , waiting = []
            , asking = True
            , gen = 0
            , paused = False
            , follow = True
            , levels = allLevels
            , problem = Nothing
            , list = VirtualList.init "live-lines"
            , detail = Detail.forTail
            }
    in
    ( model, ask ctx model, [] )


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    if query == params model then
        ( model, Cmd.none, [] )

    else
        init ctx query


{-| The query of the address, the same here and in the explorer.
-}
params : Model -> String
params model =
    List.concat
        [ if model.search == "" then
            []

          else
            [ Url.Builder.string "search" model.search ]
        , if Rule.isEmpty model.rule then
            []

          else
            [ Url.Builder.string "rule" (E.encode 0 (Rule.encode model.rule)) ]
        ]
        |> Url.Builder.toQuery
        |> String.dropLeft 1


ask : Context -> Model -> Cmd Msg
ask ctx model =
    Api.get (Settings.locale ctx.settings) (Logs.tailPath model.after model.search model.rule) Logs.tailDecoder (Got model.gen)


subscriptions : Model -> Sub Msg
subscriptions model =
    case model.problem of
        Just (Refused _) ->
            -- the query will not become right by asking again
            Sub.none

        _ ->
            Time.every 2000 Tick


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Tick _ ->
            if model.asking then
                ( model, Cmd.none, [] )

            else
                ( { model | asking = True }, ask ctx model, [] )

        Got gen (Err failure) ->
            if gen /= model.gen then
                ( model, Cmd.none, [] )

            else if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model
                    | asking = False
                    , problem =
                        Just
                            (if Remote.kind failure == Remote.validation then
                                Refused (Api.explain (Settings.locale ctx.settings) failure)

                             else
                                Unreachable
                            )
                  }
                , Cmd.none
                , []
                )

        Got gen (Ok answer) ->
            if gen /= model.gen then
                ( model, Cmd.none, [] )

            else
                let
                    heard =
                        { model | asking = False, problem = Nothing, after = Just answer.last }
                in
                if List.isEmpty answer.lines then
                    ( heard, Cmd.none, [] )

                else if model.paused then
                    ( { heard | waiting = newest (model.waiting ++ answer.lines) }, Cmd.none, [] )

                else
                    follow { heard | lines = newest (model.lines ++ answer.lines) }

        TogglePause ->
            if model.paused then
                follow { model | paused = False, waiting = [], lines = newest (model.lines ++ model.waiting) }

            else
                ( { model | paused = True }, Cmd.none, [] )

        Follow on ->
            follow { model | follow = on }

        Levels levels ->
            follow { model | levels = levels }

        ListMsg inner ->
            VirtualList.update inner model.list |> (\( list, cmd ) -> ( { model | list = list }, Cmd.map ListMsg cmd, [] ))

        Pick index ->
            case List.drop index (visible model) |> List.head of
                Just line ->
                    Detail.open ctx line model.detail
                        |> (\( detail, cmd ) -> ( { model | paused = True, detail = detail }, Cmd.map DetailMsg cmd, [] ))

                Nothing ->
                    ( model, Cmd.none, [] )

        DetailMsg inner ->
            let
                ( detail, cmd, asks ) =
                    Detail.update ctx inner model.detail

                next =
                    { model | detail = detail }
            in
            case asks of
                (Detail.Filter change) :: _ ->
                    let
                        narrowed =
                            { next | rule = change model.rule, after = Nothing, lines = [], waiting = [], asking = True, gen = model.gen + 1, paused = False }
                    in
                    ( narrowed, Cmd.batch [ Cmd.map DetailMsg cmd, ask ctx narrowed ], [ Replace (Route.href Route.Tail ++ "?" ++ params narrowed) ] )

                Detail.Ended :: _ ->
                    ( next, Cmd.none, [ SessionEnded ] )

                [] ->
                    ( next, Cmd.map DetailMsg cmd, [] )


newest : List Line -> List Line
newest lines =
    List.drop (List.length lines - keep) lines


visible : Model -> List Line
visible model =
    List.filter (\line -> List.member line.level model.levels) model.lines


{-| Puts the newest line in view, when the person follows and is not reading a paused page. The active row stays theirs;
56 px is the tallest a row can be, so the offset is past the end, where the list stops.
-}
follow : Model -> ( Model, Cmd Msg, List Out )
follow model =
    let
        count =
            List.length (visible model)
    in
    if model.follow && not model.paused && count > 0 then
        VirtualList.scrollTo (toFloat (count * 56)) model.list
            |> (\( list, cmd ) -> ( { model | list = list }, Cmd.map ListMsg cmd, [] ))

    else
        ( model, Cmd.none, [] )


listAttributes : List (VirtualList.Attribute Msg)
listAttributes =
    [ VirtualList.height 560, VirtualList.onSelect Pick ]


shortcuts : Context -> (Msg -> msg) -> List (Shortcut msg)
shortcuts ctx wrap =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Shortcut.shortcut (Shortcut.char 'p') (Copy.group l) (LogCopy.keyPause l) (wrap TogglePause) ]



-- VIEW


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Route.title l Route.Tail)
            , PageHeader.subtitle (Copy.subtitle l)
            , PageHeader.actions
                [ Button.view [ Button.id "back-to-explorer", Button.icon Icon.arrowLeft, Button.href (Link.internal (Route.href Route.Logs ++ "?" ++ params model)), Button.settings ctx.settings ] (Copy.back l)
                , Button.view
                    [ Button.primary
                    , Button.id "tail-pause"
                    , Button.icon
                        (if model.paused then
                            Icon.play

                         else
                            Icon.pause
                        )
                    , Button.onClick TogglePause
                    , Button.settings ctx.settings
                    ]
                    (if model.paused then
                        Copy.resume l

                     else
                        Copy.pause l
                    )
                ]
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ case model.problem of
                Just (Refused message) ->
                    Alert.view [ Alert.id "tail-problem", Alert.tone Theme.Danger, Alert.compact, Alert.settings ctx.settings ] (LogCopy.queryProblem l ++ ": " ++ message)

                Just Unreachable ->
                    Alert.view [ Alert.id "tail-problem", Alert.tone Theme.Warning, Alert.compact, Alert.settings ctx.settings ] (Copy.failed l)

                Nothing ->
                    Html.text ""
            , chips ctx model
            , Layout.row [ Layout.gap 4, Layout.wrap ]
                [ ToggleGroup.multiple [ ToggleGroup.label (Copy.levels l), ToggleGroup.id "tail-levels", ToggleGroup.settings ctx.settings ]
                    { selected = model.levels, onChange = Levels }
                    (List.map (\level -> ToggleGroup.option level level) allLevels)
                , Switch.view [ Switch.id "tail-follow", Switch.label (Copy.follow l), Switch.hint (Copy.followHint l), Switch.checked model.follow, Switch.onCheck Follow, Switch.settings ctx.settings ]
                ]
            , Layout.grid [ Layout.columns 2, Layout.minColumn 320, Layout.gap 4 ]
                [ linesView ctx model
                , Html.map DetailMsg (Detail.view ctx model.rule model.detail)
                ]
            ]
    , overlays = []
    }


{-| What the explorer asked for, to read, not to change.
-}
chips : Context -> Model -> Html Msg
chips ctx model =
    let
        l =
            Settings.locale ctx.settings

        words rule =
            Tag.view [ Tag.settings ctx.settings ] (Rule.describe l (Filter.fields l ctx.services []) rule)

        parts =
            case model.rule of
                Rule.GroupRule group ->
                    if group.combinator == Rule.All && not group.negated then
                        List.map words group.children

                    else
                        [ words model.rule ]

                Rule.ConditionRule _ ->
                    [ words model.rule ]

        all =
            if model.search == "" then
                parts

            else
                Tag.view [ Tag.icon Icon.search, Tag.settings ctx.settings ] model.search :: parts
    in
    Layout.row [ Layout.gap 2, Layout.wrap, Layout.id "tail-filter" ]
        (if List.isEmpty all then
            [ Text.muted (Copy.noFilter l) ]

         else
            all
        )


linesView : Context -> Model -> Html Msg
linesView ctx model =
    let
        l =
            Settings.locale ctx.settings

        rows =
            visible model

        chosen =
            Detail.selected model.detail |> Maybe.andThen (\line -> List.indexedMap Tuple.pair rows |> List.filter (Tuple.second >> .id >> (==) line.id) |> List.head |> Maybe.map Tuple.first)
    in
    Layout.stack [ Layout.gap 2 ]
        [ Layout.row [ Layout.gap 2 ]
            [ Text.caption (Copy.kept l (List.length model.lines))
            , Layout.spacer
            , if model.paused && not (List.isEmpty model.waiting) then
                Badge.view [ Badge.tone Theme.Info, Badge.settings ctx.settings ] (Copy.waiting l (List.length model.waiting))

              else
                Html.text ""
            ]
        , if List.isEmpty model.lines then
            Text.muted (Copy.waitingFor l)

          else if List.isEmpty rows then
            Text.muted (Copy.emptyFiltered l)

          else
            VirtualList.list ListMsg
                (VirtualList.selected chosen :: listAttributes)
                { label = Copy.lines l, items = Array.fromList rows, viewRow = lineView ctx }
                model.list
        ]


lineView : Context -> Line -> Html Msg
lineView ctx line =
    ListItem.content
        ([ ListItem.secondary (Ui.clock ctx.settings (Time.millisToPosix line.ts) ++ " · " ++ line.serviceKey ++ " · " ++ line.host)
         , ListItem.meta line.level
         ]
            ++ (if line.level == "error" || line.level == "fatal" then
                    [ ListItem.accent Theme.Danger ]

                else if line.level == "warn" then
                    [ ListItem.accent Theme.Warning ]

                else
                    []
               )
        )
        line.message
