module Connections exposing (Model, Msg, init, left, load, overlays, showShare, subscriptions, unread, update, viewGoogle, viewInbox)

import Api
import Browser.Events as Events
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Calendar
import Copy.Connections as Copy
import Copy.Notice
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import Task
import Time
import Url


type alias Notice =
    { kind : String, message : String, seen : Bool, at : String, code : String, title : String, by : String, response : String, note : String, room : String }


type alias Share =
    { id : String, calendarId : String, sender : String, recipient : String, role : String, status : String, name : String }


type alias Inbox =
    { email : String, unread : Int, items : List Notice, shares : List Share }


type alias Stream =
    { id : String, name : String, lastSync : Int, nextSync : Int, failures : Int, error : String }


type alias Google =
    { mode : String, configured : Bool, demo : Bool, streams : List Stream }


type alias Calendar =
    { id : String, summary : String }


type alias Model =
    { inbox : Remote Inbox
    , google : Remote Google
    , calendars : Remote (List Calendar)
    , submission : Submission.State
    , lastWrite : Maybe ( String, E.Value )
    , keys : KlarApi.Keys
    , ticket : Int
    , visible : Bool
    , now : Int
    , toShow : Maybe String
    , ending : ConfirmDialog.State
    , ended : List String
    }


{-| The connections of one sign-in; the keys of its writes begin with the seed.
-}
init : String -> Model
init seed =
    { inbox = Remote.NotAsked, google = Remote.NotAsked, calendars = Remote.NotAsked, submission = Submission.init "connection-save", lastWrite = Nothing, keys = KlarApi.keys (seed ++ "-connections"), ticket = 0, visible = True, now = 0, toShow = Nothing, ending = ConfirmDialog.init "google-disconnect-dialog", ended = [] }


type Msg
    = Refresh
    | Poll Time.Posix
    | Visibility Events.Visibility
    | GotInbox Int (Result Problem Inbox)
    | GotGoogle Int (Result Problem Google)
    | Discover
    | GotCalendars (Result Problem (List Calendar))
    | Write String E.Value
    | Written Submission.Ticket (KlarApi.Reply ())
    | SubmissionMsg Submission.Msg
    | Retry
    | Connect
    | Clock Time.Posix
    | Focused
    | Disconnect Google
    | DisconnectNow
    | EndingMsg ConfirmDialog.Msg


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.batch [ Time.every 15000 Poll, Events.onVisibilityChange Visibility ]


unread : Model -> Int
unread model =
    Remote.toMaybe model.inbox |> Maybe.map .unread |> Maybe.withDefault 0


load : Model -> ( Model, Cmd Msg )
load model =
    let
        ticket =
            model.ticket + 1
    in
    ( { model | ticket = ticket, inbox = Remote.refresh model.inbox, google = Remote.refresh model.google }
    , Cmd.batch
        [ Api.connection "GET" "collaboration" Nothing inboxDecoder (GotInbox ticket)
        , Api.connection "GET" "connections/google" Nothing googleDecoder (GotGoogle ticket)
        , Task.perform Clock Time.now
        ]
    )


{-| The notification of a shared calendar was followed: its invitation gets the focus, and so is in sight,
when the inbox has been read again.
-}
showShare : String -> Model -> ( Model, Cmd Msg )
showShare id model =
    load { model | toShow = Just id }


{-| Another page is open: what was told about a write that is done is not told again. A refusal stays, with
its "Try again".
-}
left : Model -> Model
left model =
    case Submission.status model.submission of
        FormLayout.Succeeded _ ->
            { model | submission = Submission.reset model.submission, ended = [] }

        _ ->
            { model | ended = [] }


shareId : String -> String
shareId id =
    "share-" ++ id


{-| The id of the card with the invitations to share a calendar.
-}
sharingId : String
sharingId =
    "calendar-sharing"


googleId : String
googleId =
    "google-calendar"


{-| The writes whose button is not there afterwards: the focus goes to the card.
-}
goneWithTheirButton : List String
goneWithTheirButton =
    [ "connections/google/dummy", disconnectPath, "connections/google/select" ]


