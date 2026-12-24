module Page.Audit exposing (Model, Msg, init, overlays, update, view)

{-| The audit log (controllers only): a server-paged, sorted table with a search over action,
user and detail, an object-type filter and a date range. The server refuses everyone else
with a 403, which the table shows as its failure state.
-}

import Api
import Api.Json
import Api.Reports
import Copy
import Copy.Reports as Reports
import Copy.Trail
import Html exposing (Html)
import Html.Attributes
import Klar.Button as Button
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Diff as Diff
import Klar.Drawer as Drawer
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.SegmentedControl as SegmentedControl
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Api.Reports.AuditRow
    , entity : String
    , range : DateRangePicker.State
    , drawer : Drawer.State
    , opened : Maybe Api.Reports.AuditRow
    }


type Msg
    = ListMsg (ServerList.Msg Api.Reports.AuditRow)
    | Answer ServerList.Request (Result Api.Failure (ServerList.Answer Api.Reports.AuditRow))
    | EntityChosen String
    | RangeMsg DateRangePicker.Msg
    | Open Api.Reports.AuditRow
    | DrawerMsg Drawer.Msg


init : ( Model, Cmd Msg )
init =
    let
        step =
            ServerList.init "audit" []
    in
    follow { list = step.state, entity = "", range = DateRangePicker.init "audit-range", drawer = Drawer.init "audit-drawer", opened = Nothing } step


filters : Model -> List ( String, String )
filters model =
    [ ( "entity", model.entity )
    , ( "from", DateRangePicker.from model.range |> Maybe.map Date.toIso |> Maybe.withDefault "" )
    , ( "to", DateRangePicker.to model.range |> Maybe.map Date.toIso |> Maybe.withDefault "" )
    ]


follow : Model -> ServerList.Step Int Api.Reports.AuditRow -> ( Model, Cmd Msg )
follow model step =
    let
        next =
            { model | list = step.state }
    in
    ( next
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: List.map
                (\request ->
                    Api.request
                        { method = "GET"
                        , path = Api.listUrlWith "audit" (filters next) request
                        , key = ""
                        , body = Nothing
                        , decoder = Api.Json.answer Api.Reports.auditRowDecoder
                        , toMsg = Answer request
                        }
                )
                step.requests
        )
    )


{-| A changed filter asks again from the first page.
-}
restart : Model -> ( Model, Cmd Msg, Effect )
restart model =
    let
        ( next, cmd ) =
            follow model (ServerList.mapTable (Table.setPage 1) model.list)
    in
    ( next, cmd, NoEffect )


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        ListMsg inner ->
            plain (follow model (ServerList.update inner model.list))

        Answer request (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, Unauthorized )

            else
                plain (follow model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list))

        Answer request (Ok answer) ->
            plain (follow model (ServerList.update (ServerList.got request (Ok answer)) model.list))

        Open row ->
            let
                ( drawer, cmd ) =
                    Drawer.open "" model.drawer
            in
            ( { model | drawer = drawer, opened = Just row }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        EntityChosen entity ->
            restart { model | entity = entity }

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range

                changed =
                    filters { model | range = range } /= filters model

                next =
                    { model | range = range }
            in
            if changed then
                let
                    ( restarted, restartCmd, effect ) =
                        restart next
                in
                ( restarted, Cmd.batch [ Cmd.map RangeMsg cmd, restartCmd ], effect )

            else
                ( next, Cmd.map RangeMsg cmd, NoEffect )


plain : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, Effect )
plain ( model, cmd ) =
    ( model, cmd, NoEffect )



-- VIEW


