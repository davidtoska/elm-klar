module Page.Ticket.Conversation exposing (Msg, State, count, init, isCut, load, newestCustomer, resized, systemText, update, view)

{-| The conversation of a ticket: messages oldest first as cards by kind (customer, agent
reply, internal note, system line), day dividers, the earlier messages paged from the
server 50 at a time, and long customer messages cut with `ShowMore`.

The ticket answer holds the last 50 messages and says how many come before them; "Show
160 earlier messages" asks `GET /api/tickets/{id}/messages?before=<oldest id>`. A
customer message of more than 12 lines (a forwarded mail with its quoted history) is cut
to 12 lines, except the newest customer message, which is what the agent answers. Agent
messages are never cut. Each cut message has its own `ShowMore.State`, kept by message id,
and all of them are measured again when the window is resized and after earlier messages
arrive.

-}

import Api
import Api.Tickets as Api
import Copy
import Copy.Conversation as Copy
import Dict exposing (Dict)
import Fmt
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.ShowMore as ShowMore
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Ticket.Files as Files


type alias State =
    { ticketId : Int
    , messages : List Api.Message
    , earlier : Int
    , loadingEarlier : Bool
    , failed : Bool
    , cuts : Dict Int ShowMore.State
    }


type Msg
    = LoadEarlier
    | GotEarlier Int (Result Remote.Problem Api.MessagePage)
    | Cut Int ShowMore.Msg


init : State
init =
    { ticketId = 0, messages = [], earlier = 0, loadingEarlier = False, failed = False, cuts = Dict.empty }


{-| How many messages the ticket has in all.
-}
count : State -> Int
count state =
    state.earlier + List.length state.messages


{-| The messages of a ticket answer. On the same ticket (a reload after a change) the
earlier pages already shown are kept, so the reader does not lose their place.
-}
load : Api.Detail -> State -> ( State, Cmd Msg )
load detail state =
    let
        fresh =
            detail.ticket.id /= state.ticketId

        firstId =
            List.head detail.messages |> Maybe.map .id |> Maybe.withDefault 0

        kept =
            if fresh then
                []

            else
                List.filter (\m -> m.id < firstId) state.messages

        messages =
            kept ++ detail.messages
    in
    withCuts
        { state
            | ticketId = detail.ticket.id
            , messages = messages
            , earlier = max 0 (detail.earlier - List.length kept)
            , loadingEarlier = loadingKept fresh state
            , failed = False
            , cuts =
                if fresh then
                    Dict.empty

                else
                    state.cuts
        }


loadingKept : Bool -> State -> Bool
loadingKept fresh state =
    not fresh && state.loadingEarlier


{-| Give every message that is cut a state (keeping the ones it has), and measure them all.
-}
withCuts : State -> ( State, Cmd Msg )
withCuts state =
    let
        newest =
            newestCustomer state.messages

        cuts =
            state.messages
                |> List.filter (isCut newest)
                |> List.map (\m -> ( m.id, Dict.get m.id state.cuts |> Maybe.withDefault (ShowMore.init (bodyId m.id)) ))
                |> Dict.fromList
    in
    ( { state | cuts = cuts }, measureAll cuts )


measureAll : Dict Int ShowMore.State -> Cmd Msg
measureAll cuts =
    Dict.toList cuts
        |> List.map (\( id, cut ) -> Cmd.map (Cut id) (ShowMore.measure cut))
        |> Cmd.batch


{-| The window changed size: a cut message may wrap to more or fewer lines.
-}
resized : State -> Cmd Msg
resized state =
    measureAll state.cuts


newestCustomer : List Api.Message -> Maybe Int
newestCustomer messages =
    messages
        |> List.filter (\m -> m.authorKind == "customer")
        |> List.reverse
        |> List.head
        |> Maybe.map .id


{-| A customer message longer than 12 lines, other than the newest customer message.
A very long line wraps into several, so a long text without line breaks counts too.
-}
isCut : Maybe Int -> Api.Message -> Bool
isCut newest message =
    message.authorKind
        == "customer"
        && (Just message.id /= newest)
        && (List.length (String.lines message.body) > 12 || String.length message.body > 1400)


bodyId : Int -> String
bodyId id =
    "message-" ++ String.fromInt id ++ "-body"


{-| The `Bool` says the session has ended.
-}
update : Locale -> Msg -> State -> ( State, Cmd Msg, Bool )
update l msg state =
    case msg of
        LoadEarlier ->
            case List.head state.messages of
                Just oldest ->
                    if state.loadingEarlier then
                        ( state, Cmd.none, False )

                    else
                        ( { state | loadingEarlier = True, failed = False }
                        , Api.get l ("/api/tickets/" ++ String.fromInt state.ticketId ++ "/messages?before=" ++ String.fromInt oldest.id) Api.messagePage (GotEarlier state.ticketId)
                        , False
                        )

                Nothing ->
                    ( state, Cmd.none, False )

        GotEarlier id (Ok page) ->
            if id /= state.ticketId then
                ( state, Cmd.none, False )

            else
                let
                    ( next, cmd ) =
                        withCuts { state | messages = page.items ++ state.messages, earlier = page.earlier, loadingEarlier = False }
                in
                ( next, cmd, False )

        GotEarlier id (Err error) ->
            if id /= state.ticketId then
                ( state, Cmd.none, False )

            else
                ( { state | loadingEarlier = False, failed = True }, Cmd.none, KlarApi.sessionEnded error )

        Cut id inner ->
            case Dict.get id state.cuts of
                Just cut ->
                    let
                        ( next, cmd ) =
                            ShowMore.update inner cut
                    in
                    ( { state | cuts = Dict.insert id next state.cuts }, Cmd.map (Cut id) cmd, False )

                Nothing ->
                    ( state, Cmd.none, False )


