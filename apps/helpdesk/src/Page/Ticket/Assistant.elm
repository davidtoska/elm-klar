module Page.Ticket.Assistant exposing (Msg(..), Out(..), State, approveAll, hint, init, open, openMsg, show, side, update)

{-| The Assistant tab of the ticket's right column (S35): the simulated assistant's
proposals in `AiReview` under a banner that says it is rule-based and calls nothing outside.
The tab sits beside the Details tab, which is the properties column of `Page.Ticket.Properties`.

The proposals come from `/api/tickets/{id}/suggestions`. A proposal made at an older version of
the ticket than the one on screen is stale (the server moves the ones left open along when it
applies a decision): the review is replaced by a notice and a button
that makes new proposals. Decisions go to the server in one request (every proposal of the
review is decided, or `Approve all` approves each); a 409 means the ticket moved on and
nothing was saved.

-}

import Api
import Api.Assist as Api
import Api.Tickets as Api
import Context exposing (Context)
import Copy exposing (priorityName, statusName)
import Copy.Assist as Assist
import Dict
import Html exposing (Html)
import Klar.AiReview as Review
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Ticket.Chat as Chat
import Route exposing (Route(..))


type Side
    = DetailsTab
    | AssistantTab


type alias State =
    { id : Int
    , tabs : Tabs.State Side
    , answer : Remote Api.Answer
    , review : Review.State
    , saving : Bool
    , error : Maybe String
    , saved : Bool
    , keys : KlarApi.Keys
    , chat : Chat.State
    }


type Msg
    = Got Int (Result Remote.Problem Api.Answer)
    | Generate
    | Generated Int (KlarApi.Reply Api.Answer)
    | ReviewMsg Review.Msg
    | Save (List (Review.Decision Int))
    | ApproveAll
    | Saved Int (KlarApi.Reply Api.Answer)
    | TabsMsg (Tabs.Msg Side)
    | Open
    | ChatMsg Chat.Msg


{-| `Leave` is for Main (the session ended, another address); `Reply` is text for the reply box.
-}
type Out
    = Stay
    | Refetch
    | Leave Context.Out
    | Reply String


init : KlarApi.Keys -> State
init before =
    let
        ( keys, part ) =
            Api.parts before
    in
    { id = 0
    , tabs = Tabs.init "ticket-side-tabs" DetailsTab
    , answer = Remote.NotAsked
    , review = Review.init "assist-review"
    , saving = False
    , error = Nothing
    , saved = False
    , keys = keys
    , chat = Chat.init (part "chat")
    }


{-| The ticket opened (or opened again): its proposals are read; another ticket starts clean.
-}
open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        same =
            id == state.id

        fresh =
            init state.keys

        base =
            if same then
                { state | answer = Remote.refresh state.answer }

            else
                { fresh | id = id, answer = Remote.Loading }

        ( chat, chatCmd ) =
            Chat.open context id state.chat
    in
    if context.can "assist.use" then
        ( { base | chat = chat }
        , Cmd.batch [ Api.get (Context.locale context) (path id) Api.answer (Got id), Cmd.map ChatMsg chatCmd ]
        )

    else
        ( base, Cmd.none )


path : Int -> String
path id =
    "/api/tickets/" ++ String.fromInt id ++ "/suggestions"


{-| The Assistant tab is the one in front (the deep link and the `.` key).
-}
show : State -> State
show state =
    { state | tabs = Tabs.setActive AssistantTab state.tabs }


{-| The `.` key: show the assistant on the ticket's own page.
-}
openMsg : Msg
openMsg =
    Open


{-| The `Shift+.` key: approve every proposal of the ticket at once.
-}
approveAll : Msg
approveAll =
    ApproveAll


