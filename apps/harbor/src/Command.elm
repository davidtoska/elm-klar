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
    , openedBy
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
import Api.Records exposing (Action, Field, Outcome)
import Api.Supply as Supply
import Copy.Failure
import Copy.Record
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
import Time
import Ui.TypedField as TypedField
import Url.Builder


type alias Editor =
    { action : Action
    , record : String
    , kind : String
    , revision : Int
    , fields : Dict String String
    , selects : Dict String (Select.State String)
    , controls : Dict String TypedField.Control
    , found : Dict String (List { value : String, label : String })
    , dirty : Bool
    , version : Int
    , session : Int
    , submission : Submission.State
    , recovered : Maybe { fields : Dict String String, revision : Int }
    , selectedNode : Maybe String
    , lines : List InvoiceLine
    }


{-| A line of the purchase an invoice is registered on. What is typed for it is in the editor's fields as
`lines.<n>.quantity` and `lines.<n>.price`, the names the server's problems carry.
-}
type alias InvoiceLine =
    { id : String, quantity : Field, price : Field }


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
    , zone : Time.Zone
    }


type Msg
    = OpenAction Action
    | Edit String String
    | Choice String (Select.Msg String)
    | Typed String TypedField.Msg
    | PurchaseFound Int Bool (Result Failure Supply.Purchase)
    | Found String String (Result Failure (List { value : String, label : String }))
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


