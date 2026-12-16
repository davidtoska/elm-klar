module Page.Directory exposing (Model, Msg, address, init, refresh, update, view)

{-| The directory: a `ServerList` of the employees with search, sort, paging and a filter
bar (state, department with sub-departments, location, employment type, level, hired
between). The list is in the address (`/people?search=nygaard&sort=-hireDate&page=2`), so a
link, Back and a reload bring the same list back. `managerId` is not a field of the filter
bar (a choice among hundreds of managers): it lives only in the address, as a removable tag.
-}

import Api exposing (Department, Failure)
import Api.Employee exposing (Employee)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Copy.Labels as Labels
import Html exposing (Html)
import Json.Decode as D
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Tag as Tag
import Klar.Theme as Theme
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Employee
    , departments : Remote (List Department)
    , managerName : Maybe ( String, String )
    }


type Msg
    = ListMsg (ServerList.Msg Employee)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Employee))
    | GotDepartments (Result Failure (List Department))
    | GotManager String (Result Failure String)
    | RemoveManager
    | Open Employee


{-| The address of the directory with these conditions in its filter bar: the link of a
number or a chart segment on Home that proves it.
-}
address : List Rule.Rule -> String
address rules =
    let
        start =
            (ServerList.init "directory" []).state |> ServerList.setParamNames [ "managerId" ]
    in
    Route.href Route.Directory ++ Route.withQuery (ServerList.toQueryString (ServerList.setRule (Rule.allOf rules) start).state)


{-| The page was opened at an address: the list is put where its query says, and asks.
-}
init : Context -> String -> ( Model, Cmd Msg )
init ctx query =
    let
        start =
            { list = (ServerList.init "directory" []).state |> ServerList.setParamNames [ "managerId" ]
            , departments = Remote.Loading
            , managerName = Nothing
            }

        ( model, cmd, _ ) =
            follow ctx start (ServerList.fromQueryString query start.list)
    in
    ( model, Cmd.batch [ cmd, Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments ] )


{-| The ticker saw a change: the list asks again; its rows stay until the answer comes.
-}
refresh : Context -> Model -> ( Model, Cmd Msg )
refresh ctx model =
    let
        ( next, cmd, _ ) =
            follow ctx model (ServerList.refresh model.list)
    in
    ( next, cmd )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Answered request result ->
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( model, Cmd.none, [ SessionEnded ] )

                    else
                        follow ctx model (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) model.list)

                Ok answer ->
                    follow ctx model (ServerList.update (ServerList.got request (Ok answer)) model.list)

        GotDepartments result ->
            let
                next =
                    { model | departments = Ui.settle model.departments result }
            in
            if Ui.expired result then
                ( next, Cmd.none, [ SessionEnded ] )

            else if departmentFilterOn next then
                -- The first request went out before the names of the departments were known.
                follow ctx next (ServerList.refresh next.list)

            else
                ( next, Cmd.none, [] )

        GotManager id result ->
            case result of
                Ok name ->
                    ( { model | managerName = Just ( id, name ) }, Cmd.none, [] )

                Err failure ->
                    ( model, Cmd.none, onlyIf (failure.status == 401) SessionEnded )

        RemoveManager ->
            follow ctx model (ServerList.setParams [] model.list)

        Open employee ->
            ( model, Nav.pushUrl ctx.key (Route.href (Route.Employee employee.id)), [] )


onlyIf : Bool -> a -> List a
onlyIf condition value =
    if condition then
        [ value ]

    else
        []


{-| The one place that turns a step of the list into commands: the requests, and the address
that now describes the list.
-}
follow : Context -> Model -> ServerList.Step Int Employee -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    let
        next =
            { model | list = step.state }

        manager =
            managerId step.state

        managerChanged =
            manager /= managerId model.list || model.managerName == Nothing

        lookup =
            case manager of
                Just "me" ->
                    Cmd.none

                Just id ->
                    if managerChanged then
                        Api.get (Ui.lang ctx) ("/api/employees/" ++ id) (D.map2 (\first last -> first ++ " " ++ last) (D.field "firstName" D.string) (D.field "lastName" D.string)) (GotManager id)

                    else
                        Cmd.none

                Nothing ->
                    Cmd.none
    in
    ( next
    , Cmd.batch
        (Cmd.map ListMsg step.cmd
            :: lookup
            :: List.map (fetch ctx next) step.requests
        )
    , if List.isEmpty step.requests then
        []

      else
        [ ReplaceQuery (ServerList.toQueryString step.state) ]
    )


managerId : ServerList.State Int Employee -> Maybe String
managerId list =
    ServerList.params list
        |> List.filter (\( name, _ ) -> name == "managerId")
        |> List.head
        |> Maybe.map Tuple.second


departmentFilterOn : Model -> Bool
departmentFilterOn model =
    Rule.valuesOf (knownFields model) "department" (ServerList.rule model.list) /= Nothing


knownFields : Model -> List (Rule.Field Employee)
knownFields model =
    fieldsOf Locale.en (Remote.toMaybe model.departments |> Maybe.withDefault [])


fetch : Context -> Model -> ServerList.Request -> Cmd Msg
fetch ctx model request =
    let
        known =
            knownFields model
    in
    Api.get
        (Ui.lang ctx)
        (Api.listUrl "employees"
            (Api.choiceParams known [ "state", "department", "location", "employmentType", "level" ] request
                ++ Api.rangeParams "hireDate" request
            )
            request
        )
        answerDecoder
        (Answered request)


