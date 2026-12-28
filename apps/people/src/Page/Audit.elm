module Page.Audit exposing (Model, Msg, init, overlays, update, view)

{-| The audit log (HR): every write of the application, with server paging, sorting,
search over the summary and actor, and filters for the entity and the action.
Rows of people, departments, leave, checklists and pay rounds link to the record. A row opens a drawer with what
the write changed (a Diff of its fields) and the raw detail (a JSON viewer); the date range
and the other filters also decide what the CSV button downloads.
-}

import Api exposing (Page)
import Context exposing (Context)
import Copy.Audit as Words
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Route
import Time
import Ui
import Url.Builder


type alias Entry =
    { id : Int
    , at : Time.Posix
    , actor : String
    , action : String
    , entity : String
    , entityId : Int
    , summary : String
    , detail : D.Value
    , changes : List Change
    }


type alias Change =
    { field : String
    , from : String
    , to : String
    }


{-| A value of a change as the text the Diff shows: text, numbers and flags.
-}
valueText : Decoder String
valueText =
    D.oneOf
        [ D.string
        , D.map String.fromInt D.int
        , D.map String.fromFloat D.float
        , D.map
            (\b ->
                if b then
                    "true"

                else
                    "false"
            )
            D.bool
        , D.null ""
        ]


changeDecoder : Decoder Change
changeDecoder =
    D.map3 Change (D.field "field" D.string) (D.field "from" valueText) (D.field "to" valueText)


entryDecoder : Decoder Entry
entryDecoder =
    D.map8 (\id at actor action entity entityId summary detail -> Entry id at actor action entity entityId summary detail [])
        (D.field "id" D.int)
        (D.field "at" Api.moment)
        (D.field "actor" D.string)
        (D.field "action" D.string)
        (D.field "entity" D.string)
        (D.field "entityId" D.int)
        (D.field "summary" D.string)
        (D.field "detail" D.value)
        |> D.map
            (\entry ->
                { entry
                    | changes =
                        D.decodeValue (D.at [ "changes" ] (D.list changeDecoder)) entry.detail
                            |> Result.withDefault []
                }
            )


pageDecoder : Decoder (Page Entry)
pageDecoder =
    D.map4 Page (D.field "items" (D.list entryDecoder)) (D.field "total" D.int) (D.field "page" D.int) (D.field "pageSize" D.int)


type alias Model =
    { table : Table.State Int
    , entries : Remote (Page Entry)
    , generation : Int
    , range : DateRangePicker.State
    , drawer : Drawer.State
    , json : JsonViewer.State
    , selected : Maybe Entry
    }


type Msg
    = TableMsg Table.Msg
    | GotEntries Int (Result Remote.Problem (Page Entry))
    | Refresh
    | RangeMsg DateRangePicker.Msg
    | DrawerMsg Drawer.Msg
    | JsonMsg JsonViewer.Msg
    | Open Entry
    | Download


init : Context -> ( Model, Cmd Msg )
init ctx =
    fetch ctx
        { table = Table.init "audit" |> Table.setPageSize 25
        , entries = Remote.Loading
        , generation = 0
        , range = DateRangePicker.init "audit-range"
        , drawer = Drawer.init "audit-drawer"
        , json = JsonViewer.init "audit-json"
        , selected = Nothing
        }


{-| The filters of the table and of the date range as address parameters: the list and the CSV ask the same.
-}
filterParams : Model -> List Url.Builder.QueryParameter
filterParams model =
    let
        query =
            Table.query model.table

        filterValue name =
            query.filters
                |> List.filter (\( column, _ ) -> Table.columnName column == name)
                |> List.head
                |> Maybe.andThen
                    (\( _, filter ) ->
                        case filter of
                            Table.OneOf (first :: _) ->
                                Just first

                            _ ->
                                Nothing
                    )

        optional name value =
            value |> Maybe.map (\v -> [ Url.Builder.string name v ]) |> Maybe.withDefault []
    in
    (if String.trim query.search == "" then
        []

     else
        [ Url.Builder.string "q" (String.trim query.search) ]
    )
        ++ optional "entity" (filterValue "entity")
        ++ optional "action" (filterValue "action")
        ++ (case DateRangePicker.value model.range of
                Just ( from, to ) ->
                    [ Url.Builder.string "from" (Date.toIso from), Url.Builder.string "to" (Date.toIso to) ]

                Nothing ->
                    []
           )


