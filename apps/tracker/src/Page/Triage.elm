module Page.Triage exposing
    ( Model
    , Msg
    , init
    , overlays
    , shortcuts
    , update
    , view
    )

{-| The triage queue (screen 29): the issues nobody has looked at in the person's projects, one at a
time. Priority, assignee and labels save at once; accept, close as duplicate and decline take the
issue out of the queue and move on to the next. Every action has a key in the list.
-}

import Api exposing (Failure, Issue, User)
import Api.Issues
import Api.Triage as Wire exposing (Item, Queue)
import Browser.Dom as Dom
import Context exposing (Context, Out(..))
import Copy
import Copy.Discussion as D
import Copy.Triage as T
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Text as KText
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.WorkQueue as WorkQueue
import Page.Triage.Suggestions as Suggestions
import Route exposing (Route(..))
import Task
import Ui


type alias Model =
    { data : Remote Queue
    , queue : WorkQueue.State
    , people : List User
    , suggested : Remote (List Issue)
    , priority : Select.State String
    , assignee : Select.State Int
    , labels : MultiSelect.State String
    , busy : Bool
    , problem : Maybe String
    , modal : Modal.State
    , reason : String
    , reasonProblem : Maybe String
    , keys : Api.KeyBook
    }


type Msg
    = Got (Result Failure Queue)
    | PeopleGot (Result Failure (List User))
    | SuggestedGot Int (Result Failure (List Issue))
    | QueueMsg WorkQueue.Msg
    | Reload
    | SetPriority String Int
    | PriorityMsg (Select.Msg String)
    | AssigneeMsg (Select.Msg Int)
    | Open Control
    | Measured Control (Result Dom.Error Dom.Element)
    | Revealing Control WorkQueue.Msg
    | Revealed Control WorkQueue.Msg
    | LabelsMsg (MultiSelect.Msg String)
    | Patched Int (Result Failure ( Api.IssueDetail, List String ))
    | Accept Int
    | CloseAs Int String
    | CloseAsFirst
    | AskDecline
    | ModalMsg Modal.Msg
    | ReasonInput String
    | Decline
    | Done Int Action (Result Failure Api.IssueDetail)
    | DismissProblem


{-| The controls of the issue that a letter opens.
-}
type Control
    = Assignee
    | Labels


type Action
    = Accepted
    | Duplicate String
    | Declined


{-| The letters of the page. They are shortcuts of the application and not `WorkQueue.onKey`, since they
work from the issue as well as from the list, and the help sheet names them.
-}
shortcuts : Locale -> Model -> List (Shortcut.Shortcut Msg)
shortcuts l model =
    if Modal.isOpen model.modal || current model == Nothing then
        []

    else
        [ Shortcut.shortcut (Shortcut.char 'a') (T.title l) (T.assignKey l) (Open Assignee)
        , Shortcut.shortcut (Shortcut.char 'l') (T.title l) (T.labelsKey l) (Open Labels)
        , Shortcut.shortcut (Shortcut.char 'd') (T.title l) (T.closeFirst l) CloseAsFirst
        , Shortcut.shortcut (Shortcut.char 'x') (T.title l) (D.decline l) AskDecline
        ]


queueId : String
queueId =
    "triage-queue"


init : Context -> ( Model, Cmd Msg )
init ctx =
    ( { data = Remote.Loading
      , queue = WorkQueue.init queueId
      , people = []
      , suggested = Remote.NotAsked
      , priority = Select.init "triage-priority"
      , assignee = Select.init "triage-assignee"
      , labels = MultiSelect.init "triage-labels"
      , busy = False
      , problem = Nothing
      , modal = Modal.init "triage-decline-modal" |> Modal.setInitialFocus [ "triage-reason" ]
      , reason = ""
      , reasonProblem = Nothing
      , keys = Api.newKeyBook ctx.keySeed
      }
    , Cmd.batch [ Wire.queue Got, Api.get "users" Api.usersDecoder PeopleGot ]
    )


items : Model -> List Item
items model =
    Remote.toMaybe model.data |> Maybe.map .items |> Maybe.withDefault []


current : Model -> Maybe Item
current model =
    WorkQueue.selected Ids.int model.queue |> Maybe.andThen (\id -> find id (items model))


find : Int -> List Item -> Maybe Item
find id list =
    List.filter (\item -> item.issue.id == id) list |> List.head


