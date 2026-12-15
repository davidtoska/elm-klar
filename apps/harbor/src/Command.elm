module Command exposing
    ( Editor
    , Env
    , Msg(..)
    , Out(..)
    , State
    , closeEditor
    , discard
    , init
    , isBusy
    , isDirty
    , isOpen
    , keepFor
    , takeSequence
    , update
    )

{-| The submit lifecycle of a business action: the open editor, the pending command, a
lost acknowledgement (reconcile by id, or retry the same id), a late acknowledgement that
never overwrites newer input, and server drafts.

Main owns the leave guard, the notice, the session and navigation; `update` asks for those
through `Out`.

-}

import Api exposing (Failure)
import Api.Records exposing (Action, Outcome)
import Dict exposing (Dict)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Form.Submission as Submission
import Klar.Locale exposing (Locale)
import Klar.Select as Select
import Klar.Theme as Theme
import Klar.Workflow as Workflow
import Page.Process as Process
import Url.Builder


type alias Editor =
    { action : Action
    , record : String
    , kind : String
    , revision : Int
    , fields : Dict String String
    , selects : Dict String (Select.State String)
    , dirty : Bool
    , version : Int
    , session : Int
    , submission : Submission.State
    , recovered : Maybe { fields : Dict String String, revision : Int }
    , selectedNode : Maybe String
    }


type alias Pending =
    { ticket : Submission.Ticket
    , id : String
    , editorSession : Int
    , version : Int
    , path : String
    , body : E.Value
    , fields : Dict String String
    }


type alias State =
    { editor : Maybe Editor
    , pending : Maybe Pending
    , uncertain : Bool
    , sequence : Int
    }


{-| What the editor needs from Main: the command id prefix, the scoped path, the locale,
and the record the person is on (kind, id and its current revision).
-}
type alias Env =
    { nonce : String
    , scope : String -> String
    , locale : Locale
    , kind : String
    , record : String
    , revision : Int
    }


type Msg
    = OpenAction Action
    | Edit String String
    | Choice String (Select.Msg String)
    | SubmissionMsg Submission.Msg
    | Submit
    | CommandReply Int (Result Failure Outcome)
    | Reconcile
    | RetryCommand
    | Reconciled Int (Result Failure Outcome)
    | SaveDraft
    | DraftSaved Int Int (Result Failure Bool)
    | DraftFound Int (Result Failure { fields : Dict String String, revision : Int })
    | RecoverDraft
    | CloseEditor
    | FocusField String
    | ProcessChanged (Workflow.Definition String)
    | ProcessSelected String
    | ProcessAdded Workflow.Kind
    | NoOp


{-| Requests to Main, handled in order.
-}
type Out
    = Dirty Bool
    | Notify (Maybe ( Theme.Tone, String ))
    | AuthFailure Failure
    | Reload
    | Go String String
    | Close


init : State
init =
    { editor = Nothing, pending = Nothing, uncertain = False, sequence = 0 }


isOpen : State -> Bool
isOpen state =
    state.editor /= Nothing


isBusy : State -> Bool
isBusy state =
    state.pending /= Nothing


isDirty : State -> Bool
isDirty state =
    state.editor |> Maybe.map .dirty |> Maybe.withDefault False


closeEditor : State -> State
closeEditor state =
    { state | editor = Nothing }


{-| Sign-out: the editor and the pending command go.
-}
discard : State -> State
discard state =
    { state | editor = Nothing, pending = Nothing }


{-| After a sign-in: the same person keeps the editor and the pending command.
-}
keepFor : Bool -> State -> State
keepFor same state =
    if same then
        state

    else
        { state | editor = Nothing, pending = Nothing, uncertain = False }


{-| The current sequence number, and the state with it used.
-}
takeSequence : State -> ( Int, State )
takeSequence state =
    ( state.sequence, { state | sequence = state.sequence + 1 } )


