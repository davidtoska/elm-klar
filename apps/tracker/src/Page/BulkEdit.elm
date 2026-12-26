module Page.BulkEdit exposing
    ( Applied
    , Event(..)
    , Model
    , Msg
    , Opening
    , init
    , open
    , overlay
    , update
    )

{-| Bulk edit of the issues a list has selected: the ticked rows, or "all N matching" the filters.
One dialog in two steps: choose the fields, then a preview that writes nothing says how many issues
change and which cannot and why; only then does Apply write (`POST /api/issues/bulk`). What the
selection allows is limited: a status is one project's, so for issues of several projects the
field offers the category moves and says why.
-}

import Api exposing (Failure)
import Api.Bulk as Bulk
import Context exposing (Context)
import Copy
import Copy.Bulk as Text
import Copy.Failure
import Dict exposing (Dict)
import Html
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Text as Text_
import Klar.TextInput as TextInput
import Klar.Theme as Theme


{-| What the page tells Main's list about the change that was written.
-}
type alias Applied =
    { operation : Int, changed : Int, skipped : Int, deleted : Bool }


type Event
    = Done Applied
    | Expired


{-| What the dialog opens on: the target, how many issues it names, whether it is "all matching",
and the one project the issues come from, when they come from one (its id and key).
-}
type alias Opening =
    { target : Bulk.Target
    , count : Int
    , allMatching : Bool
    , single : Maybe ( Int, String )
    , field : String
    }


type Stage
    = Choose
    | Checking
    | Review Bulk.Answer
    | Writing


type alias Project =
    { statuses : List Api.Status, sprints : List Api.Sprint }


type alias Model =
    { dialog : Modal.State
    , target : Bulk.Target
    , count : Int
    , allMatching : Bool
    , single : Maybe ( Int, String )
    , stage : Stage
    , status : Select.State String
    , priority : Select.State String
    , assignee : Select.State Int
    , sprint : Select.State String
    , addLabels : String
    , removeLabels : String
    , deleting : Bool
    , users : Remote (List Api.User)
    , projects : Dict String Project
    , problem : List String
    , keys : Api.KeyBook
    }


type Msg
    = DialogMsg Modal.Msg
    | StatusMsg (Select.Msg String)
    | PriorityMsg (Select.Msg String)
    | AssigneeMsg (Select.Msg Int)
    | SprintMsg (Select.Msg String)
    | AddLabelsInput String
    | RemoveLabelsInput String
    | UsersReply (Result Failure (List Api.User))
    | DetailReply String (Result Failure Api.ProjectDetail)
    | SprintsReply String (Result Failure (Api.Page Api.Sprint))
    | Preview
    | Previewed (Result Failure Bulk.Answer)
    | Back
    | Apply
    | DeleteNow
    | Applied_ (Result Failure Bulk.Answer)
    | Cancel


init : String -> Model
init prefix =
    { dialog = Modal.init "bulk-edit-dialog" |> Modal.setInitialFocus [ "bulk-status" ]
    , target = Bulk.Ids []
    , count = 0
    , allMatching = False
    , single = Nothing
    , stage = Choose
    , status = Select.init "bulk-status"
    , priority = Select.init "bulk-priority"
    , assignee = Select.init "bulk-assignee"
    , sprint = Select.init "bulk-sprint"
    , addLabels = ""
    , removeLabels = ""
    , deleting = False
    , users = Remote.NotAsked
    , projects = Dict.empty
    , problem = []
    , keys = Api.newKeyBook prefix
    }


