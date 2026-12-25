module Page.Ticket.Composer exposing (Msg(..), Out(..), Review, State, afterFailure, draftTimer, hasText, init, insertReply, isInUse, load, open, subscriptions, update, view)

{-| The reply box of a ticket: public reply or internal note, a Markdown editor, the macro
picker with the server's preview, a split "Send" button with the status to set after
sending, and the draft kept on the server.

The draft is saved 2 s after typing stops (`PUT /api/tickets/{id}/draft`) and shown as
"Draft saved 10:42"; it comes back with the ticket on the next visit, also after a
reload, and the server deletes it when the reply is sent. A send is one write: the
button is busy while it is on its way and the idempotency key is kept until the server
has answered, so a second press or a retry stores one message.

Text is never lost with the box: another ticket opened before the 2 s have gone saves the
draft at once, and so does a send that was refused. `Ctrl+Enter` is the editor's own key, so
only the box that has the focus can send.

-}

import Api
import Api.Tickets as Api
import Attach
import Browser.Dom as Dom
import Context exposing (Context)
import Copy
import Copy.Attach
import Copy.Conversation as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Menu as Menu
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.SplitButton as SplitButton
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Ticket.ArticlePicker as ArticlePicker
import Page.Ticket.Draft as Draft
import Page.Ticket.MacroNote as MacroNote
import Page.Ticket.Outgoing as Outgoing exposing (Send(..), Written)
import Page.Ticket.Review as Review
import Process
import Task


type alias State =
    { ticketId : Int
    , loaded : Bool
    , editor : MarkdownEditor.State
    , internal : Bool
    , split : SplitButton.State
    , macroMenu : Menu.State
    , articles : ArticlePicker.State
    , macro : Maybe ( String, Api.MacroPreview )
    , key : Maybe String
    , pending : Bool
    , error : Maybe String
    , draft : Draft.State
    , draftSeq : Int
    , writes : Int
    , lastMessageId : Int
    , sending : Send
    , review : Maybe Review
    , solveAnyway : Bool
    , files : Attach.State
    }


{-| A reply that met new activity (409): what the others wrote, and which button sent it.
-}
type alias Review =
    { activity : Api.NewActivity, send : Send }


type Msg
    = EditorMsg MarkdownEditor.Msg
    | SetInternal Bool
    | SplitMsg SplitButton.Msg
    | MacroMenuMsg Menu.Msg
    | PickMacro Int String
    | GotPreview String (Result Api.Failure Api.MacroPreview)
    | ClearMacro
    | SendReply Send
    | Sent Written (Result Api.Failure Api.Detail)
    | DraftDue Int
    | DraftKept Int (Result Api.Failure (Maybe Api.Draft))
    | Blur
    | Blurred
    | OpenMacros
    | ArticlesMsg ArticlePicker.Msg
    | FilesMsg Attach.Msg
    | OpenFiles
    | ReviewActivity
    | SendAnyway


{-| What the page does after an update: nothing, the session ended, or the reply was
stored and this is the ticket as it is now.
-}
type Out
    = Stay
    | Expired
    | Posted Api.Detail
    | Refetch


editorId : String
editorId =
    "reply-body"


init : Int -> State
init ticketId =
    { ticketId = ticketId
    , loaded = False
    , editor = MarkdownEditor.init editorId
    , internal = False
    , split = SplitButton.init "send-reply"
    , macroMenu = Menu.init "macro-menu"
    , articles = ArticlePicker.init
    , macro = Nothing
    , key = Nothing
    , pending = False
    , error = Nothing
    , draft = Draft.NoDraft
    , draftSeq = 0
    , writes = 0
    , lastMessageId = 0
    , sending = Default
    , review = Nothing
    , solveAnyway = False
    , files = Attach.init ("t" ++ String.fromInt ticketId) (Just ticketId)
    }


{-| Another ticket is opened: its box starts empty, and text of the ticket that is left and has
not reached the server yet is saved now. The counters go on, so that no idempotency key is
used twice and no answer meant for the old box is taken for the new one's.
-}
open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        fresh =
            init id

        ( keyed, cmd ) =
            if not state.pending && (state.draft == Draft.Unsaved || state.draft == Draft.DraftFailed) then
                saveDraft context state.draftSeq (written state) state

            else
                ( state, Cmd.none )
    in
    ( { fresh | writes = keyed.writes, draftSeq = state.draftSeq + 1, files = Attach.after state.files fresh.files }, cmd )


