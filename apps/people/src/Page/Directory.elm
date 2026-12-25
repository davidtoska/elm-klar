module Page.Directory exposing (Model, Msg, address, init, overlays, refresh, update, view)

{-| The directory: a `ServerList` of the employees with search, sort, paging and a filter
bar (state, department with sub-departments, location, employment type, level, hired
between). The list is in the address (`/people?search=nygaard&sort=-hireDate&page=2`), so a
link, Back and a reload bring the same list back. `managerId` is not a field of the filter
bar (a choice among hundreds of managers): it lives only in the address, as a removable tag.
Saved views are kept on the server (four are shared and locked); a person with `org.manage`
selects rows (or "all N matching") to change their manager or department from a day, and
anyone with `export.csv` downloads the list as a CSV with the same filters.
-}

import Api exposing (Department, Failure)
import Api.Employee exposing (Employee)
import Api.Leave
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy
import Copy.Labels as Labels
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Tag as Tag
import Klar.Theme as Theme
import Page.Directory.Bulk as Bulk
import Route
import Ui


type alias Model =
    { list : ServerList.State Int Employee
    , departments : Remote (List Department)
    , managerName : Maybe ( String, String )
    , bulk : Bulk.State
    , busy : Bool
    , last : Maybe ServerList.Request
    , outcome : Maybe ( Theme.Tone, String )
    , writes : Api.Writes
    }


