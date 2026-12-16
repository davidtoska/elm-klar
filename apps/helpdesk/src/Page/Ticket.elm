module Page.Ticket exposing (Msg, State, blurComposer, demoCustomerReply, demoPresence, init, open, openMacros, resized, sendShortcut, subscriptions, update, view)

{-| The ticket screen: the header with its actions, tabs (Conversation, SLA) on the left
and the side cards on the right. The conversation lives in `Page.Ticket.Conversation`, the
reply box in `Page.Ticket.Composer`; S2b's edit and rating forms of `Page.TicketEdit` stay
under the conversation until S15 replaces them with the properties column.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Context exposing (Context, Out(..))
import Copy
import Copy.Collision
import Copy.Conversation
import Copy.Session as Copy
import Copy.Sla
import Copy.Topic
import Dict
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Ticket.Composer as Composer
import Page.Ticket.Conversation as Conversation
import Page.TicketEdit
import Page.TicketSla
import Route exposing (Route(..))
import Time
import Ui


type Tab
    = ConversationTab
    | SlaTab


type alias State =
    { id : Int
    , detail : Remote Api.Detail
    , macros : Remote (List Api.Macro)
    , conversation : Conversation.State
    , composer : Composer.State
    , tabs : Tabs.State Tab
    , edit : Page.TicketEdit.State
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
    | SetStatus String
    | SetPending String
    | Changed Int (Result Api.Failure Api.Detail)
    | ConversationMsg Conversation.Msg
    | ComposerMsg Composer.Msg
    | TabsMsg (Tabs.Msg Tab)
    | Resized
    | EditMsg Page.TicketEdit.Msg
    | PollPresence
    | GotPresence Int (Result Api.Failure (List Api.Presence))
    | DemoReply
    | DemoPresence Int
    | Demoed Bool (Result Api.Failure ())


init : Locale -> State
init l =
    { id = 0
    , detail = Remote.NotAsked
    , macros = Remote.NotAsked
    , conversation = Conversation.init
    , composer = Composer.init 0
    , tabs = Tabs.init "ticket-tabs" ConversationTab
    , edit = Page.TicketEdit.init l
    , notice = Nothing
    , writes = 0
    , presence = []
    }


open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        l =
            Context.locale context

        ( edit, editCmd ) =
            Page.TicketEdit.open l state.edit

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
        , edit = edit
        , notice = Nothing
        , presence =
            if same then
                state.presence

            else
                []
      }
    , Cmd.batch [ fetch l id, pollPresence l id "viewing", Api.get l "/api/macros" Api.macro GotMacros, Cmd.map EditMsg editCmd ]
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


{-| A ticket answer arrived: the conversation, the reply box and the edit form follow it.
-}
loaded : Locale -> Api.Detail -> State -> ( State, Cmd Msg )
loaded l detail state =
    let
        ( conversation, cmd ) =
            Conversation.load detail state.conversation
    in
    ( { state
        | detail = Remote.Loaded detail
        , conversation = conversation
        , composer = Composer.load detail state.composer
        , edit = Page.TicketEdit.load l detail state.edit
      }
    , Cmd.map ConversationMsg cmd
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

        EditMsg inner ->
            let
                ( edit, cmd, out ) =
                    Page.TicketEdit.update l (context.keySeed ++ "-e" ++ String.fromInt state.writes) inner state.edit

                next =
                    { state | edit = edit }

                mapped =
                    Cmd.map EditMsg cmd
            in
            case out of
                Page.TicketEdit.Stay ->
                    ( next, mapped, Nothing )

                Page.TicketEdit.Expired ->
                    ( next, mapped, Just SessionEnded )

                Page.TicketEdit.Updated detail ->
                    let
                        ( after, cmd2 ) =
                            loaded l detail next
                    in
                    ( after, Cmd.batch [ mapped, cmd2 ], Nothing )

                Page.TicketEdit.Conflict ->
                    ( { next | notice = Just ( Theme.Warning, Copy.conflictKept l ) }, Cmd.batch [ mapped, fetch l state.id ], Nothing )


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
                            [ PageHeader.badges (badges context.settings detail.ticket), PageHeader.actions (actions context detail) ]

                        Nothing ->
                            []
                   )
            )
        , state.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss Dismiss, Alert.settings context.settings ] text)
            |> Maybe.withDefault (Html.text "")
        , collisionBanner context.settings state.presence
        , Layout.stack [ Layout.gap 4, Layout.id "ticket-body" ]
            (RemoteView.view
                [ RemoteView.onRetry Retry, RemoteView.id "ticket-region", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings context.settings ]
                state.detail
                (content context state)
            )
        ]