update : Context -> Msg -> State -> ( State, Cmd Msg, Out )
update context msg state =
    let
        l =
            Context.locale context

        sent ( next, cmd ) =
            ( { next | error = Nothing, saved = False }, cmd, Stay )

        decide decisions =
            sent (Api.write l { method = "POST", url = path state.id ++ "/decisions", body = Just (Api.decisionsBody decisions) } Api.answer (Saved state.id) state)

        failed id error next =
            if id /= next.id then
                ( next, Cmd.none, Stay )

            else if KlarApi.sessionEnded error then
                ( next, Cmd.none, Leave Context.SessionEnded )

            else if KlarApi.code error == "stale" then
                ( { next | saving = False, error = Just (Assist.staleAfterSave l) }, Cmd.none, Refetch )

            else
                ( { next | saving = False, error = Just (Api.message l error) }, Cmd.none, Stay )
    in
    case msg of
        Got id (Ok answer) ->
            if id == state.id then
                ( { state | answer = Remote.Loaded answer }, Cmd.none, Stay )

            else
                ( state, Cmd.none, Stay )

        Got id (Err error) ->
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else if KlarApi.sessionEnded error then
                ( state, Cmd.none, Leave Context.SessionEnded )

            else
                ( { state | answer = Remote.settle state.answer (Err error) }, Cmd.none, Stay )

        Generate ->
            sent (Api.writeAnew l { method = "POST", url = path state.id, body = Nothing } Api.answer (Generated state.id) state)

        Generated id reply ->
            case Api.settle reply state of
                ( settled, Ok answer ) ->
                    if id == settled.id then
                        ( { settled | answer = Remote.Loaded answer, review = Review.reset settled.review }, Cmd.none, Stay )

                    else
                        ( settled, Cmd.none, Stay )

                ( settled, Err error ) ->
                    failed id error settled

        ReviewMsg inner ->
            let
                ( review, cmd ) =
                    Review.update inner state.review
            in
            ( { state | review = review }, Cmd.map ReviewMsg cmd, Stay )

        Save decisions ->
            let
                ( next, cmd, out ) =
                    decide (List.filterMap decisionOf decisions)
            in
            ( { next | saving = True }, cmd, out )

        ApproveAll ->
            case Remote.toMaybe state.answer of
                Just answer ->
                    case Api.pending answer of
                        [] ->
                            ( state, Cmd.none, Stay )

                        some ->
                            let
                                ( next, cmd, out ) =
                                    decide (List.map (\s -> { id = s.id, revision = s.revision, approved = True, reason = "" }) some)
                            in
                            ( { next | saving = True }, cmd, out )

                Nothing ->
                    ( state, Cmd.none, Stay )

        Saved id reply ->
            case Api.settle reply state of
                ( settled, Ok answer ) ->
                    if id == settled.id then
                        ( { settled | answer = Remote.Loaded answer, review = Review.reset settled.review, saving = False, saved = True }, Cmd.none, Refetch )

                    else
                        ( settled, Cmd.none, Stay )

                ( settled, Err error ) ->
                    failed id error settled

        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner state.tabs
            in
            ( { state | tabs = tabs }, Cmd.map TabsMsg cmd, Stay )

        Open ->
            if state.id == 0 then
                ( state, Cmd.none, Stay )

            else
                ( show state, Cmd.none, Leave (Context.Go (TicketAssist state.id)) )

        ChatMsg inner ->
            let
                ( chat, cmd, out ) =
                    Chat.update context inner state.chat
            in
            ( { state | chat = chat }
            , Cmd.map ChatMsg cmd
            , case out of
                Chat.Stay ->
                    Stay

                Chat.Expired ->
                    Leave Context.SessionEnded

                Chat.Reply text ->
                    Reply text
            )


decisionOf : Review.Decision Int -> Maybe { id : Int, revision : Int, approved : Bool, reason : String }
decisionOf d =
    String.toInt d.revision |> Maybe.map (\revision -> { id = d.id, revision = revision, approved = d.approved, reason = d.reason })



-- VIEW


{-| The right column: Details (given) and Assistant tabs.
-}
side : { settings : Settings, allowed : Bool, name : String, toMsg : Msg -> msg, detail : Api.Detail, details : Html msg } -> State -> Html msg
side cfg state =
    if not cfg.allowed then
        cfg.details

    else
        sideTabs cfg state


sideTabs : { a | settings : Settings, name : String, toMsg : Msg -> msg, detail : Api.Detail, details : Html msg } -> State -> Html msg
sideTabs cfg state =
    let
        l =
            Settings.locale cfg.settings

        count =
            Remote.toMaybe state.answer
                |> Maybe.map (Api.pending >> List.length)
                |> Maybe.withDefault 0

        assistant =
            Tabs.tab AssistantTab (Assist.assistantTab l)
                |> Tabs.withPanel (\() -> Html.map cfg.toMsg (panel cfg.settings cfg.name cfg.detail state))
    in
    Tabs.view (TabsMsg >> cfg.toMsg)
        [ Tabs.ariaLabel (Assist.sideTabs l)
        , Tabs.tabs
            [ Tabs.tab DetailsTab (Assist.detailsTab l) |> Tabs.withPanel (\() -> cfg.details)
            , if count > 0 then
                Tabs.withCount count assistant

              else
                assistant
            ]
        , Tabs.settings cfg.settings
        ]
        state.tabs


panel : Settings -> String -> Api.Detail -> State -> Html Msg
panel settings name detail state =
    let
        l =
            Settings.locale settings

        content answer =
            let
                waiting =
                    Api.pending answer

                stale =
                    -- After a decision the proposals left are ahead of the ticket on the page until it is fetched.
                    List.any (\s -> s.revision < detail.ticket.version) waiting
            in
            [ proposals settings state answer waiting stale
            , history settings answer
            ]
    in
    Layout.stack [ Layout.gap 3 ]
        (Alert.view [ Alert.tone Theme.Info, Alert.id "assist-banner", Alert.settings settings ] (Assist.banner l)
            :: (case state.error of
                    Just text ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.id "assist-error", Alert.settings settings ] text ]

                    Nothing ->
                        if state.saved then
                            [ Alert.view [ Alert.tone Theme.Success, Alert.id "assist-saved", Alert.polite, Alert.settings settings ] (Assist.applied l) ]

                        else
                            []
               )
            ++ RemoteView.view [ RemoteView.onRetry Generate, RemoteView.id "assist-region", RemoteView.settings settings ] state.answer content
            ++ [ Text.caption (Assist.chatHint l)
               , Html.map ChatMsg
                    (Chat.view
                        { settings = settings
                        , name = name
                        , mayReply = Dict.get "reply" detail.allowed |> Maybe.map .ok |> Maybe.withDefault False
                        }
                        state.chat
                    )
               ]
        )


