module Copy.Settings exposing
    ( addSite
    , addToList
    , added
    , address
    , adminOnly
    , appearance
    , appearanceHelp
    , asDevice
    , available
    , calendarFrom
    , calendarGone
    , calendarGoneHelp
    , calendarHelp
    , calendarTitle
    , calendars
    , calendarsSubtitle
    , canEdit
    , changedElsewhere
    , city
    , companyHours
    , country
    , countryLabel
    , dark
    , defaultLength
    , defaultView
    , defaults
    , defaultsHelp
    , density
    , densityName
    , edit
    , editSite
    , hoursTitle
    , language
    , length
    , lengthHelp
    , light
    , mine
    , mode
    , monday
    , noShared
    , noSharedHelp
    , noSites
    , noSitesHelp
    , noSitesHelpDialog
    , noZone
    , notListed
    , organization
    , organizationSubtitle
    , ownerIs
    , people
    , reminder
    , reminderAt
    , reminderHelp
    , remove
    , removed
    , save
    , saved
    , secondZone
    , settings
    , settingsSubtitle
    , showSaved
    , siteHelp
    , siteName
    , siteSaved
    , sites
    , speedy
    , speedyHelp
    , subscribed
    , sunday
    , system
    , viewName
    , weekStart
    , workHours
    , zone
    , zoneHelp
    )

