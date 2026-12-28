module Page.WorkflowEdit exposing
    ( Model
    , Msg
    , init
    , isDirty
    , overlays
    , typed
    , update
    , view
    )

{-| The workflow editor (screen 18, 5.2). Left: the statuses in a `Sortable`; beside them the
selected status (name, category, WIP limit, initial mark) and where it can go; right: the live
diagram. Every edit is a labelled step of a `History`, so undo and redo restore the exact
previous workflow. Save sends the whole workflow with the project's version; removing a status
that holds issues opens the remap modal first, and a conflict loads the other lead's version. In an
archived project the editor is read-only, also when the project is archived while the page is open.
-}

import Api exposing (ProjectDetail)
import Api.Workflow as Flow exposing (Editor, Flow)
import Context exposing (Context)
import Copy
import Copy.Failure
import Copy.ProjectPages as T
import Copy.Workflow as W
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.History as History exposing (History)
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Menubar as Menubar
import Klar.Modal as Modal
import Klar.NumberInput as NumberInput
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Sortable as Sortable
import Klar.StateMachine as Machine
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Projects.Event as Event exposing (Event)
import Page.Projects.Nav as Nav
import Route exposing (ProjectsTarget(..))
import Workflow


type alias Model =
    { key : String
    , detail : Remote ProjectDetail
    , editor : Remote Editor
    , history : History String Flow
    , selected : Maybe String
    , sortable : Sortable.State String
    , bar : Menubar.State
    , limit : NumberInput.State
    , diagram : Bool
    , remapModal : Modal.State
    , remap : Dict String String
    , saving : Bool
    , problem : Maybe String
    , keys : KlarApi.Keys
    , draft : Maybe E.Value
    }


type Msg
    = GotDetail (Result Remote.Problem ProjectDetail)
    | GotEditor (Result Remote.Problem Editor)
    | Select String
    | SortMsg Sortable.Msg
    | BarMsg Menubar.Msg
    | Rename String String
    | SetCategory String String
    | LimitMsg NumberInput.Msg
    | MakeInitial String
    | Target String String Bool
    | NameTarget String String String
    | AddStatus
    | RemoveStatus
    | SetMode String
    | ToggleDiagram
    | Undo
    | Redo
    | Discard
    | ResetTemplate
    | GotTemplates (Result Remote.Problem (List Flow.Template))
    | Save
    | RemapMsg Modal.Msg
    | Remap String String
    | ConfirmRemap
    | CancelRemap
    | Saved (KlarApi.Reply Editor)
    | Reload
    | NoOp


init : Context -> String -> Maybe E.Value -> ( Model, Cmd Msg )
init ctx key draft =
    load
        { key = key
        , detail = Remote.NotAsked
        , editor = Remote.NotAsked
        , history = History.init { mode = "free", statuses = [], transitions = [] }
        , selected = Nothing
        , sortable = Sortable.init "workflow-statuses"
        , bar = Menubar.init "workflow-menus"
        , limit = NumberInput.init "workflow-limit"
        , diagram = True
        , remapModal = Modal.init "workflow-remap"
        , remap = Dict.empty
        , saving = False
        , problem = Nothing
        , keys = KlarApi.keys (ctx.keySeed ++ "workflow")
        , draft = draft
        }


load : Model -> ( Model, Cmd Msg )
load model =
    ( { model | detail = Remote.refresh model.detail, editor = Remote.refresh model.editor }
    , Cmd.batch
        [ Api.get ("projects/" ++ model.key) Api.projectDetailDecoder GotDetail
        , Api.get ("projects/" ++ model.key ++ "/workflow") Flow.editorDecoder GotEditor
        ]
    )


isDirty : Model -> Bool
isDirty model =
    not (History.isAtSavedPoint model.history)


{-| The workflow with the edits that are not saved, kept across a lost session with the version it was made from.
-}
typed : Model -> Maybe E.Value
typed model =
    case ( isDirty model, Remote.toMaybe model.editor ) of
        ( True, Just e ) ->
            Just (E.object (( "version", E.int e.version ) :: Flow.encodeFlow (flow model)))

        _ ->
            model.draft