{-| Show an issue: its fields in the controls and the question for its duplicates.
-}
select : Maybe Int -> Model -> ( Model, Cmd Msg )
select id model =
    let
        next =
            { model | queue = WorkQueue.setSelected Ids.int id model.queue }
    in
    case current next of
        Just item ->
            ( controls item.issue { next | suggested = Remote.Loading }, Wire.duplicates item.issue.id (SuggestedGot item.issue.id) )

        Nothing ->
            ( { next | suggested = Remote.NotAsked }, Cmd.none )


controls : Issue -> Model -> Model
controls issue model =
    { model
        | priority = Select.setValue (Just issue.priority) model.priority
        , assignee = Select.setValue issue.assigneeId model.assignee
        , labels = MultiSelect.setValues issue.labels model.labels
    }


expired : Failure -> List Out
expired failure =
    if failure.status == 401 then
        [ SessionEnded ]

    else
        []


{-| Save one field of the shown issue. One write at a time: a key pressed meanwhile does nothing.
-}
save : ( String, E.Value ) -> Model -> ( Model, Cmd Msg )
save ( field, value ) model =
    case ( model.busy, current model ) of
        ( False, Just { issue } ) ->
            let
                ( key, keys ) =
                    Api.keyFor (E.object [ ( "id", E.int issue.id ), ( "version", E.int issue.version ), ( field, value ) ]) model.keys
            in
            ( { model | busy = True, problem = Nothing, keys = keys }
            , Api.Issues.patch issue.id issue.version ( field, value ) key (Patched issue.id)
            )

        _ ->
            ( model, Cmd.none )


act : Int -> Action -> Model -> ( Model, Cmd Msg )
act id action model =
    if model.busy then
        ( model, Cmd.none )

    else
        let
            ( name, extra ) =
                case action of
                    Accepted ->
                        ( "accept", "" )

                    Duplicate key ->
                        ( "duplicate", key )

                    Declined ->
                        ( "decline", model.reason )

            ( writeKey, keys ) =
                Api.keyFor (E.list E.string [ String.fromInt id, name, extra ]) model.keys
        in
        ( { model | busy = True, problem = Nothing, reasonProblem = Nothing, keys = keys }
        , Api.Issues.triage id name extra writeKey (Done id action)
        )