update : Env -> Msg -> State -> ( State, Cmd Msg, List Out )
update env msg state =
    case msg of
        OpenAction action ->
            let
                session =
                    state.sequence + 1

                fields =
                    List.map (\field -> ( field.key, field.value )) action.fields |> Dict.fromList

                editor =
                    { action = action
                    , record =
                        if action.id == "create" then
                            "new"

                        else
                            env.record
                    , kind = env.kind
                    , revision =
                        if action.id == "create" then
                            0

                        else
                            env.revision
                    , fields = fields
                    , selects = selectStates action fields
                    , dirty = False
                    , version = 0
                    , session = session
                    , submission = Submission.init "command-form"
                    , recovered = Nothing
                    , selectedNode = Nothing
                    }
            in
            ( { state | editor = Just editor, sequence = session }
            , Cmd.batch [ Api.get (env.scope (Url.Builder.relative [ "drafts" ] [ Url.Builder.string "record" (draftIdentity editor), Url.Builder.string "action" action.id ])) (D.map2 (\savedFields revision -> { fields = savedFields, revision = revision }) (D.field "fields" (D.dict D.string)) (D.field "revision" D.int)) (DraftFound session), Klar.focus "action-heading" NoOp ]
            , [ Notify Nothing ]
            )

        Edit key value ->
            editField key value state

        Choice key inner ->
            case state.editor of
                Nothing ->
                    ( state, Cmd.none, [] )

                Just editor ->
                    let
                        previous =
                            Dict.get key editor.selects |> Maybe.withDefault (Select.init ("field-" ++ key))

                        ( select, cmd ) =
                            Select.update inner previous

                        next =
                            { state | editor = Just { editor | selects = Dict.insert key select editor.selects } }

                        ( edited, _, outs ) =
                            if Select.value select /= Select.value previous then
                                editField key (Select.value select |> Maybe.withDefault "") next

                            else
                                ( next, Cmd.none, [] )
                    in
                    ( edited, Cmd.map (Choice key) cmd, outs )

        SubmissionMsg inner ->
            case state.editor of
                Just editor ->
                    let
                        ( submission, cmd ) =
                            Submission.update inner editor.submission
                    in
                    ( { state | editor = Just { editor | submission = submission } }, Cmd.map SubmissionMsg cmd, [] )

                Nothing ->
                    ( state, Cmd.none, [] )

        Submit ->
            submit env state

        CommandReply session result ->
            finish session result state

        Reconcile ->
            case state.pending of
                Just pending ->
                    ( state, Api.get (env.scope ("commands/" ++ pending.id)) Api.Records.outcomeDecoder (Reconciled pending.editorSession), [] )

                Nothing ->
                    ( state, Cmd.none, [] )

        Reconciled session result ->
            case result of
                Err failure ->
                    ( state, Cmd.none, [ Notify (Just ( Theme.Warning, failure.message )), AuthFailure failure ] )

                Ok _ ->
                    finish session result state

        RetryCommand ->
            case state.pending of
                Just pending ->
                    ( { state | uncertain = False }, Api.post (env.scope pending.path) pending.body Api.Records.outcomeDecoder (CommandReply pending.editorSession), [] )

                Nothing ->
                    ( state, Cmd.none, [] )

        SaveDraft ->
            case state.editor of
                Just editor ->
                    ( state, Api.post (env.scope "drafts") (E.object [ ( "record", E.string (draftIdentity editor) ), ( "action", E.string editor.action.id ), ( "revision", E.int editor.revision ), ( "fields", E.dict identity E.string editor.fields ) ]) (D.field "saved" D.bool) (DraftSaved editor.session editor.version), [] )

                Nothing ->
                    ( state, Cmd.none, [] )

        DraftSaved session version result ->
            case state.editor of
                Just editor ->
                    if editor.session /= session then
                        ( state, Cmd.none, [] )

                    else
                        case result of
                            Ok _ ->
                                ( { state | editor = Just { editor | dirty = editor.version /= version } }, Cmd.none, [ Dirty (editor.version /= version), Notify (Just ( Theme.Info, "Draft saved. The business action has not been submitted." )) ] )

                            Err failure ->
                                ( state, Cmd.none, [ Notify (Just ( Theme.Danger, failure.message )), AuthFailure failure ] )

                Nothing ->
                    ( state, Cmd.none, [] )

        DraftFound session result ->
            ( { state
                | editor =
                    Maybe.map
                        (\editor ->
                            if editor.session == session then
                                { editor
                                    | recovered =
                                        Result.toMaybe result
                                            |> Maybe.andThen
                                                (\fields ->
                                                    if Dict.isEmpty fields.fields then
                                                        Nothing

                                                    else
                                                        Just fields
                                                )
                                }

                            else
                                editor
                        )
                        state.editor
              }
            , Cmd.none
            , []
            )

        RecoverDraft ->
            case state.editor of
                Just editor ->
                    case editor.recovered of
                        Just saved ->
                            ( { state | editor = Just { editor | fields = saved.fields, revision = saved.revision, selects = selectStates editor.action saved.fields, dirty = True, version = editor.version + 1, recovered = Nothing } }, Cmd.none, [ Dirty True ] )

                        Nothing ->
                            ( state, Cmd.none, [] )

                Nothing ->
                    ( state, Cmd.none, [] )

        CloseEditor ->
            ( state, Cmd.none, [ Close ] )

        FocusField key ->
            ( state
            , Klar.focus
                (if String.startsWith "line:" key then
                    "detail-table-0"

                 else
                    "field-" ++ key
                )
                NoOp
            , []
            )

        ProcessSelected id ->
            ( { state | editor = Maybe.map (\editor -> { editor | selectedNode = Just id }) state.editor }, Cmd.none, [] )

        ProcessChanged definition ->
            let
                ( next, _, _ ) =
                    editField "nodes" (Process.encodeNodes definition) state
            in
            editField "edges" (Process.encodeEdges definition) next

        ProcessAdded kind ->
            case state.editor of
                Just editor ->
                    let
                        definition =
                            Process.decode (Dict.get "nodes" editor.fields |> Maybe.withDefault "[]") (Dict.get "edges" editor.fields |> Maybe.withDefault "")

                        node =
                            Workflow.node (env.nonce ++ "-node-" ++ String.fromInt state.sequence) kind (Workflow.kindLabel env.locale kind)

                        nodes =
                            definition.nodes ++ [ node ]

                        edges =
                            definition.edges ++ (List.reverse definition.nodes |> List.head |> Maybe.map (\previous -> [ Workflow.edge previous.id node.id "" ]) |> Maybe.withDefault [])
                    in
                    update env (ProcessChanged { definition | nodes = nodes, edges = edges }) { state | sequence = state.sequence + 1 }

                Nothing ->
                    ( state, Cmd.none, [] )

        NoOp ->
            ( state, Cmd.none, [] )


