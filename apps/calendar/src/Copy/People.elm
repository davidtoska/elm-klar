module Copy.People exposing (account, active, addHours, ahead, away, awayChange, awayNone, back, behind, calendar, changedElsewhere, csvLink, day, department, difference, email, exportCsv, facts, filters, from, hourRow, hours, hoursDefault, hoursHelp, hoursNone, inactive, jobTitle, listLabel, localTime, manager, meet, name, nextWeek, no, noCalendar, noMatch, noMatchHelp, noPeople, ownWeek, previousWeek, role, roleName, roles, sameTime, save, saved, search, showSaved, site, subtitle, team, title, to, week, weekHelp, yes, yesNo)

{-| The texts of the people directory and a person's page, in English and Norwegian (N13a).
-}

import Klar.Locale as Locale exposing (Locale)


title : Locale -> String
title l =
    Locale.pick l { en = "People", nb = "Personer" }


subtitle : Locale -> String
subtitle l =
    Locale.pick l { en = "Everybody in the company", nb = "Alle i bedriften" }


listLabel : Locale -> String
listLabel l =
    Locale.pick l { en = "People", nb = "Personer" }


search : Locale -> String
search l =
    Locale.pick l { en = "Search name, address or job title", nb = "Søk på navn, adresse eller stilling" }


filters : Locale -> String
filters l =
    Locale.pick l { en = "Filter people", nb = "Filtrer personer" }


name : Locale -> String
name l =
    Locale.pick l { en = "Name", nb = "Navn" }


jobTitle : Locale -> String
jobTitle l =
    Locale.pick l { en = "Job title", nb = "Stilling" }


department : Locale -> String
department l =
    Locale.pick l { en = "Department", nb = "Avdeling" }


team : Locale -> String
team l =
    Locale.pick l { en = "Team", nb = "Team" }


site : Locale -> String
site l =
    Locale.pick l { en = "Site", nb = "Sted" }


role : Locale -> String
role l =
    Locale.pick l { en = "Role", nb = "Rolle" }


manager : Locale -> String
manager l =
    Locale.pick l { en = "Manager", nb = "Leder" }


email : Locale -> String
email l =
    Locale.pick l { en = "Email", nb = "E-post" }


localTime : Locale -> String
localTime l =
    Locale.pick l { en = "Local time", nb = "Lokal tid" }


calendar : Locale -> String
calendar l =
    Locale.pick l { en = "Calendar", nb = "Kalender" }


account : Locale -> String
account l =
    Locale.pick l { en = "Account", nb = "Konto" }


active : Locale -> String
active l =
    Locale.pick l { en = "Active", nb = "Aktiv" }


inactive : Locale -> String
inactive l =
    Locale.pick l { en = "Not active", nb = "Ikke aktiv" }


yes : Locale -> String
yes l =
    Locale.pick l { en = "Yes", nb = "Ja" }


no : Locale -> String
no l =
    Locale.pick l { en = "No", nb = "Nei" }


noPeople : Locale -> String
noPeople l =
    Locale.pick l { en = "No people yet", nb = "Ingen personer ennå" }


noMatch : Locale -> String
noMatch l =
    Locale.pick l { en = "No people match", nb = "Ingen personer passer" }


noMatchHelp : Locale -> String
noMatchHelp l =
    Locale.pick l { en = "Change the search or the filters.", nb = "Endre søket eller filtrene." }


sameTime : Locale -> String
sameTime l =
    Locale.pick l { en = "Same time as you", nb = "Samme tid som deg" }


ahead : Locale -> String -> String
ahead l time =
    Locale.pick l { en = time ++ " ahead of you", nb = time ++ " foran deg" }


behind : Locale -> String -> String
behind l time =
    Locale.pick l { en = time ++ " behind you", nb = time ++ " etter deg" }


back : Locale -> String
back l =
    Locale.pick l { en = "People", nb = "Personer" }


meet : Locale -> String
meet l =
    Locale.pick l { en = "Meet with", nb = "Møt" }


facts : Locale -> String
facts l =
    Locale.pick l { en = "About", nb = "Om" }


week : Locale -> String
week l =
    Locale.pick l { en = "This person's week", nb = "Uken til denne personen" }


ownWeek : Locale -> String
ownWeek l =
    Locale.pick l { en = "Your week", nb = "Uken din" }


