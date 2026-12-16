module Page.Org exposing (Model, Msg, init, overlays, update, view)

{-| The organisation: one `Tree` in a `Splitter` over two hierarchies, "By department"
and "By reporting line" (people from the top down, each person's reports loaded when
the node opens). An "As of" date shows the organisation on that day, with a banner
that lists the moves planned until then. The right side shows the selected department
(facts, members, and for `org.manage` new, edit, move and close) or the selected person.
-}

import Api exposing (Failure)
import Api.Employee as Employee exposing (EmployeeOption, Report)
import Api.Org as Org exposing (Dept, DeptDetail, Member, Planned)
import Browser.Dom as Dom
import Browser.Navigation as Nav
import Context exposing (Context)
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Tree as Tree
import Klar.TreeSelect as TreeSelect
import Klar.Validate as Validate
import Route
import Task
import Ui
import Url.Builder


type NodeId
    = Dept Int
    | Person Int


nodeIds : Ids NodeId
nodeIds =
    Ids.make
        { toKey =
            \id ->
                case id of
                    Dept n ->
                        "d" ++ String.fromInt n

                    Person n ->
                        "p" ++ String.fromInt n
        , fromKey =
            \key ->
                case String.uncons key of
                    Just ( 'd', rest ) ->
                        Maybe.map Dept (String.toInt rest)

                    Just ( 'p', rest ) ->
                        Maybe.map Person (String.toInt rest)

                    _ ->
                        Nothing
        }


type Mode
    = ByDepartment
    | ByReporting


type Which
    = Head
    | Partner


type FormMode
    = Create
    | Edit Dept


type alias Fields =
    { name : Form.Field String
    , costCenter : Form.Field String
    , coverage : Form.Field (Maybe Float)
    , partner : Form.Field (Maybe String)
    , head : Form.Field (Maybe String)
    }


type alias Values =
    { name : String
    , costCenter : Maybe String
    , coverage : Maybe Float
    , partner : String
    , head : Maybe String
    }


words : String -> String -> Locale.Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "department" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (words "Navn" "Name") |> Spec.required |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Cost center" |> Spec.label (words "Kostnadssted" "Cost center") |> Spec.rules [ Validate.maxLength 20 ] |> Spec.serverKey "costCenter")
        |> Spec.with (Spec.number "Coverage" |> Spec.label (words "Minste dekning (%)" "Minimum coverage (%)") |> Spec.range 0 100 |> Spec.whole |> Spec.serverKey "minCoveragePercent")
        |> Spec.with (Spec.choice Ids.string "HR partner" |> Spec.label (words "HR-partner" "HR partner") |> Spec.required |> Spec.serverKey "hrPartnerId")
        |> Spec.with (Spec.choice Ids.string "Head" |> Spec.label (words "Leder" "Head") |> Spec.serverKey "headId")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { mode : Mode
    , tree : Tree.State NodeId
    , split : Splitter.State
    , narrow : Bool
    , picker : DatePicker.State
    , asOf : Maybe Date.Date
    , depts : Remote Org.Tree
    , planned : Remote (List Planned)
    , reports : Dict Int (Remote (List Report))
    , wanted : Maybe Int
    , shown : Maybe Int
    , detail : Remote DeptDetail
    , members : Remote (List Member)
    , memberTable : Table.State Int
    , notice : Maybe ( Theme.Tone, String )
    , formModal : Modal.State
    , formMode : FormMode
    , form : Form.State ()
    , headOptions : Remote (List (Select.Option String))
    , partnerOptions : Remote (List (Select.Option String))
    , moveModal : Modal.State
    , moveSelect : TreeSelect.State TreeSelect.Single Int
    , moving : Bool
    , confirm : ConfirmDialog.State
    , writes : Api.Writes
    }


type Msg
    = GotTree (Result Failure Org.Tree)
    | GotPlanned (Result Failure (List Planned))
    | GotReports Int (Result Failure (List Report))
    | GotDetail Int (Result Failure DeptDetail)
    | GotMembers Int (Result Failure (List Member))
    | GotViewport Dom.Viewport
    | TreeMsg Tree.Msg
    | RetryChildren NodeId
    | SplitMsg Splitter.Msg
    | ModeChanged Mode
    | PickerMsg DatePicker.Msg
    | ClearAsOf
    | Refresh
    | MemberTable Table.Msg
    | OpenMember Member
    | DismissNotice
    | OpenNew
    | OpenEdit
    | FormModalMsg Modal.Msg
    | FormMsg Form.Msg
    | GotOptions Which String (Result Failure (List EmployeeOption))
    | Save
    | Replied Submission.Ticket (Result Failure Dept)
    | CancelForm
    | OpenMove
    | MoveModalMsg Modal.Msg
    | MoveSelectMsg (TreeSelect.Msg Int)
    | DoMove
    | Moved (Result Failure Dept)
    | CancelMove
    | AskClose
    | ConfirmMsg ConfirmDialog.Msg
    | CancelClose
    | DoClose
    | Closed (Result Failure ())
    | NoOp


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx wanted =
    ( { mode = ByDepartment
      , tree = Tree.init "org-tree"
      , split = Splitter.init "org-split" [ Splitter.percent 40, Splitter.percent 60 ]
      , narrow = False
      , picker = DatePicker.init "org-as-of"
      , asOf = Nothing
      , depts = Remote.Loading
      , planned = Remote.NotAsked
      , reports = Dict.empty
      , wanted = wanted
      , shown = Nothing
      , detail = Remote.NotAsked
      , members = Remote.NotAsked
      , memberTable = Table.init "org-members" |> Table.setPageSize 10
      , notice = Nothing
      , formModal = Modal.init "org-form-dialog"
      , formMode = Create
      , form = Form.init form
      , headOptions = Remote.NotAsked
      , partnerOptions = Remote.NotAsked
      , moveModal = Modal.init "org-move-dialog"
      , moveSelect = TreeSelect.init "org-move-parent" TreeSelect.single
      , moving = False
      , confirm = ConfirmDialog.init "org-close-dialog"
      , writes = Api.noWrites
      }
    , Cmd.batch [ fetchTree ctx Nothing, viewport ]
    )