busy : Model -> Bool
busy model =
    Submission.status model.submission == FormLayout.Submitting


update : Locale -> Msg -> Model -> ( Model, Cmd Msg )
update l msg model =
    case msg of
        Clock now ->
            ( { model | now = round (toFloat (Time.posixToMillis now) / 1000) }, Cmd.none )

        Refresh ->
            load model

        Poll now ->
            if model.visible && not (busy model) && not (Remote.isRefreshing model.inbox || Remote.isRefreshing model.google) then
                load { model | now = round (toFloat (Time.posixToMillis now) / 1000) }

            else
                ( model, Cmd.none )

        Visibility visibility ->
            if visibility == Events.Visible then
                load { model | visible = True }

            else
                ( { model | visible = False }, Cmd.none )

        GotInbox ticket result ->
            if ticket == model.ticket then
                ( { model | inbox = Remote.settle model.inbox result, toShow = Nothing }
                , case model.toShow of
                    Just id ->
                        Klar.focus
                            (if Result.map (.shares >> List.any (\share -> share.id == id)) result == Ok True then
                                shareId id

                             else
                                sharingId
                            )
                            Focused

                    Nothing ->
                        Cmd.none
                )

            else
                ( model, Cmd.none )

        GotGoogle ticket result ->
            if ticket == model.ticket then
                ( { model | google = Remote.settle model.google result }, Cmd.none )

            else
                ( model, Cmd.none )

        Discover ->
            ( { model | calendars = Remote.refresh model.calendars }, Api.connection "GET" "connections/google/calendars" Nothing (D.field "items" (D.list calendarDecoder)) GotCalendars )

        GotCalendars result ->
            ( { model | calendars = Remote.settle model.calendars result }, Cmd.none )

        Connect ->
            ( model, Nav.load "api/connections/google/authorize" )

        Write path body ->
            if busy model then
                ( model, Cmd.none )

            else
                let
                    attempt =
                        Submission.begin (Ok ()) model.submission

                    ( keys, cmd ) =
                        case attempt.request of
                            Just request ->
                                writeOf path body (D.succeed ()) (Written request.ticket) model.keys

                            Nothing ->
                                ( model.keys, Cmd.none )
                in
                ( { model | submission = attempt.state, lastWrite = Just ( path, body ), keys = keys, ticket = model.ticket + 1 }
                , Cmd.batch [ Cmd.map SubmissionMsg attempt.cmd, cmd ]
                )

        Written ticket reply ->
            let
                ( settled, result ) =
                    KlarApi.settle reply model.keys

                ( submission, command ) =
                    Submission.finish ticket (Result.map (\_ -> Copy.saved l) result |> Result.mapError Submission.Failed) model.submission

                next =
                    { model
                        | submission = submission
                        , calendars = Remote.NotAsked
                        , toShow =
                            -- The buttons go with the answer: the focus stays at the invitation.
                            if Result.toMaybe result == Just () then
                                Maybe.andThen answeredShare model.lastWrite

                            else
                                Nothing
                        , keys = settled
                    }

                ( refreshed, request ) =
                    load next
            in
            ( refreshed
            , Cmd.batch
                [ Cmd.map SubmissionMsg command
                , request
                , if Result.toMaybe result == Just () && Maybe.map (\( path, _ ) -> List.member path goneWithTheirButton) model.lastWrite == Just True then
                    Klar.focus googleId Focused

                  else
                    Cmd.none
                ]
            )

        Focused ->
            ( model, Cmd.none )

        Disconnect google ->
            -- The simulator can be connected again as it was, so it ends at once and offers an Undo. The
            -- permission of a Google account cannot be given back by us: there the page asks first.
            if google.mode == "dummy" then
                update l (Write disconnectPath (E.object [])) { model | ended = List.map .id google.streams }

            else
                ConfirmDialog.open disconnectId model.ending |> Tuple.mapBoth (\ending -> { model | ending = ending }) (Cmd.map EndingMsg)

        DisconnectNow ->
            let
                ( ending, closing ) =
                    ConfirmDialog.close model.ending

                ( next, cmd ) =
                    update l (Write disconnectPath (E.object [])) { model | ending = ending }
            in
            ( next, Cmd.batch [ Cmd.map EndingMsg closing, cmd ] )

        EndingMsg inner ->
            ConfirmDialog.update inner model.ending |> Tuple.mapBoth (\ending -> { model | ending = ending }) (Cmd.map EndingMsg)

        SubmissionMsg inner ->
            Submission.update inner model.submission |> Tuple.mapBoth (\submission -> { model | submission = submission }) (Cmd.map SubmissionMsg)

        Retry ->
            case model.lastWrite of
                Just ( path, body ) ->
                    update l (Write path body) model

                Nothing ->
                    load model