weekHelp : Locale -> String
weekHelp l =
    Locale.pick l { en = "Titles are shown only where you may read the event. Times are on your clock.", nb = "Titler vises bare der du har lov til å lese hendelsen. Tidene følger din klokke." }


noCalendar : Locale -> String
noCalendar l =
    Locale.pick l { en = "This person has no calendar, so free time is not known.", nb = "Denne personen har ingen kalender, så ledig tid er ikke kjent." }


previousWeek : Locale -> String
previousWeek l =
    Locale.pick l { en = "Previous week", nb = "Forrige uke" }


nextWeek : Locale -> String
nextWeek l =
    Locale.pick l { en = "Next week", nb = "Neste uke" }


hours : Locale -> String
hours l =
    Locale.pick l { en = "Working hours", nb = "Arbeidstid" }


hoursHelp : Locale -> String
hoursHelp l =
    Locale.pick l { en = "Meetings are suggested inside these hours. Several rows on one day make a break. Use 00:00 as the end for midnight.", nb = "Møter foreslås innenfor disse tidene. Flere rader på samme dag gir en pause. Bruk 00:00 som slutt for midnatt." }


hoursDefault : Locale -> String
hoursDefault l =
    Locale.pick l { en = "No hours of their own are set; the company's hours are used.", nb = "Ingen egen arbeidstid er satt; bedriftens arbeidstid brukes." }


hoursNone : Locale -> String
hoursNone l =
    Locale.pick l { en = "No working hours.", nb = "Ingen arbeidstid." }


hourRow : Locale -> String
hourRow l =
    Locale.pick l { en = "Row", nb = "Rad" }


day : Locale -> String
day l =
    Locale.pick l { en = "Day", nb = "Dag" }


from : Locale -> String
from l =
    Locale.pick l { en = "From", nb = "Fra" }


to : Locale -> String
to l =
    Locale.pick l { en = "To", nb = "Til" }


addHours : Locale -> String
addHours l =
    Locale.pick l { en = "Add hours", nb = "Legg til tid" }


save : Locale -> String
save l =
    Locale.pick l { en = "Save working hours", nb = "Lagre arbeidstid" }


saved : Locale -> String
saved l =
    Locale.pick l { en = "Working hours saved.", nb = "Arbeidstiden er lagret." }


changedElsewhere : Locale -> String
changedElsewhere l =
    Locale.pick l { en = "Your working hours were changed in another window. What you typed is still here.", nb = "Arbeidstiden din ble endret i et annet vindu. Det du skrev, er fortsatt her." }


showSaved : Locale -> String
showSaved l =
    Locale.pick l { en = "Show the saved hours", nb = "Vis lagret arbeidstid" }


away : Locale -> String
away l =
    Locale.pick l { en = "Out of office", nb = "Fraværende" }


awayNone : Locale -> String
awayNone l =
    Locale.pick l { en = "No days away ahead.", nb = "Ingen fraværsdager fremover." }


awayChange : Locale -> String
awayChange l =
    Locale.pick l { en = "Change days away", nb = "Endre fraværsdager" }


exportCsv : Locale -> String
exportCsv l =
    Locale.pick l { en = "Export CSV", nb = "Eksporter CSV" }


{-| The five roles, by their keys.
-}
roles : Locale -> List { value : String, label : String }
roles l =
    [ { value = "admin", label = Locale.pick l { en = "Administrator", nb = "Administrator" } }
    , { value = "manager", label = Locale.pick l { en = "Manager", nb = "Leder" } }
    , { value = "employee", label = Locale.pick l { en = "Employee", nb = "Ansatt" } }
    , { value = "facilities", label = Locale.pick l { en = "Facilities", nb = "Eiendom og drift" } }
    , { value = "auditor", label = Locale.pick l { en = "Auditor", nb = "Revisor" } }
    ]


roleName : Locale -> String -> String
roleName l key =
    roles l |> List.filter (\r -> r.value == key) |> List.head |> Maybe.map .label |> Maybe.withDefault key


yesNo : Locale -> Bool -> String
yesNo l is =
    if is then
        yes l

    else
        no l


{-| How far another clock is from the reader's, in words; `span` is the difference already written.
-}
difference : Locale -> Int -> String -> String
difference l minutes span =
    if minutes == 0 then
        sameTime l

    else if minutes > 0 then
        ahead l span

    else
        behind l span


csvLink : Locale -> String
csvLink l =
    Locale.pick l { en = "Download people.csv", nb = "Last ned people.csv" }
