module Page.Department exposing (Model, Msg, init, update, view)

{-| One department: its head, cost center, sub-departments and members.
-}

import Api exposing (DepartmentDetail, Employee, Failure, Page)
import Browser.Navigation as Nav
import Copy exposing (Key(..))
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
import Shared exposing (Context)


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


init : Int -> ( Model, Cmd Msg )
init id =
    ( { id = id, detail = Remote.Loading, members = Remote.Loading, table = Table.init "members" |> Table.setPageSize 25 }
    , requests id
    )


requests : Int -> Cmd Msg
requests id =
    Cmd.batch
        [ Api.get ("/api/departments/" ++ String.fromInt id) Api.departmentDetailDecoder GotDetail
        , Api.get ("/api/employees?department=" ++ String.fromInt id ++ "&direct=1&pageSize=200&sort=name") Api.employeePageDecoder GotMembers
        ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Shared.settle model.detail result }, Cmd.none, Shared.expired result )

        GotMembers result ->
            ( { model | members = Shared.settle model.members result }, Cmd.none, Shared.expired result )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, False )

        Refresh ->
            ( { model | detail = Remote.refresh model.detail, members = Remote.refresh model.members }, requests model.id, False )

        OpenEmployee employee ->
            ( model, Nav.pushUrl ctx.key (Route.toPath (Route.Employee employee.id)), False )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Shared.t ctx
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
                        [ Card.view [ Card.title (t SectionDepartment) ]
                            [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                                [ DescriptionList.text (t DepartmentHead)
                                    (if d.headId == 0 then
                                        "-"

                                     else
                                        d.headName
                                    )
                                , DescriptionList.text (t CostCenter) d.costCenter
                                , DescriptionList.text (t MembersTitle) (String.fromInt d.employeeCount)
                                ]
                            ]
                        , Card.view [ Card.title (t SubDepartments) ]
                            [ if List.isEmpty detail.children then
                                EmptyState.view [ EmptyState.title (t NoSubDepartments), EmptyState.settings ctx.settings ]

                              else
                                DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                                    (List.map
                                        (\c ->
                                            DescriptionList.html c.name
                                                (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Department c.id))) (t (MembersCount c.employeeCount)))
                                        )
                                        detail.children
                                    )
                            ]
                        ]
                    , Card.view [ Card.title (t MembersTitle) ]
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
            Shared.t ctx

        back =
            PageHeader.backLink { href = Route.toPath Route.Directory, label = t NavDirectory }
    in
    PageHeader.view
        (case Remote.toMaybe model.detail of
            Just detail ->
                [ PageHeader.title detail.department.name
                , PageHeader.subtitle (t (MembersCount detail.department.employeeCount))
                , back
                , PageHeader.badges [ Badge.status Theme.Neutral detail.department.costCenter ]
                ]

            Nothing ->
                [ PageHeader.title (t SectionDepartment), back ]
        )


membersTable : Context -> Model -> Html Msg
membersTable ctx model =
    let
        t =
            Shared.t ctx

        lang =
            Shared.lang ctx

        name e =
            e.firstName ++ " " ++ e.lastName
    in
    Table.view TableMsg
        [ Table.rowId Ids.int .id
        , Table.rowLabel name
        , Table.remote (Remote.map .items model.members)
        , Table.columns
            [ Table.text (Table.columnId "name") (t Name) name [ Table.cell (\e -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee e.id))) (name e)), Table.minWidth 200 ]
            , Table.text (Table.columnId "title") (t JobTitle) .title [ Table.minWidth 180 ]
            , Table.text (Table.columnId "location") (t Location) .location []
            , Table.status (Table.columnId "status") (t Status) (\e -> ( Shared.statusTone e.status, Copy.statusLabel lang e.status )) []
            , Table.text (Table.columnId "hireDate") (t Hired) .hireDate []
            ]
        , Table.onRowClick OpenEmployee
        , Table.pageSizes [ 10, 25, 50 ]
        , Table.settings ctx.settings
        , Table.onRetry Refresh
        , Table.ariaLabel (t MembersTitle)
        , Table.emptyState [ EmptyState.title (t NoMembers) ]
        ]
        model.table