written : State -> Written
written state =
    { ticketId = state.ticketId, body = MarkdownEditor.value state.editor, internal = state.internal }


saveDraft : Context -> Int -> Written -> State -> ( State, Cmd Msg )
saveDraft context seq text state =
    let
        ( key, keyed ) =
            freshKey context state
    in
    ( keyed
    , Api.write (Context.locale context)
        "PUT"
        key
        ("/api/tickets/" ++ String.fromInt text.ticketId ++ "/draft")
        (Outgoing.draft text)
        Api.draftSaved
        (DraftKept seq)
    )


{-| Whether something is typed: the page tells colleagues "replying" then.
-}
hasText : State -> Bool
hasText state =
    String.trim (MarkdownEditor.value state.editor) /= ""


{-| The box holds a text, or was opened to write one: it stays whatever happens to the ticket.
-}
isInUse : State -> Bool
isInUse state =
    hasText state || Draft.waits state.draft


{-| The ticket arrived: the first time, take my draft from it. Later answers (after a
status change) leave what is being written alone.
-}
load : Api.Detail -> State -> State
load detail state0 =
    let
        seen =
            { state0 | lastMessageId = List.map .id detail.messages |> List.maximum |> Maybe.withDefault 0 }

        id =
            detail.ticket.id

        state =
            { seen | files = Attach.init ("t" ++ String.fromInt id) (Just id) |> Attach.after seen.files |> Attach.load detail.unsent }
    in
    if seen.loaded && seen.ticketId == id then
        seen

    else
        case detail.draft of
            Just draft ->
                { state
                    | ticketId = detail.ticket.id
                    , loaded = True
                    , editor = MarkdownEditor.setValue draft.body state.editor
                    , internal = draft.internal
                    , draft = Draft.Saved draft.updatedAt
                }

            Nothing ->
                { state | ticketId = detail.ticket.id, loaded = True }


{-| The `m` key: open the macro picker.
-}
openMacros : State -> ( State, Cmd Msg )
openMacros state =
    let
        ( menu, cmd ) =
            Menu.open state.macroMenu
    in
    ( { state | macroMenu = menu }, Cmd.map MacroMenuMsg cmd )


path : State -> String -> String
path state rest =
    "/api/tickets/" ++ String.fromInt state.ticketId ++ rest


freshKey : Context -> State -> ( String, State )
freshKey context state =
    ( context.keySeed ++ "-c" ++ String.fromInt state.ticketId ++ "-" ++ String.fromInt (state.writes + 1), { state | writes = state.writes + 1 } )


{-| The text changed: the draft is saved when nothing more is typed for 2 s.
-}
changed : State -> ( State, Cmd Msg )
changed state =
    let
        seq =
            state.draftSeq + 1
    in
    ( { state | draftSeq = seq, draft = Draft.Unsaved, key = Nothing, error = Nothing }, draftTimer seq )


draftTimer : Int -> Cmd Msg
draftTimer seq =
    Process.sleep 2000 |> Task.perform (\_ -> DraftDue seq)


{-| A text drafted by the assistant, as a public reply: the box's text, or a paragraph after it.
-}
insertReply : String -> State -> ( State, Cmd Msg )
insertReply text state =
    insertText text { state | internal = False }


insertText : String -> State -> ( State, Cmd Msg )
insertText text state =
    let
        ( editor, cmd ) =
            if String.trim (MarkdownEditor.value state.editor) == "" then
                ( MarkdownEditor.setValue text state.editor, MarkdownEditor.focus state.editor )

            else
                MarkdownEditor.insert ("\n\n" ++ text) state.editor

        ( next, timer ) =
            changed { state | editor = editor }
    in
    ( next, Cmd.batch [ Cmd.map EditorMsg cmd, timer ] )


