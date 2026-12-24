module Page.Ticket.Chat exposing (Msg, Out(..), State, init, open, update, view)

{-| The chat under the assistant's proposals (S39): `AiChat` over the rule-based answers of
this server. An answer comes in pieces: the client asks for the next one every 400 ms and
adds it to the same message. Stop keeps what has been read. "Use as reply" puts a drafted
reply in the reply box, where it is edited and sent like any other.
-}

import Api
import Api.Chat as Chat
import Context exposing (Context)
import Copy.Assist as Copy
import Html exposing (Html)
import Json.Encode as E
import Klar.AiChat as AiChat
import Klar.Button as Button
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Process
import Route exposing (Route(..))
import Task


{-| `run` is the answer on its way: its id and how many pieces are here. An answer that
arrives for another run (stopped, or of another ticket) is dropped.
-}
type alias State =
    { ticket : Int
    , chat : AiChat.State
    , messages : Remote (List Chat.Message)
    , run : Maybe { id : Int, after : Int }
    , status : AiChat.Status
    , asked : Maybe { submission : AiChat.Submission, key : String }
    , writes : Int
    }


type Msg
    = ChatMsg AiChat.Msg
    | Got Int (Result Api.Failure (List Chat.Message))
    | Retry
    | Send AiChat.Submission
    | Asked Int AiChat.Submission (Result Api.Failure Chat.Started)
    | Next Int
    | GotPiece Int (Result Api.Failure Chat.Piece)
    | Stop
    | Stopped (Result Api.Failure Chat.Message)
    | Use String


type Out
    = Stay
    | Expired
    | Reply String


init : State
init =
    { ticket = 0
    , chat = AiChat.init "assist-chat"
    , messages = Remote.NotAsked
    , run = Nothing
    , status = AiChat.Idle
    , asked = Nothing
    , writes = 0
    }


{-| The ticket opened. Opened again (a live refresh, a save), the conversation stays.
-}
open : Context -> Int -> State -> ( State, Cmd Msg )
open context id state =
    if id == state.ticket && Remote.toMaybe state.messages /= Nothing then
        ( state, Cmd.none )

    else
        ( { init | ticket = id, messages = Remote.Loading, writes = state.writes, chat = AiChat.reset state.chat }, load context id )


load : Context -> Int -> Cmd Msg
load context id =
    Api.get (Context.locale context) (path id) Chat.history (Got id)


path : Int -> String
path id =
    "/api/tickets/" ++ String.fromInt id ++ "/assist"


runPath : { id : Int, after : Int } -> String
runPath run =
    "/api/assist/runs/" ++ String.fromInt run.id ++ "?after=" ++ String.fromInt run.after


poll : Context -> { id : Int, after : Int } -> Cmd Msg
poll context run =
    Api.get (Context.locale context) (runPath run) Chat.piece (GotPiece run.id)


update : Context -> Msg -> State -> ( State, Cmd Msg, Out )
update context msg state =
    let
        l =
            Context.locale context

        stay next =
            ( next, Cmd.none, Stay )

        failed error next =
            if Api.expired error then
                ( { next | status = AiChat.Idle }, Cmd.none, Expired )

            else
                stay { next | status = AiChat.Failed error.message }

        ask submission key next =
            ( { next | status = AiChat.Generating, asked = Just { submission = submission, key = key } }
            , Api.write l "POST" key (path state.ticket) (E.object [ ( "question", E.string (AiChat.submissionText submission) ) ]) Chat.started (Asked state.ticket submission)
            , Stay
            )
    in
    case msg of
        ChatMsg inner ->
            let
                ( chat, cmd ) =
                    AiChat.update inner state.chat
            in
            ( { state | chat = chat }, Cmd.map ChatMsg cmd, Stay )

        Got id result ->
            if id /= state.ticket then
                stay state

            else
                case result of
                    Ok messages ->
                        stay { state | messages = Remote.Loaded messages }

                    Err error ->
                        ( { state | messages = Remote.settle state.messages (Err error.problem) }
                        , Cmd.none
                        , if Api.expired error then
                            Expired

                          else
                            Stay
                        )

        Retry ->
            case ( state.run, state.asked ) of
                ( Just run, _ ) ->
                    ( { state | status = AiChat.Generating }, poll context run, Stay )

                ( Nothing, Just asked ) ->
                    ask asked.submission asked.key state

                _ ->
                    ( { state | messages = Remote.Loading, status = AiChat.Idle }, load context state.ticket, Stay )

        Send submission ->
            ask submission (context.keySeed ++ "-chat" ++ String.fromInt (state.writes + 1)) { state | writes = state.writes + 1, run = Nothing }

        Asked id submission result ->
            if id /= state.ticket then
                stay state

            else
                case result of
                    Ok started ->
                        let
                            run =
                                { id = started.runId, after = 0 }
                        in
                        ( { state
                            | chat = AiChat.acknowledge submission state.chat
                            , messages = Remote.map (\list -> list ++ [ started.question ]) state.messages
                            , asked = Nothing
                            , run = Just run
                          }
                        , poll context run
                        , Stay
                        )

                    Err error ->
                        failed error state

        Next id ->
            case state.run of
                Just run ->
                    if run.id == id then
                        ( state, poll context run, Stay )

                    else
                        stay state

                Nothing ->
                    stay state

        GotPiece id result ->
            if Maybe.map .id state.run /= Just id then
                stay state

            else
                case result of
                    Ok piece ->
                        let
                            grown =
                                { state | messages = Remote.map (grow id piece) state.messages }
                        in
                        if piece.finished == Nothing then
                            ( { grown | run = Just { id = id, after = piece.after } }, Process.sleep 400 |> Task.perform (\_ -> Next id), Stay )

                        else
                            stay { grown | run = Nothing, status = AiChat.Idle }

                    Err error ->
                        failed error state

        Stop ->
            case state.run of
                Just run ->
                    ( { state | run = Nothing, status = AiChat.Interrupted, writes = state.writes + 1 }
                    , Api.write l "DELETE" (context.keySeed ++ "-stop" ++ String.fromInt (state.writes + 1)) (runPath run) E.null Chat.message Stopped
                    , Stay
                    )

                Nothing ->
                    stay state

        Stopped (Ok message) ->
            stay { state | messages = Remote.map (replace message) state.messages }

        Stopped (Err error) ->
            failed error state

        Use text ->
            ( state, Cmd.none, Reply text )


