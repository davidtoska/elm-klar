module Page.Drivers exposing (Model, Msg, failure, init, update, view)

{-| The drivers list: a server table with search, an activity filter, paging and sorting.
-}

import Api exposing (Driver, Failure, Paged)
import Browser.Navigation as Nav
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
import Klar.Table as Table
import Ui exposing (Ctx)


type alias Model =
    { table : Table.State Int
    , data : Remote (Paged Driver)
    , ticket : Int
    , active : Select.State String
    }


type Msg
    = TableMsg Table.Msg
    | ActiveMsg (Select.Msg String)
    | Got Int (Result Failure (Paged Driver))
    | Reload
    | Open Int


init : ( Model, Cmd Msg )
init =
    load
        { table = Table.init "drivers-table"
        , data = Remote.NotAsked
        , ticket = 0
        , active = Select.init "drivers-active"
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
                    ( "name", False )
    in
    ( { model | ticket = ticket, data = Remote.refresh model.data }
    , Api.get
        (Api.listPath "drivers"
            { page = query.page
            , size = query.pageSize
            , sort = sort
            , descending = descending
            , search = query.search
            , filters = Select.value model.active |> Maybe.map (\v -> [ ( "active", v ) ]) |> Maybe.withDefault []
            }
        )
        (Api.pagedDecoder Api.driverDecoder)
        (Got ticket)
    )


update : Ctx -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table

                next =
                    { model | table = table }

                ( loaded, request ) =
                    if Table.query table /= Table.query model.table then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map TableMsg cmd, request ] )

        ActiveMsg inner ->
            let
                ( active, cmd ) =
                    Select.update inner model.active

                next =
                    { model | active = active, table = Table.setPage 1 model.table }

                ( loaded, request ) =
                    if Select.value active /= Select.value model.active then
                        load next

                    else
                        ( next, Cmd.none )
            in
            ( loaded, Cmd.batch [ Cmd.map ActiveMsg cmd, request ] )

        Got ticket result ->
            if ticket /= model.ticket then
                ( model, Cmd.none )

            else
                ( { model | data = Remote.settle model.data (Result.mapError Api.failureProblem result) }, Cmd.none )

        Reload ->
            load model

        Open id ->
            ( model, Nav.pushUrl ctx.navKey ("/drivers/" ++ String.fromInt id) )


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        _ ->
            Nothing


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
            [ PageHeader.title (t Drivers)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings s ] (t Refresh) ]
            ]
        , Select.view ActiveMsg
            [ Select.label (t StatusFilter)
            , Select.placeholder (t AllDrivers)
            , Select.clearable
            , Select.options [ Select.option "1" (t Active), Select.option "0" (t Inactive) ]
            , Select.settings s
            ]
            model.active
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.remote (Remote.map .items model.data)
            , Table.server { total = Remote.toMaybe model.data |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "name") (t Name) .name [ Table.minWidth 180 ]
                , Table.text (Table.columnId "depot") (t Depot) .depotName []
                , Table.text (Table.columnId "licence") (t Licence) .licence []
                , Table.text (Table.columnId "phone") (t Phone) .phone []
                , Table.status (Table.columnId "active") (t Status) (\d -> ( Ui.driverTone d.active, activeText ctx d.active )) []
                ]
            , Table.searchable
            , Table.searchPlaceholder (t SearchDrivers)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.onRowClick (\d -> Open d.id)
            , Table.ariaLabel (t Drivers)
            , Table.settings s
            , Table.onRetry Reload
            , Table.onRefresh Reload
            , Table.emptyState [ EmptyState.title (t NoDrivers), EmptyState.description (t TryAnotherSearch) ]
            ]
            model.table
        ]


activeText : Ctx -> Bool -> String
activeText ctx active =
    if active then
        Ui.t ctx.settings Active

    else
        Ui.t ctx.settings Inactive
