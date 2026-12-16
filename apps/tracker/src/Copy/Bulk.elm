module Copy.Bulk exposing
    ( addLabels
    , back
    , categoryDone
    , categoryLabel
    , categoryStart
    , changedAndSkipped
    , deleteConfirm
    , deleteTitle
    , deleteWarning
    , deletedMany
    , deletedToast
    , downloadCsv
    , hint
    , keyHelp
    , labelsHint
    , mixedStatusWhy
    , noPreview
    , preview
    , previewLine
    , previewing
    , reasonText
    , removeLabels
    , restoreBanner
    , restoreIssue
    , rowDelete
    , sampleKeys
    , sprintActive
    , sprintNext
    , sprintNone
    , title
    , undo
    , undoFailed
    , undone
    )

{-| The texts of bulk edit, delete and restore, both languages: the dialog with its preview, the
reasons an issue is skipped, the toast with Undo, and the banner of a deleted issue.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


title : Locale -> Bool -> Int -> String
title l allMatching count =
    if allMatching then
        pick l ("Edit all " ++ String.fromInt count ++ " matching issues") ("Rediger alle " ++ String.fromInt count ++ " treff")

    else
        Copy.bulkTitle l count


hint : Locale -> String
hint l =
    pick l
        "Only the fields you choose change. An issue that cannot take the change is skipped and listed in the preview."
        "Bare feltene du velger endres. En sak som ikke kan ta imot endringen hoppes over og vises i forhåndsvisningen."


categoryLabel : Locale -> String
categoryLabel l =
    pick l "Status (by category)" "Status (etter kategori)"


categoryStart : Locale -> String
categoryStart l =
    pick l "Start work (first in-progress status)" "Start arbeid (første pågår-status)"


categoryDone : Locale -> String
categoryDone l =
    pick l "Finish (first done status)" "Fullfør (første ferdig-status)"


mixedStatusWhy : Locale -> String
mixedStatusWhy l =
    pick l
        "The issues come from several projects, so only the category can be moved: each project uses its own statuses."
        "Sakene kommer fra flere prosjekter, så bare kategorien kan flyttes: hvert prosjekt har sine egne statuser."


sprintActive : Locale -> String
sprintActive l =
    pick l "The active sprint" "Den aktive sprinten"


sprintNext : Locale -> String
sprintNext l =
    pick l "The next planned sprint" "Neste planlagte sprint"


sprintNone : Locale -> String
sprintNone l =
    pick l "No sprint (the backlog)" "Ingen sprint (backlog)"


preview : Locale -> String
preview l =
    pick l "Preview" "Forhåndsvis"


previewing : Locale -> String
previewing l =
    pick l "Checking what would change..." "Sjekker hva som ville endret seg..."


noPreview : Locale -> String
noPreview l =
    pick l "Choose a field, then press Preview to see what changes before anything is written." "Velg et felt og trykk Forhåndsvis for å se hva som endres før noe skrives."


back : Locale -> String
back l =
    pick l "Back" "Tilbake"


previewLine : Locale -> Int -> Int -> Int -> String
previewLine l willChange unchanged skipped =
    let
        n =
            String.fromInt
    in
    pick l
        (n willChange ++ " will change, " ++ n unchanged ++ " already have it, " ++ n skipped ++ " cannot.")
        (n willChange ++ " endres, " ++ n unchanged ++ " har det allerede, " ++ n skipped ++ " kan ikke.")


reasonText : Locale -> String -> String
reasonText l reason =
    case reason of
        "noTransition" ->
            pick l "The workflow has no move from their status to the new one" "Arbeidsflyten har ingen overgang fra statusen deres til den nye"

        "noStatus" ->
            pick l "The project has no such status" "Prosjektet har ingen slik status"

        "epicOpen" ->
            pick l "An epic with open issues cannot be finished" "En epic med åpne saker kan ikke fullføres"

        "noSprint" ->
            pick l "The project has no such sprint" "Prosjektet har ingen slik sprint"

        "sprintClosed" ->
            pick l "The sprint is closed or belongs to another project" "Sprinten er avsluttet eller hører til et annet prosjekt"

        "noLabel" ->
            pick l "The project has no label of that name" "Prosjektet har ingen etikett med det navnet"

        "invalidAssignee" ->
            pick l "That person cannot be assigned" "Den personen kan ikke tildeles"

        "projectArchived" ->
            pick l "The project is archived" "Prosjektet er arkivert"

        "hasChildren" ->
            pick l "It still has child issues" "Den har fortsatt underordnede saker"

        "touched" ->
            pick l "Changed by someone since" "Endret av noen andre siden"

        _ ->
            pick l "It cannot take the change" "Den kan ikke ta imot endringen"


sampleKeys : Locale -> List String -> Int -> String
sampleKeys l keys count =
    String.join ", " keys
        ++ (if count > List.length keys then
                pick l (" and " ++ String.fromInt (count - List.length keys) ++ " more") (" og " ++ String.fromInt (count - List.length keys) ++ " til")

            else
                ""
           )


changedAndSkipped : Locale -> Int -> Int -> String
changedAndSkipped l changed skipped =
    if skipped == 0 then
        Copy.bulkDone l changed

    else
        pick l
            (String.fromInt changed ++ " issues updated, " ++ String.fromInt skipped ++ " skipped.")
            (String.fromInt changed ++ " saker oppdatert, " ++ String.fromInt skipped ++ " hoppet over.")


undo : Locale -> String
undo l =
    pick l "Undo" "Angre"


undone : Locale -> Int -> Int -> String
undone l count skipped =
    if skipped == 0 then
        pick l (String.fromInt count ++ " issues put back.") (String.fromInt count ++ " saker satt tilbake.")

    else
        pick l
            (String.fromInt count ++ " issues put back, " ++ String.fromInt skipped ++ " left as they are because someone changed them.")
            (String.fromInt count ++ " saker satt tilbake, " ++ String.fromInt skipped ++ " lar vi stå fordi noen har endret dem.")


undoFailed : Locale -> String
undoFailed l =
    pick l "The change can no longer be undone." "Endringen kan ikke lenger angres."


rowDelete : Locale -> String
rowDelete l =
    pick l "Delete" "Slett"


deletedToast : Locale -> String -> String
deletedToast l key =
    pick l (key ++ " deleted.") (key ++ " slettet.")


downloadCsv : Locale -> String
downloadCsv l =
    pick l "Download CSV" "Last ned CSV"


restoreBanner : Locale -> String
restoreBanner l =
    pick l "This issue is deleted. Nobody else can see it until it is restored." "Denne saken er slettet. Ingen andre ser den før den gjenopprettes."


restoreIssue : Locale -> String
restoreIssue l =
    pick l "Restore" "Gjenopprett"


keyHelp : Locale -> String -> String
keyHelp l field =
    pick l ("Edit the selected issues: " ++ field) ("Rediger de valgte sakene: " ++ field)


addLabels : Locale -> String
addLabels l =
    pick l "Add labels" "Legg til etiketter"


removeLabels : Locale -> String
removeLabels l =
    pick l "Remove labels" "Fjern etiketter"


labelsHint : Locale -> String
labelsHint l =
    pick l "Names separated by commas. A label the project does not have is skipped." "Navn skilt med komma. En etikett prosjektet ikke har, hoppes over."


deleteTitle : Locale -> Bool -> Int -> String
deleteTitle l allMatching count =
    if allMatching then
        pick l ("Delete all " ++ String.fromInt count ++ " matching issues?") ("Slette alle " ++ String.fromInt count ++ " treff?")

    else
        pick l ("Delete " ++ String.fromInt count ++ " issues?") ("Slette " ++ String.fromInt count ++ " saker?")


deleteWarning : Locale -> String
deleteWarning l =
    pick l
        "Nobody else sees the issues once they are deleted. An issue with sub-issues is skipped. You can undo this from the message that follows."
        "Ingen andre ser sakene når de er slettet. En sak med deloppgaver hoppes over. Du kan angre fra meldingen som følger."


deleteConfirm : Locale -> String
deleteConfirm l =
    pick l "Delete" "Slett"


deletedMany : Locale -> Int -> Int -> String
deletedMany l count skipped =
    if skipped == 0 then
        pick l (String.fromInt count ++ " issues deleted.") (String.fromInt count ++ " saker slettet.")

    else
        pick l
            (String.fromInt count ++ " issues deleted, " ++ String.fromInt skipped ++ " skipped.")
            (String.fromInt count ++ " saker slettet, " ++ String.fromInt skipped ++ " hoppet over.")
