module Page.Ticket exposing (Msg(..), State, blurComposer, demoCustomerReply, demoPresence, init, isWriting, keepDraft, mergeOverlays, open, openAssistant, openMacros, openMerge, overlays, pane, refresh, resized, subscriptions, update, view)

{-| The ticket screen: the header with its actions, tabs (Conversation, SLA, History,
Related) on the left and the side column on the right. The conversation lives in
`Page.Ticket.Conversation`, the reply box in `Page.Ticket.Composer`, the properties column
and the History and Related tabs in `Page.Ticket.Properties`.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Browser.Dom as Dom
import Context exposing (Context, Out(..))
import Copy
import Copy.Conversation
import Copy.Properties
import Copy.Session as Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Merge as Merge
import Page.Ticket.Assistant as Assistant
import Page.Ticket.Banner as Banner
import Page.Ticket.Composer as Composer
import Page.Ticket.Conversation as Conversation
import Page.Ticket.Draft as Draft
import Page.Ticket.Facts as Facts
import Page.Ticket.Header as Header
import Page.Ticket.Kept as Kept
import Page.Ticket.Problem as Problem
import Page.Ticket.Properties as Properties
import Page.Ticket.ReplyBox as ReplyBox
import Page.TicketSla
import Process
import Route exposing (Route(..))
import Task
import Time


type Tab
    = ConversationTab
    | SlaTab
    | HistoryTab
    | RelatedTab


type alias State =
    { id : Int
    , detail : Remote Api.Detail
    , macros : Remote (List Api.Macro)
    , conversation : Conversation.State
    , composer : Composer.State
    , tabs : Tabs.State Tab
    , properties : Properties.State
    , assistant : Assistant.State
    , merge : Merge.State
    , problem : Problem.State
    , notice : Maybe ( Theme.Tone, String )
    , keys : KlarApi.Keys
    , presence : List Api.Presence
    , pressed : Bool

    -- The ticket and the time of the last snooze (`Api.snoozeUntil`).
    , snoozed : Maybe ( Int, Int )
    }


type Msg
    = GotDetail Int (Result Remote.Problem Api.Detail)
    | GotMacros (Result Remote.Problem (List Api.Macro))
    | Retry
    | Dismiss
    | Press Msg
    | AssignToMe
    | Unassign
    | SnoozeDay
    | SetStatus String
    | SetPending String
    | ChangeSaved Int (KlarApi.Reply Api.Detail)
    | Changed Int (Result Remote.Problem Api.Detail)
    | ConversationMsg Conversation.Msg
    | ComposerMsg Composer.Msg
    | TabsMsg (Tabs.Msg Tab)
    | Resized
    | PropertiesMsg Properties.Msg
    | AssistantMsg Assistant.Msg
    | MergeMsg Merge.Msg
    | ProblemMsg Problem.Msg
    | PollPresence
    | GotPresence Int (Result Remote.Problem (List Api.Presence))
    | DemoReply
    | DemoReplied (KlarApi.Reply ())
    | DemoPresence Int
    | DemoArrived (Result Remote.Problem ())
    | Write Bool
    | Focused


init : KlarApi.Keys -> Locale -> State
init before l =
    let
        ( keys, part ) =
            Api.parts before
    in
    { id = 0
    , detail = Remote.NotAsked
    , macros = Remote.NotAsked
    , conversation = Conversation.init
    , composer = Composer.init (part "reply") 0
    , tabs = Tabs.init "ticket-tabs" ConversationTab
    , properties = Properties.init (part "fields") l
    , assistant = Assistant.init (part "assist")
    , merge = Merge.init (part "merge")
    , problem = Problem.init (part "problem")
    , notice = Nothing
    , keys = keys
    , presence = []
    , pressed = False
    , snoozed = Nothing
    }


{-| The session ended: a fresh page that keeps the reply nobody has saved (`Kept`).
-}
keepDraft : Locale -> State -> State
keepDraft l old =
    init old.keys l |> (\fresh -> { fresh | id = old.id, composer = Kept.composer old.composer })


open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        l =
            Context.locale context

