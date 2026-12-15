module Copy exposing
    ( aNewCalendar
    , access
    , account
    , allDay
    , answerText
    , answered
    , appName
    , cancellation
    , createAccount
    , createAccountButton
    , demoPeople
    , downloadReply
    , email
    , eventCount
    , eventsImported
    , eventsIn
    , file
    , fileOrInvitation
    , fileOrInvitationHelp
    , fileUnreadable
    , firstEvents
    , from
    , fromCalendar
    , goingTo
    , guests
    , importInvitation
    , importNow
    , importing
    , into
    , invitationAnswered
    , invitationFrom
    , invitations
    , invitationsSubtitle
    , maybe
    , name
    , no
    , noInvitations
    , noInvitationsHelp
    , notAnEventsList
    , organizerCancelled
    , password
    , passwordHint
    , register
    , removeFromMyCalendar
    , signIn
    , tagline
    , tellOrganizer
    , tellOrganizerHelp
    , tryItAs
    , waitingForAnswer
    , yes
    , yesAddToCalendar
    )

{-| The texts of the pages that left `Main`, in English and Norwegian. One function
per text, so that a text is found by its name and a page never holds a literal.
-}

import Gcal exposing (ResponseStatus(..))
import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t locale en nb =
    if locale == Locale.nb then
        nb

    else
        en


quoted : String -> String
quoted text =
    "“" ++ text ++ "”"



-- SIGNING IN


appName : String
appName =
    "Northstar"


tagline : Locale -> String
tagline l =
    t l
        "A company workspace with 5,006 employees, 30,000 tasks, projects, approvals and shared calendars."
        "Et bedriftsområde med 5 006 ansatte, 30 000 oppgaver, prosjekter, godkjenninger og delte kalendere."


tryItAs : Locale -> String
tryItAs l =
    t l "Try it as" "Prøv som"


demoPeople : Locale -> String
demoPeople l =
    t l
        "Ada: administrator · Bob and Dana: managers · Cleo and Frida: employees · Evan: auditor. No password needed."
        "Ada: administrator · Bob og Dana: ledere · Cleo og Frida: ansatte · Evan: revisor. Ingen passord trengs."


createAccount : Locale -> String
createAccount l =
    t l "Create an account" "Opprett en konto"


createAccountButton : Locale -> String
createAccountButton l =
    t l "Create account" "Opprett konto"


signIn : Locale -> String
signIn l =
    t l "Sign in" "Logg inn"


register : Locale -> String
register l =
    t l "Register" "Registrer deg"


account : Locale -> String
account l =
    t l "Account" "Konto"


name : Locale -> String
name l =
    t l "Name" "Navn"


email : Locale -> String
email l =
    t l "Email" "E-post"


password : Locale -> String
password l =
    t l "Password" "Passord"


passwordHint : Locale -> String
passwordHint l =
    t l "At least 8 characters." "Minst 8 tegn."



-- ANSWERS AND TIMES


allDay : Locale -> String -> String
allDay l date =
    date ++ t l ", all day" ", hele dagen"


yes : Locale -> String
yes l =
    t l "Yes" "Ja"


maybe : Locale -> String
maybe l =
    t l "Maybe" "Kanskje"


no : Locale -> String
no l =
    t l "No" "Nei"


{-| The answer inside a sentence ("answered yes").
-}
answerText : Locale -> ResponseStatus -> String
answerText l status =
    case status of
        Accepted ->
            t l "yes" "ja"

        Tentative ->
            t l "maybe" "kanskje"

        Declined ->
            t l "no" "nei"

        NeedsAction ->
            t l "not yet" "ikke ennå"



-- INVITATIONS


invitations : Locale -> String
invitations l =
    t l "Invitations" "Invitasjoner"


invitationsSubtitle : Locale -> String
invitationsSubtitle l =
    t l
        "Events others have invited you to, from today and a year ahead."
        "Hendelser andre har invitert deg til, fra i dag og et år frem."


noInvitations : Locale -> String
noInvitations l =
    t l "No invitations" "Ingen invitasjoner"


noInvitationsHelp : Locale -> String
noInvitationsHelp l =
    t l
        "When someone adds you as a guest, the event shows here and in your calendar. Invitations that come by email can be imported as .ics files."
        "Når noen legger deg til som gjest, vises hendelsen her og i kalenderen din. Invitasjoner som kommer på e-post kan importeres som .ics-filer."


importInvitation : Locale -> String
importInvitation l =
    t l "Import an invitation" "Importer en invitasjon"


