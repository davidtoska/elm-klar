module Page.Errors exposing (Model, Msg, init, reload, statusTone, update, urlChanged, view)

{-| Screen 29, the error groups: a `ServerList`, unresolved ones unless the address says otherwise. Many can be resolved
or ignored at once, with an Undo that brings back exactly those that changed.
-}

import Api
import Api.Errors as Errors exposing (Row)
import Context exposing (Context, Out(..))
import Copy as Shared
import Copy.Errors as Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Teams
import Ui


type alias Model =
    { list : ServerList.State Int Row, keys : KlarApi.Keys }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Got ServerList.Request (Result Remote.Problem (ServerList.Answer Row))
    | Many String
    | ManyDone String (KlarApi.Reply ( List Int, String ))


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        start =
            (ServerList.init "errors" []).state

        asked =
            if query == "" then
                ServerList.setRule (Rule.is "status" "unresolved") start

            else
                ServerList.fromQueryString query start

        first =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked
    in
    follow ctx { list = start, keys = KlarApi.keys ctx.keySeed } first


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step Int Row -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (Route.href Route.Errors ++ "?" ++ ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings) (Api.listUrl "/errors" request) (KlarApi.pageDecoder Errors.rowDecoder) (Got request)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Got request result ->
            follow ctx model (ServerList.update (ServerList.got request result) model.list)
                |> (\( m, c, outs ) -> ( m, c, endedBy result ++ outs ))

        Many status ->
            let
                seen =
                    Api.seenRows (ServerList.total model.list) (Remote.withDefault [] (ServerList.rows model.list) |> List.map (\row -> ( row.id, row.version )))

                send target =
                    let
                        ( keys, cmd ) =
                            Errors.bulk l status (seen :: target) (ManyDone status) model.keys
                    in
                    ( { model | keys = keys }, cmd, [] )
            in
            case ServerList.target Ids.int model.list of
                Nothing ->
                    ( model, Cmd.none, [] )

                Just (ServerList.Picked ids) ->
                    send [ ( "ids", E.list E.int ids ) ]

                Just (ServerList.Matching m) ->
                    send
                        [ ( "matching", E.bool True )
                        , ( "q", E.string m.query.search )
                        , ( "rule", E.string (E.encode 0 (Rule.encode m.rule)) )
                        , ( "except", E.list E.int m.except )
                        ]

        ManyDone status reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> manyDone ctx l status result { model | keys = keys })


manyDone : Context -> Locale -> String -> Result Remote.Problem ( List Int, String ) -> Model -> ( Model, Cmd Msg, List Out )
manyDone ctx l status result model =
    case result of
        Ok ( ids, before ) ->
            follow ctx model (ServerList.refresh (ServerList.mapTable Table.clearSelection model.list).state)
                |> (\( m, c, outs ) ->
                        ( m
                          -- the bulk bar went away with the selection
                        , Cmd.batch [ c, Cmd.map ListMsg (ServerList.focus m.list) ]
                        , (if List.isEmpty ids || before == "" then
                            Notify Theme.Success (Copy.done l status (List.length ids))

                           else
                            Undoable (Copy.done l status (List.length ids)) (undo before ids)
                          )
                            :: outs
                        )
                   )

        Err failure ->
            ( model, Cmd.none, Teams.ended failure ++ [ Notify Theme.Danger (Api.explain l failure) ] )


undo : String -> List Int -> Context.Undo
undo before ids =
    { path = "/errors/bulk", body = E.object [ ( "status", E.string before ), ( "ids", E.list E.int ids ) ] }


reload : Context -> Model -> ( Model, Cmd Msg, List Out )
reload ctx model =
    follow ctx model (ServerList.refresh model.list)


endedBy : Result Remote.Problem a -> List Out
endedBy result =
    case result of
        Err failure ->
            Teams.ended failure

        Ok _ ->
            []


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "resolved" ->
            Theme.Success

        "ignored" ->
            Theme.Neutral

        _ ->
            Theme.Danger