        ( properties, propertiesCmd ) =
            Properties.open l state.properties

        ( assistant, assistantCmd ) =
            Assistant.open context id state.assistant

        same =
            id == state.id

        ( composer, composerCmd ) =
            if same then
                Kept.resume state.composer

            else
                Composer.open context id state.composer
    in
    ( { state
        | id = id
        , detail =
            if same then
                Remote.refresh state.detail

            else
                Remote.Loading
        , macros = Remote.refresh state.macros
        , composer = composer
        , conversation =
            if same then
                state.conversation

            else
                Conversation.init
        , properties = properties
        , assistant = assistant
        , notice = Nothing
        , presence =
            if same then
                state.presence

            else
                []
      }
    , Cmd.batch [ fetch l id, pollPresence l id "viewing", Api.get l "/api/macros" Api.macro GotMacros, Cmd.map PropertiesMsg propertiesCmd, Cmd.map AssistantMsg assistantCmd, Cmd.map ComposerMsg composerCmd ]
    )


{-| The deep link `/tickets/:id/assist`: the ticket with the Assistant tab in front.
-}
openAssistant : Context -> Int -> State -> ( State, Cmd Msg )
openAssistant context id state =
    open context id state |> Tuple.mapFirst (\s -> { s | assistant = Assistant.show s.assistant })


{-| The deep link `/tickets/:id/merge`: the merge screen of the ticket.
-}
openMerge : Context -> Int -> Maybe Int -> State -> ( State, Cmd Msg )
openMerge context id target state =
    Merge.open context id target state.merge |> Tuple.mapBoth (\s -> { state | merge = s }) (Cmd.map MergeMsg)


{-| The confirmation dialog of the merge screen.
-}
mergeOverlays : Context -> State -> List (Overlay Msg)
mergeOverlays context state =
    Merge.overlays context state.merge |> List.map (Overlay.map MergeMsg)


{-| Tell the server this person has the ticket open (`mode` viewing or replying) and
hear who else has.
-}
pollPresence : Locale -> Int -> String -> Cmd Msg
pollPresence l id mode =
    Api.get l ("/api/tickets/" ++ String.fromInt id ++ "/presence?mode=" ++ mode) Api.presence (GotPresence id)


modeOf : State -> String
modeOf state =
    Header.mode (Composer.hasText state.composer)


{-| Somebody wrote in the reply box within the last seconds.
-}
isWriting : State -> Bool
isWriting state =
    List.member state.composer.draft [ Draft.Unsaved, Draft.Saving ]


{-| Presence is asked every 10 s while a ticket is open.
-}
subscriptions : State -> Sub Msg
subscriptions state =
    Sub.batch [ Time.every 10000 (\_ -> PollPresence), Sub.map ComposerMsg (Composer.subscriptions state.composer) ]


{-| The demo menu: the customer writes on this ticket.
-}
demoCustomerReply : Msg
demoCustomerReply =
    DemoReply


{-| The demo menu: this colleague (by user id) starts replying here.
-}
demoPresence : Int -> Msg
demoPresence =
    DemoPresence


{-| A live update: the ticket is fetched again and the page follows it; the reply box, its
draft and the properties being edited stay as they are (`Composer.load`).
-}
refresh : Context -> State -> Cmd Msg
refresh context state =
    if state.id == 0 then
        Cmd.none

    else
        fetch (Context.locale context) state.id


fetch : Locale -> Int -> Cmd Msg
fetch l id =
    Api.get l ("/api/tickets/" ++ String.fromInt id) Api.detail (GotDetail id)


{-| `Escape` in the reply box moves the focus out of it.
-}
blurComposer : Msg
blurComposer =
    ComposerMsg Composer.Blur


{-| `m` opens the macro picker of the reply box.
-}
openMacros : Msg
openMacros =
    ComposerMsg Composer.OpenMacros


{-| The window changed size: the cut messages are measured again.
-}
resized : Msg
resized =
    Resized


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    case failureOf msg of
        Just error ->
            if KlarApi.sessionEnded error then
                ( state, Cmd.none, Just SessionEnded )

