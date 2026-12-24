module Page.Ticket.Assistant exposing (Msg(..), Out(..), State, approveAll, hint, init, open, openMsg, show, side, update)

{-| The Assistant tab of the ticket's right column (S35): the simulated assistant's
proposals in `AiReview` under a banner that says it is rule-based and calls nothing outside.
The tab sits beside the Details tab, which is the properties column of `Page.Ticket.Properties`.

The proposals come from `/api/tickets/{id}/suggestions`. A proposal made at another version of
the ticket than the one on screen is stale: the review is replaced by a notice and a button
that makes new proposals. Decisions go to the server in one request (every proposal of the
review is decided, or `Approve all` approves each); a 409 means the ticket moved on and
nothing was saved.

-}

import Api
import Api.Assist as Api
import Api.Tickets as Api
import Context exposing (Context)
import Copy.Assist as Copy
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.AiReview as Review
import Klar.Alert as Alert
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
    , writes : Int
    , chat : Chat.State
    }


type Msg
    = Got Int (Result Api.Failure Api.Answer)
    | Generate
    | Generated Int (Result Api.Failure Api.Answer)
    | ReviewMsg Review.Msg
    | Save (List (Review.Decision Int))
    | ApproveAll
    | Saved Int (Result Api.Failure Api.Answer)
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


init : State
init =
    { id = 0
    , tabs = Tabs.init "ticket-side-tabs" DetailsTab
    , answer = Remote.NotAsked
    , review = Review.init "assist-review"
    , saving = False
    , error = Nothing
    , saved = False
    , writes = 0
    , chat = Chat.init
    }