answerDecoder : D.Decoder (ServerList.Answer Employee)
answerDecoder =
    D.map2 (\rows total -> { rows = rows, total = Just total })
        (D.field "items" (D.list Api.Employee.employeeDecoder))
        (D.field "total" D.int)



-- Filter bar


{-| The fields of the filter bar. They only describe what the server can filter by: the
rows are not in the browser.
-}
fieldsOf : Locale -> List Department -> List (Rule.Field Employee)
fieldsOf lang departments =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        choices labelOf values =
            List.map (\v -> { value = v, label = labelOf v }) values

        only =
            Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ Rule.bareField "state" (Copy.status lang) (Rule.choiceKind (choices (Labels.statusLabel lang) [ "starting", "active", "on_leave", "leaving", "terminated" ])) |> only
    , Rule.bareField "department" (Copy.departmentName lang) (Rule.choiceKind (List.map (\d -> { value = String.fromInt d.id, label = String.repeat d.depth "  " ++ d.name }) departments)) |> only
    , Rule.bareField "location" (Copy.location lang) (Rule.choiceKind (choices identity [ "Oslo", "Bergen", "Trondheim", "Stavanger", "Stockholm", "Copenhagen", "London", "Remote" ])) |> only
    , Rule.bareField "employmentType" (Copy.employmentType lang) (Rule.choiceKind (choices (Labels.employmentLabel lang) [ "permanent", "fixed_term", "contractor", "intern" ])) |> only
    , Rule.bareField "level" (pick "Nivå" "Level") (Rule.choiceKind (choices identity [ "1", "2", "3", "4", "5", "6", "7" ])) |> only
    , Rule.bareField "hireDate" (Copy.hired lang) Rule.dateKind |> Rule.withOperators [ Rule.Between ]
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx

        lang =
            Ui.lang ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t Copy.navDirectory)
            , PageHeader.subtitle (ServerList.total model.list |> Maybe.map String.fromInt |> Maybe.withDefault "")
            , PageHeader.actions
                (if ctx.can "employee.create" then
                    [ Button.view [ Button.primary, Button.icon Icon.userPlus, Button.id "new-hire", Button.href (Link.internal (Route.toPath Route.NewHire)), Button.settings ctx.settings ]
                        (Ui.pick ctx "Ny ansatt" "New hire")
                    ]

                 else
                    []
                )
            ]
        , managerTag ctx model
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf lang (Remote.toMaybe model.departments |> Maybe.withDefault []))
            , FilterBar.settings ctx.settings
            , FilterBar.ariaLabel (t Copy.navDirectory)
            ]
            model.list
        , ServerList.viewTable ListMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel (\e -> e.firstName ++ " " ++ e.lastName)
            , Table.columns
                [ Table.text (Table.columnId "name")
                    (t Copy.name)
                    (\e -> e.firstName ++ " " ++ e.lastName)
                    [ Table.cell (nameCell ctx), Table.minWidth 220 ]
                , Table.text (Table.columnId "number") (t Copy.number) .number [ Table.width 110 ]
                , Table.text (Table.columnId "title") (t Copy.jobTitle) .title [ Table.minWidth 180 ]
                , Table.text (Table.columnId "department") (t Copy.departmentName) .departmentName [ Table.minWidth 160 ]
                , Table.text (Table.columnId "location") (t Copy.location) .location []
                , Table.text (Table.columnId "manager") (t Copy.manager) .managerName [ Table.unsortable ]
                , Table.status (Table.columnId "state")
                    (t Copy.status)
                    (\e -> ( Ui.statusTone e.state, Labels.statusLabel lang e.state ))
                    [ Table.unsortable ]
                , Table.text (Table.columnId "hireDate") (t Copy.hired) .hireDate []
                , Table.text (Table.columnId "email") (t Copy.email) .email [ Table.unsortable, Table.hiddenByDefault ]
                ]
            , Table.onRowClick Open
            , Table.searchable
            , Table.searchPlaceholder (t Copy.searchEmployees)
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.columnChooser
            , Table.settings ctx.settings
            , Table.ariaLabel (t Copy.navDirectory)
            , Table.emptyState [ EmptyState.title (t Copy.noEmployees), EmptyState.description (t Copy.noEmployeesHint) ]
            ]
            model.list
        ]


{-| The name column: initials in an avatar (decorative, the name follows it) and the link.
-}
nameCell : Context -> Employee -> Html Msg
nameCell ctx e =
    let
        name =
            e.firstName ++ " " ++ e.lastName
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter ]
        [ Avatar.view [ Avatar.size Theme.Small, Avatar.decorative, Avatar.settings ctx.settings ] name
        , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Employee e.id))) name
        ]


{-| `?managerId=` as a removable tag above the list: "Reports to Henrik Solberg".
-}
managerTag : Context -> Model -> Html Msg
managerTag ctx model =
    case managerId model.list of
        Nothing ->
            Html.text ""

        Just id ->
            let
                name =
                    if id == "me" then
                        ctx.user.name

                    else
                        case model.managerName of
                            Just ( known, found ) ->
                                if known == id then
                                    found

                                else
                                    "#" ++ id

                            Nothing ->
                                "#" ++ id
            in
            Tag.view
                [ Tag.onRemove RemoveManager
                , Tag.removeId "remove-manager-filter"
                , Tag.removeLabel (Ui.pick ctx "Fjern filteret" "Remove the filter")
                , Tag.settings ctx.settings
                ]
                (Ui.pick ctx "Rapporterer til " "Reports to " ++ name)
