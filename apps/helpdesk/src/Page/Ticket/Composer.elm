module Page.Ticket.Composer exposing (Msg(..), Out(..), Review, Send(..), State, afterFailure, hasText, init, load, update, view)

{-| The reply box of a ticket: public reply or internal note, a Markdown editor, the macro
picker with the server's preview, a split "Send" button with the status to set after
sending, and the draft kept on the server.

The draft is saved 2 s after typing stops (`PUT /api/tickets/{id}/draft`) and shown as
"Draft saved 10:42"; it comes back with the ticket on the next visit, also after a
reload, and the server deletes it when the reply is sent. A send is one write: the
button is busy while it is on its way and the idempotency key is kept until the server
has answered, so a second press or a retry stores one message.

-}

import Api
import Api.Kb
import Api.Tickets as Api
import Browser.Dom as Dom
import Context exposing (Context)
import Copy
import Copy.Collision
import Copy.Conversation as Copy
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Menu as Menu
import Klar.Remote as Remote
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.SplitButton as SplitButton
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Ticket.ArticlePicker as ArticlePicker
import Process
import Task
import Time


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
    , draft : DraftState
    , draftSeq : Int
    , writes : Int
    , lastMessageId : Int
    , sending : Send
    , review : Maybe Review
    , solveAnyway : Bool
    }


{-| A reply that met new activity (409 `newActivity`): what the others wrote, and which button
sent it, so "Send anyway" sends the same way.
-}
type alias Review =
    { activity : Api.NewActivity, send : Send }


type DraftState
    = NoDraft
    | Unsaved
    | Saving
    | Saved Time.Posix
    | DraftFailed


{-| What the main part and the items of the split button send: the status after sending.
`Default` sets none (a macro's status still applies).
-}
type Send
    = Default
    | AndPending
    | AndSolve
    | AndKeepOpen


type Msg
    = EditorMsg MarkdownEditor.Msg
    | SetInternal Bool
    | SplitMsg SplitButton.Msg
    | MacroMenuMsg Menu.Msg
    | PickMacro Int String
    | GotPreview String (Result Api.Failure Api.MacroPreview)
    | ClearMacro
    | SendReply Send
    | Sent Int (Result Api.Failure Api.Detail)
    | DraftDue Int
    | DraftKept Int (Result Api.Failure (Maybe Api.Draft))
    | Blur
    | Blurred
    | OpenMacros
    | ArticlesMsg ArticlePicker.Msg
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
    , draft = NoDraft
    , draftSeq = 0
    , writes = 0
    , lastMessageId = 0
    , sending = Default
    , review = Nothing
    , solveAnyway = False
    }


{-| Whether something is typed: the page tells colleagues "replying" then.
-}
hasText : State -> Bool
hasText state =
    String.trim (MarkdownEditor.value state.editor) /= ""