viewport : Cmd Msg
viewport =
    Task.perform GotViewport Dom.getViewport


asOfQuery : Maybe Date.Date -> List Url.Builder.QueryParameter
asOfQuery asOf =
    asOf |> Maybe.map (\d -> [ Url.Builder.string "asOf" (Date.toIso d) ]) |> Maybe.withDefault []


fetchTree : Context -> Maybe Date.Date -> Cmd Msg
fetchTree ctx asOf =
    Api.get (Ui.lang ctx) (Url.Builder.absolute [ "api", "departments", "tree" ] (asOfQuery asOf)) Org.treeDecoder GotTree


fetchPlanned : Context -> Date.Date -> Cmd Msg
fetchPlanned ctx date =
    Api.get (Ui.lang ctx) (Url.Builder.absolute [ "api", "org", "planned" ] (asOfQuery (Just date))) Org.plannedDecoder GotPlanned


fetchReports : Context -> Maybe Date.Date -> Int -> Cmd Msg
fetchReports ctx asOf id =
    Api.get (Ui.lang ctx)
        (Url.Builder.absolute [ "api", "employees", String.fromInt id, "reports" ] (asOfQuery asOf))
        Employee.reportsDecoder
        (GotReports id)


fetchDepartment : Context -> Int -> Cmd Msg
fetchDepartment ctx id =
    Cmd.batch
        [ Api.get (Ui.lang ctx) ("/api/departments/" ++ String.fromInt id) Org.detailDecoder (GotDetail id)
        , Api.get (Ui.lang ctx) ("/api/departments/" ++ String.fromInt id ++ "/members") Org.membersDecoder (GotMembers id)
        ]


searchOptions : Context -> Which -> String -> Cmd Msg
searchOptions ctx which text =
    Api.get (Ui.lang ctx)
        (Url.Builder.absolute [ "api", "employee-options" ] [ Url.Builder.string "q" text ])
        Employee.employeeOptionsDecoder
        (GotOptions which text)


{-| Mark the nodes the tree asked for as loading and fetch them.
-}
requestReports : Context -> List Int -> Model -> ( Model, Cmd Msg )
requestReports ctx ids model =
    let
        wanted =
            List.filter (\id -> not (Dict.member id model.reports) || Dict.get id model.reports == Just Remote.NotAsked) ids
    in
    ( { model | reports = List.foldl (\id -> Dict.insert id Remote.Loading) model.reports wanted }
    , Cmd.batch (List.map (fetchReports ctx model.asOf) wanted)
    )


personIds : List NodeId -> List Int
personIds =
    List.filterMap
        (\id ->
            case id of
                Person n ->
                    Just n

                Dept _ ->
                    Nothing
        )


{-| After a message to the tree: load what it asked for and follow a changed selection.
-}
afterTree : Context -> Tree.State NodeId -> Model -> ( Model, Cmd Msg )
afterTree ctx tree model =
    let
        ( loading, loadCmd ) =
            requestReports ctx (personIds (Tree.loadRequests nodeIds tree)) { model | tree = tree }

        selected =
            case Tree.selectedId nodeIds tree of
                Just (Dept id) ->
                    Just id

                _ ->
                    Nothing
    in
    if selected /= Nothing && selected /= loading.shown then
        let
            id =
                Maybe.withDefault 0 selected
        in
        ( { loading | shown = selected, detail = Remote.Loading, members = Remote.Loading }
        , Cmd.batch [ loadCmd, fetchDepartment ctx id, viewport ]
        )

    else
        ( loading, Cmd.batch [ loadCmd, viewport ] )


topLevel : List Dept -> List Int
topLevel depts =
    List.filter (\d -> d.parentId == 0) depts |> List.map .id


