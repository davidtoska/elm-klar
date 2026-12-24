module Copy.Reports exposing (allDepartments, allSites, attendees, bookable, booked, bookings, capacity, declined, department, heat, heatHelp, hours, meetings, meetingsChart, meetingsChartHelp, meetingsCsv, meetingsSubtitle, meetingsTitle, noDepartment, noMeetings, noRooms, others, people, perPerson, period, released, repeating, room, roomsCsv, roomsSubtitle, roomsTitle, share, site, sitesChart, used)

{-| The texts of the reports, in English and Norwegian (N18b).
-}

import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    Locale.pick l { en = en, nb = nb }


meetingsTitle : Locale -> String
meetingsTitle l =
    t l "Meeting load" "Møtebelastning"


meetingsSubtitle : Locale -> String
meetingsSubtitle l =
    t l "How much time meetings take, by the department of the organiser" "Hvor mye tid møter tar, etter avdelingen til arrangøren"


roomsTitle : Locale -> String
roomsTitle l =
    t l "Room utilisation" "Rombruk"


roomsSubtitle : Locale -> String
roomsSubtitle l =
    t l "How much of the working hours the rooms are booked" "Hvor mye av arbeidstiden rommene er booket"


period : Locale -> String
period l =
    t l "Period" "Periode"


department : Locale -> String
department l =
    t l "Department" "Avdeling"


allDepartments : Locale -> String
allDepartments l =
    t l "All departments" "Alle avdelinger"


noDepartment : Locale -> String
noDepartment l =
    t l "No department" "Uten avdeling"


site : Locale -> String
site l =
    t l "Site" "Sted"


allSites : Locale -> String
allSites l =
    t l "All sites" "Alle steder"


meetingsChart : Locale -> String
meetingsChart l =
    t l "Meeting hours per week" "Møtetimer per uke"


meetingsChartHelp : Locale -> String
meetingsChartHelp l =
    t l "Each week by its Monday. A meeting has at least one guest and counts once, for the organiser's department." "Hver uke ved mandagen. Et møte har minst én gjest og telles én gang, for avdelingen til arrangøren."


others : Locale -> String
others l =
    t l "Other departments" "Andre avdelinger"


people : Locale -> String
people l =
    t l "People" "Personer"


meetings : Locale -> String
meetings l =
    t l "Meetings" "Møter"


hours : Locale -> String
hours l =
    t l "Hours" "Timer"


perPerson : Locale -> String
perPerson l =
    t l "Hours per person and week" "Timer per person og uke"


repeating : Locale -> String
repeating l =
    t l "Repeating" "Gjentas"


attendees : Locale -> String
attendees l =
    t l "Average people" "Personer i snitt"


noMeetings : Locale -> String
noMeetings l =
    t l "No meetings in this period" "Ingen møter i denne perioden"


noRooms : Locale -> String
noRooms l =
    t l "No rooms here" "Ingen rom her"


heat : Locale -> String
heat l =
    t l "Use by weekday and hour" "Bruk etter ukedag og time"


heatHelp : Locale -> String
heatHelp l =
    t l "Booked share of the working hours, in the time of each site. Public holidays are left out." "Booket andel av arbeidstiden, i tiden på hvert sted. Helligdager er utelatt."


sitesChart : Locale -> String
sitesChart l =
    t l "Use by site" "Bruk etter sted"


share : Locale -> String
share l =
    t l "Booked share" "Booket andel"


room : Locale -> String
room l =
    t l "Room" "Rom"


booked : Locale -> String
booked l =
    t l "Booked hours" "Bookede timer"


bookable : Locale -> String
bookable l =
    t l "Bookable hours" "Bookbare timer"


used : Locale -> String
used l =
    t l "Used" "Brukt"


bookings : Locale -> String
bookings l =
    t l "Bookings" "Bookinger"


capacity : Locale -> String
capacity l =
    t l "Seats" "Plasser"


released : Locale -> String
released l =
    t l "Released (no-show)" "Frigitt (ingen kom)"


declined : Locale -> String
declined l =
    t l "Declined requests" "Avslåtte forespørsler"


meetingsCsv : Locale -> String
meetingsCsv l =
    t l "Download meetings.csv" "Last ned meetings.csv"


roomsCsv : Locale -> String
roomsCsv l =
    t l "Download rooms.csv" "Last ned rooms.csv"