fetch : Context -> Model -> ( Model, Cmd Msg )
fetch ctx model =
    let
        query =
            Table.query model.table

        ( sortKey, direction ) =
            case query.sort of
                ( column, dir ) :: _ ->
                    ( Table.columnName column
                    , if dir == Table.Ascending then
                        "asc"

                      else
                        "desc"
                    )

                [] ->
                    ( "id", "desc" )

        path =
            Url.Builder.absolute [ "api", "audit" ]
                ([ Url.Builder.int "page" query.page
                 , Url.Builder.int "pageSize" query.pageSize
                 , Url.Builder.string "sort" sortKey
                 , Url.Builder.string "dir" direction
                 ]
                    ++ filterParams model
                )

        generation =
            model.generation + 1
    in
    ( { model | entries = Remote.refresh model.entries, generation = generation }
    , Api.get (Ui.lang ctx) path pageDecoder (GotEntries generation)
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            if Table.query table /= Table.query model.table then
                let
                    ( next, request ) =
                        fetch ctx { model | table = table }
                in
                ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ], False )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, False )

        GotEntries generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | entries = Remote.settle model.entries result }, Cmd.none, Ui.expired result )

        Refresh ->
            let
                ( next, cmd ) =
                    fetch ctx model
            in
            ( next, cmd, False )

        RangeMsg inner ->
            let
                ( range, rangeCmd ) =
                    DateRangePicker.update inner model.range

                ( next, request ) =
                    if DateRangePicker.value range /= DateRangePicker.value model.range then
                        fetch ctx { model | range = range, table = Table.setPage 1 model.table }

                    else
                        ( { model | range = range }, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map RangeMsg rangeCmd, request ], False )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, False )

        JsonMsg inner ->
            let
                ( json, cmd ) =
                    JsonViewer.update inner model.json
            in
            ( { model | json = json }, Cmd.map JsonMsg cmd, False )

        Open entry ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, selected = Just entry, json = JsonViewer.expandAll model.json }, Cmd.map DrawerMsg cmd, False )

        Download ->
            ( model
            , Api.download (Url.Builder.absolute [ "api", "audit", "export.csv" ] (filterParams model))
            , False
            )


whenText : Context -> Time.Posix -> String
whenText ctx at =
    Settings.dateTime ctx.settings at


{-| Where a record can be opened, or nowhere. The id 0 stands for several records.
-}
recordRoute : Entry -> Maybe Route.Route
recordRoute entry =
    if entry.entityId == 0 then
        Nothing

    else
        case entry.entity of
            "employee" ->
                Just (Route.Employee entry.entityId)

            "change" ->
                Just (Route.Employee entry.entityId)

            "leave" ->
                -- An adjustment names the person, not a request.
                if entry.action == "adjust" then
                    Just (Route.Employee entry.entityId)

                else
                    Just (Route.LeaveRequest entry.entityId)

            "checklist" ->
                Just (Route.Checklist entry.entityId)

            "payround" ->
                Just (Route.PayRound (Just entry.entityId))

            "department" ->
                Just (Route.Department entry.entityId)

            _ ->
                Nothing