            else
                step context msg state

        Nothing ->
            step context msg state


failureOf : Msg -> Maybe Remote.Problem
failureOf msg =
    case msg of
        GotDetail _ (Err error) ->
            Just error

        GotMacros (Err error) ->
            Just error

        Changed _ (Err error) ->
            Just error

        DemoArrived (Err error) ->
            Just error

        _ ->
            Nothing


{-| A ticket answer arrived: the conversation, the reply box and the properties follow it.
-}
loaded : Locale -> Api.Detail -> State -> ( State, Cmd Msg )
loaded l detail state =
    let
        ( conversation, cmd ) =
            Conversation.load detail state.conversation

        ( properties, propertiesCmd ) =
            Properties.load l detail state.properties
    in
    ( { state
        | detail = Remote.Loaded detail
        , conversation = conversation
        , composer = Composer.load detail state.composer
        , properties = properties
      }
    , Cmd.batch [ Cmd.map ConversationMsg cmd, Cmd.map PropertiesMsg propertiesCmd ]
    )


step : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
step context msg state =
    let
        l =
            Context.locale context

        stay next =
            ( next, Cmd.none, Nothing )

        current f =
            case Remote.toMaybe state.detail of
                Just detail ->
                    f detail

                Nothing ->
                    stay state
    in
    case msg of
        GotDetail id (Ok detail) ->
            if id == state.id then
                let
                    ( next, cmd ) =
                        loaded l detail state
                in
                ( next, cmd, Nothing )

            else
                stay state

        GotDetail id (Err error) ->
            if id == state.id then
                stay { state | detail = Remote.settle state.detail (Err error) }

            else
                stay state

        GotMacros result ->
            stay { state | macros = Remote.settle state.macros result }

        Retry ->
            let
                ( next, cmd ) =
                    open context state.id state
            in
            ( next, cmd, Nothing )

        Dismiss ->
            stay { state | notice = Nothing }

        Press inner ->
            -- A button of the header: it gives way to another one, which then takes the focus.
            step context inner { state | pressed = True }

        AssignToMe ->
            current (\detail -> changeTicket context state detail.ticket { assignee = Just context.user.id, status = Header.nextStatus detail.ticket, waitingOn = Nothing })

        Unassign ->
            current (\detail -> changeTicket context state detail.ticket { assignee = Nothing, status = detail.ticket.status, waitingOn = Nothing })

        SnoozeDay ->
            current
                (\detail ->
                    let
                        until =
                            Api.snoozeUntil context.settings detail.ticket.id state.snoozed

                        ( next, cmd ) =
                            Api.writeAnew l
                                { method = "POST", url = "/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/snooze", body = Just (E.object [ ( "snoozedUntilAt", E.int until ) ]) }
                                Api.detail
                                (ChangeSaved detail.ticket.id)
                                { state | snoozed = Just ( detail.ticket.id, until ) }
                    in
                    ( next, cmd, Nothing )
                )

        SetStatus status ->
            current (\detail -> changeTicket context state detail.ticket { assignee = detail.ticket.assigneeId, status = status, waitingOn = Nothing })

        SetPending whom ->
            current (\detail -> changeTicket context state detail.ticket { assignee = detail.ticket.assigneeId, status = "pending", waitingOn = Just whom })

        ChangeSaved id reply ->
            let
                ( next, result ) =
                    Api.settle reply state
            in
            update context (Changed id result) next

        Changed id (Ok detail) ->
            if id == state.id then
                let
                    ( next, cmd ) =
                        loaded l detail { state | notice = Nothing, pressed = False }

                    focus =
                        if state.pressed then
                            Klar.focus (Header.focusAfter detail.ticket) Focused

                        else
                            Cmd.none
                in
                ( next, Cmd.batch [ cmd, focus ], Nothing )

            else
                stay state

        Changed id (Err error) ->
            if KlarApi.code error == "conflict" then
                ( { state | pressed = False, notice = Just ( Theme.Warning, Copy.conflict l ) }, fetch l id, Nothing )