ancestors : List Dept -> Int -> List Int
ancestors depts id =
    case List.filter (\d -> d.id == id) depts of
        d :: _ ->
            if d.parentId == 0 then
                []

            else
                ancestors depts d.parentId ++ [ d.parentId ]

        [] ->
            []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, False )

        GotViewport vp ->
            ( { model | narrow = vp.viewport.width < 900 }, Cmd.none, False )

        GotTree result ->
            let
                depts =
                    Ui.settle model.depts result

                first =
                    case ( model.depts, result ) of
                        ( Remote.Loading, Ok tree ) ->
                            Just tree

                        _ ->
                            Nothing
            in
            case first of
                Just tree ->
                    let
                        open =
                            case model.wanted of
                                Just id ->
                                    ancestors tree.items id

                                Nothing ->
                                    []

                        state =
                            Tree.setExpandedIds nodeIds (List.map Dept (topLevel tree.items ++ open)) model.tree
                                |> (case model.wanted of
                                        Just id ->
                                            Tree.select nodeIds (Dept id)

                                        Nothing ->
                                            identity
                                   )

                        ( next, cmd ) =
                            afterTree ctx state { model | depts = depts }
                    in
                    ( next, cmd, False )

                Nothing ->
                    ( { model | depts = depts }, Cmd.none, Ui.expired result )

        GotPlanned result ->
            ( { model | planned = Ui.settle model.planned result }, Cmd.none, Ui.expired result )

        GotReports id result ->
            ( { model | reports = Dict.insert id (Ui.settle Remote.Loading result) model.reports }, Cmd.none, Ui.expired result )

        GotDetail id result ->
            if Just id /= model.shown then
                ( model, Cmd.none, False )

            else
                ( { model | detail = Ui.settle model.detail result }, Cmd.none, Ui.expired result )

        GotMembers id result ->
            if Just id /= model.shown then
                ( model, Cmd.none, False )

            else
                ( { model | members = Ui.settle model.members result }, Cmd.none, Ui.expired result )

        TreeMsg inner ->
            let
                ( tree, cmd ) =
                    Tree.update inner model.tree

                ( next, more ) =
                    afterTree ctx tree model
            in
            ( next, Cmd.batch [ Cmd.map TreeMsg cmd, more ], False )

        RetryChildren id ->
            case id of
                Person n ->
                    let
                        ( next, cmd ) =
                            requestReports ctx [ n ] { model | reports = Dict.remove n model.reports }
                    in
                    ( next, cmd, False )

                Dept _ ->
                    ( model, Cmd.none, False )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    Splitter.update inner model.split
            in
            ( { model | split = split }, Cmd.map SplitMsg cmd, False )

        ModeChanged mode ->
            let
                tree =
                    case ( mode, model.depts ) of
                        ( ByReporting, Remote.Loaded t ) ->
                            Tree.expand nodeIds (Person t.rootId) model.tree

                        _ ->
                            model.tree

                ( next, cmd ) =
                    afterTree ctx tree { model | mode = mode }
            in
            ( next, cmd, False )

        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    DatePicker.update inner model.picker

                date =
                    DatePicker.value picker
            in
            if date /= model.asOf then
                reload ctx { model | picker = picker, asOf = date } (Cmd.map PickerMsg cmd)

            else
                ( { model | picker = picker }, Cmd.map PickerMsg cmd, False )

        ClearAsOf ->
            reload ctx { model | picker = DatePicker.clear model.picker, asOf = Nothing } Cmd.none

        Refresh ->
            reload ctx { model | detail = Remote.refresh model.detail, members = Remote.refresh model.members } Cmd.none

        MemberTable inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.memberTable
            in
            ( { model | memberTable = table }, Cmd.map MemberTable cmd, False )

        OpenMember member ->
            ( model, Nav.pushUrl ctx.key (Route.toPath (Route.Employee member.id)), False )

        DismissNotice ->
            ( { model | notice = Nothing }, Cmd.none, False )

        OpenNew ->
            let
                ( modal, cmd ) =
                    Modal.open "org-new" model.formModal

                state =
                    Form.init form |> Form.set fields.coverage (Just 50)
            in
            ( { model | formModal = modal, formMode = Create, form = state, headOptions = Remote.Loaded [], partnerOptions = Remote.Loaded [], notice = Nothing }
            , Cmd.batch [ Cmd.map FormModalMsg cmd, searchOptions ctx Partner "" ]
            , False
            )

        OpenEdit ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        d =
                            detail.department

                        ( modal, cmd ) =
                            Modal.open "org-edit" model.formModal

                        option id name =
                            if id == 0 then
                                []

                            else
                                [ Select.option (String.fromInt id) name ]

                        state =
                            Form.init form
                                |> Form.set fields.name d.name
                                |> Form.set fields.costCenter d.costCenter
                                |> Form.set fields.coverage (Just (toFloat d.minCoveragePercent))
                                |> Form.set fields.partner (Just (String.fromInt d.hrPartnerId))
                                |> Form.set fields.head
                                    (if d.headId == 0 then
                                        Nothing

                                     else
                                        Just (String.fromInt d.headId)
                                    )
                    in
                    ( { model
                        | formModal = modal
                        , formMode = Edit d
                        , form = state
                        , headOptions = Remote.Loaded (option d.headId d.headName)
                        , partnerOptions = Remote.Loaded (option d.hrPartnerId d.hrPartnerName)
                        , notice = Nothing
                      }
                    , Cmd.map FormModalMsg cmd
                    , False
                    )

                Nothing ->
                    ( model, Cmd.none, False )

        FormModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.formModal
            in
            ( { model | formModal = modal }, Cmd.map FormModalMsg cmd, False )

        CancelForm ->
            let
                ( modal, cmd ) =
                    Modal.close model.formModal
            in
            ( { model | formModal = modal }, Cmd.map FormModalMsg cmd, False )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                changed field =
                    Form.query field state /= Form.query field model.form

                search =
                    if changed fields.head then
                        searchOptions ctx Head (Form.query fields.head state)

                    else if changed fields.partner then
                        searchOptions ctx Partner (Form.query fields.partner state)

                    else
                        Cmd.none
            in
            ( { model | form = state }, Cmd.batch [ Cmd.map FormMsg cmd, search ], False )

        GotOptions which text result ->
            let
                current =
                    case which of
                        Head ->
                            Form.query fields.head model.form

                        Partner ->
                            Form.query fields.partner model.form

                options =
                    Result.map (List.map (\o -> Select.option (String.fromInt o.id) (o.name ++ " · " ++ o.number))) result
            in
            if text /= current then
                ( model, Cmd.none, False )

            else
                case which of
                    Head ->
                        ( { model | headOptions = Ui.settle model.headOptions options }, Cmd.none, Ui.expired result )

                    Partner ->
                        ( { model | partnerOptions = Ui.settle model.partnerOptions options }, Cmd.none, Ui.expired result )

        Save ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, False )

            else
                let
                    attempt =
                        Form.submit (Ui.lang ctx) form model.form
                in
                case attempt.request of
                    Just request ->
                        let
                            payload =
                                body model request.values

                            ( method, path ) =
                                case model.formMode of
                                    Create ->
                                        ( "POST", "/api/departments" )

                                    Edit d ->
                                        ( "PUT", "/api/departments/" ++ String.fromInt d.id )

                            ( key, writes ) =
                                Api.keyFor ctx.keySeed ("department-" ++ method ++ path) payload model.writes
                        in
                        ( { model | form = attempt.state, writes = writes }
                        , Cmd.batch
                            [ Cmd.map FormMsg attempt.cmd
                            , Api.send (Ui.lang ctx) method path key payload deptBody (Replied request.ticket)
                            ]
                        , False
                        )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

        Replied ticket result ->
            let
                writes =
                    Api.settleWrite result model.writes

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Ui.pick ctx "Lagret." "Saved.") |> Result.mapError Api.toSubmission) form model.form
            in
            case result of
                Ok dept ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.formModal

                        ( next, reloadCmd ) =
                            reloadAfterWrite ctx
                                { model | form = Form.markClean state, writes = writes, formModal = modal, notice = Just ( Theme.Success, Ui.pick ctx ("Lagret: " ++ dept.name) ("Saved: " ++ dept.name) ) }
                                dept.id
                    in
                    ( next, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map FormModalMsg mcmd, reloadCmd ], False )

                Err _ ->
                    ( { model | form = state, writes = writes }, Cmd.map FormMsg cmd, Ui.expired result )

        OpenMove ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( modal, cmd ) =
                            Modal.open "org-move" model.moveModal

                        select =
                            TreeSelect.clear model.moveSelect
                                |> TreeSelect.setValue nodeIdsInt (nullable detail.department.parentId)
                    in
                    ( { model | moveModal = modal, moveSelect = select, notice = Nothing }, Cmd.map MoveModalMsg cmd, False )

                Nothing ->
                    ( model, Cmd.none, False )

        MoveModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.moveModal
            in
            ( { model | moveModal = modal }, Cmd.map MoveModalMsg cmd, False )

        MoveSelectMsg inner ->
            let
                ( select, cmd ) =
                    TreeSelect.update inner model.moveSelect
            in
            ( { model | moveSelect = select }, Cmd.map MoveSelectMsg cmd, False )

        CancelMove ->
            let
                ( modal, cmd ) =
                    Modal.close model.moveModal
            in
            ( { model | moveModal = modal }, Cmd.map MoveModalMsg cmd, False )

        DoMove ->
            case ( Remote.toMaybe model.detail, model.moving ) of
                ( Just detail, False ) ->
                    let
                        payload =
                            E.object [ ( "parentId", E.int (Maybe.withDefault 0 (TreeSelect.value model.moveSelect)) ) ]

                        path =
                            "/api/departments/" ++ String.fromInt detail.department.id ++ "/move"

                        ( key, writes ) =
                            Api.keyFor ctx.keySeed ("department-move" ++ path) payload model.writes
                    in
                    ( { model | moving = True, writes = writes }
                    , Api.send (Ui.lang ctx) "POST" path key payload deptBody Moved
                    , False
                    )

                _ ->
                    ( model, Cmd.none, False )

        Moved result ->
            let
                writes =
                    Api.settleWrite result model.writes
            in
            case result of
                Ok dept ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.moveModal

                        ( next, reloadCmd ) =
                            reloadAfterWrite ctx
                                { model | moving = False, writes = writes, moveModal = modal, notice = Just ( Theme.Success, Ui.pick ctx ("Flyttet: " ++ dept.name) ("Moved: " ++ dept.name) ) }
                                dept.id
                    in
                    ( next, Cmd.batch [ Cmd.map MoveModalMsg mcmd, reloadCmd ], False )

                Err failure ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.moveModal
                    in
                    ( { model | moving = False, writes = writes, moveModal = modal, notice = Just ( Theme.Danger, failureText failure ) }
                    , Cmd.map MoveModalMsg mcmd
                    , Ui.expired result
                    )

        AskClose ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open "org-close" model.confirm
            in
            ( { model | confirm = dialog, notice = Nothing }, Cmd.map ConfirmMsg cmd, False )

        ConfirmMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, False )

        CancelClose ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, False )

            else
                let
                    ( dialog, cmd ) =
                        ConfirmDialog.close model.confirm
                in
                ( { model | confirm = dialog }, Cmd.map ConfirmMsg cmd, False )

        DoClose ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        path =
                            "/api/departments/" ++ String.fromInt detail.department.id

                        ( key, writes ) =
                            Api.keyFor ctx.keySeed ("department-close" ++ path) E.null model.writes
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, writes = writes }
                    , Api.send (Ui.lang ctx) "DELETE" path key E.null (D.succeed ()) Closed
                    , False
                    )

                Nothing ->
                    ( model, Cmd.none, False )

        Closed result ->
            let
                writes =
                    Api.settleWrite result model.writes

                ( dialog, cmd ) =
                    ConfirmDialog.close model.confirm
            in
            case result of
                Ok () ->
                    let
                        ( next, reloadCmd ) =
                            reload ctx
                                { model
                                    | confirm = dialog
                                    , writes = writes
                                    , shown = Nothing
                                    , detail = Remote.NotAsked
                                    , members = Remote.NotAsked
                                    , tree = Tree.setSelectedIds nodeIds [] model.tree
                                    , notice = Just ( Theme.Success, Ui.pick ctx "Avdelingen er lukket." "The department is closed." )
                                }
                                Cmd.none
                                |> (\( m, c, _ ) -> ( m, c ))
                    in
                    ( next, Cmd.batch [ Cmd.map ConfirmMsg cmd, reloadCmd ], False )

                Err failure ->
                    ( { model | confirm = dialog, writes = writes, notice = Just ( Theme.Danger, failureText failure ) }
                    , Cmd.map ConfirmMsg cmd
                    , Ui.expired result
                    )