{-| The row that takes the place of the one that leaves: the next, or the last before it.
-}
after : Int -> List Item -> Maybe Int
after id list =
    let
        go before rest =
            case rest of
                [] ->
                    before

                item :: more ->
                    if item.issue.id == id then
                        case more of
                            following :: _ ->
                                Just following.issue.id

                            [] ->
                                before

                    else
                        go (Just item.issue.id) more
    in
    go Nothing list


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings

        quiet ( next, cmd ) =
            ( next, cmd, [] )
    in
    case msg of
        Got (Ok data) ->
            let
                loaded =
                    { model | data = Remote.settle model.data (Ok data) }

                chosen =
                    current loaded
                        |> Maybe.map (.issue >> .id)
                        |> orElse (List.head data.items |> Maybe.map (.issue >> .id))
            in
            quiet (select chosen loaded)

        Got (Err failure) ->
            ( { model | data = Remote.settle model.data (Err (Api.toProblem failure)) }, Cmd.none, expired failure )

        PeopleGot (Ok people) ->
            quiet ( { model | people = List.filter (\u -> u.active && u.role /= "guest") people }, Cmd.none )

        PeopleGot (Err failure) ->
            ( model, Cmd.none, expired failure )

        SuggestedGot id result ->
            if Maybe.map (.issue >> .id) (current model) /= Just id then
                quiet ( model, Cmd.none )

            else
                quiet ( { model | suggested = Remote.settle model.suggested (Result.mapError Api.toProblem result) }, Cmd.none )

        QueueMsg inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                moved =
                    { model | queue = queue }

                chosen =
                    WorkQueue.selected Ids.int queue
            in
            if chosen == WorkQueue.selected Ids.int model.queue then
                quiet ( moved, Cmd.map QueueMsg cmd )

            else
                let
                    ( next, ask ) =
                        select chosen { moved | problem = Nothing }
                in
                quiet ( next, Cmd.batch [ Cmd.map QueueMsg cmd, ask ] )

        Reload ->
            quiet ( { model | data = Remote.refresh model.data }, Wire.queue Got )

        SetPriority priority _ ->
            quiet (save ( "priority", E.string priority ) { model | priority = Select.setValue (Just priority) model.priority })

        PriorityMsg inner ->
            let
                ( priority, cmd ) =
                    Select.update inner model.priority

                next =
                    { model | priority = priority }

                before =
                    current model |> Maybe.map (.issue >> .priority)
            in
            if Select.value priority /= before && Select.value priority /= Nothing then
                with (Cmd.map PriorityMsg cmd) (save ( "priority", E.string (Maybe.withDefault "" (Select.value priority)) ) next)

            else
                quiet ( next, Cmd.map PriorityMsg cmd )

        AssigneeMsg inner ->
            let
                ( assignee, cmd ) =
                    Select.update inner model.assignee

                next =
                    { model | assignee = assignee }
            in
            if Just (Select.value assignee) /= Maybe.map (.issue >> .assigneeId) (current model) then
                with (Cmd.map AssigneeMsg cmd) (save ( "assigneeId", Select.value assignee |> Maybe.map E.int |> Maybe.withDefault E.null ) next)

            else
                quiet ( next, Cmd.map AssigneeMsg cmd )

        Open control ->
            let
                ( next, cmd ) =
                    open control model
            in
            quiet ( next, Cmd.batch [ cmd, Task.attempt (Measured control) (Dom.getElement (controlId control)) ] )

        Measured control (Ok { element }) ->
            -- A narrow queue shows the list or the issue: the issue comes first, then the control in it.
            if element.width == 0 then
                quiet ( model, Cmd.map (Revealing control) (WorkQueue.focusDetail model.queue) )

            else
                quiet ( model, Cmd.none )

        Measured _ (Err _) ->
            quiet ( model, Cmd.none )

        Revealing control inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue
            in
            quiet ( { model | queue = queue }, Cmd.map (Revealed control) cmd )

        Revealed control inner ->
            let
                ( queue, cmd ) =
                    WorkQueue.update inner model.queue

                ( next, openCmd ) =
                    open control { model | queue = queue }
            in
            quiet ( next, Cmd.batch [ Cmd.map QueueMsg cmd, openCmd ] )

        LabelsMsg inner ->
            let
                ( labels, cmd ) =
                    MultiSelect.update inner model.labels

                next =
                    { model | labels = labels }

                changed =
                    Just (List.sort (MultiSelect.values labels)) /= Maybe.map (.issue >> .labels >> List.sort) (current model)
            in
            -- The list saves once, when it closes; removing a chip saves at once.
            if changed && not (MultiSelect.isOpen labels) then
                with (Cmd.map LabelsMsg cmd) (save ( "labels", E.list E.string (MultiSelect.values labels) ) next)

            else
                quiet ( next, Cmd.map LabelsMsg cmd )

        Patched id (Ok ( detail, _ )) ->
            let
                saved item =
                    if item.issue.id == id then
                        { item | issue = detail.issue }

                    else
                        item

                next =
                    { model
                        | busy = False
                        , keys = Api.keyDone model.keys
                        , data = Remote.map (\data -> { data | items = List.map saved data.items }) model.data
                    }
            in
            quiet
                ( if WorkQueue.selected Ids.int model.queue == Just id then
                    controls detail.issue next

                  else
                    next
                , Cmd.none
                )

        Patched _ (Err failure) ->
            refused failure model

        Accept id ->
            quiet (act id Accepted model)

        CloseAs id key ->
            quiet (act id (Duplicate key) model)

        CloseAsFirst ->
            case ( current model, Remote.toMaybe model.suggested |> Maybe.andThen List.head ) of
                ( Just item, Just first ) ->
                    quiet (act item.issue.id (Duplicate first.key) model)

                _ ->
                    quiet
                        ( { model
                            | problem =
                                if Remote.isLoading model.suggested then
                                    Nothing

                                else
                                    Just (T.noSuggestion l)
                          }
                        , Cmd.none
                        )

        AskDecline ->
            let
                ( modal, cmd ) =
                    Modal.open (queueId ++ "-item-" ++ (WorkQueue.selected Ids.int model.queue |> Maybe.map String.fromInt |> Maybe.withDefault "")) model.modal
            in
            quiet ( { model | modal = modal, reason = "", reasonProblem = Nothing }, Cmd.map ModalMsg cmd )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            quiet ( { model | modal = modal }, Cmd.map ModalMsg cmd )

        ReasonInput text ->
            quiet ( { model | reason = text, reasonProblem = Nothing }, Cmd.none )

        Decline ->
            case current model of
                Just item ->
                    quiet (act item.issue.id Declined model)

                Nothing ->
                    quiet ( model, Cmd.none )

        Done id action (Ok _) ->
            let
                key =
                    find id (items model) |> Maybe.map (.issue >> .key) |> Maybe.withDefault ""

                nextId =
                    after id (items model)

                without data =
                    { data | items = List.filter (\item -> item.issue.id /= id) data.items, total = max 0 (data.total - 1), handledToday = data.handledToday + 1 }

                ( modal, modalCmd ) =
                    if action == Declined then
                        Modal.close model.modal

                    else
                        ( model.modal, Cmd.none )

                ( moved, ask ) =
                    select nextId { model | busy = False, modal = modal, keys = Api.keyDone model.keys, data = Remote.map without model.data }

                -- More waited than the server sends at once.
                more =
                    if List.isEmpty (items moved) && (Remote.toMaybe moved.data |> Maybe.map .total |> Maybe.withDefault 0) > 0 then
                        Wire.queue Got

                    else
                        Cmd.none
            in
            ( moved
            , Cmd.batch [ Cmd.map ModalMsg modalCmd, ask, Cmd.map QueueMsg (WorkQueue.focusSelected moved.queue), more ]
            , [ RefreshCounts
              , Notify
                    (case action of
                        Accepted ->
                            T.accepted l key

                        Duplicate other ->
                            T.closedAs l key other

                        Declined ->
                            T.declined l key
                    )
              ]
            )

        Done _ Declined (Err failure) ->
            if failure.status == 422 then
                ( { model | busy = False, keys = Api.keyDone model.keys, reasonProblem = Just (Dict.get "comment" failure.fields |> Maybe.withDefault failure.message) }, Cmd.none, [] )

            else
                refused failure { model | reasonProblem = Just failure.message }

        Done _ _ (Err failure) ->
            refused failure model

        DismissProblem ->
            quiet ( { model | problem = Nothing }, Cmd.none )