            else
                -- A refused move (replyFirst) says why on the status field: show that sentence.
                stay { state | pressed = False, notice = Just ( Theme.Danger, Dict.get "status" (KlarApi.fields error) |> Maybe.withDefault (Api.message l error) ) }

        ConversationMsg inner ->
            let
                ( conversation, cmd, expired ) =
                    Conversation.update l inner state.conversation
            in
            ( { state | conversation = conversation }
            , Cmd.map ConversationMsg cmd
            , if expired then
                Just SessionEnded

              else
                Nothing
            )

        Write internal ->
            let
                ( next, cmd, out ) =
                    step context (ComposerMsg (Composer.SetInternal internal)) { state | tabs = Tabs.setActive ConversationTab state.tabs }
            in
            if Remote.isLoading state.detail then
                -- `r` or `n` before the ticket is here: its own reply box takes the key
                ( state, Process.sleep 100 |> Task.perform (\_ -> Write internal), Nothing )

            else
                ( next, Cmd.batch [ cmd, Task.attempt (\_ -> Focused) (Dom.focus "reply-body") ], out )

        Focused ->
            ( state, Cmd.none, Nothing )

        ComposerMsg inner ->
            let
                ( composer, cmd, out ) =
                    Composer.update context inner state.composer

                next =
                    { state | composer = composer }

                mapped =
                    -- Typing starts (or ends) a reply: say so at once, not at the next poll.
                    if Composer.hasText composer /= Composer.hasText state.composer then
                        Cmd.batch [ Cmd.map ComposerMsg cmd, pollPresence l state.id (modeOf next) ]

                    else
                        Cmd.map ComposerMsg cmd
            in
            case out of
                Composer.Stay ->
                    ( next, mapped, Nothing )

                Composer.Refetch ->
                    ( next, Cmd.batch [ mapped, fetch l state.id ], Nothing )

                Composer.Expired ->
                    ( next, mapped, Just SessionEnded )

                Composer.Posted detail ->
                    let
                        ( after, cmd2 ) =
                            loaded l detail next
                    in
                    ( after, Cmd.batch [ mapped, cmd2 ], Nothing )

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner state.tabs
            in
            ( { state | tabs = tabs }, Cmd.map TabsMsg cmd, Nothing )

        Resized ->
            ( state, Cmd.map ConversationMsg (Conversation.resized state.conversation), Nothing )

        PollPresence ->
            ( state, pollPresence l state.id (modeOf state), Nothing )

        GotPresence id (Ok others) ->
            if id == state.id then
                stay { state | presence = others }

            else
                stay state

        GotPresence _ (Err _) ->
            -- Presence is a courtesy: a failed poll keeps what was known until the next one.
            stay state

        DemoReply ->
            let
                ( next, cmd ) =
                    Api.write l { method = "POST", url = "/api/demo/customer-reply", body = Just (E.object [ ( "ticketId", E.int state.id ) ]) } Api.empty DemoReplied state
            in
            ( next, cmd, Nothing )

        DemoReplied reply ->
            case Api.settle reply state of
                ( next, Ok () ) ->
                    stay next

                ( next, Err error ) ->
                    update context (DemoArrived (Err error)) next

        DemoPresence userId ->
            ( state
            , Api.query l
                "/api/demo/presence"
                (E.object [ ( "ticketId", E.int state.id ), ( "userId", E.int userId ), ( "mode", E.string "replying" ), ( "seconds", E.int 60 ) ])
                Api.empty
                DemoArrived
            , Nothing
            )

        DemoArrived (Ok ()) ->
            ( state, pollPresence l state.id (modeOf state), Nothing )

        DemoArrived (Err error) ->
            stay { state | notice = Just ( Theme.Danger, Api.message l error ) }

        MergeMsg inner ->
            Merge.update context inner state.merge |> (\( s, cmd, out ) -> ( { state | merge = s }, Cmd.map MergeMsg cmd, out ))

        ProblemMsg inner ->
            current (\detail -> problemStep context detail inner state)

