module Copy.Event exposing
    ( allDay
    , calendar
    , calendarCrumb
    , changedOccurrence
    , dayShift
    , description
    , detailsTab
    , doesNotRepeat
    , edit
    , eventType
    , eventsCrumb
    , external
    , goToCalendar
    , goToEvents
    , guestCount
    , guestsLabel
    , historyEmpty
    , historyLabel
    , historyTab
    , localAt
    , maskedHelp
    , movedFrom
    , myReply
    , noAccessDescription
    , noAccessTitle
    , noRoom
    , noRoomOnDate
    , notFoundDescription
    , notFoundTitle
    , oneOfSeries
    , openPage
    , optional
    , organiser
    , pageTitle
    , place
    , recordMissingHelp
    , recordMissingTitle
    , repeats
    , replyLabel
    , room
    , roomAnswer
    , roomWith
    , status
    , statusName
    , tallyLabel
    , trailAction
    , unsupportedRule
    , visibility
    , visibilityName
    , when
    )

{-| The texts of the event page and of the Not found and No access pages, in English and
Norwegian.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t l en nb =
    if l == Locale.nb then
        nb

    else
        en


pageTitle : Locale -> String
pageTitle l =
    t l "Event" "Hendelse"


calendarCrumb : Locale -> String
calendarCrumb l =
    t l "Calendar" "Kalender"


eventsCrumb : Locale -> String
eventsCrumb l =
    t l "Events" "Hendelser"


detailsTab : Locale -> String
detailsTab l =
    t l "Details" "Detaljer"


historyTab : Locale -> String
historyTab l =
    t l "History" "Historikk"


historyLabel : Locale -> String
historyLabel l =
    t l "History of the event" "Historikk for hendelsen"


historyEmpty : Locale -> String
historyEmpty l =
    t l "Nothing has been changed on this event." "Ingenting er endret på denne hendelsen."


openPage : Locale -> String
openPage l =
    t l "Open the event page" "Åpne hendelsessiden"


goToCalendar : Locale -> String
goToCalendar l =
    t l "Go to the calendar" "Gå til kalenderen"


edit : Locale -> String
edit l =
    t l "Edit" "Rediger"


goToEvents : Locale -> String
goToEvents l =
    t l "Go to the events" "Gå til hendelsene"


notFoundTitle : Locale -> String
notFoundTitle l =
    t l "Page not found" "Siden finnes ikke"


notFoundDescription : Locale -> String
notFoundDescription l =
    t l "There is no such page or event, or you may not see it." "Det finnes ingen slik side eller hendelse, eller du har ikke tilgang til å se den."


recordMissingTitle : Locale -> String
recordMissingTitle l =
    t l "We couldn't find that" "Vi fant den ikke"


recordMissingHelp : Locale -> String
recordMissingHelp l =
    t l "It does not exist, or you may not see it." "Den finnes ikke, eller du har ikke tilgang til å se den."


noAccessTitle : Locale -> String
noAccessTitle l =
    t l "No access" "Ingen tilgang"


noAccessDescription : Locale -> String -> String
noAccessDescription l permission =
    t l
        ("Your role may not open this page. It needs the permission \"" ++ permission ++ "\".")
        ("Rollen din har ikke lov til å åpne denne siden. Den krever tillatelsen «" ++ permission ++ "».")



-- LABELS


when : Locale -> String
when l =
    t l "When" "Når"


repeats : Locale -> String
repeats l =
    t l "Repeats" "Gjentas"


calendar : Locale -> String
calendar l =
    t l "Calendar" "Kalender"


organiser : Locale -> String
organiser l =
    t l "Organiser" "Arrangør"


room : Locale -> String
room l =
    t l "Room" "Rom"


place : Locale -> String
place l =
    t l "Place" "Sted"


visibility : Locale -> String
visibility l =
    t l "Visibility" "Synlighet"


status : Locale -> String
status l =
    t l "Status" "Status"


myReply : Locale -> String
myReply l =
    t l "My reply" "Mitt svar"


description : Locale -> String
description l =
    t l "Description" "Beskrivelse"


guestsLabel : Locale -> String
guestsLabel l =
    t l "Guests" "Gjester"


replyLabel : Locale -> String -> String
replyLabel l response =
    case response of
        "accepted" ->
            t l "Going" "Kommer"

        "tentative" ->
            t l "Maybe" "Kanskje"

        "declined" ->
            t l "Not going" "Kommer ikke"

        "needsAction" ->
            t l "Awaiting reply" "Venter på svar"

        _ ->
            t l "No reply" "Ikke besvart"


tallyLabel : Locale -> String -> Int -> String
tallyLabel l response n =
    replyLabel l response ++ " " ++ String.fromInt n


guestCount : Locale -> Int -> String
guestCount l n =
    Format.plural l
        n
        { one = t l "1 guest" "1 gjest"
        , other = t l (String.fromInt n ++ " guests") (String.fromInt n ++ " gjester")
        }


optional : Locale -> String
optional l =
    t l "optional" "valgfri"


external : Locale -> String
external l =
    t l "Outside the company" "Utenfor selskapet"


eventType : Locale -> String -> String
eventType l kind =
    case kind of
        "focus" ->
            t l "Focus time" "Fokustid"

        "outOfOffice" ->
            t l "Out of office" "Ute av kontoret"

        _ ->
            t l "Meeting" "Møte"


visibilityName : Locale -> String -> String
visibilityName l kind =
    case kind of
        "private" ->
            t l "Private" "Privat"

        "public" ->
            t l "Public" "Offentlig"

        "confidential" ->
            t l "Confidential" "Konfidensiell"

        _ ->
            t l "Normal" "Vanlig"


allDay : Locale -> String -> String
allDay l text =
    t l (text ++ ", all day") (text ++ ", hele dagen")


noRoomOnDate : Locale -> String
noRoomOnDate l =
    t l "No room on this date" "Ingen rom denne dagen"


noRoom : Locale -> String
noRoom l =
    t l "No room" "Ingen rom"


roomWith : Locale -> String -> Int -> String
roomWith l name seats =
    if seats > 0 then
        t l (name ++ ", " ++ String.fromInt seats ++ " seats") (name ++ ", " ++ String.fromInt seats ++ " plasser")

    else
        name


doesNotRepeat : Locale -> String
doesNotRepeat l =
    t l "Does not repeat" "Gjentas ikke"


unsupportedRule : Locale -> String
unsupportedRule l =
    t l "Repeats by a rule this page cannot show" "Gjentas etter en regel denne siden ikke kan vise"


{-| One changed date of a series, with the rule of the series when it is known.
-}
oneOfSeries : Locale -> Maybe String -> String
oneOfSeries l rule =
    t l "One changed date of a series" "Én endret dato i en serie"
        ++ (Maybe.map ((++) ": ") rule |> Maybe.withDefault "")


changedOccurrence : Locale -> String
changedOccurrence l =
    t l "This date was changed on its own." "Denne datoen er endret for seg."


movedFrom : Locale -> String -> String
movedFrom l before =
    t l ("Moved from " ++ before ++ ".") ("Flyttet fra " ++ before ++ ".")


maskedHelp : Locale -> String -> String
maskedHelp l what =
    t l ("You can see when this is, not what it is: it is " ++ what ++ ".") ("Du kan se når dette er, men ikke hva det er: det er " ++ what ++ ".")


localAt : Locale -> String -> String -> String
localAt l zone times =
    t l (times ++ " in " ++ zone) (times ++ " i " ++ zone)


dayShift : Locale -> Int -> String
dayShift l n =
    if n > 0 then
        t l "the next day" "neste dag"

    else if n < 0 then
        t l "the day before" "dagen før"

    else
        ""


statusName : Locale -> String -> String
statusName l state =
    case state of
        "cancelled" ->
            t l "Cancelled" "Avlyst"

        "tentative" ->
            t l "Tentative" "Foreløpig"

        _ ->
            t l "Confirmed" "Bekreftet"


{-| What an answer for a room is called; an approved room needs no word.
-}
roomAnswer : Locale -> String -> String
roomAnswer l response =
    case response of
        "declined" ->
            t l "Declined" "Avslått"

        "needsAction" ->
            t l "Waiting for approval" "Venter på godkjenning"

        _ ->
            ""


{-| A line of the history: what was done, and to which room when it was about one.
-}
trailAction : Locale -> { a | action : String, summary : String, room : String, reason : String } -> String
trailAction l entry =
    case entry.action of
        "room.accepted" ->
            t l "Approved " "Godkjente " ++ entry.room

        "room.declined" ->
            t l "Declined " "Avslo "
                ++ entry.room
                ++ (if entry.reason == "" then
                        ""

                    else
                        ": " ++ entry.reason
                   )

        "room.released" ->
            t l (entry.room ++ " was released: nobody checked in") (entry.room ++ " ble frigitt: ingen sjekket inn")

        "room.checkIn" ->
            t l "Checked in to " "Sjekket inn i " ++ entry.room

        "event.create" ->
            t l "Created the event" "Opprettet hendelsen"

        "event.update" ->
            t l "Changed the event" "Endret hendelsen"

        "event.respond" ->
            t l "Replied to the invitation" "Svarte på invitasjonen"

        "event.undo" ->
            t l "Undid a change" "Angret en endring"

        "event.cancel" ->
            t l "Cancelled the event" "Avlyste hendelsen"

        "event.delete" ->
            t l "Cancelled the event" "Avlyste hendelsen"

        _ ->
            entry.summary