waitingForAnswer : Locale -> String
waitingForAnswer l =
    t l "Waiting for your answer" "Venter på svaret ditt"


answered : Locale -> String
answered l =
    t l "Answered" "Besvart"


from : Locale -> String -> String
from l who =
    t l " · from " " · fra " ++ who


goingTo : Locale -> String -> String
goingTo l summary =
    t l ("Going to " ++ summary ++ "?") ("Skal du på " ++ summary ++ "?")



-- IMPORT


notAnEventsList : Locale -> String
notAnEventsList l =
    t l
        "This JSON is not a Google Calendar events list (it needs an “items” list)."
        "Denne JSON-filen er ikke en hendelsesliste fra Google Kalender (den trenger en «items»-liste)."


fileOrInvitation : Locale -> String
fileOrInvitation l =
    t l "Calendar file or invitation" "Kalenderfil eller invitasjon"


fileOrInvitationHelp : Locale -> String
fileOrInvitationHelp l =
    t l
        "An .ics file (exported from Google Calendar, Outlook or Apple Calendar, or an invitation from an email), or a Google Calendar API events list as .json."
        "En .ics-fil (eksportert fra Google Kalender, Outlook eller Apple Kalender, eller en invitasjon fra en e-post), eller en hendelsesliste fra Google Calendar API som .json."


file : Locale -> String
file l =
    t l "File" "Fil"


fileUnreadable : Locale -> String
fileUnreadable l =
    t l "The file cannot be read" "Filen kan ikke leses"


tellOrganizer : Locale -> String
tellOrganizer l =
    t l "Tell the organizer" "Si fra til arrangøren"


tellOrganizerHelp : Locale -> String
tellOrganizerHelp l =
    t l
        "Your answer is saved here. To let the organizer know, attach this reply to an email to them."
        "Svaret ditt er lagret her. For å si fra til arrangøren, legg dette svaret ved en e-post til vedkommende."


downloadReply : Locale -> String
downloadReply l =
    t l "Download the reply (.ics)" "Last ned svaret (.ics)"


importing : Locale -> String
importing l =
    t l "Importing" "Importerer"


importNow : Locale -> String
importNow l =
    t l "Import" "Importer"


eventCount : Locale -> Int -> { one : String, other : String }
eventCount l n =
    { one = t l "1 event" "1 hendelse"
    , other = String.fromInt n ++ t l " events" " hendelser"
    }


eventsImported : Locale -> Int -> String
eventsImported l n =
    if n == 1 then
        t l "1 event was imported." "1 hendelse ble importert."

    else
        String.fromInt n ++ t l " events were imported." " hendelser ble importert."


{-| "3 events from “x”. They go into a new calendar."
-}
fromCalendar : Locale -> String -> String -> String
fromCalendar l count summary =
    count ++ t l " from " " fra " ++ quoted summary ++ t l ". They go into a new calendar." ". De havner i en ny kalender."


cancellation : Locale -> String
cancellation l =
    t l "A cancellation" "En avlysning"


organizerCancelled : Locale -> List String -> String
organizerCancelled l summaries =
    t l "The organizer cancelled " "Arrangøren avlyste " ++ String.join ", " (List.map quoted summaries) ++ "."


removeFromMyCalendar : Locale -> String
removeFromMyCalendar l =
    t l "Remove it from my calendar" "Fjern den fra kalenderen min"


{-| "3 events in x. Events already imported are updated, not doubled."
-}
eventsIn : Locale -> String -> String -> String
eventsIn l count where_ =
    count ++ t l " in " " i " ++ where_ ++ t l ". Events already imported are updated, not doubled." ". Hendelser som allerede er importert oppdateres, de dobles ikke."


firstEvents : Locale -> String
firstEvents l =
    t l "First events" "De første hendelsene"


into : Locale -> String
into l =
    t l "Into" "Til"


aNewCalendar : Locale -> String
aNewCalendar l =
    t l "A new calendar" "En ny kalender"


invitationFrom : Locale -> String -> String
invitationFrom l who =
    t l "Invitation from " "Invitasjon fra " ++ who


guests : Locale -> List String -> String
guests l names =
    t l "Guests: " "Gjester: " ++ String.join ", " names


yesAddToCalendar : Locale -> String
yesAddToCalendar l =
    t l "Yes, add to my calendar" "Ja, legg til i kalenderen min"


invitationAnswered : Locale -> String -> String -> String
invitationAnswered l summary answer =
    quoted summary ++ t l " is in your calendar, answered " " er i kalenderen din, besvart med " ++ answer ++ "."


access : Locale -> String
access l =
    t l "Access" "Tilgang"
