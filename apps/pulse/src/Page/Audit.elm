module Page.Audit exposing (Model, Msg, init, update, urlChanged, view)

{-| Administration: the audit log. A `ServerList` whose filter travels as `rule=` (actor, action, record
type, date); a row opens a `Drawer` with the `Diff` of the change, and the server writes the CSV.
-}

import Api
import Api.Admin as Admin exposing (AuditRow)
import Context exposing (Context, Out(..))
import Copy.Admin as Copy
import Copy.Trail as Trail
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Drawer as Drawer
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
import Time
import Ui


type alias Model =
    { list : ServerList.State Int AuditRow
    , last : Maybe ServerList.Request
    , drawer : Drawer.State
    , shown : Maybe ( AuditRow, Diff.Diff )
    , diffState : Diff.State
    }


type Msg
    = ListMsg (ServerList.Msg AuditRow)
    | GotAudit ServerList.Request (Result Remote.Problem (ServerList.Answer AuditRow))
    | Open AuditRow
    | DrawerMsg Drawer.Msg
    | DiffMsg Diff.Msg


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        base =
            (ServerList.init "audit" []).state

        asked =
            ServerList.fromQueryString query base

        step =
            if List.isEmpty asked.requests then
                ServerList.refresh asked.state

            else
                asked
    in
    follow ctx
        { list = base
        , last = Nothing
        , drawer = Drawer.init "audit-drawer"
        , shown = Nothing
        , diffState = Diff.init "audit-diff"
        }
        step


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    follow ctx model (ServerList.fromQueryString query model.list)


follow : Context -> Model -> ServerList.Step Int AuditRow -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    ( { model | list = step.state, last = List.head (List.reverse step.requests) |> Maybe.map Just |> Maybe.withDefault model.last }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ Replace ("/audit?" ++ ServerList.toQueryString step.state) ]
    )


fetch : Context -> ServerList.Request -> Cmd Msg
fetch ctx request =
    Api.get (Settings.locale ctx.settings) (Api.listUrl "/audit" request) (KlarApi.pageDecoder Admin.auditDecoder) (GotAudit request)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        GotAudit request (Err failure) ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                follow ctx model (ServerList.update (ServerList.got request (Err failure)) model.list)

        GotAudit request (Ok answer) ->
            follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        Open row ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, shown = Just ( row, diffOf (Settings.locale ctx.settings) row ) }, Cmd.map DrawerMsg cmd, [] )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, [] )

        DiffMsg inner ->
            let
                ( state, cmd ) =
                    Diff.update inner model.diffState
            in
            ( { model | diffState = state }, Cmd.map DiffMsg cmd, [] )


diffOf : Locale -> AuditRow -> Diff.Diff
diffOf l row =
    Diff.fields (List.map (\c -> Trail.change l { entity = row.entity, field = c.field, from = c.from, to = c.to }) row.changes)


fields : Context -> List (Rule.Field AuditRow)
fields ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Rule.textField "actor" (Copy.actorFilter l) .userName
        |> Rule.withOperators [ Rule.Is, Rule.Contains ]
    , Rule.textField "action" (Copy.actionFilter l) .action
        |> Rule.withOperators [ Rule.Is, Rule.Contains, Rule.StartsWith ]
    , Rule.choiceField "entity" (Copy.entityFilter l) (List.map (\e -> { value = e, label = Copy.entityName l e }) entities) .entity
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.dateField "date" (Copy.dateFilter l) (.at >> Date.fromPosix Time.utc >> Just)
        |> Rule.withOperators [ Rule.Is, Rule.Before, Rule.After, Rule.Between, Rule.InLastDays ]
    ]


{-| The record types the server writes to the log.
-}
entities : List String
entities =
    [ "actionItem", "alert", "alertRule", "dashboard", "deploy", "episode", "error", "incident", "log", "policy", "preferences", "savedView", "savedViews", "schedule", "service", "silence", "simulator", "slo", "statusPage", "status_post", "team", "user" ]


columns : Context -> List (Table.Column AuditRow Msg)
columns ctx =
    let
        l =
            Settings.locale ctx.settings

        id =
            Table.columnId
    in
    [ Table.custom (id "at") (Copy.timeColumn l) (\row -> Html.text (Ui.timeText ctx.settings row.at)) [ Table.width 160, Table.sortNumber (.at >> Time.posixToMillis >> toFloat) ]
    , Table.text (id "user") (Copy.personColumn l) .userName [ Table.width 160 ]
    , Table.text (id "action") (Copy.actionColumn l) (.action >> Copy.actionName l) [ Table.width 170 ]
    , Table.text (id "entity") (Copy.recordColumn l) (\row -> String.trim (Copy.entityName l row.entity ++ " " ++ row.entityId)) [ Table.width 170 ]
    , Table.text (id "summary") (Copy.summaryColumn l) (.summary >> Trail.summary l) [ Table.minWidth 220, Table.unsortable ]
    ]


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        csv =
            case model.last of
                Just request ->
                    Api.listUrl "/audit/export.csv" request

                Nothing ->
                    "/audit/export.csv"
    in
    { header =
        PageHeader.view
            [ PageHeader.title (Copy.auditTitle l)
            , PageHeader.subtitle (Copy.auditLead l)
            , PageHeader.actions
                [ Link.view [ Link.id "audit-csv", Link.settings ctx.settings ] (Link.serverFile { url = "/api" ++ csv, fileName = "audit.csv" }) (Copy.exportCsv l) ]
            ]
    , body =
        Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fields ctx), FilterBar.ariaLabel (Copy.auditAria l), FilterBar.settings ctx.settings ]
                model.list
            , ServerList.viewTable ListMsg
                [ Table.columns (columns ctx)
                , Table.rowId Ids.int .id
                , Table.rowLabel (.summary >> Trail.summary l)
                , Table.ariaLabel (Copy.auditAria l)
                , Table.searchable
                , Table.searchPlaceholder (Copy.searchPlaceholder l)
                , Table.onRowClick Open
                , Table.settings ctx.settings
                ]
                model.list
            ]
    , overlays = [ sideDrawer ctx model ]
    }


{-| Drawn from the start, before a row is chosen: a closed drawer hears which row has the focus, and gives it
back there.
-}
sideDrawer : Context -> Model -> Overlay Msg
sideDrawer ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case model.shown of
        Nothing ->
            Drawer.view DrawerMsg [ Drawer.settings ctx.settings ] model.drawer (Copy.auditTitle l) []

        Just ( row, diff ) ->
            Drawer.view DrawerMsg
                [ Drawer.subtitle (Ui.timeText ctx.settings row.at), Drawer.medium, Drawer.settings ctx.settings ]
                model.drawer
                (Trail.summary l row.summary)
                [ Layout.stack [ Layout.gap 3 ]
                    [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
                        [ DescriptionList.text (Copy.personColumn l) row.userName
                        , DescriptionList.text (Copy.actionColumn l) (Copy.actionName l row.action)
                        , DescriptionList.text (Copy.recordColumn l) (String.trim (Copy.entityName l row.entity ++ " " ++ row.entityId))
                        ]
                    , if Diff.isEmpty diff then
                        Text.text (Copy.noChanges l)

                      else
                        Diff.view DiffMsg [ Diff.ariaLabel (Copy.changesTitle l), Diff.settings ctx.settings ] model.diffState diff
                    ]
                ]
