module Copy.Search exposing (actions, agenda, allResults, calendarGroup, calendarView, comfortable, compact, createEvent, dark, day, declinedEvents, deleteEvent, demoUsers, density, display, emptyHelp, emptyTitle, english, events, fieldLabel, findTime, general, goTo, goToDate, goToDateHelp, goToDateOf, goToWeek, goToWeekHelp, goToWeekOf, goToday, hiddenByHours, language, leaveDraftFirst, light, minutes, mode, month, nextPeriod, normal, norwegian, openPalette, openSearch, outOfOffice, paletteHint, people, placeholder, previousPeriod, refresh, repeats, roomFacts, rooms, showInGrid, showKeys, slotHeading, startHelp, startTitle, stillSignedIn, subtitle, switchFailed, system, title, view, viewNotSaved, week, weekends, workWeek, workingHoursOnly)

{-| The words of the search page, the command palette, the keys and the "View" menu, in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)


title : Locale -> String
title l =
    Locale.pick l { en = "Search", nb = "Søk" }


subtitle : Locale -> String
subtitle l =
    Locale.pick l { en = "Events, people and rooms you may see", nb = "Hendelser, personer og rom du kan se" }


fieldLabel : Locale -> String
fieldLabel l =
    Locale.pick l { en = "Search for", nb = "Søk etter" }


placeholder : Locale -> String
placeholder l =
    Locale.pick l { en = "A title, a place, a name", nb = "En tittel, et sted, et navn" }


startTitle : Locale -> String
startTitle l =
    Locale.pick l { en = "Search the company", nb = "Søk i bedriften" }


startHelp : Locale -> Int -> String
startHelp l n =
    Locale.pick l { en = "Write at least " ++ String.fromInt n ++ " characters.", nb = "Skriv minst " ++ String.fromInt n ++ " tegn." }


emptyTitle : Locale -> String
emptyTitle l =
    Locale.pick l { en = "No results", nb = "Ingen treff" }


emptyHelp : Locale -> String -> String
emptyHelp l q =
    Locale.pick l { en = "Nothing matches “" ++ q ++ "”. Events are searched a month back and a year ahead.", nb = "Ingenting passer med «" ++ q ++ "». Hendelser søkes en måned tilbake og et år frem." }


events : Locale -> String
events l =
    Locale.pick l { en = "Events", nb = "Hendelser" }


people : Locale -> String
people l =
    Locale.pick l { en = "People", nb = "Personer" }


rooms : Locale -> String
rooms l =
    Locale.pick l { en = "Rooms", nb = "Rom" }


roomFacts : Locale -> String -> Int -> Int -> String
roomFacts l site floor seats =
    Locale.pick l { en = site ++ ", floor " ++ String.fromInt floor ++ ", " ++ String.fromInt seats ++ " seats", nb = site ++ ", etasje " ++ String.fromInt floor ++ ", " ++ String.fromInt seats ++ " plasser" }


repeats : Locale -> String
repeats l =
    Locale.pick l { en = "Repeats", nb = "Gjentas" }


paletteHint : Locale -> String
paletteHint l =
    Locale.pick l { en = "Search or run a command", nb = "Søk eller kjør en kommando" }


allResults : Locale -> String -> String
allResults l q =
    Locale.pick l { en = "Show all results for “" ++ q ++ "”", nb = "Vis alle treff for «" ++ q ++ "»" }


goTo : Locale -> String
goTo l =
    Locale.pick l { en = "Go to", nb = "Gå til" }


actions : Locale -> String
actions l =
    Locale.pick l { en = "Actions", nb = "Handlinger" }


calendarView : Locale -> String
calendarView l =
    Locale.pick l { en = "Calendar view", nb = "Kalendervisning" }


display : Locale -> String
display l =
    Locale.pick l { en = "Display", nb = "Utseende" }


demoUsers : Locale -> String
demoUsers l =
    Locale.pick l { en = "Switch demo user", nb = "Bytt demobruker" }


createEvent : Locale -> String
createEvent l =
    Locale.pick l { en = "Create event", nb = "Opprett hendelse" }


findTime : Locale -> String
findTime l =
    Locale.pick l { en = "Find a time", nb = "Finn et tidspunkt" }


goToday : Locale -> String
goToday l =
    Locale.pick l { en = "Today", nb = "I dag" }


goToDate : Locale -> String
goToDate l =
    Locale.pick l { en = "Go to date …", nb = "Gå til dato …" }


goToDateOf : Locale -> String -> String
goToDateOf l date =
    Locale.pick l { en = "Go to " ++ date, nb = "Gå til " ++ date }


goToDateHelp : Locale -> String
goToDateHelp l =
    Locale.pick l { en = "Write “date” and a day: date 2027-01-15, date 15.1", nb = "Skriv «dato» og en dag: dato 2027-01-15, dato 15.1" }


goToWeek : Locale -> String
goToWeek l =
    Locale.pick l { en = "Go to week …", nb = "Gå til uke …" }


goToWeekOf : Locale -> Int -> Int -> String
goToWeekOf l number year =
    Locale.pick l { en = "Go to week " ++ String.fromInt number ++ ", " ++ String.fromInt year, nb = "Gå til uke " ++ String.fromInt number ++ ", " ++ String.fromInt year }