selectStates : Action -> Dict String String -> Dict String (Select.State String)
selectStates action fields =
    action.fields
        |> List.map
            (\field ->
                ( field.key
                , Select.init ("field-" ++ field.key)
                    |> Select.setValue
                        (Dict.get field.key fields
                            |> Maybe.andThen
                                (\value ->
                                    if value == "" then
                                        Nothing

                                    else
                                        Just value
                                )
                        )
                )
            )
        |> Dict.fromList


draftIdentity : Editor -> String
draftIdentity editor =
    if editor.record == "new" then
        "new:" ++ editor.kind

    else
        editor.record


editField : String -> String -> State -> ( State, Cmd Msg, List Out )
editField key value state =
    ( { state | editor = Maybe.map (\editor -> { editor | fields = Dict.insert key value editor.fields, dirty = True, version = editor.version + 1, submission = Submission.edited key editor.submission }) state.editor }, Cmd.none, [ Dirty True ] )


submit : Env -> State -> ( State, Cmd Msg, List Out )
submit env state =
    case ( state.editor, state.pending ) of
        ( Just editor, Nothing ) ->
            let
                problems =
                    editor.action.fields |> List.filter (\field -> field.required && String.trim (Dict.get field.key editor.fields |> Maybe.withDefault "") == "") |> List.map (\field -> { field = field.key, message = field.label ++ " is required." })

                attempt =
                    Submission.begin
                        (if List.isEmpty problems then
                            Ok editor.fields

                         else
                            Err problems
                        )
                        editor.submission

                next =
                    { state | editor = Just { editor | submission = attempt.state }, sequence = state.sequence + 1 }
            in
            case attempt.request of
                Nothing ->
                    ( next, Cmd.map SubmissionMsg attempt.cmd, [] )

                Just request ->
                    let
                        id =
                            env.nonce ++ "-" ++ String.fromInt next.sequence

                        path =
                            if editor.record == "new" then
                                editor.kind

                            else
                                editor.kind ++ "/" ++ editor.record ++ "/commands"

                        body =
                            E.object [ ( "id", E.string id ), ( "action", E.string editor.action.id ), ( "revision", E.int editor.revision ), ( "fields", E.dict identity E.string request.values ) ]

                        pending =
                            { ticket = request.ticket, id = id, editorSession = editor.session, version = editor.version, path = path, body = body, fields = request.values }
                    in
                    ( { next | pending = Just pending }, Cmd.batch [ Cmd.map SubmissionMsg attempt.cmd, Api.post (env.scope path) body Api.Records.outcomeDecoder (CommandReply editor.session) ], [ Dirty True ] )

        _ ->
            ( state, Cmd.none, [] )


