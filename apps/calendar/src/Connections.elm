module Connections exposing (Model, Msg, init, load, subscriptions, unread, update, viewGoogle, viewInbox, withClock)

import Api
import Browser.Events as Events
import Browser.Navigation as Nav
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Task
import Time
import Url
import WriteKey


type alias Notice =
    { id : String, kind : String, message : String, shareId : String, seen : Bool, at : String }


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


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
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
                    Submission.finish ticket (Result.map (\_ -> "Saved. Server data refreshed.") result |> Result.mapError Submission.Failed) model.submission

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
                    update (Write path body) model

                Nothing ->
                    load model


post : Model -> String -> List ( String, E.Value ) -> String -> Html Msg
post model path fields label =
    Button.view [ Button.onClick (Write path (E.object fields)), Button.ariaDisabled (busy model) ] label


viewInbox : Model -> Html Msg
viewInbox model =
    Card.view [ Card.title ("Notifications · " ++ String.fromInt (unread model) ++ " unread"), Card.subtitle "Calendar sharing requires acceptance. Updates appear within 15 seconds while this tab is visible." ]
        [ Button.view [ Button.onClick Refresh, Button.ariaDisabled (busy model) ] "Refresh notifications"

        -- klar-lint: verified write-only actions (mark read, accept, decline): no fields, so no field problems to summarize
        , Submission.view [ FormLayout.onRetry Retry ] model.submission
        , Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.onRetry Refresh ]
                model.inbox
                (\inbox ->
                    [ post model "collaboration/read" [] "Mark notifications read"
                    , Text.headingAt 3 "Calendar sharing"
                    , if List.isEmpty inbox.shares then
                        Text.muted "No calendar sharing invitations yet. Share a calendar from its settings."

                      else
                        Layout.stack [ Layout.gap 2 ] (List.map (viewShare model inbox.email) inbox.shares)
                    , Text.headingAt 3 "Latest notifications"
                    , Layout.stack [ Layout.gap 2 ]
                        (List.map
                            (\notice ->
                                Layout.stack []
                                    [ Text.paragraph notice.message
                                    , Text.muted
                                        (notice.at
                                            ++ (if notice.seen then
                                                    " · read"

                                                else
                                                    " · unread"
                                               )
                                        )
                                    ]
                            )
                            inbox.items
                        )
                    ]
                )
            )
        ]


viewShare : Model -> String -> Share -> Html Msg
viewShare model email share =
    Layout.stack [ Layout.gap 2 ]
        [ Text.paragraph (share.name ++ " · " ++ share.status)
        , Text.muted (share.sender ++ " → " ++ share.recipient ++ " · " ++ share.role)
        , if share.status == "pending" then
            Layout.row [ Layout.gap 2, Layout.wrap ]
                (if email == share.recipient then
                    [ post model ("collaboration/shares/" ++ Url.percentEncode share.id) [ ( "action", E.string "accept" ) ] "Accept calendar"
                    , post model ("collaboration/shares/" ++ Url.percentEncode share.id) [ ( "action", E.string "decline" ) ] "Decline calendar"
                    ]

                 else
                    [ post model ("collaboration/shares/" ++ Url.percentEncode share.id) [ ( "action", E.string "cancel" ) ] "Cancel invitation" ]
                )

          else
            Text.muted ("Calendar: " ++ share.calendarId)
        ]