type Msg
    = ListMsg (ServerList.Msg Employee)
    | Answered ServerList.Request (Result Failure (ServerList.Answer Employee))
    | GotDepartments (Result Failure (List Department))
    | GotManager String (Result Failure String)
    | RemoveManager
    | Open Employee
    | GotViews (Result Failure (List SavedViews.SavedView))
    | SavedViewsDone (Result Failure (List SavedViews.SavedView))
    | ExportCsv
    | OpenBulk Bulk.Kind
    | BulkMsg Bulk.Msg
    | BulkDone (Result Failure Int)
    | DismissOutcome
    | NoOp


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
            , bulk = Bulk.init
            , busy = False
            , last = Nothing
            , outcome = Nothing
            , writes = Api.noWrites
            }

        ( model, cmd, _ ) =
            follow ctx start (ServerList.fromQueryString query start.list)
    in
    ( model
    , Cmd.batch
        [ cmd
        , Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments
        , Api.get (Ui.lang ctx) "/api/saved-views?list=directory" Api.Leave.viewsDecoder GotViews
        ]
    )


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
            let
                remembered =
                    { model | last = Just request }
            in
            case result of
                Err failure ->
                    if failure.status == 401 then
                        ( remembered, Cmd.none, [ SessionEnded ] )

                    else
                        follow ctx remembered (ServerList.update (ServerList.got request (Err (Api.toProblem failure))) remembered.list)

                Ok answer ->
                    follow ctx remembered (ServerList.update (ServerList.got request (Ok answer)) remembered.list)

        GotViews result ->
            viewsCame ctx model result

        SavedViewsDone result ->
            viewsCame ctx model result

        ExportCsv ->
            -- the same filters as the list; the server answers a file and the page stays
            case model.last of
                Just request ->
                    ( model, Api.download (String.replace "/api/employees?" "/api/employees/export.csv?" (requestUrl ctx model request)), [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        OpenBulk kind ->
            openBulk ctx model kind

        BulkMsg inner ->
            let
                ( bulk, cmd, submit ) =
                    Bulk.update ctx inner model.bulk

                -- An edit in the open dialog takes the last refusal away. The dialog also speaks after
                -- it has closed (it gives the focus back), and that must not take the outcome.
                next =
                    { model
                        | bulk = bulk
                        , outcome =
                            if Bulk.isOpen model.bulk then
                                Nothing

                            else
                                model.outcome
                    }
            in
            case submit of
                Just chosen ->
                    if model.busy then
                        ( { next | bulk = bulk }, Cmd.map BulkMsg cmd, [] )

                    else
                        sendBulk ctx next chosen (Cmd.map BulkMsg cmd)

                Nothing ->
                    ( next, Cmd.map BulkMsg cmd, [] )

        BulkDone result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok count ->
                    let
                        ( closed, closeCmd ) =
                            Bulk.close model.bulk

                        ( cleared, clearCmd, outs ) =
                            follow ctx
                                { model | busy = False, writes = writes, bulk = closed, outcome = Just ( Theme.Success, changedText ctx count ) }
                                (ServerList.mapTable Table.clearSelection model.list)

                        ( refreshed, refreshCmd, _ ) =
                            follow ctx cleared (ServerList.refresh cleared.list)
                    in
                    -- the button that opened the dialog goes away with the selection
                    ( refreshed, Cmd.batch [ Cmd.map BulkMsg closeCmd, clearCmd, refreshCmd, Klar.focus "bulk-outcome" NoOp ], outs )

                Err failure ->
                    ( { model | busy = False, writes = writes, outcome = Just ( Theme.Danger, reasonOf failure ) }
                    , Cmd.none
                    , onlyIf (failure.status == 401) SessionEnded
                    )

        DismissOutcome ->
            ( { model | outcome = Nothing }, Cmd.none, [] )

        NoOp ->
            ( model, Cmd.none, [] )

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
follow =
    followWith True


{-| `store` is False for views that came from the server: they are not saved again.
-}
followWith : Bool -> Context -> Model -> ServerList.Step Int Employee -> ( Model, Cmd Msg, List Out )
followWith store ctx model step =
    let
        payload views =
            E.list SavedViews.encode views

        ( saved, writes ) =
            case ( store, step.save ) of
                ( True, Just views ) ->
                    let
                        ( key, w ) =
                            Api.keyFor ctx.keySeed "views" (payload views) model.writes
                    in
                    ( [ Api.send (Ui.lang ctx) "PUT" "/api/saved-views?list=directory" key (payload views) Api.Leave.viewsDecoder SavedViewsDone ], w )

                _ ->
                    ( [], model.writes )

        next =
            { model | list = step.state, writes = writes }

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
            ++ saved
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
    Api.get (Ui.lang ctx) (requestUrl ctx model request) answerDecoder (Answered request)


requestUrl : Context -> Model -> ServerList.Request -> String
requestUrl _ model request =
    Api.listUrl "employees"
        (Api.choiceParams (knownFields model) [ "state", "department", "location", "employmentType", "level", "manager", "probation" ] request
            ++ Api.rangeParams "hireDate" request
        )
        request


viewsCame : Context -> Model -> Result Failure (List SavedViews.SavedView) -> ( Model, Cmd Msg, List Out )
viewsCame ctx model result =
    case result of
        Ok views ->
            followWith False ctx model (ServerList.setViews views model.list)

        Err failure ->
            ( { model | outcome = Just ( Theme.Warning, failure.message ) }, Cmd.none, onlyIf (failure.status == 401) SessionEnded )


{-| The most people one bulk change touches; the server refuses more, and so does the dialog
before it opens.
-}
bulkCap : Int
bulkCap =
    500


{-| How many people the selection stands for: the ticked rows, or every match but the ones
taken out.
-}
bulkCount : Model -> Int
bulkCount model =
    case ServerList.target Ids.int model.list of
        Just (ServerList.Picked ids) ->
            List.length ids

        Just (ServerList.Matching { except }) ->
            (ServerList.total model.list |> Maybe.withDefault 0) - List.length except

        Nothing ->
            0


openBulk : Context -> Model -> Bulk.Kind -> ( Model, Cmd Msg, List Out )
openBulk ctx model kind =
    if bulkCount model == 0 then
        ( model, Cmd.none, [] )

    else if bulkCount model > bulkCap then
        ( { model
            | outcome =
                Just
                    ( Theme.Warning
                    , Ui.count ctx (bulkCount model) ( "person passer. Høyst ", "personer passer. Høyst " ) ( "person matches. At most ", "people match. At most " )
                        ++ String.fromInt bulkCap
                        ++ Ui.pick ctx " kan endres samtidig: snevre inn filteret." " can be changed at once: narrow the filter."
                    )
          }
        , Cmd.none
        , []
        )

    else
        let
            ( bulk, cmd ) =
                Bulk.open ctx
                    kind
                    (case kind of
                        Bulk.Manager ->
                            "bulk-manager"

                        Bulk.Department ->
                            "bulk-department"
                    )
                    model.bulk
        in
        ( { model | bulk = bulk, outcome = Nothing }, Cmd.map BulkMsg cmd, [] )


{-| The request of a bulk change: the ticked ids, or "everyone the list shows but these", where
the server reads the filter itself from the query string.
-}
sendBulk : Context -> Model -> Bulk.Submit -> Cmd Msg -> ( Model, Cmd Msg, List Out )
sendBulk ctx model chosen keep =
    let
        target =
            case ( ServerList.target Ids.int model.list, model.last ) of
                ( Just (ServerList.Picked ids), _ ) ->
                    Just ( "ids", E.list E.int ids )

                ( Just (ServerList.Matching { query, rule, except }), Just request ) ->
                    Just
                        ( "matching"
                        , E.object
                            [ ( "query", E.string (queryOf (requestUrl ctx model { request | query = query, rule = rule })) )
                            , ( "except", E.list E.int except )
                            ]
                        )

                _ ->
                    Nothing

        ( path, field ) =
            case chosen.kind of
                Bulk.Manager ->
                    ( "/api/employees/bulk/manager", "managerId" )

                Bulk.Department ->
                    ( "/api/employees/bulk/department", "departmentId" )
    in
    case target of
        Nothing ->
            ( model, keep, [] )

        Just pair ->
            let
                payload =
                    E.object [ pair, ( "effectiveFrom", E.string chosen.day ), ( field, E.int chosen.value ) ]

                ( key, writes ) =
                    Api.keyFor ctx.keySeed "bulk-employees" payload model.writes
            in
            ( { model | busy = True, writes = writes }
            , Cmd.batch [ keep, Api.send (Ui.lang ctx) "POST" path key payload (D.field "count" D.int) BulkDone ]
            , []
            )


{-| What follows the ? of an address.
-}
queryOf : String -> String
queryOf url =
    String.split "?" url |> List.drop 1 |> String.join "?"


changedText : Context -> Int -> String
changedText ctx count =
    Ui.count ctx count ( "person endret eller planlagt.", "personer endret eller planlagt." ) ( "person changed or scheduled.", "people changed or scheduled." )


{-| The server's own words for a refusal: the field that names the person or the filter, else
the general message.
-}
reasonOf : Failure -> String
reasonOf failure =
    [ "ids", "matching", "effectiveFrom", "managerId", "departmentId" ]
        |> List.filterMap (\name -> Dict.get name failure.fields)
        |> List.head
        |> Maybe.withDefault failure.message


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
    , Rule.bareField "manager" (pick "Rapporterer til" "Reports to") (Rule.choiceKind [ { value = "me", label = pick "Meg" "Me" } ]) |> Rule.withOperators [ Rule.Is ]
    , Rule.bareField "probation" (pick "Prøvetid" "Probation") (Rule.choiceKind [ { value = "on", label = pick "I prøvetid" "In probation" } ]) |> Rule.withOperators [ Rule.Is ]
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
            , PageHeader.subtitle (ServerList.total model.list |> Maybe.map (\n -> Ui.count ctx n ( "ansatt", "ansatte" ) ( "person", "people" )) |> Maybe.withDefault "")
            , PageHeader.actions
                ((if ctx.can "export.csv" then
                    [ Button.view [ Button.secondary, Button.id "export-csv", Button.icon Icon.download, Button.onClick ExportCsv, Button.settings ctx.settings ] (Ui.pick ctx "Last ned CSV" "Download CSV") ]

                  else
                    []
                 )
                    ++ (if ctx.can "employee.create" then
                            [ Button.view [ Button.primary, Button.icon Icon.userPlus, Button.id "new-hire", Button.href (Link.internal (Route.toPath Route.NewHire)), Button.settings ctx.settings ]
                                (Ui.pick ctx "Ny ansatt" "New hire")
                            ]

                        else
                            []
                       )
                )
            ]
        , case model.outcome of
            Just ( tone, text ) ->
                Alert.view [ Alert.tone tone, Alert.polite, Alert.onDismiss DismissOutcome, Alert.id "bulk-outcome", Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
        , managerTag ctx model
        , ServerList.viewSavedViews ListMsg [ SavedViews.settings ctx.settings, SavedViews.label (Ui.pick ctx "Visninger" "Views") ] model.list
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf lang (Remote.toMaybe model.departments |> Maybe.withDefault []))
            , FilterBar.settings ctx.settings
            , FilterBar.ariaLabel (t Copy.navDirectory)
            ]
            model.list
        , ServerList.viewTable ListMsg
            ([ Table.rowId Ids.int .id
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
                , Table.text (Table.columnId "hireDate") (t Copy.hired) .hireDate [ Table.cell (\r -> Html.text (Ui.day ctx r.hireDate)) ]
                , Table.text (Table.columnId "email") (t Copy.email) .email [ Table.unsortable, Table.hiddenByDefault ]
                ]
             , Table.onRowClick Open
             ]
                ++ (if ctx.can "org.manage" then
                        [ Table.selectable
                        , Table.bulkActions
                            [ Button.view [ Button.small, Button.id "bulk-manager", Button.icon Icon.users, Button.onClick (OpenBulk Bulk.Manager), Button.settings ctx.settings ] (Ui.pick ctx "Bytt leder" "Change manager")
                            , Button.view [ Button.small, Button.id "bulk-department", Button.icon Icon.building, Button.onClick (OpenBulk Bulk.Department), Button.settings ctx.settings ] (Ui.pick ctx "Flytt til avdeling" "Move to department")
                            ]
                        ]

                    else
                        []
                   )
                ++ [ Table.searchable
                   , Table.searchPlaceholder (t Copy.searchEmployees)
                   , Table.pageSizes [ 25, 50, 100 ]
                   , Table.columnChooser
                   , Table.settings ctx.settings
                   , Table.ariaLabel (t Copy.navDirectory)
                   , Table.emptyState [ EmptyState.title (t Copy.noEmployees), EmptyState.description (t Copy.noEmployeesHint) ]
                   ]
            )
            model.list
        ]


{-| The bulk dialog.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        failure =
            case model.outcome of
                Just ( Theme.Danger, text ) ->
                    Just text

                _ ->
                    Nothing
    in
    List.map (Klar.Overlay.map BulkMsg)
        (Bulk.overlays ctx (Remote.toMaybe model.departments |> Maybe.withDefault []) (bulkCount model) model.busy failure model.bulk)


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