view : Context -> Model -> Html Msg
view ctx model =
    let
        options label values =
            List.map (\v -> { value = v, label = label (Ui.lang ctx) v }) values
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Revisjonslogg" "Audit log")
            , PageHeader.subtitle (Remote.toMaybe model.entries |> Maybe.map (\p -> Ui.count ctx p.total ( "oppføring", "oppføringer" ) ( "entry", "entries" )) |> Maybe.withDefault "")
            , PageHeader.actions
                [ Button.view [ Button.secondary, Button.id "audit-csv", Button.icon Icon.download, Button.onClick Download, Button.settings ctx.settings ] (Ui.pick ctx "Last ned CSV" "Download CSV")
                , Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (Ui.pick ctx "Last på nytt" "Reload")
                ]
            ]
        , DateRangePicker.view RangeMsg
            [ DateRangePicker.label (Ui.pick ctx "Periode" "Period")
            , DateRangePicker.clearable
            , DateRangePicker.settings ctx.settings
            ]
            model.range
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .summary
            , Table.onRowClick Open
            , Table.remote (Remote.map .items model.entries)
            , Table.server { total = Remote.toMaybe model.entries |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "at") (Ui.pick ctx "Tidspunkt" "When") (.at >> whenText ctx) [ Table.minWidth 170 ]
                , Table.text (Table.columnId "actor") (Ui.pick ctx "Utført av" "Actor") .actor [ Table.minWidth 140 ]
                , Table.text (Table.columnId "action") (Ui.pick ctx "Handling" "Action") (.action >> Words.action (Ui.lang ctx)) [ Table.filterSelect, Table.filterOptions (options Words.action Words.actions) ]
                , Table.text (Table.columnId "entity") (Ui.pick ctx "Type" "Entity") (.entity >> Words.entity (Ui.lang ctx)) [ Table.filterSelect, Table.filterOptions (options Words.entity Words.entities) ]
                , Table.text (Table.columnId "summary")
                    (Ui.pick ctx "Sammendrag" "Summary")
                    .summary
                    [ Table.unsortable
                    , Table.wrap
                    , Table.minWidth 300
                    , Table.cell
                        (\e ->
                            case recordRoute e of
                                Just route ->
                                    Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath route)) e.summary

                                Nothing ->
                                    Html.text e.summary
                        )
                    ]
                ]
            , Table.searchable
            , Table.searchPlaceholder (Ui.pick ctx "Søk i sammendrag og utført av" "Search summary and actor")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.columnChooser
            , Table.settings ctx.settings
            , Table.onRetry Refresh
            , Table.onRefresh Refresh
            , Table.ariaLabel (Ui.pick ctx "Revisjonslogg" "Audit log")
            , Table.emptyState
                [ EmptyState.title (Ui.pick ctx "Ingen oppføringer" "No entries")
                , EmptyState.description (Ui.pick ctx "Ingen treff for dette søket." "Nothing matches this search.")
                ]
            ]
            model.table
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Drawer.view DrawerMsg
        [ Drawer.large, Drawer.settings ctx.settings ]
        model.drawer
        (model.selected |> Maybe.map (.action >> Words.action (Ui.lang ctx)) |> Maybe.withDefault "")
        (case model.selected of
            Just entry ->
                [ drawerBody ctx model entry ]

            Nothing ->
                []
        )
    ]


drawerBody : Context -> Model -> Entry -> Html Msg
drawerBody ctx model entry =
    let
        t =
            Ui.pick ctx

        fields =
            List.map (\c -> { label = Words.fieldLabel (Ui.lang ctx) c.field, before = Just (Words.fieldValue (Ui.lang ctx) c.field c.from), after = Just (Words.fieldValue (Ui.lang ctx) c.field c.to) }) entry.changes
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.strong entry.summary
        , Text.muted (whenText ctx entry.at ++ " - " ++ entry.actor ++ " - " ++ Words.entity (Ui.lang ctx) entry.entity ++ " " ++ String.fromInt entry.entityId)
        , Text.strong (t "Det som ble endret" "What changed")
        , if List.isEmpty fields then
            Text.muted (t "Denne handlingen la ikke igjen noen felt-endringer." "This action left no field changes.")

          else
            Diff.viewStatic [ Diff.ariaLabel (t "Det som ble endret" "What changed"), Diff.settings ctx.settings ] (Diff.fields fields)
        , Text.strong (t "Rådata" "Raw detail")
        , JsonViewer.view JsonMsg
            [ JsonViewer.rootLabel "detail", JsonViewer.ariaLabel (t "Rådata" "Raw detail"), JsonViewer.settings ctx.settings ]
            model.json
            entry.detail
        ]
