module Page.Ticket exposing (Msg(..), State, blurComposer, demoCustomerReply, demoPresence, init, open, openMacros, overlays, pane, refresh, resized, sendShortcut, subscriptions, update, view, writeNote, writeReply)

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
import Copy.Sla
import Copy.Topic
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Ticket.Banner as Banner
import Page.Ticket.Composer as Composer
import Page.Ticket.Conversation as Conversation
import Page.Ticket.Facts as Facts
import Page.Ticket.Properties as Properties
import Page.TicketSla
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
    , notice : Maybe ( Theme.Tone, String )
    , writes : Int
    , presence : List Api.Presence
    }


type Msg
    = GotDetail Int (Result Api.Failure Api.Detail)
    | GotMacros (Result Api.Failure (List Api.Macro))
    | Retry
    | Dismiss
    | AssignToMe
    | Unassign
    | SnoozeDay
    | SetStatus String
    | SetPending String
    | Changed Int (Result Api.Failure Api.Detail)
    | ConversationMsg Conversation.Msg
    | ComposerMsg Composer.Msg
    | TabsMsg (Tabs.Msg Tab)
    | Resized
    | PropertiesMsg Properties.Msg
    | PollPresence
    | GotPresence Int (Result Api.Failure (List Api.Presence))
    | DemoReply
    | DemoPresence Int
    | Demoed Bool (Result Api.Failure ())
    | Write Bool
    | Focused


init : Locale -> State
init l =
    { id = 0
    , detail = Remote.NotAsked
    , macros = Remote.NotAsked
    , conversation = Conversation.init
    , composer = Composer.init 0
    , tabs = Tabs.init "ticket-tabs" ConversationTab
    , properties = Properties.init l
    , notice = Nothing
    , writes = 0
    , presence = []
    }


open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        l =
            Context.locale context

        ( properties, propertiesCmd ) =
            Properties.open l state.properties

        same =
            id == state.id
    in
    ( { state
        | id = id
        , detail =
            if same then
                Remote.refresh state.detail

            else
                Remote.Loading
        , macros = Remote.refresh state.macros
        , composer =
            if same then
                state.composer

            else
                Composer.init id
        , conversation =
            if same then
                state.conversation

            else
                Conversation.init
        , properties = properties
        , notice = Nothing
        , presence =
            if same then
                state.presence

            else
                []
      }
    , Cmd.batch [ fetch l id, pollPresence l id "viewing", Api.get l "/api/macros" Api.macro GotMacros, Cmd.map PropertiesMsg propertiesCmd ]
    )


{-| Tell the server this person has the ticket open (`mode` viewing or replying) and
hear who else has.
-}
pollPresence : Locale -> Int -> String -> Cmd Msg
pollPresence l id mode =
    Api.get l ("/api/tickets/" ++ String.fromInt id ++ "/presence?mode=" ++ mode) Api.presence (GotPresence id)


modeOf : State -> String
modeOf state =
    if Composer.hasText state.composer then
        "replying"

    else
        "viewing"


{-| Presence is asked every 10 s while a ticket is open.
-}
subscriptions : Sub Msg
subscriptions =
    Time.every 10000 (\_ -> PollPresence)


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


{-| `Ctrl+Enter` (Cmd+Enter on a Mac) sends the reply with the default action.
-}
sendShortcut : Msg
sendShortcut =
    ComposerMsg (Composer.SendReply Composer.Default)


{-| `Escape` in the reply box moves the focus out of it.
-}
blurComposer : Msg
blurComposer =
    ComposerMsg Composer.Blur


{-| `r` and `n` (inbox): the reply box in reply or note mode.
-}
writeReply : Msg
writeReply =
    Write False


writeNote : Msg
writeNote =
    Write True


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


{-| The key of a write that may be sent again: a fresh one per attempt.
-}
freshKey : Context -> State -> ( String, State )
freshKey context state =
    ( context.keySeed ++ "-t" ++ String.fromInt (state.writes + 1), { state | writes = state.writes + 1 } )


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    case failureOf msg of
        Just error ->
            if Api.expired error then
                ( state, Cmd.none, Just SessionEnded )

            else
                step context msg state

        Nothing ->
            step context msg state


