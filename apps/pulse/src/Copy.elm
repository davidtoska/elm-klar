module Copy exposing
    ( account
    , cancel
    , comma
    , dash
    , demoBanner
    , email
    , failureText
    , goToServices
    , goToSettings
    , helpGroupGeneral
    , helpGroupNavigation
    , kindName
    , navServices
    , navSettings
    , noAccessBody
    , noAccessTitle
    , notFoundBody
    , notFoundTitle
    , openPalette
    , operations
    , pageTitle
    , palettePlaceholder
    , password
    , retry
    , roleName
    , searchHint
    , searchServices
    , showShortcuts
    , signIn
    , signInBadCredentials
    , signInDemoUsers
    , signInDemoUsersHint
    , signInEnded
    , signInLead
    , signInTooMany
    , signOut
    , skipHelp
    , statusName
    , tierName
    , undo
    , undone
    , userMenuLabel
    )

{-| Texts several pages share (COMMON 1.13): one function per text, so a missing translation cannot compile.
-}

import Api exposing (Failure)
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


pageTitle : Locale -> String -> String
pageTitle _ name =
    name ++ " - Pulse"


navServices : Locale -> String
navServices l =
    pick l "Services" "Tjenester"


navSettings : Locale -> String
navSettings l =
    pick l "Settings" "Innstillinger"


operations : Locale -> String
operations l =
    pick l "Operations" "Drift"


account : Locale -> String
account l =
    pick l "Account" "Konto"


demoBanner : Locale -> String
demoBanner l =
    pick l "Demo data: a fictional platform company." "Demodata: et oppdiktet plattformselskap."


signIn : Locale -> String
signIn l =
    pick l "Sign in" "Logg inn"


signOut : Locale -> String
signOut l =
    pick l "Sign out" "Logg ut"


signInLead : Locale -> String
signInLead l =
    pick l "Sign in to the operations console of Brygga Commerce." "Logg inn i driftskonsollen til Brygga Commerce."


signInBadCredentials : Locale -> String
signInBadCredentials l =
    pick l "The email or password is not right." "E-post eller passord er feil."


signInEnded : Locale -> String
signInEnded l =
    pick l "Your session has ended. Sign in again." "Økten er avsluttet. Logg inn igjen."


signInTooMany : Locale -> String
signInTooMany l =
    pick l "Too many failed attempts. Wait a minute and try again." "For mange mislykkede forsøk. Vent et minutt og prøv igjen."


signInDemoUsers : Locale -> String
signInDemoUsers l =
    pick l "Demo users" "Demobrukere"


signInDemoUsersHint : Locale -> String
signInDemoUsersHint l =
    pick l "Pick one to fill in the email; the passwords are in the README." "Velg en for å fylle ut e-posten; passordene står i README."


email : Locale -> String
email l =
    pick l "Email" "E-post"


password : Locale -> String
password l =
    pick l "Password" "Passord"


retry : Locale -> String
retry l =
    pick l "Try again" "Prøv igjen"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


comma : String
comma =
    ", "


dash : String
dash =
    "–"


notFoundTitle : Locale -> String
notFoundTitle l =
    pick l "Not found" "Finnes ikke"


notFoundBody : Locale -> String
notFoundBody l =
    pick l "There is no page at this address. Pick one in the menu." "Det finnes ingen side på denne adressen. Velg en i menyen."


noAccessTitle : Locale -> String
noAccessTitle l =
    pick l "No access" "Ingen tilgang"


noAccessBody : Locale -> String -> String
noAccessBody l permission =
    pick l ("Your role does not hold the permission " ++ permission ++ ".") ("Rollen din har ikke tillatelsen " ++ permission ++ ".")


userMenuLabel : Locale -> String
userMenuLabel l =
    pick l "Account" "Konto"


searchHint : Locale -> String
searchHint l =
    pick l "Search or go to" "Søk eller gå til"


palettePlaceholder : Locale -> String
palettePlaceholder l =
    pick l "Type a service or a command" "Skriv en tjeneste eller en kommando"


searchServices : Locale -> String
searchServices l =
    pick l "Services" "Tjenester"


goToServices : Locale -> String
goToServices l =
    pick l "Go to services" "Gå til tjenester"


goToSettings : Locale -> String
goToSettings l =
    pick l "Go to settings" "Gå til innstillinger"


openPalette : Locale -> String
openPalette l =
    pick l "Open the command palette" "Åpne kommandopaletten"


showShortcuts : Locale -> String
showShortcuts l =
    pick l "Show the keyboard shortcuts" "Vis hurtigtastene"


skipHelp : Locale -> String
skipHelp l =
    pick l "Keyboard shortcuts" "Hurtigtaster"


helpGroupNavigation : Locale -> String
helpGroupNavigation l =
    pick l "Navigation" "Navigasjon"


helpGroupGeneral : Locale -> String
helpGroupGeneral l =
    pick l "General" "Generelt"


roleName : Locale -> String -> String
roleName l role =
    case role of
        "admin" ->
            pick l "Administrator" "Administrator"

        "lead" ->
            pick l "Team lead" "Teamleder"

        "engineer" ->
            pick l "Engineer" "Utvikler"

        "comms" ->
            pick l "Communications" "Kommunikasjon"

        "viewer" ->
            pick l "Viewer" "Leser"

        other ->
            other


statusName : Locale -> String -> String
statusName l status =
    case status of
        "operational" ->
            pick l "Operational" "I drift"

        "degraded" ->
            pick l "Degraded" "Redusert"

        "outage" ->
            pick l "Outage" "Nede"

        "maintenance" ->
            pick l "Maintenance" "Vedlikehold"

        other ->
            other


kindName : Locale -> String -> String
kindName l kind =
    case kind of
        "service" ->
            pick l "Service" "Tjeneste"

        "datastore" ->
            pick l "Data store" "Datalager"

        "queue" ->
            pick l "Queue" "Kø"

        "external" ->
            pick l "External" "Ekstern"

        other ->
            other


tierName : Locale -> Int -> String
tierName l tier =
    pick l ("Tier " ++ String.fromInt tier) ("Nivå " ++ String.fromInt tier)


{-| The sentence for a failure: the server's own message when it sent one, otherwise a text by status.
-}
failureText : Locale -> Failure -> String
failureText l failure =
    if not (String.isEmpty failure.message) then
        failure.message

    else if failure.status == 0 then
        pick l "The server cannot be reached." "Tjeneren kan ikke nås."

    else if failure.status == -1 then
        pick l "The server did not answer in time." "Tjeneren svarte ikke i tide."

    else if failure.status == 403 then
        pick l "You may not do this." "Du har ikke lov til dette."

    else
        pick l "Something went wrong on the server." "Noe gikk galt på tjeneren."


undo : Locale -> String
undo l =
    pick l "Undo" "Angre"


undone : Locale -> String
undone l =
    pick l "Undone." "Angret."
