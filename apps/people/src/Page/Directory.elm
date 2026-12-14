module Page.Directory exposing (Model, Msg, init, update, view)

{-| The directory: a server table of the employees with search, filters, sort and
paging. The request is the table's query.
-}

import Api exposing (Department, Failure, Page)
import Api.Employee exposing (Employee)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Labels as Labels
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Table as Table
import Route
import Ui
import Url.Builder


type alias Model =
    { table : Table.State Int
    , employees : Remote (Page Employee)
    , generation : Int
    , departments : Remote (List Department)
    }


type Msg
    = TableMsg Table.Msg
    | Refresh
    | GotEmployees Int (Result Failure (Page Employee))
    | GotDepartments (Result Failure (List Department))
    | Open Employee


init : Context -> ( Model, Cmd Msg )
init _ =
    fetch
        { table = Table.init "employees" |> Table.setPageSize 25
        , employees = Remote.NotAsked
        , generation = 0
        , departments = Remote.Loading
        }
        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Api.get "/api/departments" Api.departmentsDecoder GotDepartments ])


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
                        fetch { model | table = table }
                in
                ( next, Cmd.batch [ Cmd.map TableMsg cmd, request ], False )

            else
                ( { model | table = table }, Cmd.map TableMsg cmd, False )

        Refresh ->
            let
                ( next, request ) =
                    fetch model
            in
            ( next, request, False )

        GotEmployees generation result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | employees = Ui.settle model.employees result }, Cmd.none, Ui.expired result )

        GotDepartments result ->
            ( { model | departments = Ui.settle model.departments result }, Cmd.none, Ui.expired result )

        Open employee ->
            ( model, Nav.pushUrl ctx.key (Route.href (Route.Employee employee.id)), False )


{-| The server list request is the table's query: search, filters, sort and page.
-}
fetch : Model -> ( Model, Cmd Msg )
fetch model =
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
                    ( "name", "asc" )

        optional name value =
            value |> Maybe.map (\v -> [ Url.Builder.string name v ]) |> Maybe.withDefault []

        path =
            Url.Builder.absolute [ "api", "employees" ]
                ([ Url.Builder.int "page" query.page
                 , Url.Builder.int "pageSize" query.pageSize
                 , Url.Builder.string "sort" sortKey
                 , Url.Builder.string "dir" direction
                 ]
                    ++ (if String.trim query.search == "" then
                            []

                        else
                            [ Url.Builder.string "q" (String.trim query.search) ]
                       )
                    ++ optional "status" (filterValue "status")
                    ++ optional "department" (filterValue "department")
                )

        generation =
            model.generation + 1
    in
    ( { model | employees = startIfEmpty (Remote.refresh model.employees), generation = generation }
    , Api.get path Api.Employee.employeePageDecoder (GotEmployees generation)
    )


startIfEmpty : Remote a -> Remote a
startIfEmpty remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx

        lang =
            Ui.lang ctx

        statusOptions =
            List.map (\s -> { value = s, label = Labels.statusLabel lang s }) [ "active", "on_leave", "terminated" ]

        departmentOptions =
            Remote.toMaybe model.departments
                |> Maybe.withDefault []
                |> List.map (\d -> { value = String.fromInt d.id, label = String.repeat d.depth "  " ++ d.name })
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t Copy.navDirectory)
            , PageHeader.subtitle (Remote.toMaybe model.employees |> Maybe.map (\p -> String.fromInt p.total) |> Maybe.withDefault "")
            ]
        , Table.view TableMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel (\e -> e.firstName ++ " " ++ e.lastName)
            , Table.remote (Remote.map .items model.employees)
            , Table.server { total = Remote.toMaybe model.employees |> Maybe.map .total }
            , Table.columns
                [ Table.text (Table.columnId "name")
                    (t Copy.name)
                    (\e -> e.firstName ++ " " ++ e.lastName)
                    [ Table.cell (\e -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Employee e.id))) (e.firstName ++ " " ++ e.lastName)), Table.minWidth 200 ]
                , Table.text (Table.columnId "title") (t Copy.jobTitle) .title [ Table.minWidth 180 ]
                , Table.text (Table.columnId "department") (t Copy.departmentName) .departmentName [ Table.filterSelect, Table.filterOptions departmentOptions, Table.minWidth 160 ]
                , Table.text (Table.columnId "location") (t Copy.location) .location []
                , Table.status (Table.columnId "status")
                    (t Copy.status)
                    (\e -> ( Ui.statusTone e.status, Labels.statusLabel lang e.status ))
                    [ Table.filterSelect, Table.filterOptions statusOptions ]
                , Table.text (Table.columnId "hireDate") (t Copy.hired) .hireDate []
                , Table.text (Table.columnId "email") (t Copy.email) .email [ Table.unsortable, Table.hiddenByDefault ]
                ]
            , Table.onRowClick Open
            , Table.searchable
            , Table.searchPlaceholder (t Copy.searchEmployees)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.columnChooser
            , Table.settings ctx.settings
            , Table.onRetry Refresh
            , Table.onRefresh Refresh
            , Table.ariaLabel (t Copy.navDirectory)
            , Table.emptyState [ EmptyState.title (t Copy.noEmployees), EmptyState.description (t Copy.noEmployeesHint) ]
            ]
            model.table
        ]
