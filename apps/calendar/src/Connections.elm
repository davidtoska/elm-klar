module Connections exposing (Model, Msg, init, load, subscriptions, unread, update, viewGoogle, viewInbox, withClock)

import Api
import Browser.Events as Events
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Connections as Copy
import Copy.Notice
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Task
import Time
import Url
import WriteKey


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
    , writeKey : WriteKey.State
    , ticket : Int
    , visible : Bool
    , now : Int
    }


{-| The connections of one sign-in, by its number (the keys of its writes need it).
-}
init : Int -> Model
init session =
    { inbox = Remote.NotAsked, google = Remote.NotAsked, calendars = Remote.NotAsked, submission = Submission.init "connection-save", lastWrite = Nothing, writeKey = WriteKey.init ("connections" ++ String.fromInt session), ticket = 0, visible = True, now = 0 }


{-| The first clock reading (milliseconds) makes the keys of this page's writes unique.
-}
withClock : Int -> Model -> Model
withClock millis model =
    { model | writeKey = WriteKey.start millis model.writeKey }


type Msg
    = Refresh
    | Poll Time.Posix
    | Visibility Events.Visibility
    | GotInbox Int (Result Problem Inbox)
    | GotGoogle Int (Result Problem Google)
    | Discover
    | GotCalendars (Result Problem (List Calendar))
    | Write String E.Value
    | Written Submission.Ticket (Result Problem ())
    | SubmissionMsg Submission.Msg
    | Retry
    | Connect
    | Clock Time.Posix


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
                ( { model | inbox = Remote.settle model.inbox result }, Cmd.none )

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

                    ( writeKey, key ) =
                        WriteKey.for path body model.writeKey
                in
                ( { model | submission = attempt.state, lastWrite = Just ( path, body ), writeKey = writeKey, ticket = model.ticket + 1 }
                , Cmd.batch
                    [ Cmd.map SubmissionMsg attempt.cmd
                    , attempt.request |> Maybe.map (\request -> Api.connectionWrite key path body (D.succeed ()) (Written request.ticket)) |> Maybe.withDefault Cmd.none
                    ]
                )

        Written ticket result ->
            let
                ( submission, command ) =
                    Submission.finish ticket (Result.map (\_ -> Copy.saved l) result |> Result.mapError Submission.Failed) model.submission

                next =
                    { model
                        | submission = submission
                        , calendars = Remote.NotAsked
                        , writeKey =
                            if Result.toMaybe result == Just () then
                                WriteKey.confirm model.writeKey

                            else
                                model.writeKey
                    }

                ( refreshed, request ) =
                    load next
            in
            ( refreshed, Cmd.batch [ Cmd.map SubmissionMsg command, request ] )

        SubmissionMsg inner ->
            Submission.update inner model.submission |> Tuple.mapBoth (\submission -> { model | submission = submission }) (Cmd.map SubmissionMsg)

        Retry ->
            case model.lastWrite of
                Just ( path, body ) ->
                    update l (Write path body) model

                Nothing ->
                    load model


post : Context -> Model -> String -> List ( String, E.Value ) -> String -> Html Msg
post ctx model path fields label =
    Button.view [ Button.settings ctx.settings, Button.onClick (Write path (E.object fields)), Button.ariaDisabled (busy model) ] label


viewInbox : Context -> Model -> Html Msg
viewInbox ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.unread l (unread model)), Card.subtitle (Copy.sharingHelp l) ]
        [ Button.view [ Button.settings ctx.settings, Button.onClick Refresh, Button.ariaDisabled (busy model) ] (Copy.refresh l)

        -- klar-lint: verified write-only actions (mark read, accept, decline): no fields, so no field problems to summarize
        , Submission.view [ FormLayout.onRetry Retry, FormLayout.settings ctx.settings ] model.submission
        , Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry Refresh ]
                model.inbox
                (\inbox ->
                    [ post ctx model "collaboration/read" [] (Copy.markRead l)
                    , Text.headingAt 3 (Copy.sharing l)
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
    Layout.stack [ Layout.gap 2 ]
        [ Text.paragraph (share.name ++ " · " ++ Copy.shareStatus l share.status)
        , Text.muted (share.sender ++ " → " ++ share.recipient ++ " · " ++ Copy.shareRole l share.role)
        , if share.status == "pending" then
            Layout.row [ Layout.gap 2, Layout.wrap ]
                (if email == share.recipient then
                    [ post ctx model ("collaboration/shares/" ++ Url.percentEncode share.id) [ ( "action", E.string "accept" ) ] (Copy.accept l)
                    , post ctx model ("collaboration/shares/" ++ Url.percentEncode share.id) [ ( "action", E.string "decline" ) ] (Copy.decline l)
                    ]

                 else
                    [ post ctx model ("collaboration/shares/" ++ Url.percentEncode share.id) [ ( "action", E.string "cancel" ) ] (Copy.cancel l) ]
                )

          else
            Text.muted (Copy.calendarId l share.calendarId)
        ]


viewGoogle : Context -> Model -> Html Msg
viewGoogle ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.googleTitle l), Card.subtitle (Copy.googleHelp l) ]
        -- klar-lint: verified write-only actions (synchronize, disconnect): no fields, so no field problems to summarize
        [ Submission.view [ FormLayout.onRetry Retry, FormLayout.settings ctx.settings ] model.submission
        , Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.settings ctx.settings, RemoteView.onRetry Refresh ]
                model.google
                (\google ->
                    if google.mode == "" then
                        [ Text.paragraph (Copy.connectHelp l)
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
                            , post ctx model "connections/google/disconnect" [] (Copy.disconnect l)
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