{-| Who else has the ticket open: avatars, what they do, and the time of a draft. A polite
live region, so a screen reader finishes its sentence first.
-}
collisionBanner : Settings -> List Api.Presence -> Html msg
collisionBanner settings others =
    let
        l =
            Settings.locale settings

        line other =
            Layout.stack [ Layout.gap 0 ]
                (Text.strong
                    (if other.mode == "replying" then
                        Copy.Collision.replyingLine l other.name

                     else
                        Copy.Collision.viewingLine l other.name
                    )
                    :: (case other.draftAt of
                            Just at ->
                                [ Text.caption (Copy.Collision.draftFrom l other.name (Format.time (Settings.zone settings) at)) ]

                            Nothing ->
                                []
                       )
                )
    in
    if List.isEmpty others then
        Html.text ""

    else
        Alert.viewWith
            [ Alert.tone Theme.Warning
            , Alert.polite
            , Alert.id "collision-banner"
            , Alert.settings settings
            ]
            [ Layout.row [ Layout.gap 3, Layout.alignCenter ]
                [ Avatar.group [ Avatar.maxShown 3, Avatar.settings settings ] (List.map (\o -> Avatar.entry o.name) others)
                , Layout.stack [ Layout.gap 2 ] (List.map line others)
                ]
            ]


badges : Settings -> Api.Ticket -> List (Html msg)
badges settings ticket =
    let
        l =
            Settings.locale settings
    in
    [ Badge.status (Fmt.statusTone ticket.status) (Copy.statusName l ticket.status)
    , Badge.status (Fmt.priorityTone ticket.priority) (Copy.priorityName l ticket.priority)
    , Ui.slaChip settings ticket
    ]
        ++ (case Copy.Topic.ofTicket l ticket of
                Just name ->
                    [ Badge.status Theme.Neutral name ]

                Nothing ->
                    []
           )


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
    [ if mine || finished then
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
                ([ Conversation.view settings ConversationMsg state.conversation
                 , Composer.view { settings = settings, toMsg = ComposerMsg, detail = detail, macros = Remote.toMaybe state.macros |> Maybe.withDefault [] } state.composer
                 ]
                    ++ extras context state detail
                )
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
                    ]
                , Tabs.settings settings
                ]
                state.tabs
            ]
        , Layout.stack [ Layout.gap 4, Layout.width 340 ] (sidebar settings detail)
        ]
    ]


{-| The edit and rating forms are drawn only for someone who may change the ticket.
-}
extras : Context -> State -> Api.Detail -> List (Html Msg)
extras context state detail =
    if blockedReason detail /= Nothing then
        []

    else
        [ Page.TicketEdit.viewEdit context.settings state.edit |> Html.map EditMsg
        , Page.TicketEdit.viewCsat context.settings state.edit detail.ticket |> Html.map EditMsg
        ]


sidebar : Settings -> Api.Detail -> List (Html msg)
sidebar settings detail =
    let
        l =
            Settings.locale settings

        ticket =
            detail.ticket

        customer =
            detail.customer
    in
    [ Card.view [ Card.title (Copy.details l), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.text (Copy.queue l) ticket.queue
            , DescriptionList.maybe (Copy.filterAssignee l) ticket.assignee
            , DescriptionList.text (Copy.channel l) ticket.channel
            , DescriptionList.text (Copy.firstResponse l)
                (case ticket.firstRespondedAt of
                    Just at ->
                        Fmt.dateTime settings at

                    Nothing ->
                        Fmt.due settings ticket.firstResponseDueAt
                )
            , DescriptionList.text (Copy.resolution l) (Fmt.dateTime settings ticket.resolutionDueAt)
            , DescriptionList.text (Copy.createdAt l) (Fmt.dateTime settings ticket.createdAt)
            , DescriptionList.text (Copy.updatedAt l) (Fmt.dateTime settings ticket.updatedAt)
            , DescriptionList.values (Copy.tags l) (List.map (\tag -> Badge.view [ Badge.settings settings ] tag.name) ticket.tags)
            ]
        ]
    , Card.view [ Card.title (Copy.customer l), Card.headingLevel 2, Card.subtitle (Copy.customerTickets l customer.tickets customer.open) ]
        [ DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.text (Locale.pick l { nb = "Navn", en = "Name" }) customer.name
            , DescriptionList.text (Copy.email l) customer.email
            , DescriptionList.text (Copy.phone l) customer.phone
            , DescriptionList.text (Copy.org l) customer.org
            ]
        ]
    , Card.view [ Card.title (Copy.related l), Card.headingLevel 2 ]
        (if List.isEmpty detail.related then
            [ Text.muted (Copy.noRelated l) ]

         else
            [ Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\b ->
                        Layout.row [ Layout.gap 2, Layout.alignBaseline ]
                            [ Html.a [ Attr.href (Route.href (Ticket b.id)) ] [ Html.text ("#" ++ String.fromInt b.id ++ " " ++ b.subject) ]
                            , Badge.status (Fmt.statusTone b.status) (Copy.statusName l b.status)
                            ]
                    )
                    detail.related
                )
            ]
        )
    , Card.view [ Card.title (Copy.history l), Card.headingLevel 2 ]
        (if List.isEmpty detail.history then
            [ Text.muted "—" ]

         else
            [ Layout.stack [ Layout.gap 2 ]
                (List.map
                    (\h ->
                        Layout.stack [ Layout.gap 0 ]
                            [ Text.strong (h.actor ++ " · " ++ h.action)
                            , Text.caption
                                (Fmt.dateTime settings h.at
                                    ++ (if String.isEmpty h.detail then
                                            ""

                                        else
                                            " · " ++ h.detail
                                       )
                                )
                            ]
                    )
                    detail.history
                )
            ]
        )
    ]
