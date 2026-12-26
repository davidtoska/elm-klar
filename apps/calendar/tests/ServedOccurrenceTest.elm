module ServedOccurrenceTest exposing (suite)

{-| The occurrences of `api/occurrences` as the page works with them: wall minutes in
the person's zone, locked when masked or recurring, the neutral holiday, and the day
markers of the mini month.
-}

import Api.Occurrences as Served exposing (Mask(..))
import Expect
import Gcal exposing (AccessRole(..), CalendarEntry)
import Klar.Date as Date
import Occurrence
import Test exposing (Test, describe, test)
import Time


oslo : Time.Zone
oslo =
    Time.customZone 60 []


entry : String -> AccessRole -> CalendarEntry
entry id role =
    { id = id
    , summary = id
    , description = ""
    , timeZone = "Europe/Oslo"
    , backgroundColor = "#336699"
    , foregroundColor = "#ffffff"
    , accessRole = role
    , primary = id == "ada@example.com"
    , selected = True
    }


served : Served.Occurrence
served =
    { calendarId = "ada@example.com"
    , eventId = "e1"
    , startMs = 1773133200000
    , endMs = 1773136800000
    , allDay = False
    , from = Nothing
    , to = Nothing
    , zone = "Europe/Oslo"
    , role = "owner"
    , invited = False
    , response = ""
    , masked = Unmasked
    , title = "Planning"
    , location = "Hall"
    , organizer = "ada@example.com"
    , organizerName = "ada@example.com"
    , attendeeCount = 0
    , status = "confirmed"
    , tentative = False
    , transparent = False
    , eventType = "default"
    , recurring = False
    , moved = False
    , hasRoom = False
    , seriesId = ""
    , originalStartMs = Nothing
    , unsupported = False
    , rule = ""
    , holiday = ""
    , color = ""
    }


entries : List CalendarEntry
entries =
    [ entry "ada@example.com" Owner ]


suite : Test
suite =
    describe "served occurrences"
        [ test "a timed occurrence is in the wall minutes of the zone, with the key of the server" <|
            \_ ->
                let
                    occ =
                        Occurrence.fromServed oslo entries served
                in
                Expect.equal ( occ.end - occ.start, modBy 1440 occ.start, occ.key )
                    ( 60, (1773133200 // 60 + 60) |> modBy 1440, "ada@example.com/e1/1773133200000" )
        , test "an all-day occurrence takes its dates, the last one inclusive" <|
            \_ ->
                let
                    occ =
                        Occurrence.fromServed oslo
                            entries
                            { served | allDay = True, from = Date.fromParts 2027 3 15, to = Date.fromParts 2027 3 16 }
                in
                Expect.equal ( occ.allDay, occ.end - occ.start ) ( True, 2 * 1440 )
        , test "a masked occurrence is locked; an own single or recurring one is not (N10: a series is moved with a scope)" <|
            \_ ->
                let
                    locked item =
                        Occurrence.isLocked (Occurrence.fromServed oslo entries item)
                in
                Expect.equal
                    [ locked served, locked { served | masked = PrivateMask }, locked { served | recurring = True } ]
                    [ False, True, False ]
        , test "a holiday of a calendar the person does not list is locked and known as one" <|
            \_ ->
                let
                    occ =
                        Occurrence.fromServed oslo entries { served | calendarId = "holidays-no", role = "reader" }
                in
                Expect.equal ( Occurrence.isHoliday occ, Occurrence.isLocked occ ) ( True, True )
        , test "an invitation from a calendar that is not listed falls on the person's own calendar" <|
            \_ ->
                let
                    occ =
                        Occurrence.fromServed oslo entries { served | calendarId = "olga@example.org", invited = True, role = "attendee" }
                in
                Expect.equal occ.calendar.id "ada@example.com"
        , test "an event with a colour of its own has it on the grid, any other the colour of its calendar" <|
            \_ ->
                List.map (Occurrence.fromServed oslo entries >> Occurrence.colorOf) [ { served | color = "11" }, served ]
                    |> Expect.equal [ "#dc2127", "#336699" ]
        ]
