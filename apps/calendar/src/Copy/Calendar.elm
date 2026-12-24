module Copy.Calendar exposing
    ( accountMenu
    , actions
    , agenda
    , agendaEmpty
    , agendaEmptyHelp
    , agendaMore
    , allDay
    , anEvent
    , answerSent
    , answered
    , awaiting
    , busy
    , calendar
    , calendarColor
    , calendarDeleted
    , calendarRemoved
    , calendarsAndDates
    , calendarsFailed
    , chooseDays
    , chooseTimes
    , color
    , colorName
    , create
    , createEvent
    , day
    , dayOf
    , delete
    , deleteCalendar
    , deleteCalendarButton
    , deleteCalendarHelp
    , deleteEvent
    , deleteEventHelp
    , deleteRepeating
    , deleted
    , deletedFrom
    , deletedOne
    , description
    , done
    , edit
    , editEvent
    , emptyFile
    , endAfter
    , ends
    , endsBefore
    , event
    , eventCount
    , eventsOn
    , fileProblem
    , firstDay
    , following
    , goToDate
    , going
    , guestAccounts
    , guestHint
    , guestInvalid
    , guests
    , holidays
    , importHelp
    , importTitle
    , isGoing
    , isOrganizer
    , lastDay
    , lastSynchronised
    , loading
    , location
    , maybe
    , month
    , monthName
    , moreFailed
    , moreOptions
    , moved
    , movedFrom
    , myCalendars
    , newCalendar
    , newEvent
    , newEventOn
    , nextDay
    , nextDays
    , nextMonth
    , nextThree
    , nextWeek
    , no
    , noTitle
    , notCalendarFile
    , notGoing
    , notSynchronised
    , only
    , open
    , openFailed
    , openPage
    , organizer
    , otherCalendars
    , pages
    , peopleHere
    , previousDay
    , previousDays
    , previousMonth
    , previousThree
    , previousWeek
    , remove
    , removeCalendar
    , removeCalendarHelp
    , removeDeclines
    , repeat
    , reply
    , save
    , settingsFor
    , signOut
    , someFailed
    , starts
    , stays
    , sure
    , syncNow
    , threeDays
    , title
    , titleHint
    , today
    , tryAgain
    , undo
    , unknownRule
    , view
    , wasSaved
    , week
    , which
    , wholeSeries
    , workWeek
    , yes
    , zone
    )

