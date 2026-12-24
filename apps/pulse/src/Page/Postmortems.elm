module Page.Postmortems exposing (Model, Msg, init, statusTone, update, urlChanged, view)

{-| Screen 18: every postmortem, with filters by status, root cause, severity, team and author. The rule is in
the address, so a filtered list can be shared.
-}

import Api
import Api.Catalogue as Catalogue
import Api.Postmortems as Postmortems exposing (Row)
import Context exposing (Context, Out(..))
import Copy.Incidents as Incidents
import Copy.Postmortems as Copy
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.Incident.Cards as Cards
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Row }


type Msg
    = ListMsg (ServerList.Msg Row)
    | Got ServerList.Request (Result Api.Failure (ServerList.Answer Row))
    | Open Row


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "postmortems" []).state

        asked =
            ServerList.fromQueryString query base
    in
    follow ctx
        (if List.isEmpty asked.requests then
            ServerList.refresh asked.state

         else
            asked
        )


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    if query == ServerList.toQueryString model.list then
        ( model, Cmd.none, [] )

    else
        follow ctx (ServerList.fromQueryString query model.list)


follow : Context -> ServerList.Step Int Row -> ( Model, Cmd Msg, List Out )
follow ctx step =
    ( { list = step.state }
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.get (Settings.locale ctx.settings)
                        (Api.listUrl "/postmortems" request)
                        (Catalogue.answerDecoder Postmortems.decoder)
                        (Got request)
                )
                step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ Replace (Route.href Route.Postmortems ++ "?" ++ ServerList.toQueryString step.state) ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx (ServerList.update inner model.list)

        Got request (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

        Got request (Ok answer) ->
            follow ctx (ServerList.update (ServerList.got request (Ok answer)) model.list)

        Open row ->
            ( model, Cmd.none, [ Go (Route.Postmortem row.id) ] )


statusTone : String -> Theme.Tone
statusTone status =
    case status of
        "draft" ->
            Theme.Neutral

        "in_review" ->
            Theme.Info

        _ ->
            Theme.Success


fields : Locale -> Context -> List (Rule.Field Row)
fields l ctx =
    let
        choice id label name values read =
            Rule.choiceField id label (List.map (\v -> { value = v, label = name l v }) values) read
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ choice "status" (Copy.statusColumn l) Copy.statusName [ "draft", "in_review", "published" ] .status
    , choice "rootCause" (Copy.causeColumn l) Copy.causeName [ "deploy", "capacity", "dependency", "config", "external", "unknown" ] .rootCause
    , Rule.choiceField "team" (Copy.teamColumn l) (List.map (\t -> { value = t.key, label = t.name }) ctx.teams) .teamKey
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , choice "severity" (Copy.severityColumn l) Incidents.severityName [ "sev1", "sev2", "sev3", "sev4" ] .severity
    , Rule.textField "author" (Copy.authorColumn l) (.author >> .name)
    ]


columns : Context -> List (Table.Column Row Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "incident")
        (Copy.incidentColumn l)
        (\row ->
            Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Incident row.number))) (Incidents.label row.number)
                , Badge.view [ Badge.tone (Cards.tone row.severity), Badge.settings ctx.settings ] (Incidents.severityName l row.severity)
                ]
        )
        [ Table.width 170 ]
    , Table.custom (id "title")
        (Copy.titleColumn l)
        (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Postmortem row.id))) row.title)
        [ Table.minWidth 260 ]
    , Table.custom (id "status")
        (Copy.statusColumn l)
        (\row -> Badge.view [ Badge.tone (statusTone row.status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l row.status))
        [ Table.width 150 ]
    , Table.text (id "rootCause") (Copy.causeColumn l) (\row -> Copy.causeName l row.rootCause) [ Table.width 130 ]
    , Table.text (id "author") (Copy.authorColumn l) (.author >> .name) [ Table.width 170 ]
    , Table.text (id "published") (Copy.publishedColumn l) (.publishedAt >> Maybe.map (Ui.timeText ctx.settings) >> Maybe.withDefault "-") [ Table.width 170 ]
    , Table.text (id "openItems") (Copy.openItemsColumn l) (.openItems >> String.fromInt) [ Table.width 150, Table.alignRight ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.title l), PageHeader.subtitle (Copy.lead l) ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields l ctx), FilterBar.ariaLabel (Copy.aria l), FilterBar.settings ctx.settings ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx)
                , Table.rowId Ids.int .id
                , Table.rowLabel (\row -> Incidents.label row.number ++ " " ++ row.title)
                , Table.ariaLabel (Copy.aria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchPlaceholder l)
                , Table.onRowClick Open
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays = []
    }
