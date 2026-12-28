module Page.Org exposing (init, overlays, update, view)

{-| The organisation: one `Tree` in a `Splitter` over two hierarchies, "By department"
and "By reporting line" (people from the top down, each person's reports loaded when
the node opens). An "As of" date shows the organisation on that day, with a banner
that lists the moves planned until then. The right side shows the selected department
(facts, members, and for `org.manage` new, edit, move and close) or the selected person.
This module is the update; `Page.Org.State` holds the model, `Page.Org.View` the view.
-}

import Api
import Api.Employee as Employee
import Api.Org as Org
import Browser.Navigation as Nav
import Context exposing (Context)
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Theme as Theme
import Klar.Tree as Tree
import Klar.TreeSelect as TreeSelect
import Page.Org.Form as OrgForm exposing (FormMode(..), Which(..), fields, form)
import Page.Org.Nodes exposing (NodeId(..), ancestors, nodeIds, personIds, topLevel)
import Page.Org.State exposing (Mode(..), Model, Msg(..))
import Page.Org.View as View
import Route
import Ui
import Ui.Conflict as Conflict
import Ui.Discard as Discard
import Url.Builder


view : Context -> Model -> Html Msg
view =
    View.view


overlays : Context -> Model -> List (Overlay Msg)
overlays =
    View.overlays


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx wanted =
    ( { mode = ByDepartment
      , tree = Tree.init "org-tree"
      , split = Splitter.init "org-split" [ Splitter.percent 40, Splitter.percent 60 ]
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
      , formDiscard = Discard.init "org-form-discard"
      , formMode = Create
      , form = Form.init form
      , formConflict = Nothing
      , headOptions = Remote.NotAsked
      , partnerOptions = Remote.NotAsked
      , moveModal = Modal.init "org-move-dialog"
      , moveSelect = TreeSelect.init "org-move-parent" TreeSelect.single
      , moving = False
      , confirm = ConfirmDialog.init "org-close-dialog"
      , keys = Context.keys ctx "org"
      , formKeys = Context.keys ctx "department"
      }
    , fetchTree ctx Nothing
    )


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
        , Cmd.batch [ loadCmd, fetchDepartment ctx id ]
        )

    else
        ( loading, loadCmd )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none, False )

        GotTree result ->
            let
                depts =
                    Remote.settle model.depts result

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
            ( { model | planned = Remote.settle model.planned result }, Cmd.none, Ui.expired result )

        GotReports id result ->
            ( { model | reports = Dict.insert id (Remote.settle Remote.Loading result) model.reports }, Cmd.none, Ui.expired result )

        GotDetail id result ->
            if Just id /= model.shown then
                ( model, Cmd.none, False )

            else
                ( { model | detail = Remote.settle model.detail result }, Cmd.none, Ui.expired result )

        GotMembers id result ->
            if Just id /= model.shown then
                ( model, Cmd.none, False )

            else
                ( { model | members = Remote.settle model.members result }, Cmd.none, Ui.expired result )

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
                    Form.init form |> Form.set fields.coverage (Just 50) |> Form.markClean

                -- a department made in a dialog opened again is another one
                ( keys, formKeys ) =
                    KlarApi.newKeys model.keys
            in
            ( { model | formModal = modal, keys = keys, formKeys = formKeys, formMode = Create, form = state, formConflict = Nothing, headOptions = Remote.Loaded [], partnerOptions = Remote.Loaded [], notice = Nothing }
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
                    in
                    ( { model
                        | formModal = modal
                        , formMode = Edit d
                        , form = OrgForm.fill d (Form.init form)
                        , formConflict = Nothing
                        , headOptions = Remote.Loaded (person d.headId d.headName)
                        , partnerOptions = Remote.Loaded (person d.hrPartnerId d.hrPartnerName)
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

        FormDiscardMsg inner ->
            let
                next =
                    Discard.update { toModal = FormModalMsg, toDiscard = FormDiscardMsg } (Discard.ofForm model.form) inner model.formModal model.formDiscard
            in
            ( { model | formModal = next.modal, formDiscard = next.discard }, next.cmd, False )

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
                        ( { model | headOptions = Remote.settle model.headOptions options }, Cmd.none, Ui.expired result )

                    Partner ->
                        ( { model | partnerOptions = Remote.settle model.partnerOptions options }, Cmd.none, Ui.expired result )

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
                            ( method, url ) =
                                case model.formMode of
                                    Create ->
                                        ( "POST", "/api/departments" )

                                    Edit d ->
                                        ( "PUT", "/api/departments/" ++ String.fromInt d.id )

                            ( formKeys, cmd ) =
                                Api.write (Ui.lang ctx)
                                    { method = method, url = url, body = Just (OrgForm.body model.formMode model.shown request.values) }
                                    deptBody
                                    (Replied request.ticket)
                                    model.formKeys
                        in
                        ( { model | form = attempt.state, formKeys = formKeys }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], False )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, False )

        Replied ticket reply ->
            let
                ( formKeys, result ) =
                    KlarApi.settle reply model.formKeys

                ( state, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Ui.pick ctx "Lagret." "Saved.") |> Result.mapError KlarApi.submissionError) form model.form
            in
            case result of
                Ok dept ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.formModal

                        ( next, reloadCmd ) =
                            reloadAfterWrite ctx
                                { model | form = Form.markClean state, formKeys = formKeys, formModal = modal, notice = Just ( Theme.Success, Ui.pick ctx ("Lagret: " ++ dept.name) ("Saved: " ++ dept.name) ) }
                                dept.id
                    in
                    ( next, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map FormModalMsg mcmd, reloadCmd ], False )

                Err failure ->
                    case ( model.formMode, Remote.extension "current" deptBody failure ) of
                        ( Edit old, Just dept ) ->
                            conflicted ctx old dept { model | form = state, formKeys = formKeys }

                        _ ->
                            ( { model | form = state, formKeys = formKeys, formConflict = Nothing }, Cmd.map FormMsg cmd, Ui.expired result )

        OpenMove ->
            case Remote.toMaybe model.detail of
                Just detail ->
                    let
                        ( modal, cmd ) =
                            Modal.open "org-move" model.moveModal

                        select =
                            TreeSelect.clear model.moveSelect
                                |> TreeSelect.setValue nodeIdsInt (OrgForm.nullable detail.department.parentId)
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

                        -- to stand under a parent twice is to stand under it, so a second press really runs
                        ( keys, cmd ) =
                            Api.writeAnew (Ui.lang ctx)
                                { method = "POST", url = "/api/departments/" ++ String.fromInt detail.department.id ++ "/move", body = Just payload }
                                deptBody
                                Moved
                                model.keys
                    in
                    ( { model | moving = True, keys = keys }, cmd, False )

                _ ->
                    ( model, Cmd.none, False )

        Moved reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok dept ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.moveModal

                        ( next, reloadCmd ) =
                            reloadAfterWrite ctx
                                { model | moving = False, keys = keys, moveModal = modal, notice = Just ( Theme.Success, Ui.pick ctx ("Flyttet: " ++ dept.name) ("Moved: " ++ dept.name) ) }
                                dept.id
                    in
                    ( next, Cmd.batch [ Cmd.map MoveModalMsg mcmd, reloadCmd ], False )

                Err failure ->
                    let
                        ( modal, mcmd ) =
                            Modal.close model.moveModal
                    in
                    ( { model | moving = False, keys = keys, moveModal = modal, notice = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure ) }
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
                        -- one that is closed never comes back; a new one has another id
                        ( keys, cmd ) =
                            Api.write (Ui.lang ctx)
                                { method = "DELETE", url = "/api/departments/" ++ String.fromInt detail.department.id, body = Nothing }
                                (D.succeed ())
                                Closed
                                model.keys
                    in
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, keys = keys }, cmd, False )

                Nothing ->
                    ( model, Cmd.none, False )

        Closed reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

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
                                    , keys = keys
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
                    ( { model | confirm = dialog, keys = keys, notice = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure ) }
                    , Cmd.map ConfirmMsg cmd
                    , Ui.expired result
                    )