columns : Settings -> List (Table.Column Api.Reports.AuditRow Msg)
columns settings =
    [ Table.text (Table.columnId "at") (Reports.colWhen (Settings.locale settings)) (\a -> Ui.dateTime settings a.at) [ Table.width 180 ]
    , Table.text (Table.columnId "user") (Reports.colUser (Settings.locale settings)) .userName [ Table.width 160 ]
    , Table.text (Table.columnId "action") (Reports.colAction (Settings.locale settings)) .action [ Table.width 170 ]
    , Table.text (Table.columnId "entity")
        (Reports.colEntity (Settings.locale settings))
        (\a ->
            a.entity
                ++ (case a.entityId of
                        Just id ->
                            " #" ++ String.fromInt id

                        Nothing ->
                            ""
                   )
        )
        [ Table.width 140 ]
    , Table.text (Table.columnId "detail") (Reports.colDetail (Settings.locale settings)) (.detail >> Copy.Trail.detail (Settings.locale settings)) [ Table.unsortable, Table.minWidth 260 ]
    ]


entityOptions : Settings -> List (SegmentedControl.Option String)
entityOptions settings =
    SegmentedControl.option "" (Reports.filterAll (Settings.locale settings))
        :: List.map (\name -> SegmentedControl.option name name) [ "journal", "invoice", "account", "customer", "period", "user", "system" ]


view : Settings -> Model -> Html Msg
view settings model =
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = Copy.auditLog (Settings.locale settings)
            , subtitle = Reports.auditIntro (Settings.locale settings)
            , back = Nothing
            , actions =
                [ Button.view
                    [ Button.secondary
                    , Button.icon Icon.download
                    , Button.id "audit-export"
                    , Button.href (Link.serverFile { url = exportUrl model, fileName = "audit.csv" })
                    , Button.settings settings
                    ]
                    (Reports.exportCsv (Settings.locale settings))
                ]
            , badges = []
            }
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.settings settings
                , SegmentedControl.label (Reports.filterEntity (Settings.locale settings))
                , SegmentedControl.id "audit-entity"
                , SegmentedControl.options (entityOptions settings)
                , SegmentedControl.selected model.entity
                , SegmentedControl.onChange EntityChosen
                ]
            , DateRangePicker.view RangeMsg
                [ DateRangePicker.label (Reports.dateFrom (Settings.locale settings) ++ " - " ++ Reports.dateTo (Settings.locale settings))
                , DateRangePicker.settings settings
                ]
                model.range
            ]
        , ServerList.viewTable ListMsg
            [ Table.ariaLabel (Reports.listLabelAudit (Settings.locale settings))
            , Table.settings settings
            , Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.onRowClick Open
            , Table.searchable
            , Table.searchPlaceholder (Reports.searchPlaceholder (Settings.locale settings))
            , Table.pageSizes [ 25, 50, 100 ]
            ]
            model.list
        ]


{-| The server's CSV for what the list shows: the same filters, search and sort.
-}
exportUrl : Model -> String
exportUrl model =
    let
        query =
            ServerList.query model.list

        search =
            if String.isEmpty (String.trim query.search) then
                []

            else
                [ Url.Builder.string "q" (String.trim query.search) ]
    in
    Url.Builder.absolute [ "api", "audit", "export.csv" ]
        (search
            ++ List.filterMap
                (\( n, v ) ->
                    if v == "" then
                        Nothing

                    else
                        Just (Url.Builder.string n v)
                )
                (filters model)
        )


{-| The drawer of a row: who did what, and the fields of an edit as a before and after.
-}
overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings
    in
    case model.opened of
        Nothing ->
            []

        Just row ->
            [ Drawer.view DrawerMsg
                [ Drawer.right, Drawer.subtitle (Ui.dateTime settings row.at ++ " - " ++ row.userName), Drawer.settings settings ]
                model.drawer
                row.action
                [ Html.p [] [ Html.text (Copy.Trail.detail locale row.detail) ]
                , if List.isEmpty row.changes then
                    Html.p [ Html.Attributes.id "audit-no-fields" ] [ Html.text (Reports.auditNoFields locale) ]

                  else
                    Diff.viewStatic [ Diff.ariaLabel (Reports.auditChanges locale), Diff.settings settings ]
                        (Diff.fields (List.map (\c -> { label = c.field, before = c.from, after = c.to }) row.changes))
                ]
            ]
