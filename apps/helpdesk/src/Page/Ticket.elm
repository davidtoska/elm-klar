module Page.Ticket exposing (Data, Msgs, Reply, emptyReply, nextStatus, replyAfterFailure, view)

{-| The ticket screen: header, conversation, reply form and the side cards. The messages
and the state live in Main; this module draws them.
-}

import Api
import Copy
import Dict exposing (Dict)
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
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
import Route exposing (Route(..))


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
    , user : Maybe Api.User
    , route : Route
    , notice : Maybe ( Theme.Tone, String )
    , detail : Remote Api.Detail
    , macros : Remote (List Api.Macro)
    , macroMenu : Menu.State
    , reply : Reply
    , listQuery : String
    , extras : Api.Detail -> List (Html msg)
    }


view : Msgs msg -> Data msg -> Html msg
view msgs data =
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
                            [ PageHeader.badges (badges l detail.ticket), PageHeader.actions (actions msgs data detail) ]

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
                (body msgs data)
            )
        ]


badges : Locale -> Api.Ticket -> List (Html msg)
badges l ticket =
    [ Badge.status (Fmt.statusTone ticket.status) (Copy.statusName l ticket.status)
    , Badge.status (Fmt.priorityTone ticket.priority) (Copy.priorityName l ticket.priority)
    , Badge.status (Fmt.slaTone ticket.sla) ("SLA: " ++ Copy.slaName l ticket.sla)
    ]


actions : Msgs msg -> Data msg -> Api.Detail -> List (Html msg)
actions msgs data detail =
    let
        l =
            Settings.locale data.settings

        ticket =
            detail.ticket

        mine =
            Maybe.map .id data.user == ticket.assigneeId

        finished =
            ticket.status == "solved" || ticket.status == "closed"
    in
    [ if mine || finished then
        Html.text ""

      else
        Button.view [ Button.secondary, Button.id "assign-me", Button.icon Icon.users, Button.onClick msgs.assignToMe, Button.settings data.settings ] (Copy.assignToMe l)
    , if finished then
        Button.view [ Button.secondary, Button.id "reopen", Button.onClick (msgs.setStatus "open"), Button.settings data.settings ] (Copy.reopen l)

      else
        Button.view [ Button.primary, Button.id "solve", Button.icon Icon.shieldCheck, Button.onClick (msgs.setStatus "solved"), Button.settings data.settings ] (Copy.solve l)
    , case data.macros of
        Remote.Loaded macros ->
            if List.isEmpty macros || ticket.status == "closed" then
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


body : Msgs msg -> Data msg -> Api.Detail -> List (Html msg)
body msgs data detail =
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

        closed =
            detail.ticket.status == "closed"

        reply =
            data.reply
    in
    Card.view [ Card.title (Copy.reply l), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 12 ]
            [ TextArea.view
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