{-| Somebody else saved the department first. The dialog goes on from the department as it is
now, with what was typed on top, and the page behind it is fetched again.
-}
conflicted : Context -> Org.Dept -> Org.Dept -> Model -> ( Model, Cmd Msg, Bool )
conflicted ctx old dept model =
    let
        heads =
            person dept.headId dept.headName ++ person old.headId old.headName ++ chosen fields.head

        partners =
            person dept.hrPartnerId dept.hrPartnerName ++ person old.hrPartnerId old.hrPartnerName ++ chosen fields.partner

        chosen field =
            Form.chosenOption field model.form |> Maybe.map List.singleton |> Maybe.withDefault []

        name id =
            List.filter (\o -> Select.optionValue o == id) (heads ++ partners) |> List.head |> Maybe.map Select.optionLabel |> Maybe.withDefault ""

        result =
            Conflict.merge (OrgForm.conflictFields (Ui.lang ctx) name)
                { base = OrgForm.fill old (Form.init form), mine = model.form, theirs = OrgForm.fill dept model.form }
    in
    reload ctx
        { model
            | formMode = Edit dept
            , form = result.merged
            , formConflict = Just result.changes
            , headOptions = Remote.Loaded (unique heads)
            , partnerOptions = Remote.Loaded (unique partners)
        }
        (Klar.focus "department-conflict" NoOp)


unique : List (Select.Option String) -> List (Select.Option String)
unique options =
    List.map (\o -> ( Select.optionValue o, o )) options |> List.reverse |> Dict.fromList |> Dict.values


person : Int -> String -> List (Select.Option String)
person id name =
    if id == 0 then
        []

    else
        [ Select.option (String.fromInt id) name ]


nodeIdsInt : Ids Int
nodeIdsInt =
    Ids.int


deptBody : D.Decoder Org.Dept
deptBody =
    Org.deptDecoder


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