disconnectPath : String
disconnectPath =
    "connections/google/disconnect"


disconnectId : String
disconnectId =
    "google-disconnect"


{-| The question before a Google account is disconnected, for the page with `viewGoogle`.
-}
overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Context.locale ctx
    in
    [ ConfirmDialog.view EndingMsg
        [ ConfirmDialog.message (Copy.disconnectHelp l)
        , ConfirmDialog.confirmLabel (Copy.disconnect l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm DisconnectNow
        , ConfirmDialog.settings ctx.settings
        ]
        model.ending
        (Copy.disconnectTitle l)
    ]


{-| An invitation is answered or taken back once, so a repeat gets the first answer. The other writes set how
things shall be (connected, not connected, the calendars that are copied, everything read): two of them may
take turns, and an old answer would say what is no longer so.
-}
writeOf : String -> E.Value -> D.Decoder a -> (KlarApi.Reply a -> msg) -> KlarApi.Keys -> ( KlarApi.Keys, Cmd msg )
writeOf path =
    if String.startsWith sharePath path then
        Api.connectionWrite path

    else
        Api.connectionWriteAnew path


sharePath : String
sharePath =
    "collaboration/shares/"


answeredShare : ( String, E.Value ) -> Maybe String
answeredShare ( path, _ ) =
    if String.startsWith sharePath path then
        Url.percentDecode (String.dropLeft (String.length sharePath) path)

    else
        Nothing


{-| The two cards stand on two pages and share one submission: each tells only of its own writes.
-}
type Place
    = AtInbox
    | AtGoogle


outcome : Context -> Place -> Model -> Html Msg
outcome ctx place model =
    let
        written =
            model.lastWrite
                |> Maybe.map
                    (\( path, _ ) ->
                        if String.startsWith "collaboration/" path then
                            AtInbox

                        else
                            AtGoogle
                    )
    in
    -- klar-lint: verified write-only actions (mark read, accept, synchronize, disconnect): no fields, so no field problems to summarize
    Submission.view [ FormLayout.onRetry Retry, FormLayout.settings ctx.settings ]
        (if written == Just place then
            model.submission

         else
            Submission.reset model.submission
        )


post : Context -> Model -> String -> List ( String, E.Value ) -> String -> Html Msg
post ctx model path fields label =
    Button.view [ Button.settings ctx.settings, Button.onClick (Write path (E.object fields)), Button.ariaDisabled (busy model) ] label


viewInbox : Context -> Model -> Html Msg
viewInbox ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.id sharingId, Card.title (Copy.unread l (unread model)), Card.subtitle (Copy.sharingHelp l) ]
        [ Layout.stack [ Layout.gap 3 ]
            (Layout.row [ Layout.gap 2, Layout.wrap ]
                [ Button.view [ Button.settings ctx.settings, Button.onClick Refresh, Button.ariaDisabled (busy model) ] (Copy.refresh l)
                , post ctx model "collaboration/read" [] (Copy.markRead l)
                ]
                :: outcome ctx AtInbox model
                :: RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry Refresh ]
                    model.inbox
                    (\inbox ->
                        [ Text.headingAt 3 (Copy.sharing l)
                        , if List.isEmpty inbox.shares then
                            Text.muted (Copy.noShares l)

                          else
                            Layout.stack [ Layout.gap 2 ] (List.map (viewShare ctx model inbox.email) inbox.shares)
                        , Text.headingAt 3 (Copy.latest l)
                        , Layout.stack [ Layout.gap 2 ]
                            (List.map
                                (\notice ->
                                    Layout.stack []
                                        [ Text.paragraph (sentence l notice)
                                        , Text.muted
                                            (Copy.noticeWhen l notice.seen (Date.posixFromIso notice.at |> Maybe.map (Format.dateTime l ctx.zone) |> Maybe.withDefault notice.at))
                                        ]
                                )
                                inbox.items
                            )
                        ]
                    )
            )
        ]


