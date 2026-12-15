module Page.BulkEdit exposing
    ( Event(..)
    , Model
    , Msg
    , init
    , open
    , overlay
    , update
    )

{-| Bulk edit of the issues selected in the backlog: one dialog, one write
(`POST /issues/bulk`), all or nothing, with the server's per-issue refusals shown.
-}

import Api exposing (Failure)
import Context exposing (Context)
import Copy
import Html
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme


type Event
    = Applied Int
    | Expired


type alias Model =
    { dialog : Modal.State
    , ids : List Int
    , status : Select.State String
    , priority : Select.State String
    , assignee : Select.State Int
    , sprint : Select.State Int
    , users : Remote (List Api.User)
    , sprints : Remote (List Api.Sprint)
    , busy : Bool
    , problem : List String
    , keys : Api.KeyBook
    }


type Msg
    = DialogMsg Modal.Msg
    | StatusMsg (Select.Msg String)
    | PriorityMsg (Select.Msg String)
    | AssigneeMsg (Select.Msg Int)
    | SprintMsg (Select.Msg Int)
    | UsersReply (Result Failure (List Api.User))
    | SprintsReply (Result Failure (Api.Page Api.Sprint))
    | Apply
    | Cancel
    | Reply (Result Failure D.Value)


init : String -> Model
init prefix =
    { dialog = Modal.init "bulk-edit-dialog" |> Modal.setInitialFocus [ "bulk-status" ]
    , ids = []
    , status = Select.init "bulk-status"
    , priority = Select.init "bulk-priority"
    , assignee = Select.init "bulk-assignee"
    , sprint = Select.init "bulk-sprint"
    , users = Remote.NotAsked
    , sprints = Remote.NotAsked
    , busy = False
    , problem = []
    , keys = Api.newKeyBook prefix
    }


{-| Open the dialog for the selected issue ids; the options load on the first opening.
-}
open : String -> List Int -> Model -> ( Model, Cmd Msg )
open opener ids model =
    let
        ( dialog, cmd ) =
            Modal.open opener model.dialog

        loads =
            [ if Remote.isLoaded model.users then
                Cmd.none

              else
                Api.get "users" Api.usersDecoder UsersReply
            , if Remote.isLoaded model.sprints then
                Cmd.none

              else
                Api.get "sprints?state=planned,active&pageSize=100" Api.sprintPageDecoder SprintsReply
            ]
    in
    ( { model
        | dialog = dialog
        , ids = ids
        , problem = []
        , busy = False
        , users = Remote.refresh model.users
        , sprints = Remote.refresh model.sprints
      }
    , Cmd.batch (Cmd.map DialogMsg cmd :: loads)
    )


update : Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update msg model =
    case msg of
        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    Modal.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing )

        StatusMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.status
            in
            ( { model | status = select }, Cmd.map StatusMsg cmd, Nothing )

        PriorityMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.priority
            in
            ( { model | priority = select }, Cmd.map PriorityMsg cmd, Nothing )

        AssigneeMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.assignee
            in
            ( { model | assignee = select }, Cmd.map AssigneeMsg cmd, Nothing )

        SprintMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.sprint
            in
            ( { model | sprint = select }, Cmd.map SprintMsg cmd, Nothing )

        UsersReply result ->
            ( { model | users = Remote.settle model.users (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

        SprintsReply result ->
            ( { model | sprints = Remote.settle model.sprints (result |> Result.map .items |> Result.mapError Api.failureProblem) }, Cmd.none, Nothing )

        Cancel ->
            if model.busy then
                ( model, Cmd.none, Nothing )

            else
                let
                    ( dialog, cmd ) =
                        Modal.close model.dialog
                in
                ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing )

        Apply ->
            let
                patch =
                    List.filterMap identity
                        [ Maybe.map (\v -> ( "status", E.string v )) (Select.value model.status)
                        , Maybe.map (\v -> ( "priority", E.string v )) (Select.value model.priority)
                        , Maybe.map (\v -> ( "assigneeId", E.int v )) (Select.value model.assignee)
                        , Maybe.map (\v -> ( "sprintId", E.int v )) (Select.value model.sprint)
                        ]
            in
            if List.isEmpty patch || model.busy then
                ( model, Cmd.none, Nothing )

            else
                let
                    body =
                        E.object [ ( "ids", E.list E.int model.ids ), ( "patch", E.object patch ) ]

                    ( key, keys ) =
                        Api.keyFor body model.keys
                in
                ( { model | busy = True, problem = [], keys = keys }
                , Api.send { method = "POST", path = "issues/bulk", body = Just body, key = Just key } D.value Reply
                , Nothing
                )

        Reply (Ok _) ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model
                | dialog = dialog
                , busy = False
                , keys = Api.keyDone model.keys
                , status = Select.init "bulk-status"
                , priority = Select.init "bulk-priority"
                , assignee = Select.init "bulk-assignee"
                , sprint = Select.init "bulk-sprint"
              }
            , Cmd.map DialogMsg cmd
            , Just (Applied (List.length model.ids))
            )

        Reply (Err failure) ->
            ( { model | busy = False, problem = failure.message :: List.take 8 failure.details }
            , Cmd.none
            , if failure.status == 401 then
                Just Expired

              else
                Nothing
            )