update : Context -> Msg -> State -> ( State, Cmd Msg, Out )
update context msg state =
    let
        l =
            Context.locale context

        stay next =
            ( next, Cmd.none, Stay )

        expiredOr error next =
            if Api.expired error then
                ( next, Cmd.none, Expired )

            else
                stay next
    in
    case msg of
        EditorMsg inner ->
            let
                ( editor, cmd ) =
                    MarkdownEditor.update inner state.editor

                next =
                    { state | editor = editor }
            in
            if MarkdownEditor.value editor /= MarkdownEditor.value state.editor then
                let
                    ( saving, timer ) =
                        changed next
                in
                ( saving, Cmd.batch [ Cmd.map EditorMsg cmd, timer ], Stay )

            else
                ( next, Cmd.map EditorMsg cmd, Stay )

        SetInternal value ->
            let
                ( next, timer ) =
                    changed { state | internal = value }
            in
            ( next, timer, Stay )

        SplitMsg inner ->
            let
                ( split, cmd ) =
                    SplitButton.update inner state.split
            in
            ( { state | split = split }, Cmd.map SplitMsg cmd, Stay )

        MacroMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner state.macroMenu
            in
            ( { state | macroMenu = menu }, Cmd.map MacroMenuMsg cmd, Stay )

        PickMacro id name ->
            let
                ( key, keyed ) =
                    freshKey context state
            in
            ( keyed
            , Api.write l "POST" key (path state ("/macros/" ++ String.fromInt id)) (E.object [ ( "preview", E.bool True ) ]) Api.macroPreview (GotPreview name)
            , Stay
            )

        GotPreview name (Ok preview) ->
            let
                ( next, cmd ) =
                    insertText preview.body { state | internal = preview.internal, macro = Just ( name, preview ) }
            in
            ( next, cmd, Stay )

        GotPreview _ (Err error) ->
            expiredOr error { state | error = Just error.message }

        ClearMacro ->
            stay { state | macro = Nothing, key = Nothing }

        SendReply choice ->
            submit context False choice state

        SendAnyway ->
            case state.review of
                Just review ->
                    submit context True review.send { state | review = Nothing, key = Nothing }

                Nothing ->
                    stay state

        ReviewActivity ->
            case state.review of
                Just review ->
                    ( { state | review = Nothing, key = Nothing, lastMessageId = review.activity.lastMessageId }
                    , Cmd.map EditorMsg (MarkdownEditor.focus state.editor)
                    , Refetch
                    )

                Nothing ->
                    stay state

        Sent sent (Ok detail) ->
            if sent.ticketId /= state.ticketId then
                stay state

            else
                ( { state
                    | editor = MarkdownEditor.setValue "" state.editor
                    , pending = False
                    , key = Nothing
                    , macro = Nothing
                    , review = Nothing
                    , error = Nothing
                    , draft = Draft.NoDraft
                    , draftSeq = state.draftSeq + 1
                    , files = Attach.clear state.files
                  }
                , Cmd.none
                , Posted detail
                )

        Sent sent (Err error) ->
            if Api.expired error then
                expiredOr error (afterFailure error state)

            else if sent.ticketId /= state.ticketId then
                -- Refused after another ticket was opened: the text waits there as a draft.
                saveDraft context -1 sent state |> (\( next, cmd ) -> ( next, cmd, Stay ))

            else
                -- The key stays: sending the same text again is the same write. A refused
                -- status says why on its field ("choose a contact reason first").
                let
                    failed =
                        afterFailure error state
                in
                ( failed
                , Cmd.batch
                    [ -- The send stopped the timer of the draft.
                      draftTimer failed.draftSeq
                    , if failed.review == Nothing then
                        Cmd.none

                      else
                        Task.attempt (\_ -> Blurred) (Dom.focus "review-activity")
                    ]
                , Stay
                )

        DraftDue seq ->
            if seq /= state.draftSeq || state.pending then
                stay state

            else
                saveDraft context seq (written state) state |> (\( next, cmd ) -> ( { next | draft = Draft.Saving }, cmd, Stay ))

        DraftKept seq result ->
            if seq /= state.draftSeq then
                stay state

            else
                case result of
                    Ok (Just draft) ->
                        stay { state | draft = Draft.Saved draft.updatedAt }

                    Ok Nothing ->
                        stay { state | draft = Draft.NoDraft }

                    Err error ->
                        expiredOr error { state | draft = Draft.DraftFailed }

        Blur ->
            ( state, Task.attempt (\_ -> Blurred) (Dom.blur editorId), Stay )

        Blurred ->
            stay state

        OpenMacros ->
            let
                ( next, cmd ) =
                    openMacros state
            in
            ( next, cmd, Stay )

        FilesMsg inner ->
            let
                ( files, cmd, ended ) =
                    Attach.update l context.keySeed inner state.files
            in
            ( { state | files = files, key = Nothing, error = Nothing }
            , Cmd.map FilesMsg cmd
            , if ended then
                Expired

              else
                Stay
            )

        OpenFiles ->
            let
                ( files, cmd ) =
                    Attach.show state.files
            in
            ( { state | files = files }, Cmd.map FilesMsg cmd, Stay )

        ArticlesMsg inner ->
            let
                answer =
                    ArticlePicker.update context inner state.articles

                next =
                    { state | articles = answer.state }

                cmd =
                    Cmd.map ArticlesMsg answer.cmd
            in
            case answer.insert of
                Just text ->
                    let
                        ( editor, insert ) =
                            MarkdownEditor.insert text state.editor

                        ( saving, timer ) =
                            changed { next | editor = editor }
                    in
                    ( saving, Cmd.batch [ cmd, Cmd.map EditorMsg insert, timer ], Stay )

                Nothing ->
                    ( next
                    , cmd
                    , if answer.expired then
                        Expired

                      else
                        Stay
                    )