failureText : Failure -> String
failureText failure =
    if String.isEmpty failure.message then
        "Error " ++ String.fromInt failure.status

    else
        failure.message


nullable : Int -> Maybe Int
nullable n =
    if n == 0 then
        Nothing

    else
        Just n


nodeIdsInt : Ids Int
nodeIdsInt =
    Ids.int


deptBody : D.Decoder Dept
deptBody =
    Org.deptDecoder


body : Model -> Values -> E.Value
body model v =
    let
        id s =
            s |> Maybe.andThen String.toInt |> Maybe.withDefault 0

        ( parent, extra ) =
            case model.formMode of
                Create ->
                    ( model.shown |> Maybe.withDefault 0, [] )

                Edit d ->
                    ( d.parentId, [ ( "version", E.int d.version ) ] )
    in
    E.object
        ([ ( "name", E.string v.name )
         , ( "costCenter", E.string (String.trim (Maybe.withDefault "" v.costCenter)) )
         , ( "parentId", E.int parent )
         , ( "hrPartnerId", E.int (id (Just v.partner)) )
         , ( "headId", E.int (id v.head) )
         , ( "minCoveragePercent", E.int (v.coverage |> Maybe.map round |> Maybe.withDefault 50) )
         ]
            ++ extra
        )


{-| Fetch again: the tree and its counts for the day, the planned moves, the open reports and the
selected department.
-}
reload : Context -> Model -> Cmd Msg -> ( Model, Cmd Msg, Bool )
reload ctx model extra =
    let
        open =
            Tree.expandedIds nodeIds model.tree |> personIds

        cleared =
            { model | reports = Dict.empty, depts = Remote.refresh model.depts }

        ( next, reportsCmd ) =
            requestReports ctx open cleared

        planned =
            case model.asOf of
                Just date ->
                    fetchPlanned ctx date

                Nothing ->
                    Cmd.none

        detail =
            case model.shown of
                Just id ->
                    fetchDepartment ctx id

                Nothing ->
                    Cmd.none
    in
    ( { next | planned = Maybe.map (\_ -> Remote.Loading) model.asOf |> Maybe.withDefault Remote.NotAsked }
    , Cmd.batch [ extra, fetchTree ctx model.asOf, planned, reportsCmd, detail ]
    , False
    )


