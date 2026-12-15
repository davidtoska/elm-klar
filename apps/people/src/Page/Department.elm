module Page.Department exposing (Model, Msg, init, update, view)

{-| One department: its head, cost center, sub-departments and members.
-}

import Api exposing (DepartmentDetail, Failure, Page)
import Api.Employee exposing (Employee)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy
import Copy.Labels as Labels
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { id : Int
    , detail : Remote DepartmentDetail
    , members : Remote (Page Employee)
    , table : Table.State Int
    }


type Msg
    = GotDetail (Result Failure DepartmentDetail)
    | GotMembers (Result Failure (Page Employee))
    | TableMsg Table.Msg
    | Refresh
    | OpenEmployee Employee


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id, detail = Remote.Loading, members = Remote.Loading, table = Table.init "members" |> Table.setPageSize 25 }
    , requests ctx id
    )


requests : Context -> Int -> Cmd Msg
requests ctx id =
    Cmd.batch
        [ Api.get (Ui.lang ctx) ("/api/departments/" ++ String.fromInt id) Api.departmentDetailDecoder GotDetail
        , Api.get (Ui.lang ctx) ("/api/employees?department=" ++ String.fromInt id ++ "&direct=1&pageSize=200&sort=name") Api.Employee.employeePageDecoder GotMembers
        ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Ui.settle model.detail result }, Cmd.none, Ui.expired result )

        GotMembers result ->
            ( { model | members = Ui.settle model.members result }, Cmd.none, Ui.expired result )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, False )

        Refresh ->
            ( { model | detail = Remote.refresh model.detail, members = Remote.refresh model.members }, requests ctx model.id, False )

        OpenEmployee employee ->
            ( model, Nav.pushUrl ctx.key (Route.toPath (Route.Employee employee.id)), False )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx
    in
    Layout.stack [ Layout.gap 6 ]
        (header ctx model
            :: RemoteView.view [ RemoteView.id "department", RemoteView.onRetry Refresh, RemoteView.settings ctx.settings ]
                model.detail
                (\detail ->
                    let
                        d =
                            detail.department
                    in
                    [ Layout.grid [ Layout.minColumn 380, Layout.gap 6 ]
                        [ Card.view [ Card.title (t Copy.sectionDepartment) ]
                            [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                                [ DescriptionList.text (t Copy.departmentHead)
                                    (if d.headId == 0 then
                                        "-"

                                     else
                                        d.headName
                                    )
                                , DescriptionList.text (t Copy.costCenter) d.costCenter
                                , DescriptionList.text (t Copy.membersTitle) (String.fromInt d.employeeCount)
                                ]
                            ]
                        , Card.view [ Card.title (t Copy.subDepartments) ]
                            [ if List.isEmpty detail.children then
                                EmptyState.view [ EmptyState.title (t Copy.noSubDepartments), EmptyState.settings ctx.settings ]

                              else
                                DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                                    (List.map
                                        (\c ->
                                            DescriptionList.html c.name
                                                (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Department c.id))) (t (Copy.membersCount c.employeeCount)))
                                        )
                                        detail.children
                                    )
                            ]
                        ]
                    , Card.view [ Card.title (t Copy.membersTitle) ]
                        [ membersTable ctx model ]
                    ]
                )
        )


{-| The page title stays outside the remote content, so it exists while loading.
-}
header : Context -> Model -> Html Msg
header ctx model =
    let
        t =
            Ui.t ctx

        back =
            PageHeader.backLink { href = Route.toPath Route.Directory, label = t Copy.navDirectory }
    in
    PageHeader.view
        (case Remote.toMaybe model.detail of
            Just detail ->
                [ PageHeader.title detail.department.name
                , PageHeader.subtitle (t (Copy.membersCount detail.department.employeeCount))
                , back
                , PageHeader.badges [ Badge.status Theme.Neutral detail.department.costCenter ]
                ]

            Nothing ->
                [ PageHeader.title (t Copy.sectionDepartment), back ]
        )


membersTable : Context -> Model -> Html Msg
membersTable ctx model =
    let
        t =
            Ui.t ctx

        lang =
            Ui.lang ctx

        name e =
            e.firstName ++ " " ++ e.lastName
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel name
        , Table.remote (Remote.map .items model.members)
        , Table.columns
            [ Table.text (Table.columnId "name") (t Copy.name) name [ Table.cell (\e -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee e.id))) (name e)), Table.minWidth 200 ]
            , Table.text (Table.columnId "title") (t Copy.jobTitle) .title [ Table.minWidth 180 ]
            , Table.text (Table.columnId "location") (t Copy.location) .location []
            , Table.status (Table.columnId "status") (t Copy.status) (\e -> ( Ui.statusTone e.status, Labels.statusLabel lang e.status )) []
            , Table.text (Table.columnId "hireDate") (t Copy.hired) .hireDate []
            ]
        , Table.onRowClick OpenEmployee
        , Table.pageSizes [ 10, 25, 50 ]
        , Table.settings ctx.settings
        , Table.onRetry Refresh
        , Table.ariaLabel (t Copy.membersTitle)
        , Table.emptyState [ EmptyState.title (t Copy.noMembers) ]
        ]
        model.table
