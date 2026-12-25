module Copy.OnCall exposing (addLayer, addLevel, back, cancel, conflict, description, edit, editNamed, editPolicy, editSchedule, endBeforeStart, firstDay, firstDayHint, firstDayMisses, gapsBody, gapsTitle, handoff, lastDay, layerRow, layers, layersHint, levelRow, levels, levelsHint, members, more, name, newPolicy, newSchedule, nextHandoffs, noHandoffs, notYours, openSchedule, order, orderHint, ownedBy, person, preview, previewHint, repeat, repeats, repeatsHint, save, saved, savedNamed, schedule, targetKind, targetPerson, targetSchedule, team, thePolicy, thePolicyHint, theSchedule, theScheduleHint, timeZone, useTheirs, usedBy, wait, windowBoth, windowFrom, windowHint, windowSame, windowTo)

{-| The words of the rotation editor and the escalation policy editor (screen 24).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


newSchedule : Locale -> String
newSchedule l =
    pick l "New schedule" "Ny vaktplan"


editSchedule : Locale -> String
editSchedule l =
    pick l "Edit schedule" "Endre vaktplan"


newPolicy : Locale -> String
newPolicy l =
    pick l "New escalation policy" "Ny eskaleringsregel"


editPolicy : Locale -> String
editPolicy l =
    pick l "Edit escalation policy" "Endre eskaleringsregel"


editNamed : Locale -> String -> String
editNamed l s =
    pick l ("Edit " ++ s) ("Endre " ++ s)


back : Locale -> String
back l =
    pick l "On call" "Vakt"


theSchedule : Locale -> String
theSchedule l =
    pick l "The schedule" "Vaktplanen"


theScheduleHint : Locale -> String
theScheduleHint l =
    pick l "What it covers, who owns it and which clock its handoffs follow." "Hva den dekker, hvem som eier den, og hvilken klokke vaktskiftene følger."


layers : Locale -> String
layers l =
    pick l "Layers" "Lag"


layersHint : Locale -> String
layersHint l =
    pick l "Each layer is a rotation of its own. Where two layers cover the same moment, the lower one in this list is on call." "Hvert lag er en egen rotasjon. Der to lag dekker samme tidspunkt, er det nederste i listen på vakt."


name : Locale -> String
name l =
    pick l "Name" "Navn"


team : Locale -> String
team l =
    pick l "Team" "Team"


timeZone : Locale -> String
timeZone l =
    pick l "Time zone" "Tidssone"


description : Locale -> String
description l =
    pick l "Description" "Beskrivelse"


firstDay : Locale -> String
firstDay l =
    pick l "First day" "Første dag"


firstDayHint : Locale -> String
firstDayHint l =
    pick l "The first handoff. A weekly rotation starts on its own weekday." "Første vaktskifte. En ukentlig rotasjon starter på sin egen ukedag."


lastDay : Locale -> String
lastDay l =
    pick l "Last day" "Siste dag"


handoff : Locale -> String
handoff l =
    pick l "Handoff at" "Vaktskifte kl."


repeat : Locale -> String
repeat l =
    pick l "Repeat" "Gjentakelse"


members : Locale -> String
members l =
    pick l "People" "Personer"


order : Locale -> String
order l =
    pick l "Order of the shifts" "Rekkefølge på vaktene"


orderHint : Locale -> String
orderHint l =
    pick l "The first person takes the first shift." "Den første personen tar den første vakten."


windowFrom : Locale -> String
windowFrom l =
    pick l "On call only from" "På vakt bare fra"


windowTo : Locale -> String
windowTo l =
    pick l "On call only until" "På vakt bare til"


windowHint : Locale -> String
windowHint l =
    pick l "Leave both empty for the whole day." "La begge stå tomme for hele døgnet."


windowBoth : Locale -> String
windowBoth l =
    pick l "Give both times, or neither." "Oppgi begge klokkeslett, eller ingen."


windowSame : Locale -> String
windowSame l =
    pick l "Use two different times." "Bruk to ulike klokkeslett."


endBeforeStart : Locale -> String
endBeforeStart l =
    pick l "The last day is before the first day." "Siste dag er før første dag."


firstDayMisses : Locale -> String
firstDayMisses l =
    pick l "The repeat does not include this day. Choose a day it includes." "Gjentakelsen omfatter ikke denne dagen. Velg en dag den omfatter."


{-| What a row of the form is called, before its number: "Layer 2".
-}
layerRow : Locale -> String
layerRow l =
    pick l "Layer" "Lag"


levelRow : Locale -> String
levelRow l =
    pick l "Level" "Nivå"


addLayer : Locale -> String
addLayer l =
    pick l "Add layer" "Legg til lag"


preview : Locale -> String
preview l =
    pick l "Handoffs" "Vaktskifter"


previewHint : Locale -> String
previewHint l =
    pick l "The days a new shift starts, by the rotation as it stands in the form." "Dagene en ny vakt starter, etter rotasjonen slik den står i skjemaet."


nextHandoffs : Locale -> String
nextHandoffs l =
    pick l "Next handoffs" "Neste vaktskifter"


noHandoffs : Locale -> String
noHandoffs l =
    pick l "Give a layer its first day, repeat and people to see the handoffs." "Gi et lag første dag, gjentakelse og personer for å se vaktskiftene."


save : Locale -> String
save l =
    pick l "Save" "Lagre"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


saved : Locale -> String
saved l =
    pick l "Saved." "Lagret."


savedNamed : Locale -> String -> String
savedNamed l s =
    pick l ("Saved " ++ s ++ ".") ("Lagret " ++ s ++ ".")


gapsTitle : Locale -> String
gapsTitle l =
    pick l "Nobody is on call in these periods" "Ingen er på vakt i disse periodene"


gapsBody : Locale -> String
gapsBody l =
    pick l "The schedule is saved. Within the next 14 days it leaves these hours without anyone:" "Vaktplanen er lagret. De neste 14 dagene står disse timene uten noen:"


more : Locale -> Int -> String
more l n =
    pick l ("and " ++ String.fromInt n ++ " more") ("og " ++ String.fromInt n ++ " til")


openSchedule : Locale -> String
openSchedule l =
    pick l "Open schedule" "Åpne vaktplan"


notYours : Locale -> String -> String
notYours l s =
    pick l ("Only the engineers and leads of the team " ++ s ++ " or an administrator may change this.") ("Bare ingeniører og ledere i teamet " ++ s ++ " eller en administrator kan endre dette.")


conflict : Locale -> String
conflict l =
    pick l "Someone else saved this first. Your changes are still here; use the other version to go on from it." "Noen andre lagret denne først. Endringene dine er her fortsatt; bruk den andre versjonen for å gå videre fra den."


useTheirs : Locale -> String
useTheirs l =
    pick l "Use the other version" "Bruk den andre versjonen"


thePolicy : Locale -> String
thePolicy l =
    pick l "The policy" "Regelen"


thePolicyHint : Locale -> String
thePolicyHint l =
    pick l "Whose it is, and how many times it starts over when nobody answers." "Hvem som eier den, og hvor mange ganger den starter på nytt når ingen svarer."


repeats : Locale -> String
repeats l =
    pick l "Start over" "Start på nytt"


repeatsHint : Locale -> String
repeatsHint l =
    pick l "Times, after the last level. 0 stops there." "Ganger, etter siste nivå. 0 stopper der."


levels : Locale -> String
levels l =
    pick l "Levels" "Nivåer"


levelsHint : Locale -> String
levelsHint l =
    pick l "The first level is paged at once. The next one is paged when nobody has acknowledged within the wait." "Det første nivået varsles med en gang. Det neste varsles når ingen har bekreftet innen ventetiden."


wait : Locale -> String
wait l =
    pick l "Wait (minutes)" "Ventetid (minutter)"


targetKind : Locale -> String
targetKind l =
    pick l "Page" "Varsle"


targetSchedule : Locale -> String
targetSchedule l =
    pick l "Whoever is on call" "Den som er på vakt"


targetPerson : Locale -> String
targetPerson l =
    pick l "A person" "En person"


schedule : Locale -> String
schedule l =
    pick l "Schedule" "Vaktplan"


person : Locale -> String
person l =
    pick l "Person" "Person"


addLevel : Locale -> String
addLevel l =
    pick l "Add level" "Legg til nivå"


usedBy : Locale -> Int -> String
usedBy l n =
    pick l
        (if n == 1 then
            "Used by 1 service"

         else
            "Used by " ++ String.fromInt n ++ " services"
        )
        (if n == 1 then
            "Brukes av 1 tjeneste"

         else
            "Brukes av " ++ String.fromInt n ++ " tjenester"
        )


edit : Locale -> String
edit l =
    pick l "Edit" "Endre"


ownedBy : Locale -> String -> String
ownedBy l s =
    pick l ("Owned by team " ++ s) ("Eies av teamet " ++ s)