{-| A send that failed: the text stays, the button is free again, and the server's reason
is shown under the editor (the field's message when there is one: a body that is too
long, or a status the ticket may not take, such as solving without a contact reason).
-}
afterFailure : Api.Failure -> State -> State
afterFailure error state =
    case Api.newActivityOf error of
        Just activity ->
            -- The server stored nothing and keeps the refusal under the key: the next send
            -- (after Review, or Send anyway) is a new write with a new key.
            { state | pending = False, key = Nothing, error = Nothing, review = Just { activity = activity, send = state.sending } }

        Nothing ->
            { state
                | pending = False
                , solveAnyway = error.code == "problemUnsolved"
                , key =
                    if error.code == "problemUnsolved" then
                        Nothing

                    else
                        state.key
                , error = Just (List.filterMap (\field -> Dict.get field error.fields) [ "body", "articleIds", "attachmentIds", "status", "topic" ] |> List.head |> Maybe.withDefault error.message)
            }


{-| Send the reply; with `force` also when others wrote since, under a new key.
-}
submit : Context -> Bool -> Send -> State -> ( State, Cmd Msg, Out )
submit context force choice state =
    let
        l =
            Context.locale context

        body =
            MarkdownEditor.value state.editor
    in
    if state.pending then
        ( state, Cmd.none, Stay )

    else if String.trim body == "" then
        ( { state | error = Just (Copy.replyEmpty l) }, Cmd.none, Stay )

    else if Attach.blocker l state.files /= Nothing then
        ( { state | error = Attach.blocker l state.files }, Cmd.none, Stay )

    else
        let
            ( key, keyed ) =
                case ( state.key, force ) of
                    ( Just existing, False ) ->
                        ( existing, state )

                    _ ->
                        freshKey context state
        in
        ( { keyed | pending = True, key = Just key, sending = choice, error = Nothing, draftSeq = keyed.draftSeq + 1 }
        , Api.write l
            "POST"
            key
            (path state "/messages")
            (Outgoing.reply
                { send = choice
                , force = force
                , lastMessageId = state.lastMessageId
                , solveAnyway = state.solveAnyway
                , macroId = Maybe.map (Tuple.second >> .macroId) state.macro
                , attachments = Attach.ids state.files
                }
                (written state)
            )
            Api.detail
            (Sent (written state))
        , Stay
        )


{-| The bytes sent of the files on their way.
-}
subscriptions : State -> Sub Msg
subscriptions state =
    Sub.map FilesMsg (Attach.subscriptions state.files)


type alias Data msg =
    { settings : Settings
    , toMsg : Msg -> msg
    , detail : Api.Detail
    , macros : List Api.Macro
    }


view : Data msg -> State -> Html msg
view data state =
    let
        l =
            Settings.locale data.settings

        reply =
            Api.allow "reply" data.detail

        note =
            Api.allow "note" data.detail

        current =
            if state.internal then
                note

            else
                reply
    in
    Card.view [ Card.title (Copy.composerTitle l), Card.headingLevel 3, Card.id "composer" ]
        [ if not reply.ok && not note.ok && not (isInUse state) then
            -- Closed, or a role or queue that may not write: say why, and show Send disabled.
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Info, Alert.settings data.settings ] reply.reason
                , Layout.row [] [ Button.view [ Button.primary, Button.id "send-reply-main", Button.disabled True, Button.title reply.reason, Button.settings data.settings ] (Copy.send l) ]
                ]

          else
            Layout.stack [ Layout.gap 3 ]
                [ state.review
                    |> Maybe.map (.activity >> .messages >> Review.view data.settings { onReview = data.toMsg ReviewActivity, onSendAnyway = data.toMsg SendAnyway })
                    |> Maybe.withDefault (Html.text "")
                , editorView data state current
                ]
        ]