fields : Locale -> Context -> List (Rule.Field Row)
fields l ctx =
    let
        choice key label values =
            Rule.choiceField key label (List.map (\( value, name ) -> { value = value, label = name }) values)

        some =
            Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ choice "status" (Copy.statusColumn l) (List.map (\s -> ( s, Copy.statusName l s )) [ "unresolved", "resolved", "ignored" ]) .status |> some
    , choice "regressed"
        (Copy.regressedField l)
        [ ( "yes", Copy.yes l ), ( "no", Copy.no l ) ]
        (\r ->
            if r.regressed then
                "yes"

            else
                "no"
        )
        |> Rule.withOperators [ Rule.Is ]
    , choice "level" (Copy.levelColumn l) (List.map (\v -> ( v, Copy.levelName l v )) [ "error", "fatal" ]) .level |> some
    , choice "team" (Copy.teamField l) (List.map (\t -> ( t.key, t.name )) ctx.teams) (.service >> .team) |> some
    , choice "service" (Copy.serviceColumn l) (List.map (\s -> ( s.key, s.name )) ctx.services) (.service >> .key) |> Rule.withOperators [ Rule.Is ]
    , Rule.textField "assignee" (Copy.assigneeColumn l) (.assignee >> Maybe.map Tuple.second >> Maybe.withDefault "") |> Rule.withOperators [ Rule.Is, Rule.IsEmpty ]
    ]


columns : Context -> List (Table.Column Row Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "title")
        (Copy.titleColumn l)
        (\r ->
            Layout.stack [ Layout.gap 1 ]
                [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Error r.id))) r.title
                , Text.caption r.culprit
                ]
        )
        [ Table.minWidth 220, Table.sortText .title ]
    , Table.custom (id "status")
        (Copy.statusColumn l)
        (\r ->
            Layout.row [ Layout.gap 1, Layout.wrap ]
                [ Badge.view [ Badge.tone (statusTone r.status), Badge.settings ctx.settings ] (Copy.statusName l r.status)
                , if r.regressed then
                    Badge.view [ Badge.tone Theme.Warning, Badge.outline, Badge.settings ctx.settings ] (Copy.regressed l)

                  else
                    Html.text ""
                ]
        )
        [ Table.width 130 ]
    , Table.text (id "service") (Copy.serviceColumn l) (.service >> .name) [ Table.width 115 ]
    , Table.badge (id "level")
        (Copy.levelColumn l)
        (\r ->
            ( if r.level == "fatal" then
                Theme.Danger

              else
                Theme.Warning
            , Copy.levelName l r.level
            )
        )
        [ Table.width 80, Table.hiddenByDefault ]
    , Table.int (id "events") (Copy.eventsColumn l) .events [ Table.width 90, Table.alignRight ]
    , Table.custom (id "days") (Copy.weekColumn l) (\r -> Chart.sparkline [ Chart.ariaLabel (Copy.weekColumn l), Chart.settings ctx.settings ] r.days) [ Table.width 100, Table.unsortable ]
    , Table.text (id "lastSeen") (Copy.lastColumn l) (.lastSeen >> Ui.timeText ctx.settings) [ Table.width 140 ]
    , Table.text (id "firstSeen") (Copy.firstColumn l) (.firstSeen >> Ui.timeText ctx.settings) [ Table.width 140, Table.hiddenByDefault ]
    , Table.text (id "assignee") (Copy.assigneeColumn l) (.assignee >> Maybe.map Tuple.second >> Maybe.withDefault Shared.dash) [ Table.width 115 ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        button status label =
            Button.view [ Button.small, Button.id ("errors-" ++ status), Button.onClick (Many status), Button.settings ctx.settings ] label
    in
    { header = PageHeader.view [ PageHeader.title (Route.title l Route.Errors), PageHeader.subtitle (Copy.lead l) ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields l ctx)
                , FilterBar.quick
                    [ ( Copy.quickOpen l, Rule.is "status" "unresolved" )
                    , ( Copy.quickBack l, Rule.is "regressed" "yes" )
                    , ( Copy.quickMine l, Rule.allOf [ Rule.is "status" "unresolved", Rule.is "assignee" ctx.user.name ] )
                    ]
                , FilterBar.ariaLabel (Route.title l Route.Errors)
                , FilterBar.settings ctx.settings
                ]
                model.list
            , ServerList.viewTable ListMsg
                ([ Table.columns (columns ctx)
                 , Table.rowId Ids.int .id
                 , Table.rowLabel (\r -> r.title ++ ", " ++ r.service.name)
                 , Table.ariaLabel (Route.title l Route.Errors)
                 , Table.searchable
                 , Table.searchPlaceholder (Copy.search l)
                 , Table.columnChooser
                 , Table.settings ctx.settings
                 ]
                    ++ (if ctx.can "error.triage" then
                            [ Table.bulkActions [ button "resolved" (Copy.resolve l), button "ignored" (Copy.ignore l), button "unresolved" (Copy.reopen l) ] ]

                        else
                            []
                       )
                )
                model.list
            ]
    , overlays = []
    }