{-| The texts of the calendar page, its sidebar and its dialogs, in English and Norwegian. The
English ones are read by the frozen browser files, letter for letter.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    if l == Locale.nb then
        nb

    else
        en


quoted : String -> String
quoted text =
    "“" ++ text ++ "”"


agendaEmptyHelp : Locale -> Int -> String -> String
agendaEmptyHelp l days from =
    t "Nothing planned in the " "Ingenting er planlagt de " l ++ Format.int l days ++ t " days from " " dagene fra " l ++ from ++ "."


calendarDeleted : Locale -> String -> String
calendarDeleted l name =
    t "The calendar " "Kalenderen " l ++ quoted name ++ t " was deleted." " ble slettet." l


calendarRemoved : Locale -> String -> String
calendarRemoved l name =
    quoted name ++ t " was removed from your list." " ble fjernet fra listen din." l


deletedFrom : Locale -> String -> String
deletedFrom l name =
    quoted name ++ t " was deleted from this date on." " ble slettet fra og med denne datoen." l


deletedOne : Locale -> String -> String
deletedOne l name =
    quoted name ++ t " was deleted." " ble slettet." l


only : Locale -> String -> String
only l date =
    t "Only " "Bare " l ++ date


deleteEventHelp : Locale -> String -> String
deleteEventHelp l name =
    quoted name ++ t " is deleted for everyone who sees this calendar." " slettes for alle som ser denne kalenderen." l


deleteCalendarHelp : Locale -> String -> String
deleteCalendarHelp l name =
    quoted name ++ t " and all its events are deleted, also for the people it is shared with." " og alle hendelsene i den slettes, også for dem den er delt med." l


removeCalendarHelp : Locale -> String -> String
removeCalendarHelp l name =
    t "You stop seeing " "Du ser ikke lenger " l ++ quoted name ++ t ". The owner can still share it with you again." ". Eieren kan fortsatt dele den med deg igjen." l


organizer : Locale -> String -> String
organizer l name =
    t "Organizer: " "Arrangør: " l ++ name


isOrganizer : Locale -> String
isOrganizer =
    t " · organizer" " · arrangør"


wasSaved : Locale -> String -> String
wasSaved l name =
    (if name == "" then
        anEvent l

     else
        quoted name
    )
        ++ t " was saved." " ble lagret." l


peopleHere : Locale -> List String -> String
peopleHere l emails =
    t "People here: " "Personer her: " l ++ String.join ", " emails ++ "."


answered : Locale -> String -> String -> String
answered l answer name =
    t "You answered " "Du svarte " l ++ answer ++ t " to " " på " l ++ name ++ "."


moreFailed : Locale -> String -> String
moreFailed l why =
    t "More days could not be loaded: " "Flere dager kunne ikke hentes: " l ++ why


openFailed : Locale -> String -> String
openFailed l why =
    t "The event could not be opened: " "Hendelsen kunne ikke åpnes: " l ++ why


eventCount : Locale -> Int -> String
eventCount l n =
    Format.int l n
        ++ (if n == 1 then
                t " event" " hendelse" l

            else
                t " events" " hendelser" l
           )


eventsOn : Locale -> String -> String
eventsOn l date =
    t "Events on " "Hendelser " l ++ date


newEventOn : Locale -> String -> String
newEventOn l date =
    t "New event on " "Ny hendelse " l ++ date


settingsFor : Locale -> String -> String
settingsFor l name =
    t "Settings and sharing for " "Innstillinger og deling for " l ++ name


lastSynchronised : Locale -> String
lastSynchronised =
    t ": last synchronised " ": sist synkronisert "


notSynchronised : Locale -> String
notSynchronised =
    t ": not synchronised yet" ": ikke synkronisert ennå"


movedFrom : Locale -> String
movedFrom =
    t "moved from " "flyttet fra "


{-| The day of the month inside a period: "14" in English, "14." in Norwegian.
-}
dayOf : Locale -> Int -> String
dayOf l day_ =
    String.fromInt day_ ++ t "" "." l


{-| What is wrong with a calendar file, from the English answer of `Ics.parse`.
-}
fileProblem : Locale -> String -> String
fileProblem l problem =
    if problem == emptyFile Locale.en then
        emptyFile l

    else
        notCalendarFile l


monthName : Locale -> Int -> String
monthName l number =
    let
        names =
            if l == Locale.nb then
                [ "januar", "februar", "mars", "april", "mai", "juni", "juli", "august", "september", "oktober", "november", "desember" ]

            else
                [ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" ]
    in
    List.drop (number - 1) names |> List.head |> Maybe.withDefault ""


{-| The colours an event may have of its own, by Google's id; `name` is Google's English name.
-}
colorName : Locale -> String -> String -> String
colorName l key name =
    if l /= Locale.nb then
        name

    else
        case key of
            "1" ->
                "Lavendel"

            "2" ->
                "Salvie"

            "3" ->
                "Drue"

            "4" ->
                "Flamingo"

            "5" ->
                "Banan"

            "6" ->
                "Mandarin"

            "7" ->
                "Påfugl"

            "8" ->
                "Grafitt"

            "9" ->
                "Blåbær"

            "10" ->
                "Basilikum"

            "11" ->
                "Tomat"

            _ ->
                name


agendaEmpty : Locale -> String
agendaEmpty =
    t "Nothing planned" "Ingenting planlagt"


agendaMore : Locale -> String
agendaMore =
    t "Load 30 more days" "Hent 30 dager til"


deleted : Locale -> String
deleted =
    t "The event was deleted." "Hendelsen ble slettet."


done : Locale -> String
done =
    t "Done." "Ferdig."


deleteRepeating : Locale -> String
deleteRepeating =
    t "Delete a repeating event" "Slette en gjentatt hendelse"


delete : Locale -> String
delete =
    t "Delete" "Slett"


which : Locale -> String
which =
    t "Which events?" "Hvilke hendelser?"


following : Locale -> String
following =
    t "This and following events" "Denne og de følgende"


wholeSeries : Locale -> String
wholeSeries =
    t "All events in the series" "Alle hendelser i serien"


deleteEvent : Locale -> String
deleteEvent =
    t "Delete the event?" "Slette hendelsen?"


deleteCalendar : Locale -> String
deleteCalendar =
    t "Delete the calendar?" "Slette kalenderen?"


deleteCalendarButton : Locale -> String
deleteCalendarButton =
    t "Delete calendar" "Slett kalenderen"


removeCalendar : Locale -> String
removeCalendar =
    t "Remove from your list?" "Fjerne fra listen din?"


remove : Locale -> String
remove =
    t "Remove" "Fjern"


sure : Locale -> String
sure =
    t "Are you sure?" "Er du sikker?"


event : Locale -> String
event =
    t "Event" "Hendelse"


removeDeclines : Locale -> String
removeDeclines =
    t "Remove (declines)" "Fjern (takker nei)"


edit : Locale -> String
edit =
    t "Edit" "Rediger"


busy : Locale -> String
busy =
    t "Busy" "Opptatt"


noTitle : Locale -> String
noTitle =
    t "(No title)" "(Uten tittel)"


unknownRule : Locale -> String
unknownRule =
    t "Repeats (a rule this calendar cannot show)" "Gjentas (en regel denne kalenderen ikke kan vise)"


going : Locale -> String
going =
    t "Going?" "Kommer du?"


yes : Locale -> String
yes =
    t "Yes" "Ja"


maybe : Locale -> String
maybe =
    t "Maybe" "Kanskje"


no : Locale -> String
no =
    t "No" "Nei"


guests : Locale -> String
guests =
    t "Guests" "Gjester"


isGoing : Locale -> String
isGoing =
    t "Going" "Kommer"


notGoing : Locale -> String
notGoing =
    t "Not going" "Kommer ikke"


awaiting : Locale -> String
awaiting =
    t "Awaiting" "Venter"


anEvent : Locale -> String
anEvent =
    t "The event" "Hendelsen"


moreOptions : Locale -> String
moreOptions =
    t "More options" "Flere valg"


save : Locale -> String
save =
    t "Save" "Lagre"


editEvent : Locale -> String
editEvent =
    t "Edit event" "Rediger hendelse"


newEvent : Locale -> String
newEvent =
    t "New event" "Ny hendelse"


title : Locale -> String
title =
    t "Title" "Tittel"


titleHint : Locale -> String
titleHint =
    t "Add a title" "Skriv en tittel"


allDay : Locale -> String
allDay =
    t "All day" "Hele dagen"


firstDay : Locale -> String
firstDay =
    t "First day" "Første dag"


lastDay : Locale -> String
lastDay =
    t "Last day" "Siste dag"


starts : Locale -> String
starts =
    t "Starts" "Starter"


ends : Locale -> String
ends =
    t "Ends" "Slutter"


repeat : Locale -> String
repeat =
    t "Repeat" "Gjenta"


calendar : Locale -> String
calendar =
    t "Calendar" "Kalender"


stays : Locale -> String
stays =
    t "An event stays in its calendar." "En hendelse blir i kalenderen sin."


color : Locale -> String
color =
    t "Color" "Farge"


calendarColor : Locale -> String
calendarColor =
    t "Calendar color" "Kalenderens farge"


location : Locale -> String
location =
    t "Location" "Sted"


guestHint : Locale -> String
guestHint =
    t "Email address, then Enter" "E-postadresse, og så Enter"


guestInvalid : Locale -> String
guestInvalid =
    t "Write an email address." "Skriv en e-postadresse."


description : Locale -> String
description =
    t "Description" "Beskrivelse"


guestAccounts : Locale -> String
guestAccounts =
    t "Guests who have an account here see the invitation in their calendar." "Gjester med konto her ser invitasjonen i kalenderen sin."


endsBefore : Locale -> String
endsBefore =
    t "The event ends before it starts." "Hendelsen slutter før den starter."


chooseDays : Locale -> String
chooseDays =
    t "Choose the first and the last day." "Velg første og siste dag."


endAfter : Locale -> String
endAfter =
    t "The event must end after it starts." "Hendelsen må slutte etter at den starter."


chooseTimes : Locale -> String
chooseTimes =
    t "Choose when the event starts and ends." "Velg når hendelsen starter og slutter."


open : Locale -> String
open =
    t "Open" "Åpne"


openPage : Locale -> String
openPage =
    t "Open event page" "Åpne siden til hendelsen"


reply : Locale -> String
reply =
    t "Reply" "Svar"


create : Locale -> String
create =
    t "Create" "Ny"


createEvent : Locale -> String
createEvent =
    t "Create event" "Ny hendelse"


goToDate : Locale -> String
goToDate =
    t "Go to date" "Gå til dato"


myCalendars : Locale -> String
myCalendars =
    t "My calendars" "Mine kalendere"


newCalendar : Locale -> String
newCalendar =
    t "New calendar" "Ny kalender"


otherCalendars : Locale -> String
otherCalendars =
    t "Other calendars" "Andre kalendere"


syncNow : Locale -> String
syncNow =
    t "Sync now" "Synkroniser nå"


today : Locale -> String
today =
    t "Today" "I dag"


day : Locale -> String
day =
    t "Day" "Dag"


workWeek : Locale -> String
workWeek =
    t "Work week" "Arbeidsuke"


week : Locale -> String
week =
    t "Week" "Uke"


month : Locale -> String
month =
    t "Month" "Måned"


agenda : Locale -> String
agenda =
    t "Agenda" "Agenda"


view : Locale -> String
view =
    t "View" "Visning"


previousDay : Locale -> String
previousDay =
    t "Previous day" "Forrige dag"


previousWeek : Locale -> String
previousWeek =
    t "Previous week" "Forrige uke"


previousMonth : Locale -> String
previousMonth =
    t "Previous month" "Forrige måned"


previousThree : Locale -> String
previousThree =
    t "Previous 3 days" "Forrige 3 dager"


nextThree : Locale -> String
nextThree =
    t "Next 3 days" "Neste 3 dager"


threeDays : Locale -> String
threeDays =
    t "3 days" "3 dager"


calendarsAndDates : Locale -> String
calendarsAndDates =
    t "Calendars and dates" "Kalendere og datoer"


previousDays : Locale -> String
previousDays =
    t "Previous 30 days" "Forrige 30 dager"


nextDay : Locale -> String
nextDay =
    t "Next day" "Neste dag"


nextWeek : Locale -> String
nextWeek =
    t "Next week" "Neste uke"


nextMonth : Locale -> String
nextMonth =
    t "Next month" "Neste måned"


nextDays : Locale -> String
nextDays =
    t "Next 30 days" "Neste 30 dager"


someFailed : Locale -> String
someFailed =
    t "Some events could not be loaded" "Noen hendelser kunne ikke hentes"


tryAgain : Locale -> String
tryAgain =
    t "Try again" "Prøv igjen"


actions : Locale -> String
actions =
    t "Event actions" "Handlinger for hendelsen"


calendarsFailed : Locale -> String
calendarsFailed =
    t "Your calendars could not be loaded" "Kalenderne dine kunne ikke hentes"


answerSent : Locale -> String
answerSent =
    t "Your answer was sent." "Svaret ditt er sendt."


holidays : Locale -> String
holidays =
    t "Public holidays" "Helligdager"


moved : Locale -> String
moved =
    t "moved" "flyttet"


loading : Locale -> String
loading =
    t "Loading" "Laster"


accountMenu : Locale -> String
accountMenu =
    t "Account menu" "Kontomeny"


signOut : Locale -> String
signOut =
    t "Sign out" "Logg ut"


pages : Locale -> String
pages =
    t "Pages" "Sider"


undo : Locale -> String
undo =
    t "Undo" "Angre"


importTitle : Locale -> String
importTitle =
    t "Connections and import" "Tilkoblinger og import"


importHelp : Locale -> String
importHelp =
    t "From Google Calendar, from a calendar file, or from an invitation that came by email." "Fra Google Kalender, fra en kalenderfil eller fra en invitasjon som kom på e-post."


notCalendarFile : Locale -> String
notCalendarFile =
    t "This is not a calendar file: it has no BEGIN:VCALENDAR." "Dette er ikke en kalenderfil: den mangler BEGIN:VCALENDAR."


emptyFile : Locale -> String
emptyFile =
    t "The file has no events." "Filen har ingen hendelser."


zone : Locale -> String
zone =
    t "Time zone" "Tidssone"