editorView : Data msg -> State -> Api.Allow -> Html msg
editorView data state current =
    let
        l =
            Settings.locale data.settings

        toMsg =
            data.toMsg

        macroAllowed =
            (Api.allow "macro" data.detail).ok && not (List.isEmpty data.macros)
    in
    Layout.stack [ Layout.gap 3 ]
        [ Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignCenter, Layout.justifyBetween ]
            [ SegmentedControl.view
                [ SegmentedControl.label (Copy.modeLabel l)
                , SegmentedControl.labelHidden
                , SegmentedControl.id "reply-mode"
                , SegmentedControl.options
                    [ SegmentedControl.option False (Copy.modePublic l)
                    , SegmentedControl.option True (Copy.modeInternal l)
                    ]
                , SegmentedControl.selected state.internal
                , SegmentedControl.onChange (SetInternal >> toMsg)
                , SegmentedControl.size Theme.Small
                , SegmentedControl.settings data.settings
                ]
            , Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
                ((case Copy.customerWrites l data.detail.customer.language of
                    Just text ->
                        [ Badge.status Theme.Info text ]

                    Nothing ->
                        []
                 )
                    ++ (if (Api.allow "reply" data.detail).ok && not state.internal then
                            [ ArticlePicker.view data.settings state.articles |> Html.map (ArticlesMsg >> toMsg) ]

                        else
                            []
                       )
                    ++ (if Attach.isOpen state.files then
                            []

                        else
                            [ Button.view
                                [ Button.secondary
                                , Button.icon Icon.paperclip
                                , Button.id "attach-files"
                                , Button.disabled (not current.ok)
                                , Button.onClick (toMsg OpenFiles)
                                , Button.settings data.settings
                                ]
                                (Copy.Attach.attach l)
                            ]
                       )
                    ++ (if macroAllowed then
                            [ Menu.view (MacroMenuMsg >> toMsg)
                                [ Menu.label (Copy.macroMenu l)
                                , Menu.items (List.map (\m -> Menu.item m.name (toMsg (PickMacro m.id m.name))) data.macros)
                                , Menu.alignEnd
                                , Menu.settings data.settings
                                ]
                                state.macroMenu
                            ]

                        else
                            []
                       )
                )
            ]
        , case state.macro of
            Just ( name, preview ) ->
                MacroNote.view data.settings (toMsg ClearMacro) name preview

            Nothing ->
                Html.text ""
        , MarkdownEditor.view (EditorMsg >> toMsg)
            [ MarkdownEditor.label (Copy.replyLabel l)
            , MarkdownEditor.hint (Copy.replyHint l)
            , MarkdownEditor.placeholder
                (if state.internal then
                    Copy.notePlaceholder l

                 else
                    Copy.replyPlaceholder l
                )
            , MarkdownEditor.rows 6
            , MarkdownEditor.maxLength 20000
            , MarkdownEditor.tabbed
            , MarkdownEditor.disabled (not current.ok && not (isInUse state))
            , MarkdownEditor.onCtrlEnter (toMsg (SendReply Default))
            , MarkdownEditor.errorMaybe
                (if current.ok then
                    state.error

                 else
                    Just current.reason
                )
            , MarkdownEditor.settings data.settings
            ]
            state.editor
        , if Attach.isOpen state.files then
            Attach.view data.settings (not current.ok || state.pending) state.files |> Html.map (FilesMsg >> toMsg)

          else
            Html.text ""
        , Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
            [ SplitButton.view (SplitMsg >> toMsg)
                [ SplitButton.primary
                , SplitButton.icon Icon.send
                , SplitButton.loading state.pending
                , SplitButton.disabled (not current.ok)
                , SplitButton.menuLabel (Copy.sendOptions l)
                , SplitButton.settings data.settings
                ]
                { label =
                    if state.pending then
                        Copy.sending l

                    else if state.internal then
                        Copy.noteButton l

                    else
                        Copy.send l
                , onClick = toMsg (SendReply Default)
                , items =
                    if state.internal then
                        []

                    else
                        [ Menu.item (Copy.sendAndPending l) (toMsg (SendReply AndPending))
                        , Menu.item (Copy.sendAndSolve l) (toMsg (SendReply AndSolve))
                        , Menu.item (Copy.sendAndKeepOpen l) (toMsg (SendReply AndKeepOpen))
                        ]
                }
                state.split
            , Draft.view data.settings state.draft
            ]
        ]