open : Control -> Model -> ( Model, Cmd Msg )
open control model =
    case control of
        Assignee ->
            Select.open model.assignee
                |> Tuple.mapBoth (\assignee -> { model | assignee = assignee }) (Cmd.map AssigneeMsg)

        Labels ->
            MultiSelect.open model.labels
                |> Tuple.mapBoth (\labels -> { model | labels = labels }) (Cmd.map LabelsMsg)


controlId : Control -> String
controlId control =
    case control of
        Assignee ->
            "triage-assignee"

        Labels ->
            "triage-labels"


with : Cmd Msg -> ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
with first ( model, cmd ) =
    ( model, Cmd.batch [ first, cmd ], [] )


orElse : Maybe a -> Maybe a -> Maybe a
orElse second first =
    if first == Nothing then
        second

    else
        first


{-| A write the server refused: say why, put the controls back, and read the queue again when somebody
else has changed or handled the issue. A lost connection keeps the write key for the next try.
-}
refused : Failure -> Model -> ( Model, Cmd Msg, List Out )
refused failure model =
    let
        back =
            current model |> Maybe.map (\item -> controls item.issue model) |> Maybe.withDefault model
    in
    ( { back
        | busy = False
        , problem = Just failure.message
        , keys =
            if failure.status == 0 then
                model.keys

            else
                Api.keyDone model.keys
      }
    , if failure.status == 409 || failure.status == 404 then
        Wire.queue Got

      else
        Cmd.none
    , expired failure
    )


priorities : List ( Char, String )
priorities =
    [ ( '1', "urgent" ), ( '2', "high" ), ( '3', "medium" ), ( '4', "low" ) ]


{-| `keys` are the shortcuts of the whole application: a key of the list gives way to the ones that continue a
sequence of theirs, and to no other.
-}
view : Context -> List (Shortcut.Shortcut any) -> Model -> Html Msg
view ctx keys model =
    let
        l =
            Settings.locale ctx.settings

        data =
            Remote.toMaybe model.data
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (T.title l), PageHeader.subtitle (T.hint l) ]
        , case model.problem of
            Just text ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "triage-problem", Alert.onDismiss DismissProblem, Alert.settings ctx.settings ] text

            Nothing ->
                Html.text ""
        , case data of
            Just loaded ->
                if List.isEmpty loaded.items && loaded.total == 0 then
                    EmptyState.view
                        [ EmptyState.title (T.clear l)
                        , EmptyState.description (T.handled l loaded.handledToday)
                        , EmptyState.settings ctx.settings
                        ]

                else
                    Layout.stack [ Layout.gap 3 ]
                        [ KText.muted (T.keysHint l)
                        , if loaded.total > List.length loaded.items then
                            KText.muted (T.shown l (List.length loaded.items) loaded.total)

                          else
                            Html.text ""
                        , queueView ctx keys model
                        ]

            Nothing ->
                queueView ctx keys model
        ]