reloadAfterWrite : Context -> Model -> Int -> ( Model, Cmd Msg )
reloadAfterWrite ctx model id =
    let
        ( next, cmd, _ ) =
            reload ctx { model | shown = Just id, tree = Tree.select nodeIds (Dept id) model.tree } Cmd.none
    in
    ( { next | detail = Remote.Loading }, cmd )



-- Nodes


departmentNodes : List Dept -> List (Tree.Node NodeId)
departmentNodes depts =
    let
        below parent =
            List.filter (\d -> d.parentId == parent) depts |> List.map build

        build d =
            let
                kids =
                    below d.id

                node =
                    if List.isEmpty kids then
                        Tree.leaf nodeIds (Dept d.id) d.name

                    else
                        Tree.branch nodeIds (Dept d.id) d.name kids
            in
            node
                |> Tree.withIcon Icon.building
                |> Tree.withCount d.people
                |> Tree.withDescription d.headName
                |> Tree.withKeywords [ d.headName ]
    in
    below 0


reportingNodes : Model -> Org.Tree -> List (Tree.Node NodeId)
reportingNodes model tree =
    if tree.rootId == 0 then
        []

    else
        [ personNode model tree.rootId tree.rootName tree.rootTitle True ]


personNode : Model -> Int -> String -> String -> Bool -> Tree.Node NodeId
personNode model id name title hasReports =
    let
        base =
            if hasReports then
                Tree.lazy nodeIds
                    (Person id)
                    name
                    (Dict.get id model.reports
                        |> Maybe.withDefault Remote.NotAsked
                        |> Remote.map (List.map (\r -> personNode model r.id r.name r.title (r.reportCount > 0)))
                    )

            else
                Tree.leaf nodeIds (Person id) name
    in
    base
        |> Tree.withIcon Icon.user
        |> Tree.withDescription title
        |> Tree.withKeywords [ title ]
        |> (case Dict.get id model.reports of
                Just (Remote.Loaded rs) ->
                    Tree.withCount (List.length rs)

                _ ->
                    identity
           )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        pick =
            Ui.pick ctx

        nodes =
            case model.mode of
                ByDepartment ->
                    Remote.map (.items >> departmentNodes) model.depts

                ByReporting ->
                    Remote.map (reportingNodes model) model.depts

        treeCard =
            Card.view [ Card.title (pick "Organisasjon" "Organization") ]
                [ Tree.viewRemote TreeMsg
                    [ Tree.ariaLabel
                        (case model.mode of
                            ByDepartment ->
                                pick "Avdelinger" "Departments"

                            ByReporting ->
                                pick "Rapporteringslinje" "Reporting line"
                        )
                    , Tree.filterBox
                    , Tree.filterPlaceholder (pick "Søk i treet" "Search the tree")
                    , Tree.onRetry Refresh
                    , Tree.onRetryChildren RetryChildren
                    , Tree.emptyState [ EmptyState.title (pick "Ingen avdelinger" "No departments") ]
                    , Tree.settings ctx.settings
                    ]
                    model.tree
                    nodes
                ]

        panes =
            [ Splitter.pane (pick "Treet" "Tree") treeCard |> Splitter.minPixels 280
            , Splitter.pane (pick "Detaljer" "Details") (detailPane ctx model) |> Splitter.minPixels 280
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (pick "Organisasjon" "Organization")
            , PageHeader.subtitle (Remote.toMaybe model.depts |> Maybe.map (.items >> List.length >> String.fromInt >> (\n -> n ++ " " ++ pick "avdelinger" "departments")) |> Maybe.withDefault "")
            , PageHeader.actions
                ([ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Refresh, Button.settings ctx.settings ] (pick "Last på nytt" "Reload") ]
                    ++ (if Ui.can ctx "org.manage" then
                            [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "org-new", Button.onClick OpenNew, Button.settings ctx.settings ] (pick "Ny avdeling" "New department") ]

                        else
                            []
                       )
                )
            ]
        , notice ctx model
        , Layout.row [ Layout.gap 4, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.label (pick "Vis" "Show")
                , SegmentedControl.id "org-mode"
                , SegmentedControl.options
                    [ SegmentedControl.option ByDepartment (pick "Etter avdeling" "By department")
                    , SegmentedControl.option ByReporting (pick "Etter rapporteringslinje" "By reporting line")
                    ]
                , SegmentedControl.selected model.mode
                , SegmentedControl.onChange ModeChanged
                , SegmentedControl.settings ctx.settings
                ]
            , DatePicker.view PickerMsg [ DatePicker.label (pick "Som på" "As of"), DatePicker.clearable, DatePicker.settings ctx.settings ] model.picker
            ]
        , banner ctx model
        , Splitter.view SplitMsg
            ([ Splitter.height 640, Splitter.settings ctx.settings ]
                ++ (if model.narrow then
                        [ Splitter.stacked, Splitter.height 1100 ]

                    else
                        []
                   )
            )
            model.split
            panes
        ]


