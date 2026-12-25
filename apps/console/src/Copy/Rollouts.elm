module Copy.Rollouts exposing
    ( advanceButton
    , alertOneStage
    , boardLabel
    , cancel
    , close
    , columnName
    , completeButton
    , create
    , createFailedKey
    , createTitle
    , drawerLabel
    , envLabel
    , envName
    , errorShare
    , exposedHeading
    , failureShare
    , flagHeading
    , flagKeyLabel
    , guardNote
    , guardWould
    , healthTitle
    , intro
    , managedBy
    , newRollout
    , nextAt
    , pauseButton
    , pausedBadge
    , pausedByGuardBadge
    , percentLabel
    , readOnly
    , resumeButton
    , rollbackButton
    , rollbackMessage
    , rollbackQuestion
    , rolloutsTitle
    , soakHours
    , soakLabel
    , statusHeading
    , statusName
    , tenantsLabel
    , tooEarly
    , unexposedHeading
    , variationLabel
    )

{-| The texts of the rollouts board (E4).
-}

import Copy.Count exposing (counted)
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


rolloutsTitle : Locale -> String
rolloutsTitle locale =
    pick locale "Utrullinger" "Rollouts"


intro : Locale -> String
intro locale =
    pick locale "Flagg som rulles ut trinn for trinn, med en vakt som stanser dem når feilandelen stiger." "Flags rolled out stage by stage, with a guard that pauses them when the error share rises."


boardLabel : Locale -> String
boardLabel locale =
    pick locale "Utrullinger etter trinn" "Rollouts by stage"


columnName : Locale -> Int -> String
columnName locale column =
    case column + 1 of
        0 ->
            pick locale "Utkast" "Draft"

        1 ->
            "1 %"

        2 ->
            "10 %"

        3 ->
            "25 %"

        4 ->
            "50 %"

        5 ->
            "100 %"

        _ ->
            pick locale "Avsluttet" "Ended"


alertOneStage : Locale -> String
alertOneStage locale =
    pick locale "En utrulling går ett trinn om gangen" "A rollout moves one stage at a time"


pausedBadge : Locale -> String
pausedBadge locale =
    pick locale "På pause" "Paused"


pausedByGuardBadge : Locale -> String
pausedByGuardBadge locale =
    pick locale "Stanset av vakten" "Paused by the guard"


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "draft" ->
            pick locale "Utkast" "Draft"

        "running" ->
            pick locale "Kjører" "Running"

        "paused" ->
            pausedBadge locale

        "completed" ->
            pick locale "Fullført" "Completed"

        _ ->
            pick locale "Rullet tilbake" "Rolled back"


envLabel : Locale -> String
envLabel locale =
    pick locale "Miljø" "Environment"


{-| The name of an environment code, as the flag pages write it.
-}
envName : Locale -> String -> String
envName locale env =
    case env of
        "staging" ->
            pick locale "Staging" "Staging"

        _ ->
            pick locale "Produksjon" "Production"


flagHeading : Locale -> String
flagHeading locale =
    pick locale "Flagg" "Flag"


statusHeading : Locale -> String
statusHeading locale =
    pick locale "Status" "Status"


variationLabel : Locale -> String
variationLabel locale =
    pick locale "Variant som rulles ut" "Variation to roll out"


flagKeyLabel : Locale -> String
flagKeyLabel locale =
    pick locale "Flaggnøkkel" "Flag key"


createFailedKey : Locale -> String
createFailedKey locale =
    pick locale "Skriv nøkkelen til et flagg." "Write the key of a flag."


newRollout : Locale -> String
newRollout locale =
    pick locale "Planlegg utrulling" "Plan a rollout"


createTitle : Locale -> String
createTitle locale =
    pick locale "Planlegg en utrulling" "Plan a rollout"


create : Locale -> String
create locale =
    pick locale "Opprett utkast" "Create draft"


close : Locale -> String
close locale =
    pick locale "Lukk" "Close"


cancel : Locale -> String
cancel locale =
    pick locale "Avbryt" "Cancel"


drawerLabel : Locale -> String
drawerLabel locale =
    pick locale "Utrulling" "Rollout"


percentLabel : Locale -> String
percentLabel locale =
    pick locale "Eksponering" "Exposure"


soakLabel : Locale -> String
soakLabel locale =
    pick locale "Korteste tid på hvert trinn" "Shortest time at each stage"


soakHours : Locale -> Int -> String
soakHours locale hours =
    pick locale (counted locale hours "time" "timer") (counted locale hours "hour" "hours")


{-| The refusal of a move that comes too early, with the time as the rest of the page writes it.
-}
tooEarly : Locale -> String -> String
tooEarly locale when =
    pick locale ("Utrullingen har ikke stått lenge nok på dette trinnet. Den kan gå videre " ++ when ++ ".") ("The rollout has not been at this stage long enough. It can move on at " ++ when ++ ".")


readOnly : Locale -> String
readOnly locale =
    pick locale "Rollen din kan se utrullingene, men ikke flytte dem." "Your role can see the rollouts but not move them."


nextAt : Locale -> String
nextAt locale =
    pick locale "Neste trinn fra" "Next stage from"


tenantsLabel : Locale -> String
tenantsLabel locale =
    pick locale "Organisasjoner" "Organisations"


healthTitle : Locale -> String
healthTitle locale =
    pick locale "Helse siste 24 timer" "Health, last 24 hours"


exposedHeading : Locale -> String
exposedHeading locale =
    pick locale "Med utrullingen" "Exposed"


unexposedHeading : Locale -> String
unexposedHeading locale =
    pick locale "Uten utrullingen" "Not exposed"


errorShare : Locale -> String
errorShare locale =
    pick locale "API-feil" "API errors"


failureShare : Locale -> String
failureShare locale =
    pick locale "Mislykkede webhooks" "Failed webhooks"


guardNote : Locale -> String
guardNote locale =
    pick locale "Vakten stanser en utrulling når feilandelen hos de som har den er over det dobbelte av de andre." "The guard pauses a rollout when the error share where it is exposed is more than twice the others."


guardWould : Locale -> String -> String
guardWould locale reason =
    pick locale ("Vakten vil stanse denne utrullingen nå (" ++ reason ++ ").") ("The guard would pause this rollout now (" ++ reason ++ ").")


advanceButton : Locale -> String -> String
advanceButton locale status =
    if status == "draft" then
        pick locale "Start på 1 %" "Start at 1 %"

    else
        pick locale "Neste trinn" "Next stage"


completeButton : Locale -> String
completeButton locale =
    pick locale "Fullfør utrullingen" "Complete the rollout"


pauseButton : Locale -> String
pauseButton locale =
    pick locale "Sett på pause" "Pause"


resumeButton : Locale -> String
resumeButton locale =
    pick locale "Gjenoppta" "Resume"


rollbackButton : Locale -> String
rollbackButton locale =
    pick locale "Rull tilbake" "Roll back"


rollbackQuestion : Locale -> String -> String
rollbackQuestion locale flag =
    pick locale ("Rulle tilbake " ++ flag ++ "?") ("Roll back " ++ flag ++ "?")


rollbackMessage : Locale -> String
rollbackMessage locale =
    pick locale "Flagget går tilbake til 0 % i dette miljøet, og utrullingen avsluttes." "The flag goes back to 0 % in this environment and the rollout ends."


managedBy : Locale -> String
managedBy locale =
    pick locale "Styrt av en utrulling" "Managed by rollout"