proposals : Settings -> State -> Api.Answer -> List Api.Suggestion -> Bool -> Html Msg
proposals settings state answer waiting stale =
    let
        l =
            Settings.locale settings

        button id label attrs =
            Button.view ([ Button.id id, Button.onClick Generate, Button.settings settings ] ++ attrs) label
    in
    if stale then
        Layout.stack [ Layout.gap 2 ]
            [ Alert.view [ Alert.tone Theme.Warning, Alert.id "assist-stale", Alert.settings settings ] (Assist.stale l)
            , button "assist-generate" (Assist.generateAgain l) [ Button.primary, Button.disabled state.saving ]
            ]

    else if List.isEmpty waiting then
        Layout.stack [ Layout.gap 2 ]
            [ Text.caption
                (if List.isEmpty answer.items then
                    Assist.nothing l

                 else
                    Assist.nothingToSay l
                )
            , button "assist-generate" (Assist.generate l) [ Button.primary ]
            ]

    else
        Layout.stack [ Layout.gap 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.id "assist-approve-all", Button.secondary, Button.disabled state.saving, Button.onClick ApproveAll, Button.settings settings ] (Assist.approveAll l)
                , button "assist-generate" (Assist.generateAgain l) [ Button.secondary, Button.disabled state.saving ]
                ]
            , Review.view ReviewMsg
                [ Review.onSubmit Save, Review.saving state.saving, Review.errorMaybe Nothing, Review.onRetry Generate, Review.settings settings ]
                { label = Assist.reviewLabel l, ids = Ids.int, proposals = Remote.Loaded (List.map (toProposal l) waiting) }
                state.review
            ]


toProposal : Locale -> Api.Suggestion -> Review.Proposal Int
toProposal l s =
    Review.proposal
        { id = s.id
        , revision = String.fromInt s.revision
        , title = Assist.kind l s.kind
        , before = inWords l s.kind s.before
        , after = inWords l s.kind s.after
        , rationale = s.rationale
        , sources = List.map (toSource l) s.sources
        }


{-| A priority comes as its code, everything else as text.
-}
inWords : Locale -> String -> String -> String
inWords l kind text =
    if kind == "priority" then
        priorityName l text

    else
        text


toSource : Locale -> Api.Source -> Review.Source
toSource l s =
    if s.kind == "macro" then
        Review.source { label = Assist.macroSource l s.title, url = "", excerpt = "" }

    else if s.kind == "article" then
        Review.source { label = Assist.articleSource l s.title, url = Route.href (KbArticle s.id), excerpt = s.excerpt }

    else
        Review.source { label = Assist.ticketSource l s.id s.title, url = Route.href (Ticket s.id), excerpt = statusName l s.excerpt }


{-| What was decided before: one line each.
-}
history : Settings -> Api.Answer -> Html Msg
history settings answer =
    let
        l =
            Settings.locale settings

        line s =
            case ( s.decidedBy, s.approved ) of
                ( Just who, Just True ) ->
                    Just (Text.caption (Assist.approvedBy l who (Assist.kind l s.kind ++ ": " ++ inWords l s.kind s.after)))

                ( Just who, _ ) ->
                    Just (Text.caption (Assist.rejectedBy l who (Assist.kind l s.kind ++ ": " ++ inWords l s.kind s.after) s.reason))

                _ ->
                    Nothing

        lines =
            List.filterMap line answer.items |> List.reverse |> List.take 8
    in
    if List.isEmpty lines then
        Html.text ""

    else
        Layout.stack [ Layout.gap 1 ] (Text.strong (Assist.history l) :: lines)


{-| The inbox's one line for an unassigned ticket: what the assistant would propose, and a
link to the page with the assistant open.
-}
hint : Settings -> Api.Ticket -> State -> Html msg
hint settings ticket state =
    let
        l =
            Settings.locale settings
    in
    case ( ticket.assigneeId, Remote.toMaybe state.answer ) of
        ( Nothing, Just answer ) ->
            if answer.hint == "" || state.id /= ticket.id then
                Html.text ""

            else
                Layout.row [ Layout.gap 2, Layout.wrap ]
                    [ Text.caption (Assist.hintLine l answer.hint)
                    , Link.view [ Link.id "assist-hint-link", Link.settings settings ] (Link.internal (Route.href (TicketAssist ticket.id))) (Assist.openAssistant l)
                    ]

        _ ->
            Html.text ""
