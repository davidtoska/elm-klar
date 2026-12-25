module Links exposing (bookingPage, bookingPageEdit, bookingPages, event, managePage, meetWith, newBookingPage, newEventAt, newRoom, person, publicPage, publicPageHere, replace, room, roomDisplay, roomEdit, roomPage, roomSign)

{-| The addresses that pages, the palette and the dashboard write themselves.
-}

import Browser.Navigation as Nav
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


{-| Writes the address of a page that keeps its search in it, while that page is the `open` one. An answer
that comes after the person has left must not lead back to the page.
-}
replace : Nav.Key -> { open : Route.Page, own : Route.Page } -> String -> Cmd msg
replace key pages address =
    if pages.open == pages.own then
        Nav.replaceUrl key address

    else
        Cmd.none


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


{-| The page of one room, its form and its door sign.
-}
roomPage : String -> String
roomPage id =
    Route.href (Route.RoomDetail id)


roomEdit : String -> String
roomEdit id =
    Route.href (Route.RoomEdit (Just id))


newRoom : String
newRoom =
    Route.href (Route.RoomEdit Nothing)


roomDisplay : String -> String
roomDisplay id =
    Route.href (Route.RoomDisplay id)


roomSign : String -> Date.Date -> String
roomSign id day =
    Route.href (Route.RoomSign id) ++ "?date=" ++ Date.toIso day


{-| The booking pages of the owner, one of them, and its form.
-}
bookingPages : String
bookingPages =
    Route.href Route.BookingPages


bookingPage : String -> String
bookingPage id =
    Route.href (Route.BookingPage id)


bookingPageEdit : String -> String
bookingPageEdit id =
    Route.href (Route.BookingEdit (Just id))


newBookingPage : String
newBookingPage =
    Route.href (Route.BookingEdit Nothing)


{-| What a visitor is sent: the whole address of a booking page, and of one booking.
-}
publicPage : { a | address : String } -> String -> String
publicPage at slug =
    at.address ++ publicPageHere slug


publicPageHere : String -> String
publicPageHere slug =
    Route.href (Route.Book slug)


managePage : String -> String
managePage token =
    Route.href (Route.BookManage token)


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