{-| The kept edits, as one step over the workflow they were made from. When someone else has saved since, theirs
stands and the page says so.
-}
restore : Locale -> Editor -> Model -> Model
restore l e model =
    case Maybe.map (D.decodeValue (D.map2 Tuple.pair (D.field "version" D.int) Flow.flowDecoder)) model.draft of
        Just (Ok ( version, kept )) ->
            if version == e.version then
                keepSelection (record (W.workflow l) Nothing kept { model | draft = Nothing })

            else
                { model | draft = Nothing, problem = Just (W.stale l) }

        _ ->
            model


{-| Nothing in an archived project changes.
-}
isLocked : Model -> Bool
isLocked model =
    Remote.toMaybe model.detail |> Maybe.map (.project >> .archived) |> Maybe.withDefault False


flow : Model -> Flow
flow model =
    History.present model.history


{-| One edit: a labelled step of the history. Typing in one field is one step (coalesced).
-}
record : String -> Maybe String -> Flow -> Model -> Model
record label burst next model =
    if next == flow model then
        model

    else
        { model | history = History.record (History.label label :: (Maybe.map History.coalesce burst |> Maybe.map List.singleton |> Maybe.withDefault [])) next model.history }


selectStatus : Maybe String -> Model -> Model
selectStatus key model =
    let
        limit =
            key
                |> Maybe.andThen (\k -> List.filter (\s -> s.key == k) (flow model).statuses |> List.head)
                |> Maybe.andThen .wipLimit
                |> Maybe.map toFloat
    in
    { model | selected = key, limit = NumberInput.setValue limit model.limit }