{-| The ticket arrived: the first time, take my draft from it. Later answers (after a
status change) leave what is being written alone.
-}
load : Api.Detail -> State -> State
load detail state0 =
    let
        state =
            { state0 | lastMessageId = List.map .id detail.messages |> List.maximum |> Maybe.withDefault 0 }
    in
    if state.loaded && state.ticketId == detail.ticket.id then
        state

    else
        case detail.draft of
            Just draft ->
                { state
                    | ticketId = detail.ticket.id
                    , loaded = True
                    , editor = MarkdownEditor.setValue draft.body state.editor
                    , internal = draft.internal
                    , draft = Saved draft.updatedAt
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
    ( { state | draftSeq = seq, draft = Unsaved, key = Nothing, error = Nothing }
    , Process.sleep 2000 |> Task.perform (\_ -> DraftDue seq)
    )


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
                ( editor, cmd ) =
                    if String.trim (MarkdownEditor.value state.editor) == "" then
                        ( MarkdownEditor.setValue preview.body state.editor, MarkdownEditor.focus state.editor )

                    else
                        MarkdownEditor.insert ("\n\n" ++ preview.body) state.editor

                ( next, timer ) =
                    changed { state | editor = editor, internal = preview.internal, macro = Just ( name, preview ) }
            in
            ( next, Cmd.batch [ Cmd.map EditorMsg cmd, timer ], Stay )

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

        Sent id (Ok detail) ->
            if id /= state.ticketId then
                stay state

            else
                ( { state
                    | editor = MarkdownEditor.setValue "" state.editor
                    , pending = False
                    , key = Nothing
                    , macro = Nothing
                    , review = Nothing
                    , error = Nothing
                    , draft = NoDraft
                    , draftSeq = state.draftSeq + 1
                  }
                , Cmd.none
                , Posted detail
                )

        Sent id (Err error) ->
            if id /= state.ticketId then
                stay state

            else
                -- The key stays: sending the same text again is the same write. A refused
                -- status says why on its field ("choose a contact reason first").
                let
                    failed =
                        afterFailure error state
                in
                case failed.review of
                    Just _ ->
                        ( failed, Task.attempt (\_ -> Blurred) (Dom.focus "review-activity"), Stay )

                    Nothing ->
                        expiredOr error failed

        DraftDue seq ->
            if seq /= state.draftSeq || state.pending then
                stay state

            else
                let
                    ( key, keyed ) =
                        freshKey context state
                in
                ( { keyed | draft = Saving }
                , Api.write l "PUT" key (path state "/draft") (E.object [ ( "body", E.string (MarkdownEditor.value state.editor) ), ( "internal", E.bool state.internal ) ]) Api.draftSaved (DraftKept seq)
                , Stay
                )

        DraftKept seq result ->
            if seq /= state.draftSeq then
                stay state

            else
                case result of
                    Ok (Just draft) ->
                        stay { state | draft = Saved draft.updatedAt }

                    Ok Nothing ->
                        stay { state | draft = NoDraft }

                    Err error ->
                        expiredOr error { state | draft = DraftFailed }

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
    case newActivityOf error of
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
                , error = Just (List.filterMap (\field -> Dict.get field error.fields) [ "body", "articleIds", "status" ] |> List.head |> Maybe.withDefault error.message)
            }


{-| The messages of a 409 `newActivity`, read from the problem's own `current` member.
-}
newActivityOf : Api.Failure -> Maybe Api.NewActivity
newActivityOf error =
    if error.status == 409 && error.code == "newActivity" then
        Remote.extension "current" Api.newActivity error.problem

    else
        Nothing


