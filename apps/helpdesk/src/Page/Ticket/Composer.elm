module Page.Ticket.Composer exposing (Msg(..), Out(..), Review, State, afterFailure, draftTimer, hasText, init, insertReply, isInUse, load, open, subscriptions, update, view)

{-| The reply box of a ticket: public reply or internal note, a Markdown editor, the macro
picker with the server's preview, a split "Send" button with the status to set after
sending, and the draft kept on the server.

The draft is saved 2 s after typing stops (`PUT /api/tickets/{id}/draft`) and shown as
"Draft saved 10:42"; it comes back with the ticket on the next visit, also after a
reload, and the server deletes it when the reply is sent. A send is one write: the
button is busy while it is on its way and the idempotency key is kept until the server
has answered, so a second press or a retry stores one message. The ticket is read again in
between, with the reply that was stored in it: the retry still says what the first press said the
person had seen (`against`), or it would be another write and the customer would get it twice.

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
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Menu as Menu
import Klar.Remote as Remote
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
    , keys : KlarApi.Keys
    , pending : Bool
    , error : Maybe String
    , draft : Draft.State
    , draftSeq : Int
    , lastMessageId : Int

    -- The `lastMessageId` of a send that has no answer yet.
    , against : Maybe Int

    -- The send on its way was sent before, with an answer that never came.
    , again : Bool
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
    | GotPreview String (KlarApi.Reply Api.MacroPreview)
    | ClearMacro
    | SendReply Send
    | Sent Written (KlarApi.Reply Api.Detail)
    | DraftDue Int
    | DraftKept Int (KlarApi.Reply (Maybe Api.Draft))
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


init : KlarApi.Keys -> Int -> State
init before ticketId =
    let
        ( keys, part ) =
            Api.parts before
    in
    { ticketId = ticketId
    , loaded = False
    , editor = MarkdownEditor.init editorId
    , internal = False
    , split = SplitButton.init "send-reply"
    , macroMenu = Menu.init "macro-menu"
    , articles = ArticlePicker.init
    , macro = Nothing
    , keys = keys
    , pending = False
    , error = Nothing
    , draft = Draft.NoDraft
    , draftSeq = 0
    , lastMessageId = 0
    , against = Nothing
    , again = False
    , sending = Default
    , review = Nothing
    , solveAnyway = False
    , files = Attach.init (part "file") ("t" ++ String.fromInt ticketId) (Just ticketId)
    }


{-| Another ticket is opened: its box starts empty, and text of the ticket that is left and has
not reached the server yet is saved now. The counters go on, so that no answer meant for the
old box is taken for the new one's.
-}
open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        fresh =
            init keyed.keys id

        ( keyed, cmd ) =
            if not state.pending && (state.draft == Draft.Unsaved || state.draft == Draft.DraftFailed) then
                saveDraft context state.draftSeq (written state) state

            else
                ( state, Cmd.none )
    in
    ( { fresh | draftSeq = state.draftSeq + 1, files = Attach.after state.files fresh.files }, cmd )


written : State -> Written
written state =
    { ticketId = state.ticketId, body = MarkdownEditor.value state.editor, internal = state.internal }


saveDraft : Context -> Int -> Written -> State -> ( State, Cmd Msg )
saveDraft context seq text state =
    Api.writeAnew (Context.locale context)
        { method = "PUT", url = "/api/tickets/" ++ String.fromInt text.ticketId ++ "/draft", body = Just (Outgoing.draft text) }
        Api.draftSaved
        (DraftKept seq)
        state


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
            { seen | files = Attach.init seen.files.keys ("t" ++ String.fromInt id) (Just id) |> Attach.after seen.files |> Attach.load detail.unsent }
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


{-| The text changed: the draft is saved when nothing more is typed for 2 s.
-}
changed : State -> ( State, Cmd Msg )
changed state =
    let
        seq =
            state.draftSeq + 1
    in
    ( { state | draftSeq = seq, draft = Draft.Unsaved, error = Nothing, against = Nothing }, draftTimer seq )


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
            if KlarApi.sessionEnded error then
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
                ( next, cmd ) =
                    Api.writeAnew l
                        { method = "POST", url = path state ("/macros/" ++ String.fromInt id), body = Just (E.object [ ( "preview", E.bool True ) ]) }
                        Api.macroPreview
                        (GotPreview name)
                        state
            in
            ( next, cmd, Stay )

        GotPreview name reply ->
            let
                ( settled, result ) =
                    Api.settle reply state
            in
            case result of
                Ok preview ->
                    let
                        ( next, cmd ) =
                            insertText preview.body { settled | internal = preview.internal, macro = Just ( name, preview ) }
                    in
                    ( next, cmd, Stay )

                Err error ->
                    expiredOr error { settled | error = Just (Api.message l error) }

        ClearMacro ->
            stay { state | macro = Nothing }

        SendReply choice ->
            submit context False choice state

        SendAnyway ->
            case state.review of
                Just review ->
                    submit context True review.send { state | review = Nothing }

                Nothing ->
                    stay state

        ReviewActivity ->
            case state.review of
                Just review ->
                    ( { state | review = Nothing, lastMessageId = review.activity.lastMessageId, against = Nothing }
                    , Cmd.map EditorMsg (MarkdownEditor.focus state.editor)
                    , Refetch
                    )

                Nothing ->
                    stay state

        Sent sent reply ->
            let
                ( settled, result ) =
                    Api.settle reply state
            in
            case result of
                Ok detail ->
                    if sent.ticketId /= settled.ticketId then
                        stay settled

                    else
                        let
                            -- After a send with no answer the text was kept as a draft again, and the server
                            -- knows the second send as the first: it does not take that draft away.
                            ( sentAndGone, cmd ) =
                                if settled.again then
                                    saveDraft context -1 { sent | body = "" } settled

                                else
                                    ( settled, Cmd.none )
                        in
                        ( { sentAndGone
                            | editor = MarkdownEditor.setValue "" settled.editor
                            , pending = False
                            , against = Nothing
                            , macro = Nothing
                            , review = Nothing
                            , error = Nothing
                            , draft = Draft.NoDraft
                            , draftSeq = settled.draftSeq + 1
                            , files = Attach.clear settled.files
                          }
                        , cmd
                        , Posted detail
                        )

                Err error ->
                    if KlarApi.sessionEnded error then
                        expiredOr error (afterFailure l error settled)

                    else if sent.ticketId /= settled.ticketId then
                        -- Refused after another ticket was opened: the text waits there as a draft.
                        saveDraft context -1 sent settled |> (\( next, cmd ) -> ( next, cmd, Stay ))

                    else
                        -- The key stays: sending the same text again is the same write. A refused
                        -- status says why on its field ("choose a contact reason first").
                        let
                            failed =
                                afterFailure l error settled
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

        DraftKept seq reply ->
            let
                ( settled, result ) =
                    Api.settle reply state
            in
            if seq /= settled.draftSeq then
                stay settled

            else
                case result of
                    Ok (Just draft) ->
                        stay { settled | draft = Draft.Saved draft.updatedAt }

                    Ok Nothing ->
                        stay { settled | draft = Draft.NoDraft }

                    Err error ->
                        expiredOr error { settled | draft = Draft.DraftFailed }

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
                    Attach.update l inner state.files
            in
            ( { state | files = files, error = Nothing }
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
afterFailure : Locale -> Remote.Problem -> State -> State
afterFailure l error state =
    case Api.newActivityOf error of
        Just activity ->
            -- The next send (after Review, or Send anyway) has another body, so it is a new write.
            { state | pending = False, error = Nothing, review = Just { activity = activity, send = state.sending } }

        Nothing ->
            { state
                | pending = False
                , against =
                    -- Refused for what it says: nothing was stored, and what is on the page by now has been seen.
                    if Remote.kind error == Remote.validation then
                        Nothing

                    else
                        state.against
                , solveAnyway = KlarApi.code error == "problemUnsolved"
                , error = Just (List.filterMap (\field -> Dict.get field (KlarApi.fields error)) [ "body", "articleIds", "attachmentIds", "status", "topic" ] |> List.head |> Maybe.withDefault (Api.message l error))
            }


{-| Send the reply; with `force` also when others wrote since.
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
            seen =
                Maybe.withDefault state.lastMessageId state.against

            text =
                Outgoing.reply
                    { send = choice
                    , force = force
                    , lastMessageId = seen
                    , solveAnyway = state.solveAnyway
                    , macroId = Maybe.map (Tuple.second >> .macroId) state.macro
                    , attachments = Attach.ids state.files
                    }
                    (written state)

            ( next, cmd ) =
                Api.write l { method = "POST", url = path state "/messages", body = Just text } Api.detail (Sent (written state)) state
        in
        ( { next | pending = True, against = Just seen, again = state.against /= Nothing, sending = choice, error = Nothing, draftSeq = state.draftSeq + 1 }, cmd, Stay )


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
