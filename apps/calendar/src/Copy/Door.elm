module Copy.Door exposing (bookNow, booked, busyUntil, checkIn, checkInHelp, checkedIn, come, fits, free, freeUntil, next, noMore, open, private, welcome)

{-| The texts of the display at the door of a room, in English and Norwegian (E3).
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    Locale.pick l { en = en, nb = nb }


freeUntil : Locale -> String -> String
freeUntil l time =
    t "Free until " "Ledig til " l ++ time


free : Locale -> String
free =
    t "Free for the rest of the day" "Ledig resten av dagen"


busyUntil : Locale -> String -> String
busyUntil l time =
    t "Busy until " "Opptatt til " l ++ time


private : Locale -> String
private =
    t "Booked" "Booket"


next : Locale -> String
next =
    t "Next" "Neste"


noMore : Locale -> String
noMore =
    t "No more bookings today" "Ingen flere bookinger i dag"


bookNow : Locale -> String
bookNow =
    t "Book 30 min now" "Book 30 min nå"


fits : Locale -> String
fits =
    t "The room can be booked here when it is free for 30 minutes." "Rommet kan bookes her når det er ledig i 30 minutter."


checkIn : Locale -> String
checkIn =
    t "Check in" "Sjekk inn"


{-| "Check in to the 10:00 meeting before 10:10"
-}
come : Locale -> String -> String
come l from =
    t "Check in to the meeting at " "Sjekk inn til møtet kl. " l ++ from ++ t ", or the room is given back." ", ellers blir rommet frigitt." l


checkInHelp : Locale -> String
checkInHelp =
    t "Check-in opens 5 minutes before a meeting." "Innsjekking åpner 5 minutter før et møte."


checkedIn : Locale -> String
checkedIn =
    t "Checked in" "Sjekket inn"


welcome : Locale -> String
welcome =
    t "You are checked in." "Du er sjekket inn."


booked : Locale -> String
booked =
    t "The room is yours for 30 minutes." "Rommet er ditt i 30 minutter."


open : Locale -> String
open =
    t "Door display" "Dørskjerm"