{-| The next piece on the same message, which begins with the first one; the finished
message of the server at the end.
-}
grow : Int -> Chat.Piece -> List Chat.Message -> List Chat.Message
grow id piece messages =
    case piece.finished of
        Just message ->
            replace message messages

        Nothing ->
            if List.any (\m -> m.id == id) messages then
                List.map
                    (\m ->
                        if m.id == id then
                            { m | body = m.body ++ piece.chunk }

                        else
                            m
                    )
                    messages

            else
                messages ++ [ { id = id, fromMe = False, body = piece.chunk, intent = "", tickets = [], stopped = False } ]


replace : Chat.Message -> List Chat.Message -> List Chat.Message
replace message messages =
    if List.any (\m -> m.id == message.id) messages then
        List.map
            (\m ->
                if m.id == message.id then
                    message

                else
                    m
            )
            messages

    else if message.body == "" then
        messages

    else
        messages ++ [ message ]



-- VIEW


{-| `mayReply` is false when this person cannot write on the ticket: a draft is then text
to read, with no button.
-}
view : { settings : Settings, name : String, mayReply : Bool } -> State -> Html Msg
view { settings, name, mayReply } state =
    let
        l =
            Settings.locale settings

        find id =
            Remote.toMaybe state.messages |> Maybe.withDefault [] |> List.filter (\m -> m.id == id) |> List.head

        extra id =
            case find id of
                Just m ->
                    Layout.stack [ Layout.gap 2 ]
                        (List.map (\t -> Link.view [ Link.id ("chat-ticket-" ++ String.fromInt t.id), Link.settings settings ] (Link.internal (Route.href (Ticket t.id))) ("#" ++ String.fromInt t.id ++ " " ++ t.title)) m.tickets
                            ++ (if m.intent == "reply" && mayReply && not m.stopped then
                                    [ Layout.row [] [ Button.view [ Button.secondary, Button.small, Button.id ("chat-use-" ++ String.fromInt m.id), Button.onClick (Use m.body), Button.settings settings ] (Copy.useAsReply l) ] ]

                                else if m.stopped then
                                    [ Text.caption (Copy.stoppedAnswer l) ]

                                else
                                    []
                               )
                        )

                Nothing ->
                    Html.text ""
    in
    AiChat.view ChatMsg
        [ AiChat.onSend Send
        , AiChat.onStop Stop
        , AiChat.onRetry Retry
        , AiChat.maxLength 2000
        , AiChat.content extra
        , AiChat.settings settings
        ]
        { label = Copy.chatLabel l
        , ids = Ids.int
        , messages =
            Remote.map
                (List.map
                    (\m ->
                        AiChat.message
                            { id = m.id
                            , role =
                                if m.fromMe then
                                    AiChat.User

                                else
                                    AiChat.Assistant
                            , author =
                                if m.fromMe then
                                    name

                                else
                                    Copy.chatAuthor l
                            , body = m.body
                            }
                    )
                )
                state.messages
        , status = state.status
        }
        state.chat
