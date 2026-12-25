module Copy.Calendars exposing
    ( access
    , accessFor
    , addPerson
    , calendarId
    , choosePerson
    , color
    , colorHint
    , colorName
    , createCalendar
    , created
    , deleteCalendar
    , description
    , downloadIcs
    , export
    , giveName
    , invited
    , name
    , nameOrEmail
    , newCalendar
    , ownerYou
    , peopleWithAccess
    , removeFromList
    , roleDetails
    , roleEdit
    , roleFreeBusy
    , roleOwner
    , roleReads
    , roleText
    , saveNameAndDescription
    , saved
    , share
    , shareHelp
    , shareLater
    , shareWithPeople
    , sharedWithYou
    , stopConfirm
    , stopHelp
    , stopSharingWith
    , stopTitle
    , stopped
    )

{-| The texts of the calendar dialog and of sharing, in English and Norwegian.
-}

import Gcal exposing (AccessRole(..))
import Klar.Locale as Locale exposing (Locale)


t : Locale -> String -> String -> String
t locale en nb =
    if locale == Locale.nb then
        nb

    else
        en


giveName : Locale -> String
giveName l =
    t l "Give the calendar a name." "Gi kalenderen et navn."


created : Locale -> String -> String
created l calendarName =
    t l
        ("The calendar “" ++ calendarName ++ "” was created. Share it from its settings.")
        ("Kalenderen «" ++ calendarName ++ "» ble opprettet. Del den fra innstillingene.")


saved : Locale -> String
saved l =
    t l "The calendar was saved." "Kalenderen ble lagret."


choosePerson : Locale -> String
choosePerson l =
    t l "Choose a person, or write an email address." "Velg en person, eller skriv en e-postadresse."


newCalendar : Locale -> String
newCalendar l =
    t l "New calendar" "Ny kalender"


createCalendar : Locale -> String
createCalendar l =
    t l "Create calendar" "Opprett kalender"


name : Locale -> String
name l =
    t l "Name" "Navn"


description : Locale -> String
description l =
    t l "Description" "Beskrivelse"


shareLater : Locale -> String
shareLater l =
    t l
        "You can share the calendar with others from its settings once it is made."
        "Du kan dele kalenderen med andre fra innstillingene når den er laget."


roleText : Locale -> AccessRole -> String
roleText l role =
    case role of
        Owner ->
            t l "You own this calendar" "Du eier denne kalenderen"

        Writer ->
            t l "You can make changes to events" "Du kan endre hendelser"

        Reader ->
            t l "You can see all event details" "Du kan se alle detaljer i hendelsene"

        FreeBusyReader ->
            t l "You can see only free and busy times" "Du kan bare se ledig og opptatt tid"


deleteCalendar : Locale -> String
deleteCalendar l =
    t l "Delete calendar" "Slett kalender"


removeFromList : Locale -> String
removeFromList l =
    t l "Remove from my list" "Fjern fra listen min"


downloadIcs : Locale -> String
downloadIcs l =
    t l "Download .ics" "Last ned .ics"


export : Locale -> String
export l =
    t l "Export" "Eksporter"


saveNameAndDescription : Locale -> String
saveNameAndDescription l =
    t l "Save name and description" "Lagre navn og beskrivelse"


roleReads : Locale -> String
roleReads l =
    t l "Your role reads calendars and does not change them." "Rollen din leser kalendere og endrer dem ikke."


sharedWithYou : Locale -> String
sharedWithYou l =
    t l "Shared with you." "Delt med deg."


color : Locale -> String
color l =
    t l "Color" "Farge"


colorHint : Locale -> String
colorHint l =
    t l "Only for you: everyone chooses their own colors." "Bare for deg: alle velger sine egne farger."


calendarId : Locale -> String -> String
calendarId l id =
    t l "Calendar id: " "Kalender-id: " ++ id


roleFreeBusy : Locale -> String
roleFreeBusy l =
    t l "Free/busy" "Ledig/opptatt"


