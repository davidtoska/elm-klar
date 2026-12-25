module QueueSummaryTest exposing (suite)

import Api.Inbox as Inbox
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Klar.Settings as Settings
import Page.Inbox.Row
import Test exposing (Test, describe, test)


row : { awaiting : String, hasDraft : Bool, state : String } -> String
row r =
    """{"id":48213,"subject":"Charged twice","status":"open","priority":"high","queueId":1,"queue":"Billing",
    "assigneeId":3,"assignee":"Ada Lund","customerId":9,"customer":"Ingrid Solheim","orgId":4,"org":"Nordlys AS",
    "channel":"email","tags":[],"createdAt":1000,"updatedAt":1000,"firstResponseDueAt":1000,"resolutionDueAt":1000,
    "firstRespondedAt":null,"resolvedAt":null,"version":2,"csat":null,"csatComment":"","waitingOn":"","type":"question",
    "topicId":null,"topic":"","topicNb":"","awaiting":\""""
        ++ r.awaiting
        ++ """","preview":"Hello","hasDraft":"""
        ++ (if r.hasDraft then
                "true"

            else
                "false"
           )
        ++ """,
    "snoozedUntilAt":null,
    "sla":{"state":\""""
        ++ r.state
        ++ """","clock":"resolution","dueAt":null,"remainingMinutes":-180,"running":true,"planName":"Standard","calendarName":"Norway","asOf":1000,"resumesAt":null,"pausedMinutes":0}}"""


summary : Locale.Locale -> { awaiting : String, hasDraft : Bool, state : String } -> String
summary l r =
    case D.decodeString Inbox.item (row r) of
        Ok item ->
            Page.Inbox.Row.summary (Settings.withLocale l Settings.default) item

        Err error ->
            D.errorToString error


parts : String -> List String
parts =
    String.split " · "


suite : Test
suite =
    describe "The inbox row's summary"
        [ test "state word first, then whose turn, customer, organisation, priority" <|
            \_ ->
                summary Locale.en { awaiting = "agent", hasDraft = False, state = "breached" }
                    |> parts
                    |> List.drop 1
                    |> Expect.equal [ "Customer waiting", "Ingrid Solheim", "Nordlys AS", "High" ]
        , test "the SLA comes first" <|
            \_ ->
                summary Locale.en { awaiting = "agent", hasDraft = False, state = "breached" }
                    |> parts
                    |> List.head
                    |> Maybe.map (String.startsWith "Breached")
                    |> Expect.equal (Just True)
        , test "a draft ends the line" <|
            \_ ->
                summary Locale.en { awaiting = "customer", hasDraft = True, state = "ok" }
                    |> parts
                    |> List.reverse
                    |> List.take 1
                    |> Expect.equal [ "Draft" ]
        , test "waiting on the customer says so" <|
            \_ ->
                summary Locale.en { awaiting = "customer", hasDraft = False, state = "ok" }
                    |> parts
                    |> List.member "Waiting on customer"
                    |> Expect.equal True
        , test "Norwegian words in Norwegian" <|
            \_ ->
                summary Locale.nb { awaiting = "agent", hasDraft = True, state = "ok" }
                    |> parts
                    |> List.member "Kunden venter"
                    |> Expect.equal True
        ]
