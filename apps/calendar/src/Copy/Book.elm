module Copy.Book exposing (askCancel, booked, bookedHelp, cancel, cancelHelp, cancelled, cancelledHelp, change, choose, confirmBook, confirmCancel, confirmMove, dayFull, details, done, email, emailHelp, free, keep, manage, manageHelp, manageLink, minutes, moved, name, noTimes, noTimesInMonth, notHere, notHereHelp, note, noteHelp, over, pickDay, place, stay, steps, taken, timesOn, title, titleManage, when, with, yourZone, zoneHelp)

{-| The texts a visitor of a booking page reads, in English and Norwegian (E2).
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    Locale.pick l { en = en, nb = nb }


title : Locale -> String
title =
    t "Book a time" "Bestill en tid"


titleManage : Locale -> String
titleManage =
    t "Your booking" "Bestillingen din"


with : Locale -> String -> String
with l owner =
    t "With " "Med " l ++ owner


minutes : Locale -> Int -> String
minutes l n =
    Format.int l n ++ " " ++ t "minutes" "minutter" l


steps : Locale -> String
steps =
    t "Steps of the booking" "Stegene i bestillingen"


choose : Locale -> String
choose =
    t "Choose a time" "Velg en tid"


details : Locale -> String
details =
    t "Your details" "Om deg"


done : Locale -> String
done =
    t "Booked" "Bestilt"


yourZone : Locale -> String
yourZone =
    t "Your time zone" "Tidssonen din"


zoneHelp : Locale -> String
zoneHelp =
    t "All times are shown on this clock" "Alle tider vises på denne klokken"


pickDay : Locale -> String
pickDay =
    t "Days with free times" "Dager med ledige tider"


free : Locale -> Int -> String
free l n =
    Format.int l n
        ++ " "
        ++ (if n == 1 then
                t "free time" "ledig tid" l

            else
                t "free times" "ledige tider" l
           )


timesOn : Locale -> String -> String
timesOn l day =
    t "Free times on " "Ledige tider " l ++ day


dayFull : Locale -> String
dayFull =
    t "Choose a day in the calendar." "Velg en dag i kalenderen."


noTimesInMonth : Locale -> String
noTimesInMonth =
    t "No free times on the days shown. Try another month." "Ingen ledige tider på dagene som vises. Prøv en annen måned."


noTimes : Locale -> String
noTimes =
    t "No free times just now. Come back another day." "Ingen ledige tider akkurat nå. Kom tilbake en annen dag."


name : Locale -> String
name =
    t "Your name" "Navnet ditt"


email : Locale -> String
email =
    t "Your email" "E-posten din"


emailHelp : Locale -> String
emailHelp =
    t "Seen by the person you meet; nothing is sent to it" "Vises til den du skal møte; det sendes ikke noe til den"


note : Locale -> String
note =
    t "What is it about?" "Hva gjelder det?"


noteHelp : Locale -> String
noteHelp =
    t "You may leave it empty" "Kan stå tomt"


change : Locale -> String
change =
    t "Choose another time" "Velg en annen tid"


confirmBook : Locale -> String
confirmBook =
    t "Book this time" "Bestill denne tiden"


taken : Locale -> String
taken =
    t "Somebody took that time just now. Choose another; what you wrote is kept." "Noen tok den tiden akkurat nå. Velg en annen; det du skrev, er beholdt."


booked : Locale -> String
booked =
    t "Your time is booked" "Tiden er bestilt"


bookedHelp : Locale -> { when : String, owner : String } -> String
bookedHelp l b =
    t ("You meet " ++ b.owner ++ " " ++ b.when ++ ".") ("Du møter " ++ b.owner ++ " " ++ b.when ++ ".") l


manageLink : Locale -> String
manageLink =
    t "Your link" "Lenken din"


manageHelp : Locale -> String
manageHelp =
    t "Keep it: it is the only way to move or cancel the booking, and it is not shown again." "Ta vare på den: den er den eneste måten å flytte eller avlyse på, og den vises ikke igjen."


manage : Locale -> String
manage =
    t "See, move or cancel" "Se, flytt eller avlys"


when : Locale -> String
when =
    t "When" "Når"


place : Locale -> String
place =
    t "Where" "Hvor"


moved : Locale -> String -> String
moved l at =
    t ("Moved to " ++ at ++ ".") ("Flyttet til " ++ at ++ ".") l


confirmMove : Locale -> String -> String
confirmMove l at =
    t "Move to " "Flytt til " l ++ at


stay : Locale -> String
stay =
    t "Keep the time" "Behold tiden"


cancel : Locale -> String
cancel =
    t "Cancel booking" "Avlys bestillingen"


askCancel : Locale -> String
askCancel =
    t "Cancel your booking?" "Avlyse bestillingen?"


cancelHelp : Locale -> String -> String
cancelHelp l owner =
    t ("The time is given to somebody else, and " ++ owner ++ " is told.") ("Tiden gis til noen andre, og " ++ owner ++ " får beskjed.") l


confirmCancel : Locale -> String
confirmCancel =
    t "Yes, cancel" "Ja, avlys"


keep : Locale -> String
keep =
    t "Keep it" "Behold den"


cancelled : Locale -> String
cancelled =
    t "This booking is cancelled" "Bestillingen er avlyst"


cancelledHelp : Locale -> String
cancelledHelp =
    t "You are welcome to book another time." "Du kan gjerne bestille en ny tid."


over : Locale -> String
over =
    t "This time has passed, so it can no longer be changed." "Denne tiden er over, så den kan ikke endres lenger."


notHere : Locale -> String
notHere =
    t "This booking page is not open" "Denne bestillingssiden er ikke åpen"


notHereHelp : Locale -> String
notHereHelp =
    t "The link may be wrong, or the page may have been closed. Ask the person who sent it to you." "Lenken kan være feil, eller siden kan være stengt. Spør den som sendte den til deg."