overlay : Context -> Model -> Overlay Msg
overlay { settings } model =
    let
        l =
            Settings.locale settings

        users =
            Remote.toMaybe model.users |> Maybe.withDefault []

        sprints =
            Remote.toMaybe model.sprints |> Maybe.withDefault []
    in
    Modal.view DialogMsg
        [ Modal.subtitle (Copy.bulkHint l)
        , Modal.footer
            [ Button.view [ Button.onClick Cancel, Button.disabled model.busy, Button.settings settings ] (Copy.cancel l)
            , Button.view
                [ Button.id "bulk-apply"
                , Button.primary
                , Button.onClick Apply
                , Button.loading model.busy
                , Button.disabled (List.all identity [ Select.value model.status == Nothing, Select.value model.priority == Nothing, Select.value model.assignee == Nothing, Select.value model.sprint == Nothing ])
                , Button.settings settings
                ]
                (Copy.apply l)
            ]
        , Modal.settings settings
        ]
        model.dialog
        (Copy.bulkTitle l (List.length model.ids))
        [ Layout.stack [ Layout.gap 4 ]
            [ if List.isEmpty model.problem then
                Html.text ""

              else
                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.settings settings ]
                    (String.join " " model.problem)
            , Select.view StatusMsg
                [ Select.label (Copy.status l)
                , Select.options (List.map (\( k, n ) -> Select.option k n) statuses)
                , Select.clearable
                , Select.placeholder (Copy.keepAsIs l)
                , Select.settings settings
                ]
                model.status
            , Select.view PriorityMsg
                [ Select.label (Copy.priority l)
                , Select.options (List.map (\p -> Select.option p (Copy.priorityName l p)) [ "urgent", "high", "medium", "low" ])
                , Select.clearable
                , Select.placeholder (Copy.keepAsIs l)
                , Select.settings settings
                ]
                model.priority
            , Select.view AssigneeMsg
                [ Select.label (Copy.assignee l)
                , Select.options (List.map (\u -> Select.option u.id u.name) users)
                , Select.clearable
                , Select.placeholder (Copy.keepAsIs l)
                , Select.settings settings
                ]
                model.assignee
            , Select.view SprintMsg
                [ Select.label (Copy.sprint l)
                , Select.options (List.map (\s -> Select.option s.id (s.projectKey ++ " · " ++ s.name)) sprints)
                , Select.clearable
                , Select.placeholder (Copy.keepAsIs l)
                , Select.settings settings
                ]
                model.sprint
            , Text.caption (Copy.bulkNeedsChoice l)
            ]
        ]


{-| The keys of the default workflow; a project with another workflow answers 422 per issue.
-}
statuses : List ( String, String )
statuses =
    [ ( "backlog", "Backlog" ), ( "todo", "To do" ), ( "in_progress", "In progress" ), ( "review", "In review" ), ( "done", "Done" ) ]