{-| The texts of Settings, the organisation and the list of calendars, in English and Norwegian (N19b).
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme


t : String -> String -> Locale -> String
t en nb l =
    Locale.pick l { en = en, nb = nb }


settings : Locale -> String
settings =
    t "Settings" "Innstillinger"


settingsSubtitle : Locale -> String
settingsSubtitle =
    t "Yours alone, and the same in every browser you sign in from" "Bare dine, og de samme i alle nettlesere du logger inn fra"


appearance : Locale -> String
appearance =
    t "Appearance" "Utseende"


appearanceHelp : Locale -> String
appearanceHelp =
    t "Takes effect at once" "Virker med en gang"


language : Locale -> String
language =
    t "Language" "Språk"


mode : Locale -> String
mode =
    t "Mode" "Modus"


light : Locale -> String
light =
    t "Light" "Lys"


dark : Locale -> String
dark =
    t "Dark" "Mørk"


system : Locale -> String
system =
    t "System" "System"


density : Locale -> String
density =
    t "Density" "Tetthet"


densityName : Locale -> Theme.Density -> String
densityName l value =
    case value of
        Theme.Compact ->
            t "Compact" "Kompakt" l

        Theme.Normal ->
            t "Normal" "Normal" l

        Theme.Comfortable ->
            t "Comfortable" "Luftig" l


calendarTitle : Locale -> String
calendarTitle =
    t "Calendar" "Kalender"


calendarHelp : Locale -> String
calendarHelp =
    t "How the calendar opens, and what a new event starts with" "Hvordan kalenderen åpner, og hva en ny hendelse starter med"


zone : Locale -> String
zone =
    t "Time zone" "Tidssone"


zoneHelp : Locale -> String
zoneHelp =
    t "All times in the app are shown in this zone." "Alle klokkeslett i appen vises i denne sonen."


asDevice : Locale -> String
asDevice =
    t "The same as this device" "Den samme som denne enheten"


secondZone : Locale -> String
secondZone =
    t "Second time zone" "Andre tidssone"


noZone : Locale -> String
noZone =
    t "None" "Ingen"


weekStart : Locale -> String
weekStart =
    t "The week starts on" "Uken starter på"


monday : Locale -> String
monday =
    t "Monday" "Mandag"


sunday : Locale -> String
sunday =
    t "Sunday" "Søndag"


defaultView : Locale -> String
defaultView =
    t "Opens in" "Åpner i"


viewName : Locale -> String -> String
viewName l key =
    case key of
        "day" ->
            t "Day" "Dag" l

        "workWeek" ->
            t "Work week" "Arbeidsuke" l

        "month" ->
            t "Month" "Måned" l

        "agenda" ->
            t "Agenda" "Agenda" l

        _ ->
            t "Week" "Uke" l


defaultLength : Locale -> String
defaultLength =
    t "Length of a new event (minutes)" "Lengde på en ny hendelse (minutter)"


lengthHelp : Bool -> Int -> Locale -> String
lengthHelp isSpeedy minutes l =
    if isSpeedy then
        t "The organisation uses speedy meetings, so a new event is " "Bedriften bruker korte møter, så en ny hendelse blir " l ++ length minutes l ++ "."

    else
        t "From 5 minutes to 8 hours." "Fra 5 minutter til 8 timer." l


length : Int -> Locale -> String
length minutes =
    t (String.fromInt minutes ++ " minutes") (String.fromInt minutes ++ " minutter")


reminder : Locale -> String
reminder =
    t "Reminder" "Påminnelse"


reminderHelp : Locale -> String
reminderHelp =
    t "For events without a reminder of their own." "For hendelser uten egen påminnelse."


reminderAt : Locale -> Int -> String
reminderAt l minutes =
    if minutes == 0 then
        t "When it starts" "Når den starter" l

    else if minutes == 1440 then
        t "1 day before" "1 dag før" l

    else if modBy 60 minutes == 0 then
        let
            hours =
                String.fromInt (minutes // 60)
        in
        if minutes == 60 then
            t "1 hour before" "1 time før" l

        else
            t (hours ++ " hours before") (hours ++ " timer før") l

    else
        t (String.fromInt minutes ++ " minutes before") (String.fromInt minutes ++ " minutter før") l


hoursTitle : Locale -> String
hoursTitle =
    t "Your working hours" "Arbeidstiden din"


save : Locale -> String
save =
    t "Save" "Lagre"


saved : Locale -> String
saved =
    t "Settings saved." "Innstillingene er lagret."


changedElsewhere : Locale -> String
changedElsewhere =
    t "This was changed in another window since you opened it. What you have written is still here." "Dette ble endret i et annet vindu etter at du åpnet det. Det du har skrevet, står her fortsatt."


showSaved : Locale -> String
showSaved =
    t "Show what is saved" "Vis det som er lagret"



-- THE ORGANISATION


organization : Locale -> String
organization =
    t "Organisation" "Organisasjon"


organizationSubtitle : Locale -> String
organizationSubtitle =
    t "What applies to everybody" "Det som gjelder for alle"


adminOnly : Locale -> String
adminOnly =
    t "Only an administrator changes this" "Bare en administrator endrer dette"


sites : Locale -> String
sites =
    t "Sites" "Kontorer"


siteHelp : Locale -> String
siteHelp =
    t "Holidays of the country are left out when somebody looks for a time" "Helligdagene i landet utelates når noen leter etter et tidspunkt"


addSite : Locale -> String
addSite =
    t "New site" "Nytt kontor"


noSites : Locale -> String
noSites =
    t "There are no sites yet" "Det finnes ingen kontorer ennå"


noSitesHelp : Locale -> String
noSitesHelp =
    t "Rooms and new people belong to a site, so add the first one here." "Rom og nye personer hører til et kontor, så legg til det første her."


noSitesHelpDialog : Locale -> String
noSitesHelpDialog =
    t "There are no sites yet. Add the first one on the Organisation page." "Det finnes ingen kontorer ennå. Legg til det første på siden Organisasjon."


address : Locale -> String
address =
    t "Address" "Adresse"


siteName : Locale -> String
siteName =
    t "Name" "Navn"


city : Locale -> String
city =
    t "City" "By"


country : Locale -> String
country =
    t "Holiday country" "Land for helligdager"


countryLabel : Locale -> String -> String
countryLabel l code =
    case code of
        "NO" ->
            t "Norway" "Norge" l

        "SE" ->
            t "Sweden" "Sverige" l

        "GB" ->
            t "United Kingdom" "Storbritannia" l

        "US" ->
            t "United States" "USA" l

        _ ->
            code


edit : Locale -> String
edit =
    t "Edit" "Rediger"


editSite : Locale -> String -> String
editSite l name =
    t ("Edit " ++ name) ("Rediger " ++ name) l


siteSaved : Locale -> String -> String
siteSaved l name =
    t (name ++ " was saved.") (name ++ " er lagret.") l


defaults : Locale -> String
defaults =
    t "Defaults" "Standardverdier"


defaultsHelp : Locale -> String
defaultsHelp =
    t "The working hours apply to people who have not set their own." "Arbeidstiden gjelder for dem som ikke har satt sin egen."


speedy : Locale -> String
speedy =
    t "Speedy meetings" "Korte møter"


speedyHelp : Locale -> String
speedyHelp =
    t "A new event of 30 minutes becomes 25, and one of an hour becomes 50, so there is time between meetings." "En ny hendelse på 30 minutter blir 25, og en på en time blir 50, så det blir tid mellom møtene."


companyHours : Locale -> String
companyHours =
    t "Default working hours" "Vanlig arbeidstid"


workHours : Locale -> String
workHours =
    t "Working hours" "Arbeidstid"



-- CALENDARS


calendars : Locale -> String
calendars =
    t "Calendars" "Kalendere"


calendarsSubtitle : Locale -> String
calendarsSubtitle =
    t "Your own, and those shared with you" "Dine egne, og de som er delt med deg"


mine : Locale -> String
mine =
    t "Mine" "Mine"


subscribed : Locale -> String
subscribed =
    t "Subscribed" "Abonnerer på"


available : Locale -> String
available =
    t "Shared with you, not on your list" "Delt med deg, ikke på listen din"


noShared : Locale -> String
noShared =
    t "Nobody shares a calendar with you" "Ingen deler en kalender med deg"


noSharedHelp : Locale -> String
noSharedHelp =
    t "Calendars that colleagues share appear here." "Kalendere som kolleger deler, kommer hit."


ownerIs : Locale -> String -> String
ownerIs l name =
    t ("Owned by " ++ name) ("Eies av " ++ name) l


canEdit : Locale -> String
canEdit =
    t "You can edit" "Du kan redigere"


people : Locale -> Int -> String
people l n =
    if n <= 1 then
        t "Not shared" "Ikke delt" l

    else if n == 2 then
        t "Shared with 1 person" "Delt med 1 person" l

    else
        t ("Shared with " ++ String.fromInt (n - 1) ++ " people") ("Delt med " ++ String.fromInt (n - 1) ++ " personer") l


addToList : Locale -> String
addToList =
    t "Add to your list" "Legg til på listen"


remove : Locale -> String
remove =
    t "Remove from your list" "Fjern fra listen"


added : Locale -> String -> String
added l name =
    t ("“" ++ name ++ "” is on your list.") ("«" ++ name ++ "» er på listen din.") l


removed : Locale -> String -> String
removed l name =
    t ("“" ++ name ++ "” was removed from your list.") ("«" ++ name ++ "» er fjernet fra listen din.") l


notListed : Locale -> String
notListed =
    t "Not on your list" "Ikke på listen din"


calendarFrom : Locale -> String
calendarFrom =
    t "Back to the calendars" "Tilbake til kalenderne"


calendarGone : Locale -> String
calendarGone =
    t "Calendar not found" "Fant ikke kalenderen"


calendarGoneHelp : Locale -> String
calendarGoneHelp =
    t "It was deleted, or it is not shared with you any more." "Den er slettet, eller den deles ikke lenger med deg."
