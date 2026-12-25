module Page.Audit exposing (Model, Msg, enter, init, overlays, update, view)

{-| The audit log (controllers only): a server-paged, sorted table with a search over action,
user and detail, an object-type filter and a date range. The server refuses everyone else
with a 403, which the table shows as its failure state. The search, the filters, the sort and the
page stand in the address (`/audit?search=BL-000041&entity=bill`), as in the other lists.
-}

import Api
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
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int Api.Reports.AuditRow
    , asked : Bool
    , entity : Select.State String
    , range : DateRangePicker.State
    , drawer : Drawer.State
    , opened : Maybe Api.Reports.AuditRow
    }


type Msg
    = ListMsg (ServerList.Msg Api.Reports.AuditRow)
    | Answer ServerList.Request (Result Api.Failure (ServerList.Answer Api.Reports.AuditRow))
    | EntityMsg (Select.Msg String)
    | RangeMsg DateRangePicker.Msg
    | Open Api.Reports.AuditRow
    | DrawerMsg Drawer.Msg


{-| Nothing is asked until `enter`.
-}
init : Model
init =
    { list = (ServerList.init "audit" []).state |> ServerList.setParamNames [ "entity", "from", "to" ]
    , asked = False
    , entity = Select.init "audit-entity"
    , range = DateRangePicker.init "audit-range"
    , drawer = Drawer.init "audit-drawer"
    , opened = Nothing
    }


{-| The page is opened, or its address changed: the list and the controls read what it says. The
address the list wrote itself says what they show already, so nothing is asked twice and nothing
that is being typed is thrown away.
-}
enter : Settings -> String -> Model -> ( Model, Cmd Msg, Effect )
enter settings query model =
    let
        read =
            ServerList.fromQueryString query model.list

        -- a value the server does not know is left out, as in the other lists
        cleaned =
            ServerList.setParams (List.filter known (ServerList.params read.state)) read.state

        step =
            if List.isEmpty cleaned.requests then
                { read | state = cleaned.state }

            else
                { cleaned | cmd = Cmd.batch [ read.cmd, cleaned.cmd ] }
    in
    follow (showFilters settings step.state model)
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh step.state

         else
            step
        )


known : ( String, String ) -> Bool
known ( name, value ) =
    if name == "entity" then
        List.member value Copy.Trail.entities

    else
        Date.fromIso value /= Nothing


{-| The controls show the filters of the list; one that does already is left as it is.
-}
showFilters : Settings -> ServerList.State Int Api.Reports.AuditRow -> Model -> Model
showFilters settings list model =
    let
        valueOf name pairs =
            pairs |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        wanted name =
            valueOf name (ServerList.params list)

        differs name =
            wanted name /= valueOf name (filters model)
    in
    { model
        | entity =
            if differs "entity" then
                Select.setValue
                    (if wanted "entity" == "" then
                        Nothing

                     else
                        Just (wanted "entity")
                    )
                    model.entity

            else
                model.entity
        , range =
            if differs "from" || differs "to" then
                -- as text, since one of the two days may stand alone
                DateRangePicker.clear model.range
                    |> DateRangePicker.setText { from = wanted "from", to = wanted "to" }
                    |> DateRangePicker.setLimits [ DateRangePicker.settings settings ]

            else
                model.range
    }


filters : Model -> List ( String, String )
filters model =
    [ ( "entity", Select.value model.entity |> Maybe.withDefault "" )
    , ( "from", DateRangePicker.from model.range |> Maybe.map Date.toIso |> Maybe.withDefault "" )
    , ( "to", DateRangePicker.to model.range |> Maybe.map Date.toIso |> Maybe.withDefault "" )
    ]


{-| `followRule`, since the list writes its own parameters into the address.
-}
follow : Model -> ServerList.Step Int Api.Reports.AuditRow -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( list, cmd, effect ) =
            ListKit.followRule
                { path = "audit"
                , route = Route.Audit
                , params = ServerList.params step.state
                , decoder = Api.Reports.auditRowDecoder
                , toList = ListMsg
                , toAnswer = Answer
                }
                step
    in
    ( { model | list = list, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


{-| A changed filter asks again from the first page.
-}
restart : Model -> ( Model, Cmd Msg, Effect )
restart model =
    follow model (ServerList.setParams (filters model) model.list)


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answer request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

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

        EntityMsg inner ->
            let
                ( entity, cmd ) =
                    Select.update inner model.entity
            in
            filtered model { model | entity = entity } (Cmd.map EntityMsg cmd)

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range
            in
            filtered model { model | range = range } (Cmd.map RangeMsg cmd)


{-| Asks again when the step of a filter control changed what the list is filtered by.
-}
filtered : Model -> Model -> Cmd Msg -> ( Model, Cmd Msg, Effect )
filtered before next cmd =
    if filters next == filters before then
        ( next, cmd, NoEffect )

    else
        let
            ( restarted, restartCmd, effect ) =
                restart next
        in
        ( restarted, Cmd.batch [ cmd, restartCmd ], effect )



-- VIEW


columns : Settings -> List (Table.Column Api.Reports.AuditRow Msg)
columns settings =
    [ Table.text (Table.columnId "at") (Reports.colWhen (Settings.locale settings)) (\a -> Ui.dateTime settings a.at) [ Table.width 180 ]
    , Table.text (Table.columnId "user") (Reports.colUser (Settings.locale settings)) .userName [ Table.width 160 ]
    , Table.text (Table.columnId "action") (Reports.colAction (Settings.locale settings)) .action [ Table.width 170 ]
    , Table.text (Table.columnId "entity")
        (Reports.colEntity (Settings.locale settings))
        (\a ->
            Copy.Trail.entity (Settings.locale settings) a.entity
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
            [ Layout.stack [ Layout.width 240 ]
                [ Select.view EntityMsg
                    [ Select.settings settings
                    , Select.label (Reports.filterEntity (Settings.locale settings))
                    , Select.placeholder (Reports.filterAll (Settings.locale settings))
                    , Select.options (List.map (\code -> Select.option code (Copy.Trail.entity (Settings.locale settings) code)) Copy.Trail.entities)
                    , Select.clearable
                    ]
                    model.entity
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
