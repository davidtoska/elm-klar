module Page.Services exposing (Model, Msg, fields, init, update, urlChanged, view)

{-| Screen 3: the services list. A `ServerList` whose whole filter travels as `rule=` (plan 6.2),
kept in the address so a view can be linked and survives a reload.
-}

import Api
import Api.Catalogue as Catalogue exposing (ServiceRow)
import Context exposing (Context, Out(..))
import Copy
import Copy.Catalogue as Copy
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Chart as Chart
import Klar.FilterBar as FilterBar
import Klar.Format as Format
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
import Klar.Text as Text
import Route
import Ui


type alias Model =
    { list : ServerList.State String ServiceRow
    , last : Maybe ServerList.Request
    }


type Msg
    = ListMsg (ServerList.Msg ServiceRow)
    | GotServices ServerList.Request (Result Api.Failure (ServerList.Answer ServiceRow))
    | Open ServiceRow


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "services" []).state

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked
    in
    follow ctx { list = base, last = Nothing } step


{-| The address changed (Back, a link, or our own `replaceUrl`): follow it unless it already says what is shown.
-}
urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    if query == ServerList.toQueryString model.list then
        ( model, Cmd.none, [] )

    else
        follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step String ServiceRow -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state, last = List.head (List.reverse step.requests) |> orKeep model.last }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/services?" ++ ServerList.toQueryString step.state) ]
    )


orKeep : Maybe a -> Maybe a -> Maybe a
orKeep old new =
    case new of
        Just _ ->
            new

        Nothing ->
            old


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings)
        (Api.listUrl "/services" request)
        (Catalogue.answerDecoder Catalogue.serviceRowDecoder)
        (GotServices request)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotServices request (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

        GotServices request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        Open row ->
            ( model, Cmd.none, [ Go (Route.Service row.key) ] )


fields : Locale -> Context -> List (Rule.Field ServiceRow)
fields locale ctx =
    [ Rule.choiceField "team" (Copy.filterTeam locale) (List.map (\t -> { value = t.key, label = t.name }) ctx.teams) (.team >> .key)
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "tier" (Copy.filterTier locale) (List.map (\n -> { value = String.fromInt n, label = Copy.tierName locale n }) [ 1, 2, 3 ]) (.tier >> String.fromInt)
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "kind" (Copy.filterKind locale) (List.map (\k -> { value = k, label = Copy.kindName locale k }) [ "service", "datastore", "queue", "external" ]) .kind
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.choiceField "status" (Copy.filterStatus locale) (List.map (\s -> { value = s, label = Copy.statusName locale s }) [ "operational", "degraded", "outage", "maintenance" ]) .status
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.textField "tag" (Copy.filterTag locale) (.tags >> String.join ",")
        |> Rule.withOperators [ Rule.Is ]
    ]


columns : Context -> List (Table.Column ServiceRow Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "name")
        (Copy.nameColumn l)
        (\row -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Service row.key))) row.name)
        [ Table.minWidth 170, Table.sortText .name ]
    , Table.text (id "kind") (Copy.kindColumn l) (.kind >> Copy.kindName l) [ Table.width 110, Table.hiddenByDefault ]
    , Table.custom (id "tier") (Copy.tierColumn l) (\row -> Ui.tierBadge ctx.settings row.tier) [ Table.width 90, Table.sortNumber (.tier >> toFloat) ]
    , Table.text (id "team") (Copy.teamColumn l) (.team >> .name) [ Table.width 130 ]
    , Table.badge (id "status") (Copy.statusColumn l) (\row -> ( Ui.statusTone row.status, Copy.statusName l row.status )) [ Table.width 130 ]
    , Table.text (id "errorRate") (Copy.errorRateColumn l) (.errorRate >> Ui.errorRateText ctx.settings) [ Table.width 110, Table.alignRight ]
    , Table.text (id "p95") (Copy.p95Column l) (.p95 >> Format.decimal l 0) [ Table.width 90, Table.alignRight ]
    , Table.custom (id "spark") (Copy.sparkColumn l) (\row -> Chart.sparkline [ Chart.title row.name ] row.spark) [ Table.width 115, Table.unsortable ]
    , Table.int (id "openIncidents") (Copy.incidentsColumn l) .openIncidents [ Table.width 90, Table.alignRight, Table.unsortable ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        csv =
            case model.last of
                Just request ->
                    Api.listUrl "/services/export.csv" { request | offset = 0 }

                Nothing ->
                    "/services/export.csv"
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.servicesTitle l)
            , PageHeader.subtitle (Copy.servicesLead l)
            , PageHeader.actions
                (List.filterMap identity
                    [ if ctx.can "export.csv" then
                        Just (Html.a [ Attr.href ("/api" ++ csv), Attr.attribute "download" "services.csv" ] [ Text.text (Copy.exportCsv l) ])

                      else
                        Nothing
                    , if ctx.can "service.edit" then
                        Just (Button.view [ Button.primary, Button.id "new-service", Button.href (Link.internal "/services/new"), Button.settings ctx.settings ] (Copy.newService l))

                      else
                        Nothing
                    ]
                )
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields l ctx), FilterBar.ariaLabel (Copy.servicesAria l), FilterBar.settings ctx.settings ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx)
                , Table.rowId Ids.string .key
                , Table.rowLabel .name
                , Table.ariaLabel (Copy.servicesAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchPlaceholder l)
                , Table.onRowClick Open
                , Table.columnChooser
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays = []
    }