failureOf : Msg -> Maybe Api.Failure
failureOf msg =
    case msg of
        GotDetail _ (Err error) ->
            Just error

        GotMacros (Err error) ->
            Just error

        Changed _ (Err error) ->
            Just error

        Demoed _ (Err error) ->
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
                stay { state | detail = Remote.settle state.detail (Err error.problem) }

            else
                stay state

        GotMacros result ->
            stay { state | macros = Remote.settle state.macros (Result.mapError .problem result) }

        Retry ->
            let
                ( next, cmd ) =
                    open context state.id state
            in
            ( next, cmd, Nothing )

        Dismiss ->
            stay { state | notice = Nothing }

        AssignToMe ->
            current (\detail -> changeTicket context state detail.ticket { assignee = Just context.user.id, status = nextStatus detail.ticket, waitingOn = Nothing })

        Unassign ->
            current (\detail -> changeTicket context state detail.ticket { assignee = Nothing, status = detail.ticket.status, waitingOn = Nothing })

        SnoozeDay ->
            current
                (\detail ->
                    let
                        until =
                            Time.posixToMillis (Maybe.withDefault (Time.millisToPosix 0) (Settings.now context.settings)) + 24 * 3600 * 1000

                        ( key, keyed ) =
                            freshKey context state
                    in
                    ( keyed, Api.write l "POST" key ("/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/snooze") (E.object [ ( "snoozedUntilAt", E.int until ) ]) Api.detail (Changed detail.ticket.id), Nothing )
                )

        SetStatus status ->
            current (\detail -> changeTicket context state detail.ticket { assignee = detail.ticket.assigneeId, status = status, waitingOn = Nothing })

        SetPending whom ->
            current (\detail -> changeTicket context state detail.ticket { assignee = detail.ticket.assigneeId, status = "pending", waitingOn = Just whom })

        Changed id (Ok detail) ->
            if id == state.id then
                let
                    ( next, cmd ) =
                        loaded l detail { state | notice = Nothing }
                in
                ( next, cmd, Nothing )

            else
                stay state

        Changed id (Err error) ->
            if error.status == 409 && error.code == "conflict" then
                ( { state | notice = Just ( Theme.Warning, Copy.conflict l ) }, fetch l id, Nothing )

            else
                -- A refused move (replyFirst) says why on the status field: show that sentence.
                stay { state | notice = Just ( Theme.Danger, Dict.get "status" error.fields |> Maybe.withDefault error.message ) }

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
                    step context (ComposerMsg (Composer.SetInternal internal)) state
            in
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
            demo context state "/api/demo/customer-reply" (E.object [ ( "ticketId", E.int state.id ) ]) False

        DemoPresence userId ->
            demo context state "/api/demo/presence" (E.object [ ( "ticketId", E.int state.id ), ( "userId", E.int userId ), ( "mode", E.string "replying" ), ( "seconds", E.int 60 ) ]) True

        Demoed asksPresence (Ok ()) ->
            ( state
            , if asksPresence then
                pollPresence l state.id (modeOf state)

              else
                Cmd.none
            , Nothing
            )

        Demoed _ (Err error) ->
            stay { state | notice = Just ( Theme.Danger, error.message ) }

        PropertiesMsg inner ->
            let
                ( properties, cmd, out ) =
                    Properties.update l (context.keySeed ++ "-w" ++ String.fromInt state.writes) inner state.properties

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
    Properties.overlays settings state.properties |> List.map (Overlay.map PropertiesMsg)


{-| A demo menu entry: one POST, then (for presence) an immediate poll.
-}
demo : Context -> State -> String -> E.Value -> Bool -> ( State, Cmd Msg, Maybe Out )
demo context state address body asksPresence =
    let
        ( key, keyed ) =
            freshKey context state
    in
    ( keyed, Api.write (Context.locale context) "POST" key address body Api.empty (Demoed asksPresence), Nothing )


changeTicket : Context -> State -> Api.Ticket -> { assignee : Maybe Int, status : String, waitingOn : Maybe String } -> ( State, Cmd Msg, Maybe Out )
changeTicket context state ticket wanted =
    let
        ( key, keyed ) =
            freshKey context state

        body =
            E.object
                ([ ( "subject", E.string ticket.subject )
                 , ( "status", E.string wanted.status )
                 , ( "priority", E.string ticket.priority )
                 , ( "queueId", E.int ticket.queueId )
                 , ( "assigneeId", Maybe.map E.int wanted.assignee |> Maybe.withDefault E.null )
                 , ( "tags", E.list (.id >> E.int) ticket.tags )
                 , ( "version", E.int ticket.version )
                 ]
                    ++ (case wanted.waitingOn of
                            Just whom ->
                                [ ( "waitingOn", E.string whom ) ]

                            Nothing ->
                                []
                       )
                )
    in
    ( keyed, Api.write (Context.locale context) "PUT" key ("/api/tickets/" ++ String.fromInt ticket.id) body Api.detail (Changed ticket.id), Nothing )