{-| An answer to the pending command, first or reconciled. An answer for another editor
session is ignored; a success while the person kept typing keeps the editor open.
-}
finish : Int -> Result Failure Outcome -> State -> ( State, Cmd Msg, List Out )
finish session result state =
    case state.pending of
        Nothing ->
            ( state, Cmd.none, [] )

        Just pending ->
            if session /= pending.editorSession then
                ( state, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        let
                            uncertain =
                                failure.status == 0 || failure.status >= 500 || failure.status == 401

                            submissionError =
                                if Dict.isEmpty failure.fields then
                                    Submission.Failed (Api.failureProblem failure)

                                else
                                    Submission.Rejected (Dict.toList failure.fields |> List.map (\( field, message ) -> { field = field, message = message }))

                            ( editor, cmd ) =
                                case state.editor of
                                    Just current ->
                                        if current.session == session then
                                            Submission.finish pending.ticket (Err submissionError) current.submission |> Tuple.mapBoth (\submission -> Just { current | submission = submission }) (Cmd.map SubmissionMsg)

                                        else
                                            ( state.editor, Cmd.none )

                                    Nothing ->
                                        ( Nothing, Cmd.none )
                        in
                        ( { state
                            | editor = editor
                            , uncertain = uncertain
                            , pending =
                                if uncertain then
                                    state.pending

                                else
                                    Nothing
                          }
                        , cmd
                        , [ Notify (Just ( Theme.Warning, failure.message )), AuthFailure failure ]
                        )

                    Ok outcome ->
                        let
                            ( editor, cmd, clean ) =
                                case state.editor of
                                    Just current ->
                                        if current.session == session then
                                            let
                                                ( submission, submissionCmd ) =
                                                    Submission.finish pending.ticket (Ok outcome.message) current.submission

                                                unchanged =
                                                    current.version == pending.version
                                            in
                                            ( Just
                                                { current
                                                    | submission = submission
                                                    , dirty = not unchanged
                                                    , revision =
                                                        if outcome.record == current.record then
                                                            outcome.revision

                                                        else
                                                            current.revision
                                                }
                                            , Cmd.map SubmissionMsg submissionCmd
                                            , unchanged
                                            )

                                        else
                                            ( state.editor, Cmd.none, False )

                                    Nothing ->
                                        ( Nothing, Cmd.none, False )

                            dirty =
                                editor |> Maybe.map .dirty |> Maybe.withDefault False

                            next =
                                { state | editor = editor, pending = Nothing, uncertain = False }
                        in
                        if clean then
                            ( { next | editor = Nothing }, cmd, [ Dirty dirty, Notify (Just ( Theme.Success, outcome.message )), Reload, Go outcome.kind outcome.record ] )

                        else
                            ( next, cmd, [ Dirty dirty, Notify (Just ( Theme.Success, outcome.message )), Reload ] )