viewGoogle : Model -> Html Msg
viewGoogle model =
    Card.view [ Card.title "Google Calendar connection", Card.subtitle "Continuous one-way synchronization. Google owns the events; the local mirror is private and read only." ]
        -- klar-lint: verified write-only actions (synchronize, disconnect): no fields, so no field problems to summarize
        [ Submission.view [ FormLayout.onRetry Retry ] model.submission
        , Layout.stack [ Layout.gap 3 ]
            (RemoteView.view [ RemoteView.onRetry Refresh ]
                model.google
                (\google ->
                    if google.mode == "" then
                        [ Text.paragraph "Connect Google to your current Northstar account. Offline access lets the server poll even after you close this tab."
                        , if google.demo then
                            post model "connections/google/dummy" [] "Connect demo Google account"

                          else
                            Html.text ""
                        , if google.configured then
                            Button.view [ Button.primary, Button.onClick Connect ] "Connect real Google account"

                          else
                            Text.muted "Real Google access requires a private server without demo sign-ins, plus Google OAuth configuration. See GOOGLE-CALENDAR.md for the private test launcher."
                        ]

                    else
                        [ Text.paragraph ("Connected provider: " ++ google.mode)
                        , Text.muted "The server polls each selected calendar every 2–3 minutes. Failed polls retain existing events and back off. Sync now respects error backoff."
                        , Layout.row [ Layout.gap 2, Layout.wrap ]
                            [ Button.view [ Button.onClick Discover, Button.ariaDisabled (busy model) ] "Choose Google calendars"
                            , post model "connections/google/sync" [] "Sync now"
                            , post model "connections/google/disconnect" [] "Disconnect and remove mirrors"
                            , if google.mode == "google" then
                                Button.view [ Button.onClick Connect ] "Reconnect Google access"

                              else
                                Html.text ""
                            ]
                        , case model.calendars of
                            Remote.NotAsked ->
                                Text.muted "Choose Google calendars to select or add a mirror."

                            _ ->
                                Layout.stack [ Layout.gap 2 ]
                                    (RemoteView.view [ RemoteView.onRetry Discover ]
                                        model.calendars
                                        (\calendars ->
                                            if List.isEmpty calendars then
                                                [ Text.muted "No accessible Google calendars were found." ]

                                            else
                                                List.map (\calendar -> post model "connections/google/select" [ ( "id", E.string calendar.id ) ] ("Synchronize " ++ calendar.summary)) calendars
                                        )
                                    )
                        , Layout.stack [ Layout.gap 2 ] (List.map (viewStream model) google.streams)
                        , if google.mode == "dummy" then
                            Layout.stack [ Layout.gap 2 ]
                                [ Text.headingAt 3 "Remote Google simulator"
                                , Text.muted "Change the simulated provider, then Sync now. After an error, clear it and wait for the displayed retry time."
                                , Layout.row [ Layout.gap 2, Layout.wrap ]
                                    (List.map (\( change, label ) -> post model "connections/google/simulate" [ ( "change", E.string change ) ] label)
                                        [ ( "change", "Change remote event" ), ( "delete", "Delete remote event" ), ( "expired", "Expire sync token" ), ( "rate", "Rate limit (429)" ), ( "offline", "Outage" ), ( "denied", "Revoke access (401)" ), ( "", "Clear error" ) ]
                                    )
                                ]

                          else
                            Text.muted "No changes are written back to your Google account. Disconnect removes local credentials and mirrored data; you can revoke the grant in your Google account too."
                        ]
                )
            )
        ]


viewStream : Model -> Stream -> Html Msg
viewStream model stream =
    Layout.stack []
        [ Text.paragraph stream.name
        , Text.muted
            (if stream.lastSync == 0 then
                "Waiting for first sync"

             else
                "Last successful sync: " ++ String.fromInt (max 0 (model.now - stream.lastSync)) ++ " seconds ago"
            )
        , Text.muted ("Next poll in " ++ String.fromInt (max 0 (stream.nextSync - model.now)) ++ " seconds · consecutive failures: " ++ String.fromInt stream.failures)
        , Text.paragraph stream.error
        ]


inboxDecoder : D.Decoder Inbox
inboxDecoder =
    D.map4 Inbox
        (D.field "email" D.string)
        (D.field "unread" D.int)
        (D.field "items" (D.list (D.map6 Notice (D.field "id" D.string) (D.field "kind" D.string) (D.field "message" D.string) (D.field "shareId" D.string) (D.field "seen" D.bool) (D.field "at" D.string))))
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