viewShare : Context -> Model -> String -> Share -> Html Msg
viewShare ctx model email share =
    let
        l =
            Context.locale ctx
    in
    Card.view
        [ Card.sunken
        , Card.id (shareId share.id)
        , Card.headingLevel 4
        , Card.title (share.name ++ " · " ++ Copy.shareStatus l share.status)
        , Card.subtitle (share.sender ++ " → " ++ share.recipient ++ " · " ++ Copy.shareRole l share.role)
        ]
        [ if share.status == "pending" then
            Layout.row [ Layout.gap 2, Layout.wrap ]
                (if email == share.recipient then
                    [ post ctx model (sharePath ++ Url.percentEncode share.id) [ ( "action", E.string "accept" ) ] (Copy.accept l)
                    , post ctx model (sharePath ++ Url.percentEncode share.id) [ ( "action", E.string "decline" ) ] (Copy.decline l)
                    ]

                 else
                    [ post ctx model (sharePath ++ Url.percentEncode share.id) [ ( "action", E.string "cancel" ) ] (Copy.cancel l) ]
                )

          else if share.status == "accepted" then
            Layout.row [] [ Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Calendars (Just share.calendarId)))) (Copy.openCalendar l) ]

          else
            Html.text ""
        ]


viewGoogle : Context -> Model -> Html Msg
viewGoogle ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.id googleId, Card.title (Copy.googleTitle l), Card.subtitle (Copy.googleHelp l) ]
        [ outcome ctx AtGoogle model
        , Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry Refresh ]
                model.google
                (\google ->
                    if google.mode == "" then
                        [ if List.isEmpty model.ended then
                            Html.text ""

                          else
                            Layout.row [ Layout.gap 2, Layout.wrap ]
                                [ Text.text (Copy.disconnected l)
                                , post ctx model "connections/google/dummy" [ ( "calendars", E.list E.string model.ended ) ] (Copy.Calendar.undo l)
                                ]
                        , Text.paragraph (Copy.connectHelp l)
                        , if google.demo then
                            post ctx model "connections/google/dummy" [] (Copy.connectDemo l)

                          else
                            Html.text ""
                        , if google.configured then
                            Button.view [ Button.settings ctx.settings, Button.primary, Button.onClick Connect ] (Copy.connectReal l)

                          else
                            Text.muted (Copy.notConfigured l)
                        ]

                    else
                        [ Text.paragraph (Copy.provider l google.mode)
                        , Text.muted (Copy.pollHelp l)
                        , Layout.row [ Layout.gap 2, Layout.wrap ]
                            [ Button.view [ Button.settings ctx.settings, Button.onClick Discover, Button.ariaDisabled (busy model) ] (Copy.choose l)
                            , post ctx model "connections/google/sync" [] (Copy.syncNow l)
                            , Button.view [ Button.settings ctx.settings, Button.id disconnectId, Button.onClick (Disconnect google), Button.ariaDisabled (busy model) ] (Copy.disconnect l)
                            , if google.mode == "google" then
                                Button.view [ Button.settings ctx.settings, Button.onClick Connect ] (Copy.reconnect l)

                              else
                                Html.text ""
                            ]
                        , case model.calendars of
                            Remote.NotAsked ->
                                Text.muted (Copy.chooseHelp l)

                            _ ->
                                Layout.stack [ Layout.gap 2 ]
                                    (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry Discover ]
                                        model.calendars
                                        (\calendars ->
                                            if List.isEmpty calendars then
                                                [ Text.muted (Copy.noCalendars l) ]

                                            else
                                                List.map (\calendar -> post ctx model "connections/google/select" [ ( "id", E.string calendar.id ) ] (Copy.synchronize l calendar.summary)) calendars
                                        )
                                    )
                        , Layout.stack [ Layout.gap 2 ] (List.map (viewStream ctx model) google.streams)
                        , if google.mode == "dummy" then
                            Layout.stack [ Layout.gap 2 ]
                                [ Text.headingAt 3 (Copy.simulator l)
                                , Text.muted (Copy.simulatorHelp l)
                                , Layout.row [ Layout.gap 2, Layout.wrap ]
                                    (List.map (\( change, label ) -> post ctx model "connections/google/simulate" [ ( "change", E.string change ) ] label)
                                        [ ( "change", Copy.changeRemote l ), ( "delete", Copy.deleteRemote l ), ( "expired", Copy.expire l ), ( "rate", Copy.rate l ), ( "offline", Copy.outage l ), ( "denied", Copy.revoke l ), ( "", Copy.clear l ) ]
                                    )
                                ]

                          else
                            Text.muted (Copy.oneWay l)
                        ]
                )
            )
        ]