notice : Context -> Model -> Html Msg
notice ctx model =
    case model.notice of
        Just ( tone, text ) ->
            Alert.view [ Alert.tone tone, Alert.polite, Alert.id "org-notice", Alert.onDismiss DismissNotice, Alert.settings ctx.settings ] text

        Nothing ->
            Html.text ""


banner : Context -> Model -> Html Msg
banner ctx model =
    case model.asOf of
        Nothing ->
            Html.text ""

        Just date ->
            let
                pick =
                    Ui.pick ctx

                labels =
                    { title = pick "Stilling" "Title", department = pick "Avdeling" "Department", manager = pick "Leder" "Manager" }

                shown =
                    10
            in
            Alert.viewWith
                [ Alert.tone Theme.Info
                , Alert.id "org-banner"
                , Alert.title (pick "Planlagt organisasjon " "Planned organization " ++ Date.toIso date)
                , Alert.settings ctx.settings
                ]
                [ case model.planned of
                    Remote.Loaded [] ->
                        Html.text (pick "Ingen planlagte endringer frem til denne datoen." "No changes are planned up to this date.")

                    Remote.Loaded moves ->
                        Layout.stack [ Layout.gap 3 ]
                            (List.map
                                (\p ->
                                    Layout.stack [ Layout.gap 1 ]
                                        [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee p.employeeId))) (p.number ++ " " ++ p.name ++ " · " ++ p.effectiveFrom)
                                        , Diff.viewStatic [ Diff.settings ctx.settings ] (Diff.fields (Org.plannedRows labels p))
                                        ]
                                )
                                (List.take shown moves)
                                ++ (if List.length moves > shown then
                                        [ Text.muted (pick ("og " ++ String.fromInt (List.length moves - shown) ++ " til") ("and " ++ String.fromInt (List.length moves - shown) ++ " more")) ]

                                    else
                                        []
                                   )
                            )

                    Remote.Failed _ ->
                        Html.text (pick "Kunne ikke hente planlagte endringer." "The planned changes could not be loaded.")

                    _ ->
                        Html.text (pick "Henter planlagte endringer …" "Loading planned changes …")
                ]


