module Copy.Dashboard exposing (bookedOf, coming, comingNone, conflicts, conflictsNote, focus, focusNote, hourUnit, hours, nextFree, nextFreeNone, noRoom, noRoomNote, ofRooms, oldest, over, overCapacity, overCapacityNote, overNote, queueEmpty, requests, roomsNow, sites, sitesClosed, sitesHelp, subtitle, team, teamHelp, teamLimit, teamNone, thisWeek, title, unanswered, unansweredNote, useIt, used, weeks, weeksHelp)

{-| The texts of the dashboard, in English and Norwegian (N18a).
-}

import Klar.Locale as Locale exposing (Locale)


title : Locale -> String
title l =
    Locale.pick l { en = "Dashboard", nb = "Dashbord" }


subtitle : Locale -> String
subtitle l =
    Locale.pick l { en = "What needs you, and how your time is spent", nb = "Hva som trenger deg, og hvordan tiden din brukes" }


conflicts : Locale -> String
conflicts l =
    Locale.pick l { en = "Conflicts this week", nb = "Konflikter denne uken" }


conflictsNote : Locale -> String
conflictsNote l =
    Locale.pick l { en = "Meetings of yours that overlap", nb = "Møtene dine som overlapper" }


unanswered : Locale -> String
unanswered l =
    Locale.pick l { en = "Waiting for my reply", nb = "Venter på svar fra meg" }


unansweredNote : Locale -> String
unansweredNote l =
    Locale.pick l { en = "Invitations with a date ahead", nb = "Invitasjoner med en dato fremover" }


noRoom : Locale -> String
noRoom l =
    Locale.pick l { en = "Meetings without a room", nb = "Møter uten rom" }


noRoomNote : Locale -> String
noRoomNote l =
    Locale.pick l { en = "Yours, 3 or more guests at one site, next 14 days", nb = "Dine, 3 eller flere gjester på ett sted, neste 14 dager" }


focus : Locale -> String
focus l =
    Locale.pick l { en = "Focus time left this week", nb = "Fokustid igjen denne uken" }


focusNote : Locale -> String
focusNote l =
    Locale.pick l { en = "Free hours inside your working hours", nb = "Ledige timer i arbeidstiden din" }


coming : Locale -> String
coming l =
    Locale.pick l { en = "Next meetings", nb = "Neste møter" }


comingNone : Locale -> String
comingNone l =
    Locale.pick l { en = "No meetings ahead", nb = "Ingen møter fremover" }


nextFree : Locale -> String
nextFree l =
    Locale.pick l { en = "Next free two hours", nb = "Neste ledige to timer" }


nextFreeNone : Locale -> Int -> String
nextFreeNone l days =
    Locale.pick l { en = "No two free hours in the next " ++ String.fromInt days ++ " days.", nb = "Ingen to ledige timer de neste " ++ String.fromInt days ++ " dagene." }


useIt : Locale -> String
useIt l =
    Locale.pick l { en = "Create an event then", nb = "Lag en hendelse da" }


weeks : Locale -> String
weeks l =
    Locale.pick l { en = "My meeting hours per week", nb = "Møtetimene mine per uke" }


weeksHelp : Locale -> String
weeksHelp l =
    Locale.pick l { en = "13 weeks back, this week and 12 weeks ahead. What overlaps counts once.", nb = "13 uker tilbake, denne uken og 12 uker frem. Det som overlapper, telles én gang." }


hours : Locale -> String
hours l =
    Locale.pick l { en = "Hours", nb = "Timer" }


thisWeek : Locale -> String
thisWeek l =
    Locale.pick l { en = "This week", nb = "Denne uken" }


team : Locale -> String
team l =
    Locale.pick l { en = "Meeting hours of my team this week", nb = "Møtetimer i teamet mitt denne uken" }


teamHelp : Locale -> String
teamHelp l =
    Locale.pick l { en = "Choose a person to see their page.", nb = "Velg en person for å se siden deres." }


teamNone : Locale -> String
teamNone l =
    Locale.pick l { en = "Nobody has you as their manager.", nb = "Ingen har deg som leder." }


teamLimit : Locale -> String
teamLimit l =
    Locale.pick l { en = "25 hours", nb = "25 timer" }


over : Locale -> Int -> String
over l limit =
    Locale.pick l { en = "People over " ++ String.fromInt limit ++ " meeting hours", nb = "Personer over " ++ String.fromInt limit ++ " møtetimer" }


overNote : Locale -> String
overNote l =
    Locale.pick l { en = "In your team, this week", nb = "I teamet ditt, denne uken" }


roomsNow : Locale -> String
roomsNow l =
    Locale.pick l { en = "Rooms in use now", nb = "Rom i bruk nå" }


ofRooms : Locale -> Int -> String
ofRooms l total =
    Locale.pick l { en = "of " ++ String.fromInt total ++ " rooms", nb = "av " ++ String.fromInt total ++ " rom" }


requests : Locale -> String
requests l =
    Locale.pick l { en = "Room requests waiting", nb = "Romforespørsler som venter" }


oldest : Locale -> Int -> String
oldest l days =
    Locale.pick l { en = "The oldest has waited " ++ String.fromInt days ++ " working days", nb = "Den eldste har ventet " ++ String.fromInt days ++ " arbeidsdager" }


queueEmpty : Locale -> String
queueEmpty l =
    Locale.pick l { en = "Nothing waits", nb = "Ingenting venter" }


overCapacity : Locale -> String
overCapacity l =
    Locale.pick l { en = "Over capacity today", nb = "Over kapasitet i dag" }


overCapacityNote : Locale -> String
overCapacityNote l =
    Locale.pick l { en = "Bookings with more people than seats", nb = "Bookinger med flere personer enn plasser" }


sites : Locale -> String
sites l =
    Locale.pick l { en = "Room use by site today", nb = "Rombruk per sted i dag" }


sitesHelp : Locale -> String
sitesHelp l =
    Locale.pick l { en = "Booked part of the bookable hours. Choose a site to open its board.", nb = "Booket del av de bookbare timene. Velg et sted for å åpne romtavlen." }


sitesClosed : Locale -> String
sitesClosed l =
    Locale.pick l { en = "No site has bookable hours today.", nb = "Ingen steder har bookbare timer i dag." }


used : Locale -> String
used l =
    Locale.pick l { en = "In use", nb = "I bruk" }


bookedOf : Locale -> String -> String -> String
bookedOf l booked bookable =
    Locale.pick l { en = booked ++ " of " ++ bookable ++ " hours", nb = booked ++ " av " ++ bookable ++ " timer" }


hourUnit : Locale -> String
hourUnit l =
    Locale.pick l { en = "h", nb = "t" }