{-| Send the reply: with the id of the last message seen, so the server can refuse when
others wrote since, or with `force` to send anyway under a new key.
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

    else
        let
            ( key, keyed ) =
                case ( state.key, force ) of
                    ( Just existing, False ) ->
                        ( existing, state )

                    _ ->
                        freshKey context state

            status =
                case choice of
                    Default ->
                        []

                    AndPending ->
                        [ ( "status", E.string "pending" ), ( "waitingOn", E.string "customer" ) ]

                    AndSolve ->
                        [ ( "status", E.string "solved" ) ]

                    AndKeepOpen ->
                        [ ( "status", E.string "open" ) ]

            macro =
                case state.macro of
                    Just ( _, preview ) ->
                        [ ( "macroId", E.int preview.macroId ) ]

                    Nothing ->
                        []

            articles =
                if state.internal then
                    []

                else
                    [ ( "articleIds", E.list E.int (Api.Kb.linkedIn body) ) ]

            seen =
                if force then
                    [ ( "force", E.bool True ) ]

                else if state.lastMessageId > 0 then
                    [ ( "lastMessageId", E.int state.lastMessageId ) ]

                else
                    []
        in
        ( { keyed | pending = True, key = Just key, sending = choice, error = Nothing, draftSeq = keyed.draftSeq + 1 }
        , Api.write l "POST" key (path state "/messages") (E.object ([ ( "body", E.string body ), ( "internal", E.bool state.internal ), ( "solveAnyway", E.bool state.solveAnyway ) ] ++ status ++ macro ++ articles ++ seen)) Api.detail (Sent state.ticketId)
        , Stay
        )


type alias Data msg =
    { settings : Settings
    , toMsg : Msg -> msg
    , detail : Api.Detail
    , macros : List Api.Macro
    }


allow : String -> Api.Detail -> Api.Allow
allow action detail =
    Dict.get action detail.allowed |> Maybe.withDefault { ok = False, reason = "" }


view : Data msg -> State -> Html msg
view data state =
    let
        l =
            Settings.locale data.settings

        reply =
            allow "reply" data.detail

        note =
            allow "note" data.detail

        current =
            if state.internal then
                note

            else
                reply
    in
    Card.view [ Card.title (Copy.composerTitle l), Card.headingLevel 3, Card.id "composer" ]
        [ if not reply.ok && not note.ok then
            -- Closed, or a role or queue that may not write: say why, and show Send disabled.
            Layout.stack [ Layout.gap 3 ]
                [ Alert.view [ Alert.tone Theme.Info, Alert.settings data.settings ] reply.reason
                , Layout.row [] [ Button.view [ Button.primary, Button.id "send-reply-main", Button.disabled True, Button.title reply.reason, Button.settings data.settings ] (Copy.send l) ]
                ]

          else
            Layout.stack [ Layout.gap 3 ] [ reviewView data state, editorView data state current ]
        ]


reviewView : Data msg -> State -> Html msg
reviewView data state =
    case state.review of
        Nothing ->
            Html.text ""

        Just review ->
            let
                l =
                    Settings.locale data.settings

                one message =
                    Layout.stack [ Layout.gap 1 ]
                        [ Text.strong
                            (Copy.Collision.activityBy l message.authorName (Format.time (Settings.zone data.settings) message.createdAt)
                                ++ (if message.internal then
                                        " (" ++ Copy.Collision.internalNote l ++ ")"

                                    else
                                        ""
                                   )
                            )
                        , Text.paragraph (String.left 400 message.body)
                        ]
            in
            Alert.viewWith
                [ Alert.tone Theme.Warning
                , Alert.title (Copy.Collision.activityTitle l)
                , Alert.id "activity-review"
                , Alert.actions
                    [ Button.view [ Button.primary, Button.id "review-activity", Button.onClick (data.toMsg ReviewActivity), Button.settings data.settings ] (Copy.Collision.review l)
                    , Button.view [ Button.secondary, Button.id "send-anyway", Button.onClick (data.toMsg SendAnyway), Button.settings data.settings ] (Copy.Collision.sendAnyway l)
                    ]
                , Alert.settings data.settings
                ]
                [ Layout.stack [ Layout.gap 2 ] (List.map one review.activity.messages) ]


editorView : Data msg -> State -> Api.Allow -> Html msg
editorView data state current =
    let
        l =
            Settings.locale data.settings

        toMsg =
            data.toMsg

        macroAllowed =
            (allow "macro" data.detail).ok && not (List.isEmpty data.macros)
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
                    ++ (if (allow "reply" data.detail).ok && not state.internal then
                            [ ArticlePicker.view data.settings state.articles |> Html.map (ArticlesMsg >> toMsg) ]

                        else
                            []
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
                Alert.view
                    [ Alert.tone Theme.Info
                    , Alert.title (Copy.macroUsed l name)
                    , Alert.onDismiss (toMsg ClearMacro)
                    , Alert.settings data.settings
                    ]
                    (Copy.macroChanges l
                        { status = nonEmpty preview.status |> Maybe.map (Copy.statusName l)
                        , priority = nonEmpty preview.priority |> Maybe.map (Copy.priorityName l)
                        , tag = nonEmpty preview.tag
                        }
                        ++ (if preview.fallback then
                                " " ++ Copy.macroFallback l

                            else
                                ""
                           )
                    )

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
            , MarkdownEditor.disabled (not current.ok)
            , MarkdownEditor.errorMaybe
                (if current.ok then
                    state.error

                 else
                    Just current.reason
                )
            , MarkdownEditor.settings data.settings
            ]
            state.editor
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
            , draftLine data.settings state.draft
            ]
        ]


draftLine : Settings -> DraftState -> Html msg
draftLine settings draft =
    let
        l =
            Settings.locale settings
    in
    case draft of
        Saved at ->
            Text.caption (Copy.draftSaved l (Format.time (Settings.zone settings) at))

        Saving ->
            Text.caption (Copy.draftSaving l)

        DraftFailed ->
            Text.caption (Copy.draftFailed l)

        _ ->
            Html.text ""


nonEmpty : String -> Maybe String
nonEmpty text =
    if text == "" then
        Nothing

    else
        Just text