detailPane : Context -> Model -> Html Msg
detailPane ctx model =
    let
        pick =
            Ui.pick ctx
    in
    case Tree.selectedId nodeIds model.tree of
        Just (Dept _) ->
            departmentCard ctx model

        Just (Person id) ->
            personCard ctx model id

        Nothing ->
            EmptyState.view
                [ EmptyState.icon Icon.building
                , EmptyState.title (pick "Velg en avdeling eller en person" "Select a department or a person")
                , EmptyState.description (pick "Bruk piltastene i treet, og Enter for å åpne." "Use the arrow keys in the tree, and Enter to open.")
                , EmptyState.settings ctx.settings
                ]


personCard : Context -> Model -> Int -> Html Msg
personCard ctx model id =
    let
        pick =
            Ui.pick ctx

        found =
            case model.depts of
                Remote.Loaded t ->
                    if t.rootId == id then
                        Just ( t.rootName, t.rootTitle, "" )

                    else
                        Dict.values model.reports
                            |> List.filterMap Remote.toMaybe
                            |> List.concat
                            |> List.filter (\r -> r.id == id)
                            |> List.head
                            |> Maybe.map (\r -> ( r.name, r.title, r.departmentName ))

                _ ->
                    Nothing

        reports =
            Dict.get id model.reports |> Maybe.andThen Remote.toMaybe |> Maybe.map List.length
    in
    case found of
        Just ( name, title, department ) ->
            Card.view [ Card.title name ]
                [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                    [ DescriptionList.text (pick "Stilling" "Title") title
                    , DescriptionList.maybe (pick "Avdeling" "Department") (nonEmpty department)
                    , DescriptionList.maybe (pick "Direkte rapporter" "Direct reports") (Maybe.map String.fromInt reports)
                    ]
                , Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee id))) (pick "Åpne ansattkortet" "Open the record")
                ]

        Nothing ->
            EmptyState.view [ EmptyState.title (pick "Velg en person" "Select a person"), EmptyState.settings ctx.settings ]


nonEmpty : String -> Maybe String
nonEmpty s =
    if String.trim s == "" then
        Nothing

    else
        Just s


departmentCard : Context -> Model -> Html Msg
departmentCard ctx model =
    let
        pick =
            Ui.pick ctx

        dash s =
            if String.trim s == "" then
                "-"

            else
                s
    in
    case model.detail of
        Remote.Loaded detail ->
            let
                d =
                    detail.department
            in
            Layout.stack [ Layout.gap 4 ]
                [ Card.view [ Card.title d.name ]
                    [ DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
                        [ DescriptionList.text (pick "Leder" "Head") (dash d.headName)
                        , DescriptionList.text (pick "HR-partner" "HR partner") (dash d.hrPartnerName)
                        , DescriptionList.text (pick "Kostnadssted" "Cost center") (dash d.costCenter)
                        , DescriptionList.text (pick "Minste dekning" "Coverage rule") (String.fromInt d.minCoveragePercent ++ " %")
                        , DescriptionList.text (pick "Ledespenn" "Span of control") (String.fromInt detail.spanOfControl)
                        , DescriptionList.text (pick "Ansatte" "People") (String.fromInt d.people ++ " (" ++ String.fromInt d.direct ++ " " ++ pick "direkte" "direct" ++ ")")
                        , DescriptionList.text (pick "Underavdelinger" "Sub-departments") (String.fromInt (List.length detail.children))
                        ]
                    , if Ui.can ctx "org.manage" then
                        Layout.row [ Layout.gap 2 ]
                            [ Button.view [ Button.secondary, Button.icon Icon.edit, Button.id "org-edit", Button.onClick OpenEdit, Button.settings ctx.settings ] (pick "Rediger" "Edit")
                            , Button.view [ Button.secondary, Button.icon Icon.arrowRight, Button.id "org-move", Button.onClick OpenMove, Button.settings ctx.settings ] (pick "Flytt" "Move")
                            , Button.view [ Button.danger, Button.id "org-close", Button.onClick AskClose, Button.settings ctx.settings ] (pick "Lukk" "Close")
                            ]

                      else
                        Html.text ""
                    ]
                , Card.view [ Card.title (pick "Medlemmer" "Members") ] [ membersTable ctx model ]
                ]

        Remote.Failed _ ->
            EmptyState.view [ EmptyState.title (pick "Kunne ikke hente avdelingen" "The department could not be loaded"), EmptyState.settings ctx.settings ]

        _ ->
            Card.view [ Card.title (pick "Avdeling" "Department") ] [ Text.muted (pick "Laster …" "Loading …") ]