openedBy : State -> List String
openedBy state =
    case state.editor of
        Just editor ->
            List.map (\page -> page ++ "-" ++ editor.action.id) [ "action", "work", "portal" ]

        Nothing ->
            []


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
                    , controls = controlStates env.zone action fields
                    , found = Dict.empty
                    , dirty = False
                    , version = 0
                    , session = session
                    , submission = Submission.init "command-form"
                    , recovered = Nothing
                    , selectedNode = Nothing
                    , lines = []
                    }
            in
            ( { state | editor = Just editor, sequence = session }
            , Cmd.batch [ Api.get (env.scope (Url.Builder.relative [ "drafts" ] [ Url.Builder.string "record" (draftIdentity editor), Url.Builder.string "action" action.id ])) (D.map2 (\savedFields revision -> { fields = savedFields, revision = revision }) (D.field "fields" (D.dict D.string)) (D.field "revision" D.int)) (DraftFound session), Klar.focus "action-heading" NoOp ]
            , [ Notify Nothing ]
            )

        Edit key value ->
            editField key value state

        Typed key inner ->
            case state.editor |> Maybe.andThen (\editor -> Dict.get key editor.controls |> Maybe.map (Tuple.pair editor)) of
                Nothing ->
                    ( state, Cmd.none, [] )

                Just ( editor, control ) ->
                    let
                        ( next, cmd, wire ) =
                            TypedField.update env.zone inner control

                        withControl =
                            { state | editor = Just { editor | controls = Dict.insert key next editor.controls } }

                        ( edited, _, outs ) =
                            if wire /= (Dict.get key editor.fields |> Maybe.withDefault "") then
                                editField key wire withControl

                            else
                                ( withControl, Cmd.none, [] )
                    in
                    ( edited, Cmd.map (Typed key) cmd, outs )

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

                        purchase =
                            if key == "purchase" && Select.value select /= Select.value previous then
                                Select.value select |> Maybe.map (readPurchase env editor False) |> Maybe.withDefault Cmd.none

                            else
                                Cmd.none

                        search =
                            case lookupKind editor key of
                                Just kind ->
                                    if Select.query select /= Select.query previous then
                                        lookup env key kind (Select.query select)

                                    else
                                        Cmd.none

                                Nothing ->
                                    Cmd.none
                    in
                    ( edited, Cmd.batch [ Cmd.map (Choice key) cmd, search, purchase ], outs )

        PurchaseFound session keep result ->
            case ( state.editor, result ) of
                ( Just editor, Ok purchase ) ->
                    if editor.session == session && (keep || Dict.get "purchase" editor.fields == Just purchase.id) then
                        ( { state | editor = Just (withLines env keep purchase editor) }, Cmd.none, [] )

                    else
                        ( state, Cmd.none, [] )

                ( _, Err failure ) ->
                    ( state, Cmd.none, [ AuthFailure failure ] )

                _ ->
                    ( state, Cmd.none, [] )

        Found key query result ->
            case ( state.editor, result ) of
                ( Just editor, Ok options ) ->
                    if Maybe.map Select.query (Dict.get key editor.selects) == Just query then
                        ( { state | editor = Just { editor | found = Dict.insert key options editor.found } }, Cmd.none, [] )

                    else
                        ( state, Cmd.none, [] )

                ( _, Err failure ) ->
                    ( state, Cmd.none, [ AuthFailure failure ] )

                _ ->
                    ( state, Cmd.none, [] )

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
            finish env session result state

        Reconcile ->
            case state.pending of
                Just pending ->
                    ( state, Api.get (env.scope ("commands/" ++ pending.id)) Api.Records.outcomeDecoder (Reconciled pending.editorSession), [] )

                Nothing ->
                    ( state, Cmd.none, [] )

        Reconciled session result ->
            case result of
                Err failure ->
                    ( state, Cmd.none, [ Notify (Just ( Theme.Warning, Api.message env.locale failure )), AuthFailure failure ] )

                Ok _ ->
                    finish env session result state

        RetryCommand ->
            case state.pending of
                Just pending ->
                    ( { state | uncertain = False }, Api.command pending.id (env.scope pending.path) pending.body Api.Records.outcomeDecoder (CommandReply pending.editorSession), [] )

                Nothing ->
                    ( state, Cmd.none, [] )

        SaveDraft ->
            case state.editor of
                Just editor ->
                    ( { state | sequence = state.sequence + 1 }, Api.change (env.nonce ++ "-draft-" ++ String.fromInt state.sequence) "POST" (env.scope "drafts") (Just <| E.object [ ( "record", E.string (draftIdentity editor) ), ( "action", E.string editor.action.id ), ( "revision", E.int editor.revision ), ( "fields", E.dict identity E.string editor.fields ) ]) (D.field "saved" D.bool) (DraftSaved editor.session editor.version), [] )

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
                                ( { state | editor = Just { editor | dirty = editor.version /= version } }, Cmd.none, [ Dirty (editor.version /= version), Notify (Just ( Theme.Info, Copy.Failure.draftSaved env.locale )) ] )

                            Err failure ->
                                ( state, Cmd.none, [ Notify (Just ( Theme.Danger, Api.message env.locale failure )), AuthFailure failure ] )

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
                            ( { state | editor = Just { editor | fields = saved.fields, revision = saved.revision, selects = selectStates editor.action saved.fields, controls = controlStates env.zone editor.action saved.fields, dirty = True, version = editor.version + 1, recovered = Nothing } }, Dict.get "purchase" saved.fields |> Maybe.map (readPurchase env editor True) |> Maybe.withDefault Cmd.none, [ Dirty True ] )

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


{-| The lines of the chosen purchase, asked for when the form registers an invoice by line.
-}
readPurchase : Env -> Editor -> Bool -> String -> Cmd Msg
readPurchase env editor keep id =
    if id /= "" && List.any (\field -> field.type_ == "invoiceLines") editor.action.fields then
        Api.get (env.scope ("purchases/" ++ id)) Supply.purchaseDecoder (PurchaseFound editor.session keep)

    else
        Cmd.none