fresh : Editor -> Model -> Model
fresh e model =
    selectStatus (List.head e.flow.statuses |> Maybe.map .key)
        { model | editor = Remote.Loaded e, history = History.init e.flow |> History.markSaved, remap = Dict.empty }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings

        f =
            flow model

        plain m =
            ( m, Cmd.none, Nothing )
    in
    case msg of
        NoOp ->
            plain model

        Reload ->
            let
                ( next, cmd ) =
                    load model
            in
            ( next, cmd, Nothing )

        GotDetail result ->
            ( { model | detail = Remote.settle model.detail result }, Cmd.none, expired result )

        GotEditor (Ok e) ->
            plain (restore l e (fresh e model))

        GotEditor (Err problem) ->
            ( { model | editor = Remote.settle model.editor (Err problem) }, Cmd.none, expired (Err problem) )

        Select key ->
            plain (selectStatus (Just key) model)

        SortMsg inner ->
            let
                ( sortable, cmd ) =
                    Sortable.update inner model.sortable

                statuses =
                    Sortable.reorder Ids.string .key model.sortable sortable f.statuses
            in
            ( record (W.statuses l) Nothing { f | statuses = statuses } { model | sortable = sortable }, Cmd.map SortMsg cmd, Nothing )

        BarMsg inner ->
            let
                ( bar, cmd ) =
                    Menubar.update inner model.bar
            in
            ( { model | bar = bar }, Cmd.map BarMsg cmd, Nothing )

        Rename key name ->
            plain (record (W.statusName l) (Just ("name-" ++ key)) (Workflow.updateStatus key (\s -> { s | name = name }) f) model)

        SetCategory key cat ->
            plain (record (W.category l) Nothing (Workflow.updateStatus key (\s -> { s | category = cat }) f) model)

        LimitMsg inner ->
            let
                ( limit, cmd ) =
                    NumberInput.update inner model.limit

                next =
                    case model.selected of
                        Just key ->
                            Workflow.updateStatus key (\s -> { s | wipLimit = NumberInput.value limit |> Maybe.map round }) f

                        Nothing ->
                            f
            in
            ( record (W.wipLimit l) (Maybe.map ((++) "limit-") model.selected) next { model | limit = limit }, Cmd.map LimitMsg cmd, Nothing )

        MakeInitial key ->
            plain (record (W.initial l) Nothing (Workflow.setInitial key f) model)

        Target from to on ->
            let
                name =
                    List.filter (\s -> s.key == to) f.statuses |> List.head |> Maybe.map .name |> Maybe.withDefault to
            in
            plain
                (record (W.addTransition l)
                    Nothing
                    (Workflow.setTarget from
                        to
                        (if on then
                            Just (W.moveTo l name)

                         else
                            Nothing
                        )
                        f
                    )
                    model
                )

        NameTarget from to name ->
            plain (record (W.transitionName l to) (Just ("t-" ++ from ++ "-" ++ to)) (Workflow.setTarget from to (Just name) f) model)

        AddStatus ->
            let
                ( next, key ) =
                    Workflow.addStatus (W.statusName l) f
            in
            plain (selectStatus (Just key) (record (W.addStatus l) Nothing next model))

        RemoveStatus ->
            case model.selected of
                Just key ->
                    let
                        next =
                            Workflow.removeStatus key f
                    in
                    plain (selectStatus (List.head next.statuses |> Maybe.map .key) (record (W.removeStatus l) Nothing next model))

                Nothing ->
                    plain model

        SetMode mode ->
            plain (record (W.mode l) Nothing { f | mode = mode } model)

        ToggleDiagram ->
            plain { model | diagram = not model.diagram }

        Undo ->
            plain (keepSelection { model | history = History.undo model.history })

        Redo ->
            plain (keepSelection { model | history = History.redo model.history })

        Discard ->
            plain (keepSelection { model | history = History.reset (History.saved model.history) model.history |> History.markSaved })

        ResetTemplate ->
            ( model, Api.get "workflow-templates" Flow.templatesDecoder GotTemplates, Nothing )

        GotTemplates (Ok list) ->
            case ( model.editor, list ) of
                ( Remote.Loaded e, _ ) ->
                    case List.filter (\t -> t.key == e.template) list |> List.head of
                        Just t ->
                            plain (keepSelection (record (W.resetTemplate l) Nothing t.flow model))

                        Nothing ->
                            plain model

                _ ->
                    plain model

        GotTemplates (Err problem) ->
            ( { model | problem = Just (Copy.Failure.message l problem) }, Cmd.none, expired (Err problem) )

        Save ->
            case model.editor of
                Remote.Loaded e ->
                    let
                        inUse =
                            Workflow.removedInUse e.counts (History.saved model.history) f
                    in
                    if model.saving || not (List.isEmpty (Workflow.problems f)) then
                        plain model

                    else if List.any (\( k, _ ) -> not (Dict.member k model.remap)) inUse then
                        let
                            ( modal, cmd ) =
                                Modal.open "workflow-save" model.remapModal
                        in
                        ( { model | remapModal = modal }, Cmd.map RemapMsg cmd, Nothing )

                    else
                        send e model

                _ ->
                    plain model

        RemapMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.remapModal
            in
            ( { model | remapModal = modal }, Cmd.map RemapMsg cmd, Nothing )

        Remap from to ->
            plain { model | remap = Dict.insert from to model.remap }

        CancelRemap ->
            let
                ( modal, cmd ) =
                    Modal.close model.remapModal
            in
            ( { model | remapModal = modal }, Cmd.map RemapMsg cmd, Nothing )

        ConfirmRemap ->
            case model.editor of
                Remote.Loaded e ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.remapModal

                        ( next, sendCmd, event ) =
                            send e { model | remapModal = modal }
                    in
                    ( next, Cmd.batch [ Cmd.map RemapMsg cmd, sendCmd ], event )

                _ ->
                    plain model

        Saved reply ->
            case Api.settle reply model of
                ( settled, Ok e ) ->
                    ( fresh e { settled | saving = False, problem = Nothing }, Cmd.none, Just (Event.Told (W.saved l)) )

                ( settled, Err problem ) ->
                    if KlarApi.code problem == "projectArchived" then
                        -- Archived while the page was open: the project is read again, which locks the editor and its buttons.
                        ( { settled | saving = False, problem = Just (problemText l problem) }
                        , Cmd.batch [ Api.get ("projects/" ++ settled.key) Api.projectDetailDecoder GotDetail, Klar.focus "workflow-problem" NoOp ]
                        , Nothing
                        )

                    else if Remote.kind problem == Remote.conflict then
                        -- Another lead saved first: load theirs.
                        ( { settled | saving = False, problem = Just (W.stale l) }, Api.get ("projects/" ++ settled.key ++ "/workflow") Flow.editorDecoder GotEditor, Nothing )

                    else
                        ( { settled | saving = False, problem = Just (problemText l problem) }, Cmd.none, expired (Err problem) )