roleDetails : Locale -> String
roleDetails l =
    t l "Details" "Detaljer"


roleEdit : Locale -> String
roleEdit l =
    t l "Edit" "Rediger"


roleOwner : Locale -> String
roleOwner l =
    t l "Owner" "Eier"


shareWithPeople : Locale -> String
shareWithPeople l =
    t l "Share with people" "Del med personer"


{-| What the page says when the invitation is on its way.
-}
invited : Locale -> String -> String
invited l email =
    t l (email ++ " is invited and gets access when the invitation is accepted.") (email ++ " er invitert og får tilgang når invitasjonen er godtatt.")


shareHelp : Locale -> String
shareHelp l =
    t l
        "Sharing sends an invitation. The recipient accepts in Invitations before access is granted."
        "Deling sender en invitasjon. Mottakeren godtar under Invitasjoner før tilgangen gis."


peopleWithAccess : Locale -> String
peopleWithAccess l =
    t l "People with access" "Personer med tilgang"


ownerYou : Locale -> String
ownerYou l =
    t l "Owner (you)" "Eier (deg)"


accessFor : Locale -> String -> String
accessFor l who =
    t l "Access for " "Tilgang for " ++ who


stopSharingWith : Locale -> String -> String
stopSharingWith l who =
    t l "Stop sharing with " "Slutt å dele med " ++ who


stopTitle : Locale -> String -> String
stopTitle l who =
    t l ("Stop sharing with " ++ who ++ "?") ("Slutte å dele med " ++ who ++ "?")


stopHelp : Locale -> String -> String
stopHelp l who =
    t l
        (who ++ " loses the access to this calendar at once. To give it back you send a new invitation, which " ++ who ++ " must accept.")
        (who ++ " mister tilgangen til kalenderen med en gang. For å gi den tilbake sender du en ny invitasjon, som " ++ who ++ " må godta.")


stopConfirm : Locale -> String
stopConfirm l =
    t l "Stop sharing" "Slutt å dele"


stopped : Locale -> String -> String
stopped l who =
    t l ("The calendar is no longer shared with " ++ who ++ ".") ("Kalenderen deles ikke lenger med " ++ who ++ ".")


addPerson : Locale -> String
addPerson l =
    t l "Add a person" "Legg til en person"


nameOrEmail : Locale -> String
nameOrEmail l =
    t l "Name or email address" "Navn eller e-postadresse"


access : Locale -> String
access l =
    t l "Access" "Tilgang"


share : Locale -> String
share l =
    t l "Share" "Del"


{-| Google's colours for a calendar, from their English names.
-}
colorName : Locale -> String -> String
colorName l name_ =
    if l /= Locale.nb then
        name_

    else
        case name_ of
            "Cocoa" ->
                "Kakao"

            "Flamingo" ->
                "Flamingo"

            "Tomato" ->
                "Tomat"

            "Tangerine" ->
                "Mandarin"

            "Pumpkin" ->
                "Gresskar"

            "Mango" ->
                "Mango"

            "Eucalyptus" ->
                "Eukalyptus"

            "Basil" ->
                "Basilikum"

            "Pistachio" ->
                "Pistasj"

            "Avocado" ->
                "Avokado"

            "Citron" ->
                "Sitron"

            "Banana" ->
                "Banan"

            "Sage" ->
                "Salvie"

            "Peacock" ->
                "Påfugl"

            "Cobalt" ->
                "Kobolt"

            "Blueberry" ->
                "Blåbær"

            "Lavender" ->
                "Lavendel"

            "Wisteria" ->
                "Blåregn"

            "Graphite" ->
                "Grafitt"

            "Birch" ->
                "Bjørk"

            "Radicchio" ->
                "Radicchio"

            "Cherry blossom" ->
                "Kirsebærblomst"

            "Grape" ->
                "Drue"

            "Amethyst" ->
                "Ametyst"

            _ ->
                name_
