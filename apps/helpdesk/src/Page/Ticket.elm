module Page.Ticket exposing (Msg, Reply, State, emptyReply, init, nextStatus, open, replyAfterFailure, update, view)

{-| The ticket screen: header, conversation, reply form, the side cards, and below them
the edit and rating forms of `Page.TicketEdit`. The page owns its state: the ticket, the
macros, the reply being written and the notice of a conflict.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Context exposing (Context, Out(..))
import Copy
import Copy.Session as Copy
import Copy.Sla
import Copy.Topic
import Dict exposing (Dict)
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Checkbox as Checkbox
import Klar.DescriptionList as DescriptionList
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Menu as Menu
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.TicketEdit
import Page.TicketSla
import Route exposing (Route(..))
import Ui


type alias State =
    { id : Int
    , detail : Remote Api.Detail
    , macros : Remote (List Api.Macro)
    , macroMenu : Menu.State
    , reply : Reply
    , edit : Page.TicketEdit.State
    , notice : Maybe ( Theme.Tone, String )
    , writes : Int
    }


type Msg
    = GotDetail Int (Result Api.Failure Api.Detail)
    | GotMacros (Result Api.Failure (List Api.Macro))
    | Retry
    | Dismiss
    | ReplyInput String
    | ReplyInternal Bool
    | SendReply
    | Replied Int (Result Api.Failure Api.Detail)
    | AssignToMe
    | SetStatus String
    | SetPending String
    | ApplyMacro Int
    | Changed Int (Result Api.Failure Api.Detail)
    | MacroMenuMsg Menu.Msg
    | EditMsg Page.TicketEdit.Msg


init : Locale -> State
init l =
    { id = 0
    , detail = Remote.NotAsked
    , macros = Remote.NotAsked
    , macroMenu = Menu.init "macro-menu"
    , reply = emptyReply
    , edit = Page.TicketEdit.init l
    , notice = Nothing
    , writes = 0
    }


open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        l =
            Context.locale context

        ( edit, editCmd ) =
            Page.TicketEdit.open l state.edit
    in
    ( { state | id = id, detail = Remote.Loading, macros = Remote.refresh state.macros, reply = emptyReply, edit = edit, notice = Nothing }
    , Cmd.batch [ fetch l id, Api.get l "/api/macros" Api.macro GotMacros, Cmd.map EditMsg editCmd ]
    )


fetch : Locale -> Int -> Cmd Msg
fetch l id =
    Api.get l ("/api/tickets/" ++ String.fromInt id) Api.detail (GotDetail id)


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

        Replied _ (Err error) ->
            Just error

        Changed _ (Err error) ->
            Just error

        _ ->
            Nothing


step : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
step context msg state =
    let
        l =
            Context.locale context

        stay next =
            ( next, Cmd.none, Nothing )

        loaded next detail =
            { next | detail = Remote.Loaded detail, notice = Nothing, edit = Page.TicketEdit.load l detail next.edit }
    in
    case msg of
        GotDetail id result ->
            if id == state.id then
                stay
                    { state
                        | detail = Remote.settle state.detail (Result.mapError .problem result)
                        , edit = result |> Result.map (\detail -> Page.TicketEdit.load l detail state.edit) |> Result.withDefault state.edit
                    }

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

        ReplyInput value ->
            stay (updateReply (\reply -> { reply | body = value, key = Nothing, errors = Dict.remove "body" reply.errors }) state)

        ReplyInternal value ->
            stay (updateReply (\reply -> { reply | internal = value, key = Nothing }) state)

        SendReply ->
            case Remote.toMaybe state.detail of
                Just detail ->
                    if state.reply.pending then
                        stay state

                    else
                        let
                            ( key, keyed ) =
                                case state.reply.key of
                                    Just existing ->
                                        ( existing, state )

                                    Nothing ->
                                        freshKey context state

                            body =
                                E.object
                                    [ ( "body", E.string state.reply.body )
                                    , ( "internal", E.bool state.reply.internal )
                                    , ( "version", E.int detail.ticket.version )
                                    ]
                        in
                        ( updateReply (\reply -> { reply | pending = True, key = Just key, errors = Dict.empty }) keyed
                        , Api.write l "POST" key ("/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/messages") body Api.detail (Replied detail.ticket.id)
                        , Nothing
                        )

                Nothing ->
                    stay state

        Replied id (Ok detail) ->
            if id == state.id then
                stay (loaded { state | reply = emptyReply } detail)

            else
                stay state

        Replied id (Err error) ->
            if id /= state.id then
                stay state

            else if error.status == 409 && error.code == "conflict" then
                ( { state | notice = Just ( Theme.Warning, Copy.conflict l ), reply = replyAfterFailure state.reply error }, fetch l id, Nothing )

            else
                stay { state | reply = replyAfterFailure state.reply error }

        AssignToMe ->
            case Remote.toMaybe state.detail of
                Just detail ->
                    changeTicket context state detail.ticket { assignee = Just context.user.id, status = nextStatus detail.ticket, waitingOn = Nothing }

                Nothing ->
                    stay state

        SetStatus status ->
            case Remote.toMaybe state.detail of
                Just detail ->
                    changeTicket context state detail.ticket { assignee = detail.ticket.assigneeId, status = status, waitingOn = Nothing }

                Nothing ->
                    stay state

        SetPending whom ->
            case Remote.toMaybe state.detail of
                Just detail ->
                    changeTicket context state detail.ticket { assignee = detail.ticket.assigneeId, status = "pending", waitingOn = Just whom }

                Nothing ->
                    stay state

        ApplyMacro macroId ->
            case Remote.toMaybe state.detail of
                Just detail ->
                    let
                        ( key, keyed ) =
                            freshKey context state
                    in
                    ( keyed
                    , Api.write l "POST" key ("/api/tickets/" ++ String.fromInt detail.ticket.id ++ "/macros/" ++ String.fromInt macroId) E.null Api.detail (Changed detail.ticket.id)
                    , Nothing
                    )

                Nothing ->
                    stay state

        Changed id (Ok detail) ->
            if id == state.id then
                stay (loaded state detail)

            else
                stay state

        Changed id (Err error) ->
            if error.status == 409 && error.code == "conflict" then
                ( { state | notice = Just ( Theme.Warning, Copy.conflict l ) }, fetch l id, Nothing )

            else
                -- A refused move (replyFirst) says why on the status field: show that sentence.
                stay { state | notice = Just ( Theme.Danger, Dict.get "status" error.fields |> Maybe.withDefault error.message ) }

        MacroMenuMsg inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner state.macroMenu
            in
            ( { state | macroMenu = menu }, Cmd.map MacroMenuMsg cmd, Nothing )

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
                    ( loaded next detail, mapped, Nothing )

                Page.TicketEdit.Conflict ->
                    ( { next | notice = Just ( Theme.Warning, Copy.conflictKept l ) }, Cmd.batch [ mapped, fetch l state.id ], Nothing )


updateReply : (Reply -> Reply) -> State -> State
updateReply change state =
    { state | reply = change state.reply }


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


type alias Reply =
    { body : String
    , internal : Bool
    , key : Maybe String
    , errors : Dict String String
    , pending : Bool
    }


emptyReply : Reply
emptyReply =
    { body = "", internal = False, key = Nothing, errors = Dict.empty, pending = False }


{-| What the screen can ask Main to do.
-}
type alias Msgs msg =
    { retry : msg
    , dismiss : msg
    , replyInput : String -> msg
    , replyInternal : Bool -> msg
    , sendReply : msg
    , assignToMe : msg
    , setStatus : String -> msg
    , setPending : String -> msg
    , applyMacro : Int -> msg
    , macroMenu : Menu.Msg -> msg
    }


replyAfterFailure : Reply -> Api.Failure -> Reply
replyAfterFailure reply error =
    { reply | pending = False, errors = Dict.insert "body" (Maybe.withDefault error.message (Dict.get "body" error.fields)) Dict.empty }


nextStatus : Api.Ticket -> String
nextStatus ticket =
    if ticket.status == "new" then
        "open"

    else
        ticket.status


type alias Data msg =
    { settings : Settings
    , user : Api.User
    , route : Route
    , notice : Maybe ( Theme.Tone, String )
    , detail : Remote Api.Detail
    , macros : Remote (List Api.Macro)
    , macroMenu : Menu.State
    , reply : Reply
    , listQuery : String
    , extras : Api.Detail -> List (Html msg)
    }


{-| `listQuery` is the ticket list's query, for the back link.
-}
view : Context -> Route -> String -> State -> Html Msg
view context route listQuery state =
    draw
        { retry = Retry
        , dismiss = Dismiss
        , replyInput = ReplyInput
        , replyInternal = ReplyInternal
        , sendReply = SendReply
        , assignToMe = AssignToMe
        , setStatus = SetStatus
        , setPending = SetPending
        , applyMacro = ApplyMacro
        , macroMenu = MacroMenuMsg
        }
        { settings = context.settings
        , user = context.user
        , route = route
        , notice = state.notice
        , detail = state.detail
        , macros = state.macros
        , macroMenu = state.macroMenu
        , reply = state.reply
        , listQuery = listQuery
        , extras =
            \detail ->
                -- The edit and rating forms are drawn only for someone who may change the ticket.
                if blockedReason context.settings context.user detail.ticket /= Nothing then
                    []

                else
                    [ Page.TicketEdit.viewEdit context.settings state.edit |> Html.map EditMsg
                    , Page.TicketEdit.viewCsat context.settings state.edit detail.ticket |> Html.map EditMsg
                    ]
        }


draw : Msgs msg -> Data msg -> Html msg
draw msgs data =
    let
        l =
            Settings.locale data.settings

        title =
            case Remote.toMaybe data.detail of
                Just detail ->
                    "#" ++ String.fromInt detail.ticket.id ++ " " ++ detail.ticket.subject

                Nothing ->
                    Route.title l data.route
    in
    Layout.stack [ Layout.gap 16 ]
        [ PageHeader.view
            ([ PageHeader.title title
             , PageHeader.backLink { href = Route.href (Tickets data.listQuery), label = Copy.back l }
             ]
                ++ (case Remote.toMaybe data.detail of
                        Just detail ->
                            [ PageHeader.badges (badges data.settings detail.ticket), PageHeader.actions (actions msgs data detail) ]

                        Nothing ->
                            []
                   )
            )
        , data.notice
            |> Maybe.map (\( tone, text ) -> Alert.view [ Alert.tone tone, Alert.onDismiss msgs.dismiss, Alert.settings data.settings ] text)
            |> Maybe.withDefault (Html.text "")
        , Layout.stack [ Layout.gap 16, Layout.id "ticket-body" ]
            (RemoteView.view
                [ RemoteView.onRetry msgs.retry, RemoteView.id "ticket-region", RemoteView.loadingLabel (Copy.loadingTicket l), RemoteView.settings data.settings ]
                data.detail
                (content msgs data)
            )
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


{-| Why this person may not change the ticket, or Nothing: the role lacks `ticket.update`,
or the ticket's queue is not one of theirs and the role may not assign anyone. The server
decides (403 `notQueueMember`); this only draws the controls disabled with the reason.
-}
blockedReason : Settings -> Api.User -> Api.Ticket -> Maybe String
blockedReason settings user ticket =
    let
        l =
            Settings.locale settings
    in
    if not (List.member "ticket.update" user.permissions) then
        Just (Copy.needsPermission l "ticket.update")

    else if List.member "ticket.assignAny" user.permissions || List.any (\queue -> queue.id == ticket.queueId) user.queues then
        Nothing

    else
        Just (Copy.notQueueMember l ticket.queue)


lockAttrs : Maybe String -> List (Button.Attribute msg)
lockAttrs reason =
    case reason of
        Just text ->
            [ Button.disabled True, Button.title text ]

        Nothing ->
            []


actions : Msgs msg -> Data msg -> Api.Detail -> List (Html msg)
actions msgs data detail =
    let
        l =
            Settings.locale data.settings

        ticket =
            detail.ticket

        mine =
            Just data.user.id == ticket.assigneeId

        finished =
            ticket.status == "solved" || ticket.status == "closed"

        reason =
            blockedReason data.settings data.user ticket

        locked =
            lockAttrs reason
    in
    [ if mine || finished then
        Html.text ""

      else
        Button.view ([ Button.secondary, Button.id "assign-me", Button.icon Icon.users, Button.onClick msgs.assignToMe, Button.settings data.settings ] ++ locked) (Copy.assignToMe l)
    , if finished then
        Html.text ""

      else if ticket.status == "pending" then
        Button.view ([ Button.secondary, Button.id "back-to-open", Button.onClick (msgs.setStatus "open"), Button.settings data.settings ] ++ locked) (Copy.Sla.backToOpen l)

      else
        Layout.row [ Layout.gap 8 ]
            [ Button.view ([ Button.secondary, Button.id "pending-customer", Button.onClick (msgs.setPending "customer"), Button.settings data.settings ] ++ locked) (Copy.Sla.pendingCustomer l)
            , Button.view ([ Button.secondary, Button.id "pending-vendor", Button.onClick (msgs.setPending "vendor"), Button.settings data.settings ] ++ locked) (Copy.Sla.pendingVendor l)
            ]
    , if finished then
        Button.view ([ Button.secondary, Button.id "reopen", Button.onClick (msgs.setStatus "open"), Button.settings data.settings ] ++ locked) (Copy.reopen l)

      else
        Button.view
            ([ Button.primary, Button.id "solve", Button.icon Icon.shieldCheck, Button.onClick (msgs.setStatus "solved"), Button.settings data.settings ]
                ++ (if reason == Nothing && ticket.topicId == Nothing then
                        -- S11: a ticket needs a contact reason to be solved; the edit form below sets it.
                        [ Button.disabled True, Button.title (Copy.Topic.chooseBeforeSolving l) ]

                    else
                        locked
                   )
            )
            (Copy.solve l)
    , case data.macros of
        Remote.Loaded macros ->
            if List.isEmpty macros || ticket.status == "closed" || reason /= Nothing then
                Html.text ""

            else
                Menu.view msgs.macroMenu
                    [ Menu.label (Copy.macroMenu l)
                    , Menu.items (List.map (\m -> Menu.item m.name (msgs.applyMacro m.id)) macros)
                    , Menu.settings data.settings
                    ]
                    data.macroMenu

        _ ->
            Html.text ""
    ]


content : Msgs msg -> Data msg -> Api.Detail -> List (Html msg)
content msgs data detail =
    let
        l =
            Settings.locale data.settings
    in
    [ Layout.row [ Layout.gap 24, Layout.alignStart, Layout.wrap ]
        [ Layout.stack [ Layout.gap 16, Layout.grow, Layout.maxWidth 860 ]
            (Text.headingAt 2 (Copy.thread l)
                :: (if List.isEmpty detail.messages then
                        [ Text.muted (Copy.noMessages l) ]

                    else
                        List.map (messageCard data.settings) detail.messages
                   )
                ++ (replyForm msgs data detail :: data.extras detail)
            )
        , Layout.stack [ Layout.gap 16, Layout.width 340 ] (sidebar data.settings detail)
        ]
    ]


messageCard : Settings -> Api.Message -> Html msg
messageCard settings message =
    let
        l =
            Settings.locale settings

        who =
            message.authorName
                ++ (if message.authorKind == "customer" then
                        " (" ++ String.toLower (Copy.customer l) ++ ")"

                    else
                        ""
                   )
    in
    Card.view
        ([ Card.title who, Card.headingLevel 3, Card.subtitle (Fmt.dateTime settings message.createdAt) ]
            ++ (if message.internal then
                    [ Card.accent Theme.Warning, Card.actions [ Badge.status Theme.Warning (Copy.internalNote l) ] ]

                else
                    []
               )
        )
        [ Markdown.view [ Markdown.settings settings, Markdown.headingOffset 3, Markdown.idPrefix ("message-" ++ String.fromInt message.id) ] message.body ]


replyForm : Msgs msg -> Data msg -> Api.Detail -> Html msg
replyForm msgs data detail =
    let
        l =
            Settings.locale data.settings

        reason =
            blockedReason data.settings data.user detail.ticket

        closed =
            detail.ticket.status == "closed" || reason /= Nothing

        reply =
            data.reply
    in
    Card.view [ Card.title (Copy.reply l), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 12 ]
            [ case reason of
                Just text ->
                    Alert.view [ Alert.tone Theme.Info, Alert.settings data.settings ] text

                Nothing ->
                    Html.text ""
            , TextArea.view
                [ TextArea.id "reply-body"
                , TextArea.label (Copy.replyLabel l)
                , TextArea.hint (Copy.replyHint l)
                , TextArea.placeholder (Copy.replyPlaceholder l)
                , TextArea.value reply.body
                , TextArea.onInput msgs.replyInput
                , TextArea.onCtrlEnter msgs.sendReply
                , TextArea.minRows 4
                , TextArea.disabled closed
                , TextArea.errorMaybe (Dict.get "body" reply.errors)
                , TextArea.settings data.settings
                ]
            , Checkbox.view [ Checkbox.label (Copy.addNote l), Checkbox.checked reply.internal, Checkbox.onCheck msgs.replyInternal, Checkbox.id "reply-internal" ]
            , Layout.row [ Layout.gap 8 ]
                [ Button.view
                    [ Button.primary, Button.id "send-reply", Button.icon Icon.messageSquare, Button.onClick msgs.sendReply, Button.loading reply.pending, Button.disabled closed, Button.settings data.settings ]
                    (if reply.pending then
                        Copy.sending l

                     else if reply.internal then
                        Copy.addNote l |> String.split " (" |> List.head |> Maybe.withDefault (Copy.send l)

                     else
                        Copy.send l
                    )
                ]
            ]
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
    , Page.TicketSla.view settings ticket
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
            [ Layout.stack [ Layout.gap 8 ]
                (List.map
                    (\b ->
                        Layout.row [ Layout.gap 8, Layout.alignBaseline ]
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
            [ Layout.stack [ Layout.gap 8 ]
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
