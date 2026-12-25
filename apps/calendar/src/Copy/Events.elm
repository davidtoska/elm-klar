module Copy.Events exposing
    ( allDay
    , attendees
    , calendar
    , calendarFilter
    , cancelMeetings
    , cancelNote
    , cancelQuestion
    , cancelSelected
    , cancelTitle
    , cancelled
    , clearFilters
    , conflict
    , conflictsThisWeek
    , csvFailed
    , csvLink
    , csvPreparing
    , end
    , exportCsv
    , filtersLabel
    , hasRoom
    , iOrganise
    , keepMeetings
    , listLabel
    , loadFailed
    , myReply
    , noEventsHelp
    , noEventsTitle
    , noMatchHelp
    , noMatchTitle
    , nobodyAnswered
    , organiser
    , pageSubtitle
    , pageTitle
    , period
    , periodChoices
    , repeats
    , replyChoices
    , room
    , roomNeeded
    , roomNeededView
    , searchPlaceholder
    , start
    , title
    , unanswered
    , viewsFailed
    , viewsLabel
    , withoutRoom
    , yes
    , yesNoChoices
    )

{-| The texts of the events list, in English and Norwegian.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule


t : Locale -> String -> String -> String
t l en nb =
    if l == Locale.nb then
        nb

    else
        en


pageTitle : Locale -> String
pageTitle l =
    t l "Events" "Hendelser"


pageSubtitle : Locale -> String
pageSubtitle l =
    t l "Every event you may read, from your calendars and your invitations." "Alle hendelser du kan lese, fra kalenderne dine og invitasjonene dine."


listLabel : Locale -> String
listLabel l =
    t l "Events" "Hendelser"


filtersLabel : Locale -> String
filtersLabel l =
    t l "Event filters" "Filtre for hendelser"


viewsLabel : Locale -> String
viewsLabel l =
    t l "Saved views" "Lagrede visninger"


searchPlaceholder : Locale -> String
searchPlaceholder l =
    t l "Search title and place" "Søk i tittel og sted"


start : Locale -> String
start l =
    t l "Start" "Start"


end : Locale -> String
end l =
    t l "End" "Slutt"


title : Locale -> String
title l =
    t l "Title" "Tittel"


calendar : Locale -> String
calendar l =
    t l "Calendar" "Kalender"


organiser : Locale -> String
organiser l =
    t l "Organiser" "Arrangør"


room : Locale -> String
room l =
    t l "Room" "Rom"


attendees : Locale -> String
attendees l =
    t l "Attendees" "Deltakere"


myReply : Locale -> String
myReply l =
    t l "My reply" "Mitt svar"


repeats : Locale -> String
repeats l =
    t l "Repeats" "Gjentas"


conflict : Locale -> String
conflict l =
    t l "Conflict" "Konflikt"


hasRoom : Locale -> String
hasRoom l =
    t l "Has a room" "Har rom"


period : Locale -> String
period l =
    t l "Period" "Periode"


calendarFilter : Locale -> String
calendarFilter l =
    t l "Calendar" "Kalender"


allDay : Locale -> String -> String
allDay l date =
    t l (date ++ ", all day") (date ++ ", hele dagen")


yes : Locale -> Bool -> String
yes l is =
    if is then
        t l "Yes" "Ja"

    else
        ""


nobodyAnswered : Locale -> String
nobodyAnswered l =
    t l "Not answered" "Ikke besvart"


periodChoices : Locale -> List Rule.Choice
periodChoices l =
    [ { value = "upcoming", label = t l "Next 62 days" "Neste 62 dager" }
    , { value = "today", label = t l "Today" "I dag" }
    , { value = "week", label = t l "This week" "Denne uken" }
    , { value = "month", label = t l "This month" "Denne måneden" }
    , { value = "past", label = t l "Last 30 days" "Siste 30 dager" }
    ]


replyChoices : Locale -> List Rule.Choice
replyChoices l =
    [ { value = "needsAction", label = t l "Not answered" "Ikke besvart" }
    , { value = "accepted", label = t l "Yes" "Ja" }
    , { value = "tentative", label = t l "Maybe" "Kanskje" }
    , { value = "declined", label = t l "No" "Nei" }
    ]


yesNoChoices : Locale -> List Rule.Choice
yesNoChoices l =
    [ { value = "yes", label = t l "Yes" "Ja" }
    , { value = "no", label = t l "No" "Nei" }
    ]


unanswered : Locale -> String
unanswered l =
    t l "Unanswered" "Ubesvarte"


withoutRoom : Locale -> String
withoutRoom l =
    t l "Without a room" "Uten rom"


roomNeeded : Locale -> String
roomNeeded l =
    t l "Needed: 3 or more guests at one site" "Trengs: 3 eller flere gjester på ett sted"


{-| The view behind the tile of the dashboard, by the name of the tile.
-}
roomNeededView : Locale -> String
roomNeededView l =
    t l "Meetings without a room" "Møter uten rom"


iOrganise : Locale -> String
iOrganise l =
    t l "I organise" "Jeg arrangerer"


conflictsThisWeek : Locale -> String
conflictsThisWeek l =
    t l "Conflicts this week" "Konflikter denne uken"


noEventsTitle : Locale -> String
noEventsTitle l =
    t l "No events in this period" "Ingen hendelser i denne perioden"


noEventsHelp : Locale -> String
noEventsHelp l =
    t l "Choose another period, or create an event from the calendar." "Velg en annen periode, eller lag en hendelse fra kalenderen."


noMatchTitle : Locale -> String
noMatchTitle l =
    t l "No event matches" "Ingen hendelser passer"


noMatchHelp : Locale -> String
noMatchHelp l =
    t l "Nothing matches the search and the filters." "Ingenting passer med søket og filtrene."


clearFilters : Locale -> String
clearFilters l =
    t l "Clear search and filters" "Fjern søk og filtre"


loadFailed : Locale -> String
loadFailed l =
    t l "The events could not be loaded." "Hendelsene kunne ikke lastes."


viewsFailed : Locale -> String
viewsFailed l =
    t l "Your saved views could not be stored." "De lagrede visningene dine kunne ikke lagres."


exportCsv : Locale -> String
exportCsv l =
    t l "Export CSV" "Eksporter CSV"


csvPreparing : Locale -> String
csvPreparing l =
    t l "Preparing the file" "Lager filen"


csvLink : Locale -> String
csvLink l =
    t l "Download events.csv" "Last ned events.csv"


csvFailed : Locale -> String
csvFailed l =
    t l "The file could not be made. Try again." "Filen kunne ikke lages. Prøv igjen."


cancelSelected : Locale -> String
cancelSelected l =
    t l "Cancel meetings" "Avlys møter"


cancelTitle : Locale -> Int -> String
cancelTitle l n =
    if n == 1 then
        t l "Cancel this meeting?" "Avlyse dette møtet?"

    else
        t l ("Cancel " ++ String.fromInt n ++ " meetings?") ("Avlyse " ++ String.fromInt n ++ " møter?")


cancelQuestion : Locale -> String
cancelQuestion l =
    t l "The guests are told, and the rooms are free again. Of a repeating meeting only the selected dates are cancelled." "Gjestene får beskjed, og rommene blir ledige igjen. Av et møte som gjentas, avlyses bare de valgte datoene."


cancelNote : Locale -> String
cancelNote l =
    t l "Note to the guests" "Melding til gjestene"


cancelMeetings : Locale -> Int -> String
cancelMeetings l n =
    if n == 1 then
        t l "Cancel the meeting" "Avlys møtet"

    else
        t l "Cancel the meetings" "Avlys møtene"


keepMeetings : Locale -> String
keepMeetings l =
    t l "Keep them" "Behold dem"


cancelled : Locale -> Int -> String
cancelled l n =
    if n == 1 then
        t l "1 meeting is cancelled" "1 møte er avlyst"

    else
        t l (String.fromInt n ++ " meetings are cancelled") (String.fromInt n ++ " møter er avlyst")