{-| Open the dialog; the people load on the first opening and a project's statuses and sprints the first
time it is the one the issues come from.
-}
open : String -> Opening -> Model -> ( Model, Cmd Msg )
open opener opening model =
    let
        ( dialog, cmd ) =
            Modal.open opener (Modal.setInitialFocus [ focusOf opening.field ] model.dialog)

        loads =
            [ if Remote.isLoaded model.users then
                Cmd.none

              else
                Api.get "users" Api.usersDecoder UsersReply
            , case opening.single of
                Just ( id, key ) ->
                    if Dict.member key model.projects then
                        Cmd.none

                    else
                        Cmd.batch
                            [ Api.get ("projects/" ++ String.fromInt id) Api.projectDetailDecoder (DetailReply key)
                            , Api.get ("sprints?project=" ++ key ++ "&state=planned,active&pageSize=100") Api.sprintPageDecoder (SprintsReply key)
                            ]

                Nothing ->
                    Cmd.none
            ]

        fresh =
            init ""
    in
    ( { model
        | dialog = dialog
        , target = opening.target
        , count = opening.count
        , allMatching = opening.allMatching
        , single = opening.single
        , stage = Choose
        , problem = []
        , status = fresh.status
        , priority = fresh.priority
        , assignee = fresh.assignee
        , sprint = fresh.sprint
        , addLabels = ""
        , removeLabels = ""
        , deleting = opening.field == "delete"
        , users = Remote.refresh model.users
      }
    , Cmd.batch (Cmd.map DialogMsg cmd :: loads)
    )


{-| The control the dialog opens on: the field of the key, and for a delete the Cancel button.
-}
focusOf : String -> String
focusOf field =
    case field of
        "delete" ->
            "bulk-cancel"

        "labels" ->
            "bulk-labels"

        _ ->
            "bulk-" ++ field


{-| Label names from a text of names separated by commas.
-}
namesOf : String -> List String
namesOf text =
    String.split "," text |> List.map String.trim |> List.filter (not << String.isEmpty)


{-| The fields the person chose, as the server's `set`. A delete stands alone.
-}
setOf : Model -> List ( String, E.Value )
setOf model =
    if model.deleting then
        [ ( "delete", E.bool True ) ]

    else
        fieldsOf model


fieldsOf : Model -> List ( String, E.Value )
fieldsOf model =
    List.filterMap identity
        [ Select.value model.status
            |> Maybe.map
                (\v ->
                    if String.startsWith "category:" v then
                        ( "category", E.string (String.dropLeft 9 v) )

                    else
                        ( "status", E.string v )
                )
        , Maybe.map (\v -> ( "priority", E.string v )) (Select.value model.priority)
        , Maybe.map (\v -> ( "assigneeId", E.int v )) (Select.value model.assignee)
        , Select.value model.sprint
            |> Maybe.map
                (\v ->
                    case String.toInt (String.dropLeft 3 v) of
                        Just id ->
                            if String.startsWith "id:" v then
                                ( "sprintId", E.int id )

                            else
                                ( "sprint", E.string v )

                        Nothing ->
                            ( "sprint", E.string v )
                )
        , labelsSet "addLabels" model.addLabels
        , labelsSet "removeLabels" model.removeLabels
        ]


labelsSet : String -> String -> Maybe ( String, E.Value )
labelsSet name text =
    case namesOf text of
        [] ->
            Nothing

        names ->
            Just ( name, E.list E.string names )


{-| A change of a field sends the person back to choosing: a preview of other fields is stale.
-}
chosen : Model -> Model
chosen model =
    case model.stage of
        Review _ ->
            { model | stage = Choose }

        _ ->
            model