problemText : Locale -> Remote.Problem -> String
problemText l problem =
    case Dict.values (KlarApi.fields problem) of
        [] ->
            Copy.Failure.message l problem

        list ->
            String.join " " list


keepSelection : Model -> Model
keepSelection model =
    if List.any (\s -> Just s.key == model.selected) (flow model).statuses then
        selectStatus model.selected model

    else
        selectStatus (List.head (flow model).statuses |> Maybe.map .key) model


send : Editor -> Model -> ( Model, Cmd Msg, Maybe Event )
send e model =
    let
        kept =
            List.map .key (flow model).statuses

        body =
            E.object
                (Flow.encodeFlow (flow model)
                    ++ [ ( "version", E.int e.version )
                       , ( "remap", E.dict identity E.string (Dict.filter (\k _ -> not (List.member k kept)) model.remap) )
                       ]
                )
    in
    { model | saving = True, problem = Nothing }
        |> Api.write { method = "PUT", path = "projects/" ++ String.fromInt e.projectId ++ "/workflow", body = Just body } Flow.editorDecoder Saved
        |> (\( sent, cmd ) -> ( sent, cmd, Nothing ))


expired : Result Remote.Problem a -> Maybe Event
expired result =
    case result of
        Err problem ->
            if KlarApi.sessionEnded problem then
                Just Event.Expired

            else
                Nothing

        Ok _ ->
            Nothing



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        rights =
            Nav.rights ctx (Remote.toMaybe model.detail)

        denied =
            Remote.toMaybe model.detail /= Nothing && not rights.canWorkflow
    in
    if denied then
        Layout.stack [ Layout.gap 4 ]
            [ Html.h1 [] [ Html.text (W.workflowTitle l model.key) ]
            , EmptyState.view [ EmptyState.title (T.noAccess l), EmptyState.description (T.noAccessHint l), EmptyState.settings ctx.settings ]
            ]

    else
        Nav.view ctx.settings rights model.key (Remote.toMaybe model.detail) (ProjectsWorkflow model.key) (pageBody ctx.settings model)


pageBody : Settings -> Model -> Html Msg
pageBody settings model =
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "workflow-editor", RemoteView.onRetry Reload, RemoteView.settings settings ]
            model.editor
            (\e -> [ editorView settings model e ])
        )


