module Page.Audit exposing (Model, Msg, failure, init, update, view)

{-| The audit log (manager): a server table, newest first, with an entity filter and
a search over the user and the detail.
-}

import Api exposing (AuditEntry, Failure, Paged)
import Copy exposing (Key(..))
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Ui exposing (Ctx)


type alias Model =
    { table : Table.State Int
    , data : Remote (Paged AuditEntry)
    , ticket : Int
    , entity : Select.State String
    }


type Msg
    = TableMsg Table.Msg
    | EntityMsg (Select.Msg String)
    | Got Int (Result Failure (Paged AuditEntry))
    | Reload


init : ( Model, Cmd Msg )
init =
    load
        { table = Table.init "audit-table"
        , data = Remote.NotAsked
        , ticket = 0
        , entity = Select.init "audit-entity"
        }


load : Model -> ( Model, Cmd Msg )
load model =
    let
        ticket =
            model.ticket + 1

        query =
            Table.query model.table

        ( sort, descending ) =
            case query.sort of
                ( column, direction ) :: _ ->
                    ( Table.columnName column, direction == Table.Descending )

                [] ->
                    ( "at", True )
    in
    ( { model | ticket = ticket, data = Remote.refresh model.data }
    , Api.get
        (Api.listPath "audit"
            { page = query.page
            , size = query.pageSize
            , sort = sort
            , descending = descending
            , search = query.search
            , filters = Select.value model.entity |> Maybe.map (\v -> [ ( "entity", v ) ]) |> Maybe.withDefault []
            }
        )
        (Api.pagedDecoder Api.auditDecoder)
        (Got ticket)
    )


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update _ msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                next =
                    { model | table = table }

                ( loaded, fetch ) =
                    if Table.query table /= Table.query model.table then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map TableMsg cmd, fetch ] )

        EntityMsg inner ->
            let
                ( entity, cmd ) =
                    Select.update inner model.entity

                next =
                    { model | entity = entity, table = Table.setPage 1 model.table }

                ( loaded, fetch ) =
                    if Select.value entity /= Select.value model.entity then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map EntityMsg cmd, fetch ] )

        Got ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                ( { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            load model


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        _ ->
            Nothing


entities : List String
entities =
    [ "order", "route", "stop", "exception", "vehicle", "maintenance", "session" ]


view : Ctx -> Model -> Html Msg
view ctx model =
    let
        s =
            ctx.settings

        t =
            Ui.t s
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (t AuditTitle)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh) ]
            ]
        , Select.view EntityMsg
            [ Select.label (t EntityLabel)
            , Select.placeholder (t AllEntities)
            , Select.clearable
            , Select.options (List.map (\e -> Select.option e e) entities)
            , Select.settings s
            ]
            model.entity
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel (\e -> e.action ++ " " ++ e.entity)
            , Table.remote (Remote.map .items model.data)
            , Table.server { total = Remote.toMaybe model.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "at") (t When) (\e -> Ui.dateTimeText s e.at) [ Table.minWidth 160 ]
                , Table.text (Table.columnId "user") (t UserLabel) (\e -> e.userName ++ " · " ++ Copy.role (Settings.locale s) e.role) [ Table.minWidth 160 ]
                , Table.text (Table.columnId "action") (t ActionLabel) .action []
                , Table.text (Table.columnId "entity")
                    (t EntityLabel)
                    (\e ->
                        e.entity
                            ++ (case e.entityId of
                                    Just id ->
                                        " #" ++ String.fromInt id

                                    Nothing ->
                                        ""
                               )
                    )
                    []
                , Table.text (Table.columnId "detail") (t DetailLabel) .detail [ Table.minWidth 240 ]
                ]
            , Table.searchable
            , Table.searchPlaceholder (t SearchAudit)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.ariaLabel (t AuditTitle)
            , Table.settings s
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t NoAudit), EmptyState.description (t TryAnotherSearch) ]
            ]
            model.table
        ]