        AssistantMsg inner ->
            let
                ( assistant, cmd, out ) =
                    Assistant.update context inner state.assistant

                next =
                    { state | assistant = assistant }
            in
            case out of
                Assistant.Stay ->
                    ( next, Cmd.map AssistantMsg cmd, Nothing )

                Assistant.Leave where_ ->
                    ( next, Cmd.map AssistantMsg cmd, Just where_ )

                Assistant.Refetch ->
                    -- `Changed`: what it saved is the person's own change, unlike a live update.
                    ( next, Cmd.batch [ Cmd.map AssistantMsg cmd, Api.get l ("/api/tickets/" ++ String.fromInt state.id) Api.detail (Changed state.id) ], Nothing )

                Assistant.Reply text ->
                    Composer.insertReply text state.composer
                        |> (\( composer, more ) -> ( { next | composer = composer }, Cmd.batch [ Cmd.map AssistantMsg cmd, Cmd.map ComposerMsg more ], Nothing ))

        PropertiesMsg inner ->
            let
                ( properties, cmd, out ) =
                    Properties.update l inner state.properties

                next =
                    { state | properties = properties }

                mapped =
                    Cmd.map PropertiesMsg cmd
            in
            case out of
                Properties.Stay ->
                    ( next, mapped, Nothing )

                Properties.Expired ->
                    ( next, mapped, Just SessionEnded )

                Properties.Updated detail ->
                    let
                        ( after, cmd2 ) =
                            loaded l detail next
                    in
                    ( after, Cmd.batch [ mapped, cmd2 ], Nothing )

                Properties.Refetch ->
                    ( next, Cmd.batch [ mapped, fetch l state.id ], Nothing )


{-| The Undo toast of a property change.
-}
overlays : Settings -> State -> List (Overlay Msg)
overlays settings state =
    (Properties.overlays settings state.properties |> List.map (Overlay.map PropertiesMsg))
        ++ (Problem.overlays settings state.problem |> List.map (Overlay.map ProblemMsg))


problemStep : Context -> Api.Detail -> Problem.Msg -> State -> ( State, Cmd Msg, Maybe Out )
problemStep context detail inner state =
    let
        ( problem, cmd, out ) =
            Problem.update context detail inner state.problem

        next =
            { state | problem = problem }
    in
    case out of
        Problem.Stay ->
            ( next, Cmd.map ProblemMsg cmd, Nothing )

        Problem.Expired ->
            ( next, Cmd.map ProblemMsg cmd, Just SessionEnded )

        Problem.Updated d ->
            loaded (Context.locale context) d next |> (\( after, cmd2 ) -> ( after, Cmd.batch [ Cmd.map ProblemMsg cmd, cmd2 ], Nothing ))


changeTicket : Context -> State -> Api.Ticket -> { assignee : Maybe Int, status : String, waitingOn : Maybe String } -> ( State, Cmd Msg, Maybe Out )
changeTicket context state ticket wanted =
    let
        ( next, cmd ) =
            Api.write (Context.locale context)
                { method = "PUT", url = "/api/tickets/" ++ String.fromInt ticket.id, body = Just (Api.change ticket wanted) }
                Api.detail
                (ChangeSaved ticket.id)
                state
    in
    ( next, cmd, Nothing )


{-| `listQuery` is the ticket list's query, for the back link.
-}
view : Context -> Route -> String -> State -> Html Msg
view context route listQuery state =
    case route of
        TicketMerge _ _ ->
            Merge.view context state.merge |> Html.map MergeMsg

        _ ->
            ticketView context route listQuery state


ticketView : Context -> Route -> String -> State -> Html Msg
ticketView context route listQuery state =
    let
        l =
            Context.locale context

        title =
            case Remote.toMaybe state.detail of
                Just detail ->
                    "#" ++ String.fromInt detail.ticket.id ++ " " ++ detail.ticket.subject