editorView : Settings -> Model -> Editor -> Html Msg
editorView settings model _ =
    let
        l =
            Settings.locale settings

        f =
            flow model

        problems =
            Workflow.problems f

        locked =
            isLocked model

        menus =
            [ Menubar.menu (W.workflow l)
                [ Menu.item (W.save l) Save |> disabledUnless (not locked)
                , Menu.item (W.discard l) Discard
                , Menu.item (W.resetTemplate l) ResetTemplate |> disabledUnless (not locked)
                ]
            , Menubar.menu (W.edit l)
                [ Menu.item (labelled (W.undo l) (History.undoLabel model.history)) Undo |> disabledUnless (not locked && History.canUndo model.history)
                , Menu.item (labelled (W.redo l) (History.redoLabel model.history)) Redo |> disabledUnless (not locked && History.canRedo model.history)
                , Menu.separator
                , Menu.item (W.addStatus l) AddStatus |> disabledUnless (not locked)
                , Menu.item (W.removeStatus l) RemoveStatus |> disabledUnless (not locked)
                ]
            , Menubar.menu (W.view l)
                [ Menu.checkItem (W.showDiagram l) model.diagram ToggleDiagram
                , Menu.checkItem (W.strict l) (f.mode == "strict") (SetMode "strict") |> disabledUnless (not locked)
                , Menu.checkItem (W.free l) (f.mode == "free") (SetMode "free") |> disabledUnless (not locked)
                ]
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
            [ Menubar.view BarMsg [ Menubar.ariaLabel (W.workflowMenu l), Menubar.menus menus, Menubar.settings settings ] model.bar
            , if locked then
                Html.text ""

              else
                History.controls [ History.settings settings ] { onUndo = Undo, onRedo = Redo } model.history
            , Layout.spacer
            , if isDirty model then
                Html.text (W.unsaved l)

              else
                Html.text ""
            , Button.view [ Button.id "workflow-save", Button.primary, Button.onClick Save, Button.loading model.saving, Button.disabled (locked || not (List.isEmpty problems)), Button.settings settings ] (W.save l)
            ]
        , case model.problem of
            Just text ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "workflow-problem", Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , if List.isEmpty problems then
            Html.text ""

          else
            Alert.view [ Alert.tone Theme.Warning, Alert.id "workflow-problems", Alert.settings settings ] (String.join " " (List.map (W.problemSentence l f) problems))
        , Layout.grid [ Layout.columns 3, Layout.minColumn 280, Layout.gap 4 ]
            [ Card.view [ Card.title (W.statuses l) ]
                [ Sortable.view SortMsg
                    [ Sortable.ariaLabel (W.statuses l), Sortable.moveButtons, Sortable.disabled locked, Sortable.settings settings ]
                    model.sortable
                    (List.map (statusItem settings model) f.statuses)
                , Button.view [ Button.id "workflow-add-status", Button.onClick AddStatus, Button.disabled locked, Button.settings settings ] (W.addStatus l)
                ]
            , selectedView settings model f
            , if model.diagram then
                Card.view [ Card.title (W.diagram l) ]
                    [ Machine.view [ Machine.id "workflow-diagram", Machine.noCurrent, Machine.settings settings ] (Workflow.editMachine l f) ]

              else
                Html.text ""
            ]
        ]


labelled : String -> Maybe String -> String
labelled verb label =
    case label of
        Just text ->
            verb ++ ": " ++ text

        Nothing ->
            verb


disabledUnless : Bool -> Menu.Item msg -> Menu.Item msg
disabledUnless ok item =
    if ok then
        item

    else
        Menu.disabledItem item


statusItem : Settings -> Model -> Flow.Status -> Sortable.Item String Msg
statusItem settings model s =
    let
        l =
            Settings.locale settings

        tail =
            [ W.categoryName l s.category ]
                ++ (Maybe.map (\n -> [ W.wipLimit l ++ " " ++ String.fromInt n ]) s.wipLimit |> Maybe.withDefault [])
                ++ (if s.initial then
                        [ W.initial l ]

                    else
                        []
                   )
    in
    Sortable.item Ids.string
        s.key
        s.name
        (Layout.stack [ Layout.gap 0, Layout.alignStart ]
            [ Button.view
                [ Button.id ("status-" ++ s.key)
                , Button.onClick (Select s.key)
                , Button.pressed (model.selected == Just s.key)
                , Button.ghost
                , Button.settings settings
                ]
                s.name
            , Layout.row [ Layout.padding 1 ] [ Text.caption (String.join " · " tail) ]
            ]
        )


