module OccurrenceKeyTest exposing (suite)

{-| The keys of occurrences in the grid, and the decoder of `api/occurrences`
reading an answer as the server writes it (recorded from `TestPrivateEventIsMasked`
and `TestInvitedEventShowsInAttendeesPrimary`, with the private one masked).
-}

import Api.Occurrences as Occurrences exposing (Mask(..))
import Dict
import Expect
import Json.Decode as Decode
import Klar.Date as Date
import Test exposing (Test, describe, test)


recorded : String
recorded =
    """{"items":[
 {"calendarId":"team-1@group.calendar.local","eventId":"abc123","startMs":1773133200000,"endMs":1773136800000,
  "allDay":false,"zone":"Europe/Oslo","role":"attendee","invited":true,"response":"needsAction","masked":"none",
  "title":"Planning","location":"Hall","organizer":"olga@example.org","attendeeCount":2,"status":"tentative",
  "tentative":true,"transparent":false,"eventType":"default","recurring":true,"moved":false,"hasRoom":true,"seriesId":""},
 {"calendarId":"olga@example.org","eventId":"def456","startMs":1773133200000,"endMs":1773136800000,
  "allDay":false,"zone":"Europe/Oslo","role":"reader","invited":false,"response":"","masked":"private",
  "title":"Private","location":"","organizer":"","attendeeCount":0,"status":"confirmed","tentative":false,
  "transparent":false,"eventType":"default","recurring":false,"moved":false,"hasRoom":false},
 {"calendarId":"olga@example.org","eventId":"ghi789","startMs":1773532800000,"endMs":1773705600000,
  "allDay":true,"from":"2027-03-15","to":"2027-03-16","zone":"Europe/Oslo","role":"freeBusyReader","invited":false,
  "response":"","masked":"busy","title":"Busy","location":"","organizer":"","attendeeCount":0,"status":"confirmed",
  "tentative":false,"transparent":false,"eventType":"default","recurring":false,"moved":false,"hasRoom":false}
 ],"truncated":false,
 "stale":[{"calendarId":"google-1","summary":"Demo Google calendar","lastSyncMs":1773132000000,"failure":"rate limited"}]}"""


suite : Test
suite =
    describe "api/occurrences"
        [ test "a recorded answer decodes with its masks, dates and stale list" <|
            \_ ->
                case Decode.decodeString Occurrences.decoder recorded of
                    Ok answer ->
                        Expect.all
                            [ \a -> Expect.equal (List.map .masked a.items) [ Unmasked, PrivateMask, BusyMask ]
                            , \a -> Expect.equal (List.map .title a.items) [ "Planning", "Private", "Busy" ]
                            , \a -> Expect.equal (List.map .invited a.items) [ True, False, False ]
                            , \a -> Expect.equal (List.map (.from >> Maybe.map Date.toIso) a.items) [ Nothing, Nothing, Just "2027-03-15" ]
                            , \a -> Expect.equal (List.map (.to >> Maybe.map Date.toIso) a.items) [ Nothing, Nothing, Just "2027-03-16" ]
                            , \a -> Expect.equal (List.map .hasRoom a.items) [ True, False, False ]
                            , \a -> Expect.equal (List.map .tentative a.items) [ True, False, False ]
                            , \a -> Expect.equal a.truncated False
                            , \a -> Expect.equal (List.map .failure a.stale) [ "rate limited" ]
                            ]
                            answer

                    Err e ->
                        Expect.fail (Decode.errorToString e)
        , test "an unknown mask is refused" <|
            \_ ->
                Decode.decodeString Occurrences.decoder """{"items":[{"calendarId":"c","eventId":"e","startMs":1,"endMs":2,"allDay":false,"zone":"UTC","role":"owner","invited":false,"masked":"secret","title":"x"}],"truncated":false,"stale":[]}"""
                    |> Result.map (always ())
                    |> Expect.err
        , test "the per-day counts decode" <|
            \_ ->
                Decode.decodeString Occurrences.daysDecoder """{"days":{"2027-03-10":1,"2027-03-11":3},"truncated":false}"""
                    |> Result.map Dict.toList
                    |> Expect.equal (Ok [ ( "2027-03-10", 1 ), ( "2027-03-11", 3 ) ])
        , describe "keys"
            [ test "a key reads back" <|
                \_ ->
                    Occurrences.parseKey "team-1@group.calendar.local/abc123/1773133200000"
                        |> Expect.equal (Just { room = Nothing, calendarId = "team-1@group.calendar.local", eventId = "abc123", startMs = 1773133200000 })
            , test "a key with a room reads back" <|
                \_ ->
                    Occurrences.parseKey "room-7~olga@example.org/def456/1773133200000"
                        |> Expect.equal (Just { room = Just "room-7", calendarId = "olga@example.org", eventId = "def456", startMs = 1773133200000 })
            , test "a calendar id with a slash keeps it" <|
                \_ ->
                    Occurrences.parseKey "a/b/ev/5"
                        |> Maybe.map .calendarId
                        |> Expect.equal (Just "a/b")
            , test "broken keys are Nothing" <|
                \_ ->
                    List.map Occurrences.parseKey [ "", "a/b", "a/b/x", "//5" ]
                        |> Expect.equal [ Nothing, Nothing, Nothing, Nothing ]
            , test "the range address is relative and holds the zone and calendars" <|
                \_ ->
                    case ( Date.fromIso "2027-03-08", Date.fromIso "2027-03-14" ) of
                        ( Just from, Just to ) ->
                            Occurrences.rangeUrl { from = from, to = to, zone = "Europe/Oslo", calendars = [ "primary" ], holidays = True }
                                |> Expect.equal "api/occurrences?from=2027-03-08&to=2027-03-14&zone=Europe%2FOslo&calendars=primary&holidays=1"

                        _ ->
                            Expect.fail "dates"
            ]
        ]