                Nothing ->
                    Route.title l route
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href (Tickets listQuery), label = Copy.back l }
             ]
                ++ (case Remote.toMaybe state.detail of
                        Just detail ->
                            [ PageHeader.badges (Banner.badges context.settings detail.ticket), PageHeader.actions (Header.actions context { assign = Press AssignToMe, pending = Press << SetPending, status = Press << SetStatus } detail) ]

                        Nothing ->
                            []
                   )
            )
        , state.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss Dismiss, Alert.settings context.settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Banner.collision context.settings state.presence
        , Remote.toMaybe state.detail |> Maybe.map (\d -> Banner.duplicate context.settings (context.can "ticket.merge") d.ticket.id d.possibleDuplicate) |> Maybe.withDefault (Html.text "")
        , Layout.stack [ Layout.gap 4, Layout.id "ticket-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "ticket-region", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings context.settings ]
                state.detail
                (content context state)
            )
        ]


replyBox : Settings -> State -> Api.Detail -> Html Msg
replyBox settings state =
    ReplyBox.view settings ComposerMsg (Remote.withDefault [] state.macros) state.composer


content : Context -> State -> Api.Detail -> List (Html Msg)
content context state detail =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        conversationPanel () =
            Layout.stack [ Layout.gap 4 ]
                [ Conversation.view settings ConversationMsg state.conversation
                , replyBox settings state detail
                ]
    in
    [ Layout.row [ Layout.gap 6, Layout.alignStart, Layout.wrap ]
        [ Layout.stack [ Layout.gap 4, Layout.grow, Layout.maxWidth 860 ]
            [ Tabs.view TabsMsg
                [ Tabs.ariaLabel (Copy.Conversation.tabsLabel l)
                , Tabs.tabs
                    [ Tabs.tab ConversationTab (Copy.Conversation.conversationTab l)
                        |> Tabs.withCount (Conversation.count state.conversation)
                        |> Tabs.withPanel conversationPanel
                    , Tabs.tab SlaTab (Copy.Conversation.slaTab l)
                        |> Tabs.withPanel (\() -> Page.TicketSla.view settings detail.ticket)
                    , Tabs.tab HistoryTab (Copy.Properties.historyTab l)
                        |> Tabs.withPanel (\() -> Facts.history settings detail)
                    , Tabs.tab RelatedTab (Copy.Properties.relatedTab l)
                        |> Tabs.withPanel (\() -> Layout.stack [ Layout.gap 4 ] [ Problem.view context detail state.problem |> Html.map ProblemMsg, Facts.related settings detail ])
                    ]
                , Tabs.settings settings
                ]
                state.tabs
            ]
        , Layout.stack [ Layout.gap 4, Layout.width 340 ]
            [ Assistant.side { settings = settings, allowed = context.can "assist.use", name = context.user.name, toMsg = AssistantMsg, detail = detail, details = Properties.sidebar context state.properties detail |> Html.map PropertiesMsg } state.assistant ]
        ]
    ]


{-| The inbox's detail pane: the ticket under a second-level heading, with its badges,
the conversation, the reply box and the properties stacked in one column. `notice` is what the
inbox has to say about the ticket: it stands over the reply box, where somebody who writes looks.
-}
pane : Context -> Html Msg -> State -> Html Msg
pane context notice state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        body detail =
            [ Layout.row [ Layout.gap 2, Layout.wrap ] (Banner.badges settings detail.ticket)
            , Conversation.view settings ConversationMsg state.conversation
            , notice
            , replyBox settings state detail
            , Assistant.hint settings detail.ticket state.assistant |> Html.map AssistantMsg
            , Properties.sidebar context state.properties detail |> Html.map PropertiesMsg
            ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ Text.headingAt 2
            (case Remote.toMaybe state.detail of
                Just detail ->
                    "#" ++ String.fromInt detail.ticket.id ++ " " ++ detail.ticket.subject

                Nothing ->
                    Copy.loadingTicket l
            )
        , state.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss Dismiss, Alert.settings settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Banner.collision settings state.presence
        , Layout.stack [ Layout.gap 4 ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "inbox-ticket-region", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings settings ]
                state.detail
                body
            )
        ]