nextStatus : Api.Ticket -> String
nextStatus ticket =
    if ticket.status == "new" then
        "open"

    else
        ticket.status


{-| `listQuery` is the ticket list's query, for the back link.
-}
view : Context -> Route -> String -> State -> Html Msg
view context route listQuery state =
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
                            [ PageHeader.badges (Banner.badges context.settings detail.ticket), PageHeader.actions (actions context detail) ]

                        Nothing ->
                            []
                   )
            )
        , state.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss Dismiss, Alert.settings context.settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Banner.collision context.settings state.presence
        , Layout.stack [ Layout.gap 4, Layout.id "ticket-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "ticket-region", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings context.settings ]
                state.detail
                (content context state)
            )
        ]


{-| Why this person may not change the ticket, or Nothing: the server's `allowed.update`.
-}
blockedReason : Api.Detail -> Maybe String
blockedReason detail =
    case Dict.get "update" detail.allowed of
        Just allow ->
            if allow.ok then
                Nothing

            else
                Just allow.reason

        Nothing ->
            Just ""


actions : Context -> Api.Detail -> List (Html Msg)
actions context detail =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        ticket =
            detail.ticket

        mine =
            Just context.user.id == ticket.assigneeId

        finished =
            ticket.status == "solved" || ticket.status == "closed"

        reason =
            blockedReason detail

        locked =
            case reason of
                Just text ->
                    [ Button.disabled True, Button.title text ]

                Nothing ->
                    []
    in
    [ Link.view [ Link.id "print-link", Link.newTab, Link.settings settings ] (Link.internal (Route.href (Print ticket.id))) (Copy.p l "Skriv ut" "Print")
    , if mine || finished then
        Html.text ""

      else
        Button.view ([ Button.secondary, Button.id "assign-me", Button.icon Icon.users, Button.onClick AssignToMe, Button.settings settings ] ++ locked) (Copy.assignToMe l)
    , if finished then
        Html.text ""

      else if ticket.status == "pending" then
        Button.view ([ Button.secondary, Button.id "back-to-open", Button.onClick (SetStatus "open"), Button.settings settings ] ++ locked) (Copy.Sla.backToOpen l)

      else
        Layout.row [ Layout.gap 2 ]
            [ Button.view ([ Button.secondary, Button.id "pending-customer", Button.onClick (SetPending "customer"), Button.settings settings ] ++ locked) (Copy.Sla.pendingCustomer l)
            , Button.view ([ Button.secondary, Button.id "pending-vendor", Button.onClick (SetPending "vendor"), Button.settings settings ] ++ locked) (Copy.Sla.pendingVendor l)
            ]
    , if finished then
        Button.view ([ Button.secondary, Button.id "reopen", Button.onClick (SetStatus "open"), Button.settings settings ] ++ locked) (Copy.reopen l)

      else
        Button.view
            ([ Button.primary, Button.id "solve", Button.icon Icon.shieldCheck, Button.onClick (SetStatus "solved"), Button.settings settings ]
                ++ (if reason == Nothing && ticket.topicId == Nothing then
                        -- S11: a ticket needs a contact reason to be solved; the edit form below sets it.
                        [ Button.disabled True, Button.title (Copy.Topic.chooseBeforeSolving l) ]

                    else
                        locked
                   )
            )
            (Copy.solve l)
    ]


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
                , Composer.view { settings = settings, toMsg = ComposerMsg, detail = detail, macros = Remote.toMaybe state.macros |> Maybe.withDefault [] } state.composer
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
                        |> Tabs.withPanel (\() -> Facts.related settings detail)
                    ]
                , Tabs.settings settings
                ]
                state.tabs
            ]
        , Layout.stack [ Layout.gap 4, Layout.width 340 ] [ Properties.sidebar settings (blockedReason detail) state.properties detail |> Html.map PropertiesMsg ]
        ]
    ]


{-| The inbox's detail pane: the ticket under a second-level heading, with its badges,
the conversation, the reply box and the properties stacked in one column.
-}
pane : Context -> State -> Html Msg
pane context state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        body detail =
            [ Layout.row [ Layout.gap 2, Layout.wrap ] (Banner.badges settings detail.ticket)
            , Conversation.view settings ConversationMsg state.conversation
            , Composer.view { settings = settings, toMsg = ComposerMsg, detail = detail, macros = Remote.toMaybe state.macros |> Maybe.withDefault [] } state.composer
            , Properties.sidebar settings (blockedReason detail) state.properties detail |> Html.map PropertiesMsg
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
