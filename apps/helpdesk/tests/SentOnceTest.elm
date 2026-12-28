module SentOnceTest exposing (suite)

{-| A press that is repeated because its answer was lost. The ticket has been read again in between, with what
the first press did in it; the repeated press must still be the same request. The next key of the `Keys` tells
how many requests were made.
-}

import Api
import Api.Tickets as Tickets exposing (Detail)
import Context exposing (Context)
import Expect
import Json.Decode as D
import Klar.Api as KlarApi
import Klar.Locale as Locale
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Settings as Settings
import Page.Ticket.Composer as Composer exposing (Msg(..))
import Page.Ticket.Outgoing exposing (Send(..), Written)
import Test exposing (Test, describe, test)
import Time


context : Context
context =
    { settings = Settings.default
    , user =
        { id = 1, email = "", name = "Ada", role = "agent", language = "en", theme = "system", demo = False, permissions = [], preferences = Nothing, zone = Time.utc, queues = [], singleKeys = True, workQueues = [], active = True, signature = "", availability = "online", notificationsOff = [], servedAt = 0 }
    , can = \_ -> True
    }


detailText : List Int -> String
detailText messages =
    """{"ticket":{"id":7,"subject":"Refund","status":"open","priority":"normal","queueId":1,"queue":"Billing","assigneeId":1,"assignee":"Ada","customerId":2,"customer":"Kari","orgId":3,"org":"Fjord","channel":"email","tags":[],
"createdAt":1000,"updatedAt":1000,"firstResponseDueAt":1000,"resolutionDueAt":1000,"firstRespondedAt":null,"resolvedAt":null,"version":3,"csat":null,"csatComment":"",
"sla":{"state":"onTrack","clock":"resolution","dueAt":null,"remainingMinutes":0,"running":false,"planName":"","calendarName":"","asOf":0,"resumesAt":null,"pausedMinutes":0},"waitingOn":"","topicId":null,"topic":"","topicNb":""},
"customer":{"id":2,"orgId":3,"org":"Fjord","name":"Kari","email":"","phone":"","language":"en","tickets":1,"open":1,"notes":"","blocked":false,"version":1,"createdAt":1000,"lastContactAt":0},
"related":[],"orgRelated":[],"followers":[],"history":[],"earlier":0,"allowed":{},"draft":null,"possibleDuplicate":null,"problem":null,"incidents":[],"incidentCount":0,"followUpOf":null,"followUps":[],"articles":[],"unsent":[],"snoozedUntilAt":null,"messages":["""
        ++ String.join "," (List.map messageText messages)
        ++ "]}"


messageText : Int -> String
messageText id =
    """{"id":""" ++ String.fromInt id ++ ""","authorKind":"agent","authorName":"Ada","internal":false,"body":"x","createdAt":1000,"via":"web"}"""


{-| Hands the reply box of the ticket, with a text in it, to the test, and what reads the ticket again.
-}
box : (Composer.State -> (List Int -> Composer.State -> Composer.State) -> Expect.Expectation) -> Expect.Expectation
box check =
    let
        read messages =
            D.decodeString Tickets.detail (detailText messages) |> Result.map Composer.load
    in
    case ( read [ 618 ], read [ 618, 619 ] ) of
        ( Ok first, Ok second ) ->
            Composer.init (KlarApi.keys "s") 7
                |> first
                |> write "We have refunded you."
                |> (\state ->
                        check state
                            (\messages ->
                                if List.member 619 messages then
                                    second

                                else
                                    first
                            )
                   )

        ( Err error, _ ) ->
            Expect.fail (D.errorToString error)

        ( _, Err error ) ->
            Expect.fail (D.errorToString error)


write : String -> Composer.State -> Composer.State
write text state =
    { state | editor = MarkdownEditor.setValue text state.editor }


step : Composer.Msg -> Composer.State -> Composer.State
step msg state =
    case Composer.update context msg state of
        ( next, _, _ ) ->
            next


{-| No answer came, or the server refused.
-}
answered : KlarApi.Answer -> Composer.Msg
answered what =
    KlarApi.write { method = "POST", url = "/elsewhere", body = Nothing } Tickets.detail (KlarApi.keys "x")
        |> Tuple.second
        |> (\request -> Sent (Written 7 "We have refunded you." False) (request.read what))


nextKey : Composer.State -> String
nextKey =
    .keys >> KlarApi.newKey >> Tuple.second


suite : Test
suite =
    describe "a press repeated after a lost answer"
        [ test "Send, with the stored reply read in between, is the same request" <|
            \_ ->
                box
                    (\state read ->
                        state
                            |> step (SendReply Default)
                            |> step (answered KlarApi.NoAnswer)
                            |> read [ 618, 619 ]
                            |> step (SendReply Default)
                            |> nextKey
                            |> Expect.equal "s-3"
                    )
        , test "it stays the same when the person had to sign in between" <|
            \_ ->
                box
                    (\state read ->
                        state
                            |> step (SendReply Default)
                            |> step (answered KlarApi.TimedOut)
                            |> read [ 618, 619 ]
                            |> step (SendReply Default)
                            |> step (answered (KlarApi.Answered 401 ""))
                            |> step (SendReply Default)
                            |> nextKey
                            |> Expect.equal "s-3"
                    )
        , test "a text that is changed is another reply, sent on what is on the page now" <|
            \_ ->
                box
                    (\state read ->
                        state
                            |> step (SendReply Default)
                            |> step (answered KlarApi.NoAnswer)
                            |> read [ 618, 619 ]
                            |> step (SetInternal True)
                            |> step (SendReply Default)
                            |> (\sent -> ( nextKey sent, sent.against ))
                            |> Expect.equal ( "s-4", Just 619 )
                    )
        , test "after a refusal for what it says, the next press has seen what came since" <|
            \_ ->
                box
                    (\state read ->
                        state
                            |> step (SendReply Default)
                            |> step (answered (KlarApi.Answered 422 """{"code":"validation","message":"No","fields":{"status":"Choose a contact reason first."}}"""))
                            |> read [ 618, 619 ]
                            |> step (SendReply Default)
                            |> .against
                            |> Expect.equal (Just 619)
                    )
        , test "a snooze for a day asks for the time of the first press, for ten minutes" <|
            \_ ->
                let
                    at minutes =
                        Settings.withNow (Time.millisToPosix (minutes * 60000)) Settings.default

                    first =
                        Tickets.snoozeUntil (at 0) 7 Nothing
                in
                [ Tickets.snoozeUntil (at 2) 7 (Just ( 7, first )), Tickets.snoozeUntil (at 2) 8 (Just ( 7, first )), Tickets.snoozeUntil (at 60) 7 (Just ( 7, first )) ]
                    |> List.map (\until -> (until - first) // 60000)
                    |> Expect.equal [ 0, 2, 60 ]
        , test "a write of the page is still the same one after a dialog was opened" <|
            \_ ->
                let
                    archive state =
                        Api.behind (Api.write Locale.en { method = "PUT", url = "/api/tags/1", body = Nothing } Api.empty (\_ -> ())) state |> Tuple.first
                in
                { keys = KlarApi.keys "t", forms = KlarApi.keys "t" }
                    |> archive
                    |> Api.newKeys
                    |> archive
                    |> .forms
                    |> KlarApi.newKey
                    |> Tuple.second
                    |> Expect.equal "t-3"
        ]