update : Locale -> Msg -> Model -> ( Model, Cmd Msg, Maybe Event )
update l msg model =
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
            ( chosen { model | status = select }, Cmd.map StatusMsg cmd, Nothing )

        PriorityMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.priority
            in
            ( chosen { model | priority = select }, Cmd.map PriorityMsg cmd, Nothing )

        AssigneeMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.assignee
            in
            ( chosen { model | assignee = select }, Cmd.map AssigneeMsg cmd, Nothing )

        SprintMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.sprint
            in
            ( chosen { model | sprint = select }, Cmd.map SprintMsg cmd, Nothing )

        AddLabelsInput text ->
            ( chosen { model | addLabels = text }, Cmd.none, Nothing )

        RemoveLabelsInput text ->
            ( chosen { model | removeLabels = text }, Cmd.none, Nothing )

        DeleteNow ->
            if model.deleting && model.stage == Choose then
                let
                    set =
                        setOf model

                    ( key, keys ) =
                        Api.keyFor (Bulk.body model.target set False) model.keys
                in
                ( { model | stage = Writing, keys = keys }, Bulk.apply key model.target set Applied_, Nothing )

            else
                ( model, Cmd.none, Nothing )

        UsersReply result ->
            ( { model | users = Remote.settle model.users (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

        DetailReply key result ->
            case result of
                Ok detail ->
                    ( withProject key (\p -> { p | statuses = detail.workflow }) model, Cmd.none, Nothing )

                Err _ ->
                    ( model, Cmd.none, Nothing )

        SprintsReply key result ->
            case result of
                Ok page ->
                    ( withProject key (\p -> { p | sprints = page.items }) model, Cmd.none, Nothing )

                Err _ ->
                    ( model, Cmd.none, Nothing )

        Cancel ->
            if model.stage == Checking || model.stage == Writing then
                ( model, Cmd.none, Nothing )

            else
                let
                    ( dialog, cmd ) =
                        Modal.close model.dialog
                in
                ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Nothing )

        Back ->
            ( { model | stage = Choose, problem = [] }, Cmd.none, Nothing )

        Preview ->
            if List.isEmpty (setOf model) || model.stage == Checking then
                ( model, Cmd.none, Nothing )

            else
                ( { model | stage = Checking, problem = [] }, Bulk.preview model.target (setOf model) Previewed, Nothing )

        Previewed (Ok answer) ->
            ( { model | stage = Review answer }, Cmd.none, Nothing )

        Previewed (Err failure) ->
            failed l failure { model | stage = Choose }

        Apply ->
            case model.stage of
                Review answer ->
                    if answer.willChange == 0 then
                        ( model, Cmd.none, Nothing )

                    else
                        let
                            set =
                                setOf model

                            ( key, keys ) =
                                Api.keyFor (Bulk.body model.target set False) model.keys
                        in
                        ( { model | stage = Writing, keys = keys }, Bulk.apply key model.target set Applied_, Nothing )

                _ ->
                    ( model, Cmd.none, Nothing )

        Applied_ (Ok answer) ->
            let
                ( dialog, cmd ) =
                    Modal.close model.dialog
            in
            ( { model | dialog = dialog, stage = Choose, keys = Api.keyDone model.keys }
            , Cmd.map DialogMsg cmd
            , Just (Done { operation = answer.operationId, changed = answer.willChange, skipped = List.sum (List.map .count answer.skipped), deleted = model.deleting })
            )

        Applied_ (Err failure) ->
            failed l failure { model | stage = Choose }


failed : Locale -> Failure -> Model -> ( Model, Cmd Msg, Maybe Event )
failed l failure model =
    ( { model | problem = Copy.Failure.message l failure :: List.take 8 failure.details }
    , Cmd.none
    , if failure.status == 401 then
        Just Expired

      else
        Nothing
    )


withProject : String -> (Project -> Project) -> Model -> Model
withProject key change model =
    { model | projects = Dict.insert key (change (Dict.get key model.projects |> Maybe.withDefault { statuses = [], sprints = [] })) model.projects }



-- VIEW


overlay : Context -> Model -> Overlay Msg
overlay { settings } model =
    let
        l =
            Settings.locale settings

        busy =
            model.stage == Checking || model.stage == Writing

        nothingChosen =
            List.isEmpty (setOf model)

        footer =
            if model.deleting then
                [ Button.view [ Button.id "bulk-cancel", Button.onClick Cancel, Button.disabled busy, Button.settings settings ] (Copy.cancel l)
                , Button.view
                    [ Button.id "bulk-delete-confirm"
                    , Button.danger
                    , Button.onClick DeleteNow
                    , Button.loading (model.stage == Writing)
                    , Button.settings settings
                    ]
                    (Text.deleteConfirm l)
                ]

            else
                stageFooter

        stageFooter =
            case model.stage of
                Review answer ->
                    [ Button.view [ Button.id "bulk-back", Button.onClick Back, Button.settings settings ] (Text.back l)
                    , Button.view
                        [ Button.id "bulk-apply"
                        , Button.primary
                        , Button.onClick Apply
                        , Button.disabled (answer.willChange == 0)
                        , Button.settings settings
                        ]
                        (Copy.apply l)
                    ]

                Writing ->
                    [ Button.view [ Button.id "bulk-apply", Button.primary, Button.loading True, Button.settings settings ] (Copy.apply l) ]

                _ ->
                    [ Button.view [ Button.id "bulk-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.cancel l)
                    , Button.view
                        [ Button.id "bulk-preview"
                        , Button.primary
                        , Button.onClick Preview
                        , Button.loading (model.stage == Checking)
                        , Button.disabled nothingChosen
                        , Button.settings settings
                        ]
                        (Text.preview l)
                    ]
    in
    Modal.view DialogMsg
        [ Modal.subtitle
            (if model.deleting then
                Text.deleteWarning l

             else
                Text.hint l
            )
        , Modal.footer footer
        , Modal.settings settings
        ]
        model.dialog
        (if model.deleting then
            Text.deleteTitle l model.allMatching model.count

         else
            Text.title l model.allMatching model.count
        )
        [ Layout.stack [ Layout.gap 4 ]
            ((if List.isEmpty model.problem then
                Html.text ""

              else
                Alert.view [ Alert.tone Theme.Danger, Alert.polite, Alert.id "bulk-problem", Alert.settings settings ] (String.join " " model.problem)
             )
                :: (case model.stage of
                        Review answer ->
                            [ reviewView l settings answer ]

                        Writing ->
                            [ Text_.caption (Text.previewing l) ]

                        _ ->
                            if model.deleting then
                                []

                            else
                                fieldViews l settings busy model
                   )
            )
        ]


reviewView : Locale -> Settings.Settings -> Bulk.Answer -> Html.Html Msg
reviewView l settings answer =
    let
        skipped =
            List.sum (List.map .count answer.skipped)
    in
    Layout.stack [ Layout.gap 3 ]
        (Alert.view
            [ Alert.tone
                (if answer.willChange == 0 then
                    Theme.Warning

                 else
                    Theme.Info
                )
            , Alert.id "bulk-preview-line"
            , Alert.settings settings
            ]
            (Text.previewLine l answer.willChange answer.unchanged skipped)
            :: List.map
                (\s ->
                    Text_.caption (Text.reasonText l s.reason ++ ": " ++ Text.sampleKeys l s.sampleKeys s.count)
                )
                answer.skipped
        )


fieldViews : Locale -> Settings.Settings -> Bool -> Model -> List (Html.Html Msg)
fieldViews l settings busy model =
    let
        users =
            Remote.toMaybe model.users |> Maybe.withDefault []

        project =
            model.single |> Maybe.andThen (\( _, key ) -> Dict.get key model.projects)

        statusField =
            case project of
                Just p ->
                    ( Copy.status l, List.map (\s -> Select.option s.key s.name) p.statuses, [] )

                Nothing ->
                    ( Text.categoryLabel l
                    , [ Select.option "category:start" (Text.categoryStart l), Select.option "category:done" (Text.categoryDone l) ]
                    , [ Text_.caption (Text.mixedStatusWhy l) ]
                    )

        ( statusLabel, statusOptions, statusNote ) =
            statusField

        sprintOptions =
            [ Select.option "active" (Text.sprintActive l), Select.option "next" (Text.sprintNext l), Select.option "none" (Text.sprintNone l) ]
                ++ (case project of
                        Just p ->
                            List.map (\s -> Select.option ("id:" ++ String.fromInt s.id) s.name) p.sprints

                        Nothing ->
                            []
                   )
    in
    [ Select.view StatusMsg
        [ Select.label statusLabel
        , Select.options statusOptions
        , Select.clearable
        , Select.placeholder (Copy.keepAsIs l)
        , Select.settings settings
        ]
        model.status
    , Layout.stack [ Layout.gap 1 ] statusNote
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
        , Select.options sprintOptions
        , Select.clearable
        , Select.placeholder (Copy.keepAsIs l)
        , Select.settings settings
        ]
        model.sprint
    , TextInput.view
        [ TextInput.id "bulk-labels"
        , TextInput.label (Text.addLabels l)
        , TextInput.hint (Text.labelsHint l)
        , TextInput.value model.addLabels
        , TextInput.onInput AddLabelsInput
        , TextInput.onEnter Preview
        , TextInput.settings settings
        ]
    , TextInput.view
        [ TextInput.id "bulk-remove-labels"
        , TextInput.label (Text.removeLabels l)
        , TextInput.value model.removeLabels
        , TextInput.onInput RemoveLabelsInput
        , TextInput.onEnter Preview
        , TextInput.settings settings
        ]
    , Text_.caption
        (if busy then
            Text.previewing l

         else
            Text.noPreview l
        )
    ]
