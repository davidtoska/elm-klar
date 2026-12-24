module Links exposing (event, meetWith, newEventAt, person, room)

{-| The addresses that pages, the palette and the dashboard write themselves.
-}

import Context exposing (Context)
import Klar.Date as Date
import Klar.Format as Format
import Route
import Time
import Url


{-| One occurrence of an event.
-}
event : { a | calendarId : String, eventId : String, startMs : Int } -> String
event at =
    Route.href (Route.EventDetail { calendarId = at.calendarId, eventId = at.eventId, at = Just at.startMs })


{-| The page of a person.
-}
person : String -> String
person email =
    Route.href (Route.Person email)


{-| The editor with a guest filled in.
-}
meetWith : String -> String
meetWith email =
    Route.href (Route.EventEdit Nothing) ++ "?guest=" ++ Url.percentEncode email


{-| A room: the board of its site, today.
-}
room : Context -> String -> String
room ctx siteId =
    Route.href (Route.RoomsBoard (Just { site = siteId, date = ctx.today }))


{-| The editor with a time filled in, on the reader's clock.
-}
newEventAt : Context -> Int -> Int -> String
newEventAt ctx from to =
    let
        wall ms =
            let
                at =
                    Time.millisToPosix ms
            in
            Date.toIso (Date.fromPosix ctx.zone at) ++ "T" ++ Format.time ctx.zone at
    in
    Route.href (Route.EventEdit Nothing) ++ "?start=" ++ wall from ++ "&end=" ++ wall to
