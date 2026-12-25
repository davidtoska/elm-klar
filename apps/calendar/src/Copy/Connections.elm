module Copy.Connections exposing
    ( accept
    , cancel
    , changeRemote
    , choose
    , chooseHelp
    , clear
    , connectDemo
    , connectHelp
    , connectReal
    , decline
    , deleteRemote
    , disconnect
    , disconnectHelp
    , disconnectTitle
    , disconnected
    , expire
    , googleHelp
    , googleTitle
    , lastSync
    , latest
    , markRead
    , nextPoll
    , noCalendars
    , noShares
    , notConfigured
    , noticeWhen
    , oneWay
    , openCalendar
    , outage
    , pollHelp
    , provider
    , rate
    , reconnect
    , refresh
    , revoke
    , saved
    , shareRole
    , shareStatus
    , sharing
    , sharingHelp
    , simulator
    , simulatorHelp
    , syncNow
    , synchronize
    , unread
    , waiting
    )

{-| The texts of the connections and of the sharing invitations, in English and Norwegian. The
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


unread : Locale -> Int -> String
unread l n =
    t "Notifications · " "Varsler · " l ++ Format.int l n ++ t " unread" " uleste" l


noticeWhen : Locale -> Bool -> String -> String
noticeWhen l seen at =
    at
        ++ (if seen then
                t " · read" " · lest" l

            else
                t " · unread" " · ulest" l
           )


shareStatus : Locale -> String -> String
shareStatus l key =
    case key of
        "pending" ->
            t "pending" "venter" l

        "accepted" ->
            t "accepted" "godtatt" l

        "declined" ->
            t "declined" "avslått" l

        "cancelled" ->
            t "cancelled" "trukket tilbake" l

        _ ->
            key


shareRole : Locale -> String -> String
shareRole l key =
    case key of
        "owner" ->
            t "owner" "eier" l

        "writer" ->
            t "may change events" "kan endre hendelser" l

        "reader" ->
            t "sees all details" "ser alle detaljer" l

        "freeBusyReader" ->
            t "sees free and busy" "ser ledig og opptatt" l

        _ ->
            key


openCalendar : Locale -> String
openCalendar =
    t "Open calendar" "Åpne kalenderen"


provider : Locale -> String -> String
provider l mode =
    t "Connected provider: " "Tilkoblet leverandør: " l ++ mode


synchronize : Locale -> String -> String
synchronize l calendar =
    t "Synchronize " "Synkroniser " l ++ calendar


lastSync : Locale -> Int -> String
lastSync l seconds =
    t "Last successful sync: " "Sist synkronisert for " l ++ Format.int l seconds ++ t " seconds ago" " sekunder siden" l


nextPoll : Locale -> Int -> Int -> String
nextPoll l seconds failures =
    t "Next poll in " "Neste henting om " l
        ++ Format.int l seconds
        ++ t " seconds · consecutive failures: " " sekunder · feil på rad: " l
        ++ Format.int l failures


saved : Locale -> String
saved =
    t "Saved. Server data refreshed." "Lagret. Data er hentet på nytt."


sharingHelp : Locale -> String
sharingHelp =
    t "Calendar sharing requires acceptance. Updates appear within 15 seconds while this tab is visible." "Delte kalendere må godtas. Nytt vises innen 15 sekunder mens denne fanen er synlig."


refresh : Locale -> String
refresh =
    t "Refresh notifications" "Oppdater varsler"


markRead : Locale -> String
markRead =
    t "Mark notifications read" "Merk varslene som lest"


sharing : Locale -> String
sharing =
    t "Calendar sharing" "Deling av kalendere"


noShares : Locale -> String
noShares =
    t "No calendar sharing invitations yet. Share a calendar from its settings." "Ingen har delt en kalender ennå. Del en kalender fra innstillingene til kalenderen."


latest : Locale -> String
latest =
    t "Latest notifications" "Siste varsler"


accept : Locale -> String
accept =
    t "Accept calendar" "Godta kalenderen"


decline : Locale -> String
decline =
    t "Decline calendar" "Avslå kalenderen"


cancel : Locale -> String
cancel =
    t "Cancel invitation" "Trekk tilbake invitasjonen"


googleTitle : Locale -> String
googleTitle =
    t "Google Calendar connection" "Tilkobling til Google Kalender"


googleHelp : Locale -> String
googleHelp =
    t "Continuous one-way synchronization. Google owns the events; the local mirror is private and read only." "Løpende synkronisering én vei. Google eier hendelsene; speilet her er privat og kan bare leses."


connectHelp : Locale -> String
connectHelp =
    t "Connect Google to your current Northstar account. Offline access lets the server poll even after you close this tab." "Koble Google til Northstar-kontoen din. Serveren kan hente hendelser også etter at du lukker denne fanen."


connectDemo : Locale -> String
connectDemo =
    t "Connect demo Google account" "Koble til en Google-demokonto"


connectReal : Locale -> String
connectReal =
    t "Connect real Google account" "Koble til en ekte Google-konto"


notConfigured : Locale -> String
notConfigured =
    t "Real Google access requires a private server without demo sign-ins, plus Google OAuth configuration. See GOOGLE-CALENDAR.md for the private test launcher." "Ekte Google-tilgang krever en privat server uten demobrukere og oppsett av Google OAuth. GOOGLE-CALENDAR.md forklarer hvordan den startes."


pollHelp : Locale -> String
pollHelp =
    t "The server polls each selected calendar every 2–3 minutes. Failed polls retain existing events and back off. Sync now respects error backoff." "Serveren henter hver valgt kalender hvert 2.–3. minutt. Feiler det, beholdes hendelsene, og neste forsøk venter lenger. Synkroniser nå tar hensyn til ventetiden."


choose : Locale -> String
choose =
    t "Choose Google calendars" "Velg Google-kalendere"


syncNow : Locale -> String
syncNow =
    t "Sync now" "Synkroniser nå"


disconnect : Locale -> String
disconnect =
    t "Disconnect and remove mirrors" "Koble fra og fjern speilene"


disconnectTitle : Locale -> String
disconnectTitle =
    t "Disconnect Google Calendar?" "Koble fra Google Kalender?"


disconnectHelp : Locale -> String
disconnectHelp =
    t "The mirrored calendars and their events go away here. Nothing changes in Google. To get them back you must connect, choose the calendars and synchronize again." "De speilede kalenderne og hendelsene i dem blir borte her. Ingenting endres i Google. For å få dem tilbake må du koble til, velge kalenderne og synkronisere på nytt."


disconnected : Locale -> String
disconnected =
    t "The account is disconnected, and its calendars are gone from here." "Kontoen er koblet fra, og kalenderne derfra er borte her."


reconnect : Locale -> String
reconnect =
    t "Reconnect Google access" "Koble til Google på nytt"


chooseHelp : Locale -> String
chooseHelp =
    t "Choose Google calendars to select or add a mirror." "Velg Google-kalendere for å legge til et speil."


noCalendars : Locale -> String
noCalendars =
    t "No accessible Google calendars were found." "Fant ingen Google-kalendere du har tilgang til."


simulator : Locale -> String
simulator =
    t "Remote Google simulator" "Simulator for Google"


simulatorHelp : Locale -> String
simulatorHelp =
    t "Change the simulated provider, then Sync now. After an error, clear it and wait for the displayed retry time." "Endre den simulerte leverandøren, og velg så Synkroniser nå. Etter en feil: fjern den og vent til tidspunktet som vises."


changeRemote : Locale -> String
changeRemote =
    t "Change remote event" "Endre hendelsen hos Google"


deleteRemote : Locale -> String
deleteRemote =
    t "Delete remote event" "Slett hendelsen hos Google"


expire : Locale -> String
expire =
    t "Expire sync token" "La synkroniseringen utløpe"


rate : Locale -> String
rate =
    t "Rate limit (429)" "For mange forespørsler (429)"


outage : Locale -> String
outage =
    t "Outage" "Brudd"


revoke : Locale -> String
revoke =
    t "Revoke access (401)" "Trekk tilbake tilgangen (401)"


clear : Locale -> String
clear =
    t "Clear error" "Fjern feilen"


oneWay : Locale -> String
oneWay =
    t "No changes are written back to your Google account. Disconnect removes local credentials and mirrored data; you can revoke the grant in your Google account too." "Ingenting skrives tilbake til Google-kontoen din. Koble fra fjerner tilgangen og speilene her; du kan også trekke tilbake tilgangen i Google-kontoen."


waiting : Locale -> String
waiting =
    t "Waiting for first sync" "Venter på første synkronisering"
