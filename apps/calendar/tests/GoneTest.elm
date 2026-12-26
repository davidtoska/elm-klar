module GoneTest exposing (suite)

{-| Which event gets the focus when another is deleted.
-}

import Api.Occurrences as Served exposing (Mask(..))
import Expect
import Gcal exposing (AccessRole(..), CalendarEntry)
import Occurrence exposing (Occurrence)
import Page.Calendar.Gone as Gone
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


at : String -> Int -> Served.Occurrence
at id hours =
    { served | eventId = id, startMs = served.startMs + hours * 3600000, endMs = served.endMs + hours * 3600000 }


from : List Served.Occurrence -> List Occurrence
from =
    List.map (Occurrence.fromServed oslo [ entry "ada@example.com" Owner ])


nearest : Served.Occurrence -> List Served.Occurrence -> Maybe String
nearest gone others =
    from [ gone ]
        |> List.head
        |> Maybe.andThen (\occ -> Gone.nearest occ (from (gone :: others)))
        |> Maybe.map (.event >> .id)


suite : Test
suite =
    describe "the focus after an event is deleted"
        [ test "goes to the event closest in time" <|
            \_ -> nearest (at "gone" 0) [ at "early" -2, at "next" 1, at "late" 5 ] |> Expect.equal (Just "next")
        , test "goes to the same day before a closer one of another day" <|
            \_ -> nearest (at "gone" 12) [ at "same day" 2, at "tomorrow" 15 ] |> Expect.equal (Just "same day")
        , test "never goes to another date of the same series, which may be gone too" <|
            \_ ->
                nearest (at "series" 0) [ at "series" 1, (\o -> { o | seriesId = "series" }) (at "changed" 2), at "other" 48 ]
                    |> Expect.equal (Just "other")
        , test "nor from a changed date to its series" <|
            \_ -> nearest ((\o -> { o | seriesId = "series" }) (at "changed" 0)) [ at "series" 24 ] |> Expect.equal Nothing
        , test "has nowhere to go in an empty calendar" <|
            \_ -> nearest (at "gone" 0) [] |> Expect.equal Nothing
        ]