membersTable : Context -> Model -> Html Msg
membersTable ctx model =
    let
        pick =
            Ui.pick ctx
    in
    Table.view MemberTable
        [ Table.rowId Ids.int .id
        , Table.rowLabel .name
        , Table.remote model.members
        , Table.columns
            [ Table.text (Table.columnId "name") (pick "Navn" "Name") .name [ Table.cell (\m -> Link.view [ Link.settings ctx.settings ] (Link.internal (Route.toPath (Route.Employee m.id))) m.name), Table.minWidth 180 ]
            , Table.text (Table.columnId "number") (pick "Nummer" "Number") .number []
            , Table.text (Table.columnId "title") (pick "Stilling" "Title") .title [ Table.minWidth 160 ]
            ]
        , Table.onRowClick OpenMember
        , Table.pageSizes [ 10, 25, 50 ]
        , Table.settings ctx.settings
        , Table.ariaLabel (pick "Medlemmer" "Members")
        , Table.emptyState [ EmptyState.title (pick "Ingen medlemmer" "No members") ]
        ]
        model.memberTable


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        pick =
            Ui.pick ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting

        title =
            case model.formMode of
                Create ->
                    pick "Ny avdeling" "New department"

                Edit d ->
                    pick "Rediger " "Edit " ++ d.name

        selectedName =
            case model.detail of
                Remote.Loaded detail ->
                    detail.department.name

                _ ->
                    ""

        moveNodes =
            case ( model.depts, model.shown ) of
                ( Remote.Loaded t, Just id ) ->
                    pickNodes (List.filter (\d -> d.id /= id && not (List.member id (ancestors t.items d.id))) t.items)

                _ ->
                    []
    in
    [ Modal.view FormModalMsg
        [ Modal.medium, Modal.busy saving, Modal.settings ctx.settings ]
        model.formModal
        title
        [ FormLayout.view [ FormLayout.id "department", FormLayout.onSubmit Save, FormLayout.saving saving, FormLayout.settings ctx.settings ]
            [ Form.summary v
            , Form.textInput v fields.name [ TextInput.settings ctx.settings ]
            , Form.textInput v fields.costCenter [ TextInput.settings ctx.settings ]
            , Form.numberInput v fields.coverage [ NumberInput.settings ctx.settings ]
            , Form.select v fields.partner model.partnerOptions [ Select.serverSearch, Select.searchPlaceholder (pick "Søk etter ansatt" "Search employees"), Select.settings ctx.settings ]
            , Form.select v fields.head model.headOptions [ Select.serverSearch, Select.searchPlaceholder (pick "Søk etter ansatt" "Search employees"), Select.clearable, Select.settings ctx.settings ]
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.secondary, Button.id "department-cancel", Button.onClick CancelForm, Button.settings ctx.settings ] (pick "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "department-save", Button.loading saving, Button.settings ctx.settings ] (pick "Lagre" "Save")
                ]
            ]
        ]
    , Modal.view MoveModalMsg
        [ Modal.medium, Modal.busy model.moving, Modal.settings ctx.settings ]
        model.moveModal
        (pick "Flytt " "Move " ++ selectedName)
        [ Layout.stack [ Layout.gap 4 ]
            [ TreeSelect.view MoveSelectMsg
                [ TreeSelect.label (pick "Ny overordnet avdeling" "New parent department")
                , TreeSelect.hint (pick "La stå tom for øverste nivå." "Leave empty for the top level.")
                , TreeSelect.nodes moveNodes
                , TreeSelect.clearable
                , TreeSelect.settings ctx.settings
                ]
                model.moveSelect
            , Layout.row [ Layout.gap 2, Layout.justifyEnd ]
                [ Button.view [ Button.secondary, Button.id "move-cancel", Button.onClick CancelMove, Button.settings ctx.settings ] (pick "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.icon Icon.check, Button.id "move-save", Button.loading model.moving, Button.onClick DoMove, Button.settings ctx.settings ] (pick "Flytt" "Move")
                ]
            ]
        ]
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.message (pick "Avdelingen forsvinner fra treet. Den kan ikke lukkes så lenge den har ansatte eller underavdelinger." "The department leaves the tree. It cannot be closed while it has people or sub-departments.")
        , ConfirmDialog.confirmLabel (pick "Lukk avdelingen" "Close department")
        , ConfirmDialog.onConfirm DoClose
        , ConfirmDialog.onCancel CancelClose
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (pick "Lukke " "Close " ++ selectedName ++ "?")
    ]


pickNodes : List Dept -> List (Picking.Node Int)
pickNodes depts =
    let
        below parent =
            List.filter (\d -> d.parentId == parent) depts |> List.map build

        build d =
            case below d.id of
                [] ->
                    Picking.leaf Ids.int d.id d.name

                kids ->
                    Picking.branch Ids.int d.id d.name kids
    in
    -- A department whose parent is left out (it sits below the one being moved) is left out too.
    below 0
