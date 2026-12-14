module Page.Incidents exposing (Model, Msg, failure, init, update, view)

{-| Screen 9: the incidents, paged, sorted and filtered on the server (search, status,
severity).
-}

import Api exposing (Failure, Incident, Paged)
import Browser.Navigation as Nav
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Table as Table
import Route
import Session exposing (Context, tr)
import Url.Builder


type alias Model =
    { table : Table.State Int
    , status : Select.State String
    , severity : Select.State String
    , data : Remote (Paged Incident)
    , ticket : Int
    }


type Msg
    = TableMsg Table.Msg
    | StatusMsg (Select.Msg String)
    | SeverityMsg (Select.Msg String)
    | GotPage Int (Result Failure (Paged Incident))
    | Open Incident
    | Reload


init : ( Model, Cmd Msg )
init =
    load
        { table = Table.init "incidents-table"
        , status = Select.init "incidents-status"
        , severity = Select.init "incidents-severity"
        , data = Remote.Loading
        , ticket = 0
        }


load : Model -> ( Model, Cmd Msg )
load model =
    let
        query =
            Table.query model.table

        ticket =
            model.ticket + 1

        sortParams =
            case query.sort of
                ( column, direction ) :: _ ->
                    [ Url.Builder.string "sort" (Table.columnName column)
                    , Url.Builder.string "dir"
                        (if direction == Table.Descending then
                            "desc"

                         else
                            "asc"
                        )
                    ]

                [] ->
                    []

        filter name select =
            Select.value select |> Maybe.map (\v -> [ Url.Builder.string name v ]) |> Maybe.withDefault []

        params =
            [ Url.Builder.int "page" query.page, Url.Builder.int "pageSize" query.pageSize ]
                ++ (if String.isEmpty query.search then
                        []

                    else
                        [ Url.Builder.string "q" query.search ]
                   )
                ++ sortParams
                ++ filter "status" model.status
                ++ filter "severity" model.severity
    in
    ( { model | ticket = ticket, data = Remote.refresh model.data }
    , Api.get ("/incidents" ++ Url.Builder.toQuery params) (Api.pagedDecoder Api.incidentDecoder) (GotPage ticket)
    )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotPage _ (Err f) ->
            Just f

        _ ->
            Nothing


update : Nav.Key -> Msg -> Model -> ( Model, Cmd Msg )
update key msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                ( next, fetch ) =
                    if Table.query table /= Table.query model.table then
                        load { model | table = table }

                    else
                        ( { model | table = table }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map TableMsg cmd, fetch ] )

        StatusMsg inner ->
            let
                ( status, cmd ) =
                    Select.update inner model.status

                ( next, fetch ) =
                    if Select.value status /= Select.value model.status then
                        load { model | status = status, table = Table.setPage 1 model.table }

                    else
                        ( { model | status = status }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map StatusMsg cmd, fetch ] )

        SeverityMsg inner ->
            let
                ( severity, cmd ) =
                    Select.update inner model.severity

                ( next, fetch ) =
                    if Select.value severity /= Select.value model.severity then
                        load { model | severity = severity, table = Table.setPage 1 model.table }

                    else
                        ( { model | severity = severity }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map SeverityMsg cmd, fetch ] )

        GotPage ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                ( { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) }, Cmd.none )

        Open incident ->
            ( model, Nav.pushUrl key (Route.toPath (Route.IncidentShow incident.id)) )

        Reload ->
            load model


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            tr ctx.settings

        options values =
            Select.options (List.map (\v -> Select.option v v) values)
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (t "Incidents" "Hendelser") ]
        , Layout.row [ Layout.gap 4, Layout.wrap ]
            [ Select.view StatusMsg
                [ Select.label "Status"
                , Select.placeholder (t "Any status" "Alle statuser")
                , Select.clearable
                , options [ "investigating", "identified", "monitoring", "resolved" ]
                , Select.settings ctx.settings
                ]
                model.status
            , Select.view SeverityMsg
                [ Select.label (t "Severity" "Alvorlighet")
                , Select.placeholder (t "Any severity" "Alle grader")
                , Select.clearable
                , options [ "sev1", "sev2", "sev3", "sev4" ]
                , Select.settings ctx.settings
                ]
                model.severity
            ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .title
            , Table.remote (Remote.map .items model.data)
            , Table.server { total = Remote.toMaybe model.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "title") (t "Title" "Tittel") .title [ Table.minWidth 260 ]
                , Table.badge (Table.columnId "severity") (t "Severity" "Alvorlighet") (\i -> ( Session.severityTone i.severity, i.severity )) []
                , Table.status (Table.columnId "status") "Status" (\i -> ( Session.statusTone i.status, i.status )) []
                , Table.text (Table.columnId "service") (t "Service" "Tjeneste") .serviceName [ Table.unsortable ]
                , Table.text (Table.columnId "commander") (t "Commander" "Leder") (.commander >> Maybe.withDefault "–") [ Table.unsortable ]
                , Table.text (Table.columnId "started") (t "Started" "Startet") (.startedAt >> Session.timeText) []
                ]
            , Table.searchable
            , Table.searchPlaceholder (t "Search title or summary" "Søk i tittel eller sammendrag")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.onRowClick Open
            , Table.ariaLabel (t "Incidents" "Hendelser")
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t "No incidents" "Ingen hendelser"), EmptyState.description (t "Try another search or filter." "Prøv et annet søk eller filter.") ]
            , Table.settings ctx.settings
            ]
            model.table
        ]