viewStream : Context -> Model -> Stream -> Html Msg
viewStream ctx model stream =
    let
        l =
            Context.locale ctx
    in
    Layout.stack []
        [ Text.paragraph stream.name
        , Text.muted
            (if stream.lastSync == 0 then
                Copy.waiting l

             else
                Copy.lastSync l (max 0 (model.now - stream.lastSync))
            )
        , Text.muted (Copy.nextPoll l (max 0 (stream.nextSync - model.now)) stream.failures)
        , Text.paragraph stream.error
        ]


noticeDecoder : D.Decoder Notice
noticeDecoder =
    let
        data names =
            D.map2 (|>) (D.oneOf (List.map (\name -> D.at [ "data", name ] D.string) names ++ [ D.succeed "" ]))
    in
    D.map5 Notice (D.field "kind" D.string) (D.field "message" D.string) (D.field "seen" D.bool) (D.field "at" D.string) (D.oneOf [ D.field "code" D.string, D.succeed "" ])
        |> data [ "title" ]
        |> data [ "by" ]
        |> data [ "response" ]
        |> data [ "comment", "reason" ]
        |> data [ "room" ]


{-| What a notice says. The server's own sentence is English for a meeting, so a reader of another
language gets the meeting's title and the sentence of its code; about a shared calendar the server
writes in the reader's language itself.
-}
sentence : Locale -> Notice -> String
sentence l n =
    if l == Locale.en || n.title == "" || n.code == "" then
        n.message

    else
        n.title ++ ": " ++ Copy.Notice.sentence l { code = n.code, by = n.by, response = n.response, note = n.note, room = n.room, title = n.title, message = n.message }


inboxDecoder : D.Decoder Inbox
inboxDecoder =
    D.map4 Inbox
        (D.field "email" D.string)
        (D.field "unread" D.int)
        (D.field "items" (D.list noticeDecoder))
        (D.field "shares" (D.list (D.map7 Share (D.field "id" D.string) (D.field "calendarId" D.string) (D.field "sender" D.string) (D.field "recipient" D.string) (D.field "role" D.string) (D.field "status" D.string) (D.field "name" D.string))))


googleDecoder : D.Decoder Google
googleDecoder =
    D.map4 Google
        (D.field "mode" D.string)
        (D.field "configured" D.bool)
        (D.field "demo" D.bool)
        (D.field "streams" (D.list (D.map6 Stream (D.field "id" D.string) (D.field "name" D.string) (D.field "lastSync" D.int) (D.field "nextSync" D.int) (D.field "failures" D.int) (D.field "error" D.string))))


calendarDecoder : D.Decoder Calendar
calendarDecoder =
    D.map2 Calendar (D.field "id" D.string) (D.field "summary" D.string)