{-| The ticket opened (or opened again): its proposals are read; another ticket starts clean.
-}
open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    let
        same =
            id == state.id

        base =
            if same then
                { state | answer = Remote.refresh state.answer }

            else
                { init | id = id, answer = Remote.Loading }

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

        key =
            context.keySeed ++ "-a" ++ String.fromInt (state.writes + 1)

        send request body toMsg =
            ( { state | writes = state.writes + 1, error = Nothing, saved = False }
            , Api.write l "POST" key request body Api.answer (toMsg state.id)
            , Stay
            )

        failed id error =
            if id /= state.id then
                ( state, Cmd.none, Stay )

            else if Api.expired error then
                ( state, Cmd.none, Leave Context.SessionEnded )

            else if error.code == "stale" then
                ( { state | saving = False, error = Just (Copy.staleAfterSave l) }, Cmd.none, Refetch )

            else
                ( { state | saving = False, error = Just error.message }, Cmd.none, Stay )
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

            else if Api.expired error then
                ( state, Cmd.none, Leave Context.SessionEnded )

            else
                ( { state | answer = Remote.settle state.answer (Err error.problem) }, Cmd.none, Stay )

        Generate ->
            send (path state.id) (E.object []) Generated

        Generated id (Ok answer) ->
            if id == state.id then
                ( { state | answer = Remote.Loaded answer, review = Review.reset state.review }, Cmd.none, Stay )

            else
                ( state, Cmd.none, Stay )

        Generated id (Err error) ->
            failed id error

        ReviewMsg inner ->
            let
                ( review, cmd ) =
                    Review.update inner state.review
            in
            ( { state | review = review }, Cmd.map ReviewMsg cmd, Stay )

        Save decisions ->
            let
                ( next, cmd, out ) =
                    send (path state.id ++ "/decisions")
                        (Api.decisionsBody (List.filterMap decisionOf decisions))
                        Saved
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
                                    send (path state.id ++ "/decisions")
                                        (Api.decisionsBody (List.map (\s -> { id = s.id, revision = s.revision, approved = True, reason = "" }) some))
                                        Saved
                            in
                            ( { next | saving = True }, cmd, out )

                Nothing ->
                    ( state, Cmd.none, Stay )

        Saved id (Ok answer) ->
            if id == state.id then
                ( { state | answer = Remote.Loaded answer, review = Review.reset state.review, saving = False, saved = True }, Cmd.none, Refetch )

            else
                ( state, Cmd.none, Stay )

        Saved id (Err error) ->
            failed id error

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
            Tabs.tab AssistantTab (Copy.assistantTab l)
                |> Tabs.withPanel (\() -> Html.map cfg.toMsg (panel cfg.settings cfg.name cfg.detail state))
    in
    Tabs.view (TabsMsg >> cfg.toMsg)
        [ Tabs.ariaLabel (Copy.sideTabs l)
        , Tabs.tabs
            [ Tabs.tab DetailsTab (Copy.detailsTab l) |> Tabs.withPanel (\() -> cfg.details)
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
                    List.any (\s -> s.revision /= detail.ticket.version) waiting
            in
            [ proposals settings state answer waiting stale
            , history settings answer
            ]
    in
    Layout.stack [ Layout.gap 3 ]
        (Alert.view [ Alert.tone Theme.Info, Alert.id "assist-banner", Alert.settings settings ] (Copy.banner l)
            :: (case state.error of
                    Just text ->
                        [ Alert.view [ Alert.tone Theme.Danger, Alert.id "assist-error", Alert.settings settings ] text ]

                    Nothing ->
                        if state.saved then
                            [ Alert.view [ Alert.tone Theme.Success, Alert.id "assist-saved", Alert.polite, Alert.settings settings ] (Copy.applied l) ]

                        else
                            []
               )
            ++ RemoteView.view [ RemoteView.onRetry Generate, RemoteView.id "assist-region", RemoteView.settings settings ] state.answer content
            ++ [ Text.caption (Copy.chatHint l)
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
            [ Alert.view [ Alert.tone Theme.Warning, Alert.id "assist-stale", Alert.settings settings ] (Copy.stale l)
            , button "assist-generate" (Copy.generateAgain l) [ Button.primary, Button.disabled state.saving ]
            ]

    else if List.isEmpty waiting then
        Layout.stack [ Layout.gap 2 ]
            [ Text.caption
                (if List.isEmpty answer.items then
                    Copy.nothing l

                 else
                    Copy.nothingToSay l
                )
            , button "assist-generate" (Copy.generate l) [ Button.primary ]
            ]

    else
        Layout.stack [ Layout.gap 2 ]
            [ Layout.row [ Layout.gap 2 ]
                [ Button.view [ Button.id "assist-approve-all", Button.secondary, Button.disabled state.saving, Button.onClick ApproveAll, Button.settings settings ] (Copy.approveAll l)
                , button "assist-generate" (Copy.generateAgain l) [ Button.secondary, Button.disabled state.saving ]
                ]
            , Review.view ReviewMsg
                [ Review.onSubmit Save, Review.saving state.saving, Review.errorMaybe Nothing, Review.onRetry Generate, Review.discussion (\id _ -> sourceLinks settings waiting id), Review.settings settings ]
                { label = Copy.reviewLabel l, ids = Ids.int, proposals = Remote.Loaded (List.map (toProposal l) waiting) }
                state.review
            ]


{-| The similar tickets as real links: `AiReview` shows an address that is not a full URL as
text, and the application's addresses are paths.
-}
sourceLinks : Settings -> List Api.Suggestion -> Int -> Html Msg
sourceLinks settings waiting id =
    let
        link src =
            if src.kind == "ticket" then
                Just (Link.view [ Link.id ("assist-source-" ++ String.fromInt id ++ "-" ++ String.fromInt src.id), Link.settings settings ] (Link.internal (Route.href (Ticket src.id))) ("#" ++ String.fromInt src.id))

            else
                Nothing
    in
    case List.filter (\s -> s.id == id) waiting |> List.head of
        Just s ->
            Layout.row [ Layout.gap 3, Layout.wrap ] (List.filterMap link s.sources)

        Nothing ->
            Html.text ""


toProposal : Locale -> Api.Suggestion -> Review.Proposal Int
toProposal l s =
    Review.proposal
        { id = s.id
        , revision = String.fromInt s.revision
        , title = Copy.kind l s.kind
        , before = s.before
        , after = s.after
        , rationale = s.rationale
        , sources = List.map (toSource l) s.sources
        }


toSource : Locale -> Api.Source -> Review.Source
toSource l s =
    if s.kind == "macro" then
        Review.source { label = Copy.macroSource l s.title, url = "", excerpt = "" }

    else if s.kind == "article" then
        Review.source { label = Copy.articleSource l s.title, url = Route.href (KbArticle s.id), excerpt = s.excerpt }

    else
        Review.source { label = Copy.ticketSource l s.id s.title, url = "", excerpt = s.excerpt }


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
                    Just (Text.caption (Copy.approvedBy l who (Copy.kind l s.kind ++ ": " ++ s.after)))

                ( Just who, _ ) ->
                    Just (Text.caption (Copy.rejectedBy l who (Copy.kind l s.kind ++ ": " ++ s.after) s.reason))

                _ ->
                    Nothing

        lines =
            List.filterMap line answer.items |> List.reverse |> List.take 8
    in
    if List.isEmpty lines then
        Html.text ""

    else
        Layout.stack [ Layout.gap 1 ] (Text.strong (Copy.history l) :: lines)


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
                    [ Text.caption (Copy.hintLine l answer.hint)
                    , Link.view [ Link.id "assist-hint-link", Link.settings settings ] (Link.internal (Route.href (TicketAssist ticket.id))) (Copy.openAssistant l)
                    ]

        _ ->
            Html.text ""