queueView : Context -> List (Shortcut.Shortcut any) -> Model -> Html Msg
queueView ctx keys model =
    let
        l =
            Settings.locale ctx.settings
    in
    WorkQueue.view QueueMsg
        [ WorkQueue.settings ctx.settings
        , WorkQueue.searchable
        , WorkQueue.onRetry Reload
        , WorkQueue.meta (\item -> [ { text = Copy.priorityName l item.issue.priority, tone = Just (Ui.priorityTone item.issue.priority) } ])
        , WorkQueue.assignee
            (\item ->
                if item.issue.assigneeId == Nothing then
                    Nothing

                else
                    Just item.issue.assigneeName
            )
        , WorkQueue.onKey
            ({ keys = Shortcut.enter, label = D.accept l, onPress = Accept }
                :: List.map (\( key, name ) -> { keys = Shortcut.char key, label = T.priorityKey l (Copy.priorityName l name), onPress = SetPriority name }) priorities
            )
        , WorkQueue.appShortcuts keys
        ]
        { label = T.queueLabel l
        , items = Remote.map .items model.data
        , ids = Ids.int
        , id = .issue >> .id
        , title = \item -> item.issue.key ++ " · " ++ item.issue.title
        , summary = \item -> item.reporter ++ " · " ++ Copy.issueType l item.issue.issueType
        , detail = detailView ctx model
        }
        model.queue


detailView : Context -> Model -> Item -> Html Msg
detailView ctx model { issue, description, reporter, createdAt } =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ KText.headingAt 2 (issue.key ++ " · " ++ issue.title)
        , Layout.row [ Layout.gap 2, Layout.wrap ]
            [ Button.view [ Button.id "triage-accept", Button.primary, Button.disabled model.busy, Button.onClick (Accept issue.id), Button.settings ctx.settings ] (D.accept l)
            , Button.view [ Button.id "triage-decline", Button.disabled model.busy, Button.onClick AskDecline, Button.settings ctx.settings ] (D.decline l)
            , Button.view [ Button.id "triage-open", Button.href (Link.internal (Route.href (IssueRoute issue.key))), Button.settings ctx.settings ] (T.openIssue l)
            ]
        , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
            [ DescriptionList.text (Copy.project l) issue.projectKey
            , DescriptionList.text (Copy.fieldName l "type") (Copy.issueType l issue.issueType)
            , DescriptionList.text (Copy.reporter l) reporter
            , DescriptionList.text (T.reported l) (Ui.timeText ctx.settings createdAt)
            ]
        , if String.trim description == "" then
            Html.text ""

          else
            Markdown.view [ Markdown.headingOffset 2, Markdown.settings ctx.settings ] description
        , Layout.grid [ Layout.minColumn 200, Layout.gap 3 ]
            [ Select.view PriorityMsg
                [ Select.label (Copy.priority l)
                , Select.options (List.map (\( _, name ) -> Select.option name (Copy.priorityName l name)) priorities)
                , Select.settings ctx.settings
                ]
                model.priority
            , Select.view AssigneeMsg
                [ Select.label (Copy.assignee l)
                , Select.options (List.map (\u -> Select.option u.id u.name) model.people)
                , Select.clearable
                , Select.placeholder (Copy.unassigned l)
                , Select.settings ctx.settings
                ]
                model.assignee
            , MultiSelect.view LabelsMsg
                [ MultiSelect.label (Copy.fieldName l "labels")
                , MultiSelect.options
                    (Remote.toMaybe model.data
                        |> Maybe.andThen (.labels >> Dict.get issue.projectKey)
                        |> Maybe.withDefault []
                        |> List.map (\name -> Select.option name name)
                    )
                , MultiSelect.settings ctx.settings
                ]
                model.labels
            ]
        , Suggestions.view ctx { busy = model.busy, onClose = CloseAs issue.id } model.suggested
        ]


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.busy model.busy
        , Modal.footer
            [ Button.view [ Button.id "triage-decline-submit", Button.primary, Button.loading model.busy, Button.onClick Decline, Button.settings ctx.settings ] (D.decline l) ]
        ]
        model.modal
        (D.triageDeclineTitle l)
        [ TextArea.view
            [ TextArea.id "triage-reason"
            , TextArea.label (D.declineReason l)
            , TextArea.value model.reason
            , TextArea.onInput ReasonInput
            , TextArea.errorMaybe model.reasonProblem
            , TextArea.rows 4
            , TextArea.settings ctx.settings
            ]
        ]
    ]