goToWeekHelp : Locale -> String
goToWeekHelp l =
    Locale.pick l { en = "Write “week” and a number: week 51", nb = "Skriv «uke» og et tall: uke 51" }


nextPeriod : Locale -> String
nextPeriod l =
    Locale.pick l { en = "Next period", nb = "Neste periode" }


previousPeriod : Locale -> String
previousPeriod l =
    Locale.pick l { en = "Previous period", nb = "Forrige periode" }


day : Locale -> String
day l =
    Locale.pick l { en = "Day", nb = "Dag" }


workWeek : Locale -> String
workWeek l =
    Locale.pick l { en = "Work week", nb = "Arbeidsuke" }


week : Locale -> String
week l =
    Locale.pick l { en = "Week", nb = "Uke" }


month : Locale -> String
month l =
    Locale.pick l { en = "Month", nb = "Måned" }


agenda : Locale -> String
agenda l =
    Locale.pick l { en = "Agenda", nb = "Agenda" }


refresh : Locale -> String
refresh l =
    Locale.pick l { en = "Refresh", nb = "Oppdater" }


general : Locale -> String
general l =
    Locale.pick l { en = "Anywhere", nb = "Overalt" }


calendarGroup : Locale -> String
calendarGroup l =
    Locale.pick l { en = "Calendar", nb = "Kalender" }


openPalette : Locale -> String
openPalette l =
    Locale.pick l { en = "Search and commands", nb = "Søk og kommandoer" }


openSearch : Locale -> String
openSearch l =
    Locale.pick l { en = "Search page", nb = "Søkesiden" }


showKeys : Locale -> String
showKeys l =
    Locale.pick l { en = "Keyboard shortcuts", nb = "Tastatursnarveier" }


view : Locale -> String
view l =
    Locale.pick l { en = "View", nb = "Visning" }


showInGrid : Locale -> String
showInGrid l =
    Locale.pick l { en = "Show in the calendar", nb = "Vis i kalenderen" }


weekends : Locale -> String
weekends l =
    Locale.pick l { en = "Weekends", nb = "Helger" }


declinedEvents : Locale -> String
declinedEvents l =
    Locale.pick l { en = "Declined events", nb = "Avslåtte hendelser" }


workingHoursOnly : Locale -> String
workingHoursOnly l =
    Locale.pick l { en = "Working hours only", nb = "Bare arbeidstid" }


slotHeading : Locale -> String
slotHeading l =
    Locale.pick l { en = "Slots", nb = "Tidsluker" }


minutes : Locale -> Int -> String
minutes l n =
    Locale.pick l { en = String.fromInt n ++ " minutes", nb = String.fromInt n ++ " minutter" }


viewNotSaved : Locale -> String -> String
viewNotSaved l reason =
    Locale.pick l { en = "The view could not be saved: " ++ reason, nb = "Visningen kunne ikke lagres: " ++ reason }


hiddenByHours : Locale -> Int -> String
hiddenByHours l n =
    Locale.pick l { en = "Events outside 08–17, drawn as a line at the edge: " ++ String.fromInt n, nb = "Hendelser utenfor 08–17, tegnet som en strek i kanten: " ++ String.fromInt n }


language : Locale -> String
language l =
    Locale.pick l { en = "Language", nb = "Språk" }


mode : Locale -> String
mode l =
    Locale.pick l { en = "Mode", nb = "Modus" }


density : Locale -> String
density l =
    Locale.pick l { en = "Density", nb = "Tetthet" }


light : Locale -> String
light l =
    Locale.pick l { en = "Light", nb = "Lyst" }


dark : Locale -> String
dark l =
    Locale.pick l { en = "Dark", nb = "Mørkt" }


system : Locale -> String
system l =
    Locale.pick l { en = "System", nb = "Følg systemet" }


compact : Locale -> String
compact l =
    Locale.pick l { en = "Compact", nb = "Kompakt" }


normal : Locale -> String
normal l =
    Locale.pick l { en = "Normal", nb = "Normal" }


comfortable : Locale -> String
comfortable l =
    Locale.pick l { en = "Comfortable", nb = "Romslig" }


leaveDraftFirst : Locale -> String
leaveDraftFirst l =
    Locale.pick l { en = "Save or leave the event you are editing before you switch user.", nb = "Lagre eller forlat hendelsen du redigerer, før du bytter bruker." }


switchFailed : Locale -> String -> String
switchFailed l reason =
    Locale.pick l { en = "The user could not be switched: " ++ reason, nb = "Kunne ikke bytte bruker: " ++ reason }


stillSignedIn : Locale -> String -> String
stillSignedIn l reason =
    Locale.pick l { en = "You are still signed in. " ++ reason, nb = "Du er fortsatt innlogget. " ++ reason }


outOfOffice : Locale -> String
outOfOffice l =
    Locale.pick l { en = "Set out of office", nb = "Sett fravær" }


deleteEvent : Locale -> String
deleteEvent l =
    Locale.pick l { en = "Delete", nb = "Slett" }


{-| A language is called by its own name in every language.
-}
english : String
english =
    "English"


norwegian : String
norwegian =
    "Norsk bokmål"