{-| What is received and not yet invoiced, at the price of the purchase, as the start of every line;
`keep` leaves what a saved draft holds.
-}
withLines : Env -> Bool -> Supply.Purchase -> Editor -> Editor
withLines env keep purchase editor =
    let
        lineOf index line =
            let
                field name type_ label value =
                    { key = "lines." ++ String.fromInt index ++ "." ++ name, label = label, hint = "", value = value, required = False, multiline = False, options = [], type_ = type_, currency = purchase.currency, lookupKind = "" }

                product =
                    if line.title == "" then
                        line.sku

                    else
                        line.title
            in
            { id = line.id
            , quantity = field "quantity" "quantity" (Copy.Record.invoiceQuantity env.locale product line.received) (String.fromInt (max 0 (line.received - line.invoiced)))
            , price = field "price" "money" (Copy.Record.invoicePrice env.locale product) (String.fromInt line.cost)
            }

        lines =
            List.indexedMap lineOf purchase.lines

        fields =
            List.concatMap (\line -> [ line.quantity, line.price ]) lines
                |> List.map
                    (\field ->
                        ( field
                        , if keep then
                            Dict.get field.key editor.fields |> Maybe.withDefault field.value

                          else
                            field.value
                        )
                    )

        others =
            Dict.filter (\key _ -> not (String.startsWith "lines." key))
    in
    { editor
        | lines = lines
        , fields = List.foldl (\( field, value ) -> Dict.insert field.key value) (others editor.fields) fields
        , controls = List.foldl (\( field, value ) -> TypedField.init env.zone field value |> Maybe.map (Dict.insert field.key) |> Maybe.withDefault identity) (others editor.controls) fields
    }


{-| The fields as the server reads them: the typed lines as one `lines` value.
-}
wireFields : Editor -> Dict String String
wireFields editor =
    if List.isEmpty editor.lines then
        editor.fields

    else
        let
            number key ifEmpty =
                case Dict.get key editor.fields |> Maybe.withDefault "" |> String.trim of
                    "" ->
                        ifEmpty

                    typed ->
                        String.toInt typed |> Maybe.withDefault -1

            line l =
                E.object [ ( "purchaseLine", E.string l.id ), ( "quantity", E.int (number l.quantity.key 0) ), ( "price", E.int (number l.price.key -1) ) ]
        in
        editor.fields
            |> Dict.filter (\key _ -> not (String.startsWith "lines." key))
            |> Dict.insert "lines" (E.encode 0 (E.list line editor.lines))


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


{-| The typed controls of an action's fields, started from their wire values. A field the
server gives options for stays a select.
-}
controlStates : Time.Zone -> Action -> Dict String String -> Dict String TypedField.Control
controlStates zone action fields =
    action.fields
        |> List.filter (\field -> List.isEmpty field.options)
        |> List.filterMap (\field -> TypedField.init zone field (Dict.get field.key fields |> Maybe.withDefault "") |> Maybe.map (Tuple.pair field.key))
        |> Dict.fromList


{-| The record kind a field looks up on the server, if it is a lookup.
-}
lookupKind : Editor -> String -> Maybe String
lookupKind editor key =
    editor.action.fields
        |> List.filter (\field -> field.key == key && field.type_ == "lookup" && field.lookupKind /= "")
        |> List.head
        |> Maybe.map .lookupKind


{-| `P/lookup/{kind}?q=`: up to 25 matches. The answer carries its query, so a late answer
to an older text is dropped (Klar.Select waits for the pause in typing).
-}
lookup : Env -> String -> String -> String -> Cmd Msg
lookup env key kind query =
    Api.get (env.scope (Url.Builder.relative [ "lookup", kind ] [ Url.Builder.string "q" query ]))
        (D.field "items" (D.list (D.map2 (\value label -> { value = value, label = label }) (D.field "id" D.string) (D.field "label" D.string))))
        (Found key query)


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
                    editor.action.fields |> List.filter (\field -> field.required && String.trim (Dict.get field.key editor.fields |> Maybe.withDefault "") == "") |> List.map (\field -> { field = field.key, message = Copy.Failure.required env.locale field.label })

                attempt =
                    Submission.begin
                        (if List.isEmpty problems then
                            Ok (wireFields editor)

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
                    ( { next | pending = Just pending }, Cmd.batch [ Cmd.map SubmissionMsg attempt.cmd, Api.command id (env.scope path) body Api.Records.outcomeDecoder (CommandReply editor.session) ], [ Dirty True ] )

        _ ->
            ( state, Cmd.none, [] )


{-| An answer to the pending command, first or reconciled. An answer for another editor
session is ignored; a success while the person kept typing keeps the editor open.
-}
finish : Env -> Int -> Result Failure Outcome -> State -> ( State, Cmd Msg, List Out )
finish env session result state =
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
                                Api.toSubmission env.locale failure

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
                        , [ Notify (Just ( Theme.Warning, Api.message env.locale failure )), AuthFailure failure ]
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