view : Settings -> (Msg -> msg) -> State -> Html msg
view settings toMsg state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 3, Layout.id "conversation" ]
        ((if state.earlier > 0 then
            [ Layout.row [ Layout.justifyCenter ]
                [ Button.view
                    [ Button.ghost
                    , Button.id "show-earlier"
                    , Button.icon Icon.chevronUp
                    , Button.loading state.loadingEarlier
                    , Button.onClick (toMsg LoadEarlier)
                    , Button.settings settings
                    ]
                    (Copy.showEarlier l state.earlier)
                ]
            ]

          else
            []
         )
            ++ (if state.failed then
                    [ Alert.view [ Alert.tone Theme.Danger, Alert.settings settings ] (Copy.earlierFailed l) ]

                else
                    []
               )
            ++ (if List.isEmpty state.messages then
                    [ Text.muted (Copy.noMessages l) ]

                else
                    withDays settings (List.map (\m -> ( m, card settings toMsg state m )) state.messages)
               )
        )


{-| A divider with the date before the first message of each day.
-}
withDays : Settings -> List ( Api.Message, Html msg ) -> List (Html msg)
withDays settings items =
    let
        dayOf m =
            Date.fromPosix (Settings.zone settings) m.createdAt

        step ( m, html ) ( previous, out ) =
            let
                day =
                    dayOf m
            in
            if Just (Date.toIso day) == previous then
                ( previous, html :: out )

            else
                ( Just (Date.toIso day), html :: divider settings day :: out )
    in
    List.foldl step ( Nothing, [] ) items |> Tuple.second |> List.reverse


divider : Settings -> Date.Date -> Html msg
divider settings day =
    Layout.row [ Layout.justifyCenter ] [ Text.overline (Format.dateLong (Settings.locale settings) day) ]


card : Settings -> (Msg -> msg) -> State -> Api.Message -> Html msg
card settings toMsg state message =
    let
        l =
            Settings.locale settings

        when =
            Format.time (Settings.zone settings) message.createdAt ++ " · " ++ Copy.viaName l message.via

        body =
            if message.authorKind == "customer" then
                plain message.body

            else
                Markdown.view [ Markdown.settings settings, Markdown.headingOffset 3, Markdown.idPrefix ("message-" ++ String.fromInt message.id) ] message.body
    in
    if message.authorKind == "system" then
        Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.id ("message-" ++ String.fromInt message.id) ]
            [ Icon.view Icon.zap, Text.caption (message.authorName ++ ": " ++ systemText l message ++ " · " ++ Fmt.dateTime settings message.createdAt) ]

    else
        Card.view
            ([ Card.title (who l message), Card.headingLevel 3, Card.subtitle when ]
                ++ (if message.internal then
                        [ Card.accent Theme.Warning, Card.actions [ Badge.status Theme.Warning (Copy.internalNote l) ] ]

                    else if message.authorKind == "customer" then
                        []

                    else
                        [ Card.accent Theme.Primary ]
                   )
            )
            [ Layout.stack [ Layout.gap 3 ]
                [ case Dict.get message.id state.cuts of
                    Just cut ->
                        ShowMore.view (Cut message.id >> toMsg)
                            [ ShowMore.lines 12, ShowMore.moreLabel (Copy.showMore l), ShowMore.lessLabel (Copy.showLess l), ShowMore.settings settings ]
                            cut
                            [ body ]

                    Nothing ->
                        body
                , Files.view settings message.attachments
                ]
            ]


{-| A line the app wrote, in the reader's language. What a rule was told to write has one text.
-}
systemText : Locale -> Api.Message -> String
systemText l message =
    if message.bodyNb == "" then
        message.body

    else
        Copy.p l message.bodyNb message.body


who : Locale -> Api.Message -> String
who l message =
    if message.authorKind == "customer" then
        message.authorName ++ " (" ++ String.toLower (Copy.customer l) ++ ")"

    else
        message.authorName


{-| A customer's mail as it was written: paragraphs and line breaks kept, nothing read as Markdown.
-}
plain : String -> Html msg
plain text =
    text
        |> String.split "\n\n"
        |> List.filter (\para -> String.trim para /= "")
        |> List.map (\para -> Text.paragraphWith (String.lines para |> List.map Html.text |> List.intersperse (Html.br [] [])))
        |> Layout.stack [ Layout.gap 2 ]