selectedView : Settings -> Model -> Flow -> Html Msg
selectedView settings model f =
    let
        l =
            Settings.locale settings

        locked =
            isLocked model
    in
    case List.filter (\s -> Just s.key == model.selected) f.statuses |> List.head of
        Nothing ->
            Card.view [] [ Html.text (W.noStatusSelected l) ]

        Just s ->
            Card.view [ Card.title s.name ]
                [ Layout.stack [ Layout.gap 3 ]
                    [ TextInput.view [ TextInput.id "status-name", TextInput.label (W.statusName l), TextInput.value s.name, TextInput.onInput (Rename s.key), TextInput.readOnly locked, TextInput.settings settings ]
                    , SegmentedControl.view
                        [ SegmentedControl.options (List.map (\c -> SegmentedControl.option c (W.categoryName l c)) [ "todo", "doing", "done" ])
                        , SegmentedControl.selected s.category
                        , SegmentedControl.onChange (SetCategory s.key)
                        , SegmentedControl.label (W.category l)
                        , SegmentedControl.id "status-category"
                        , SegmentedControl.readOnly locked
                        , SegmentedControl.settings settings
                        ]
                    , if s.category == "done" then
                        Html.text ""

                      else
                        NumberInput.view LimitMsg [ NumberInput.label (W.wipLimit l), NumberInput.min 1, NumberInput.max 50, NumberInput.readOnly locked, NumberInput.settings settings ] model.limit
                    , Checkbox.view [ Checkbox.id "status-initial", Checkbox.label (W.initial l), Checkbox.checked s.initial, Checkbox.onCheck (\_ -> MakeInitial s.key), Checkbox.readOnly locked ]
                    , if f.mode == "strict" then
                        targetsView settings locked f s

                      else
                        Html.text ""
                    , Button.view [ Button.id "workflow-remove-status", Button.onClick RemoveStatus, Button.disabled locked, Button.danger, Button.settings settings ] (W.removeStatus l)
                    ]
                ]


targetsView : Settings -> Bool -> Flow -> Flow.Status -> Html Msg
targetsView settings locked f s =
    let
        l =
            Settings.locale settings

        row other =
            let
                existing =
                    List.filter (\t -> t.from == s.key && t.to == other.key) f.transitions |> List.head
            in
            Layout.stack [ Layout.gap 1 ]
                [ Checkbox.view
                    [ Checkbox.id ("target-" ++ s.key ++ "-" ++ other.key)
                    , Checkbox.label other.name
                    , Checkbox.checked (existing /= Nothing)
                    , Checkbox.onCheck (Target s.key other.key)
                    , Checkbox.readOnly locked
                    ]
                , case existing of
                    Just t ->
                        TextInput.view
                            [ TextInput.id ("target-name-" ++ s.key ++ "-" ++ other.key)
                            , TextInput.label (W.transitionName l other.name)
                            , TextInput.value t.name
                            , TextInput.onInput (NameTarget s.key other.key)
                            , TextInput.readOnly locked
                            , TextInput.settings settings
                            ]

                    Nothing ->
                        Html.text ""
                ]
    in
    Layout.stack [ Layout.gap 2 ]
        (Html.strong [] [ Html.text (W.transitionsOf l s.name) ]
            :: List.map row (List.filter (\o -> o.key /= s.key) f.statuses)
        )


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings

        f =
            flow model

        saved =
            History.saved model.history

        nameOf key =
            List.filter (\s -> s.key == key) saved.statuses |> List.head |> Maybe.map .name |> Maybe.withDefault key
    in
    case model.editor of
        Remote.Loaded e ->
            [ Modal.view RemapMsg
                [ Modal.subtitle (W.moveIssuesHint l)
                , Modal.settings ctx.settings
                , Modal.footer
                    [ Button.view [ Button.onClick CancelRemap, Button.settings ctx.settings ] (Copy.cancel l)
                    , Button.view
                        [ Button.id "remap-confirm"
                        , Button.primary
                        , Button.onClick ConfirmRemap
                        , Button.disabled (List.any (\( k, _ ) -> not (Dict.member k model.remap)) (Workflow.removedInUse e.counts saved f))
                        , Button.settings ctx.settings
                        ]
                        (W.save l)
                    ]
                ]
                model.remapModal
                (W.moveIssuesTitle l)
                (List.map
                    (\( key, n ) ->
                        Radio.view
                            [ Radio.id ("remap-" ++ key)
                            , Radio.label (W.remapLabel l (nameOf key) n)
                            , Radio.options (List.map (\s -> Radio.option s.key s.name) f.statuses)
                            , Radio.selected (Dict.get key model.remap)
                            , Radio.onChange (Remap key)
                            ]
                    )
                    (Workflow.removedInUse e.counts saved f)
                )
            ]

        _ ->
            []
