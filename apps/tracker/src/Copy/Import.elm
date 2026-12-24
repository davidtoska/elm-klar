module Copy.Import exposing
    ( another
    , chooseColumn
    , columnsHint
    , continue
    , done
    , doneTriage
    , example
    , field
    , file
    , fileHint
    , fileMissing
    , goImport
    , hint
    , importRows
    , issues
    , kept
    , line
    , moreProblems
    , needsAttention
    , noProjects
    , noRows
    , noRowsHint
    , notImported
    , onlyProblems
    , problemsTitle
    , project
    , projectMissing
    , ready
    , sameAs
    , sameTitles
    , showIssues
    , showTriage
    , stepColumns
    , stepDone
    , stepFile
    , stepReview
    , steps
    , title
    , titleMissing
    , triage
    , triageHint
    )

{-| The texts of the import (screen 33).
-}

import Copy exposing (pick)
import Klar.Format as Format
import Klar.Locale exposing (Locale)


title : Locale -> String
title l =
    pick l "Import issues" "Importer saker"


goImport : Locale -> String
goImport l =
    pick l "Go to import" "Gå til import"


hint : Locale -> String
hint l =
    pick l
        "From a CSV file into one project. Nothing is made before you have seen every row."
        "Fra en CSV-fil til ett prosjekt. Ingenting blir opprettet før du har sett hver rad."


steps : Locale -> String
steps l =
    pick l "Steps of the import" "Trinnene i importen"


stepFile : Locale -> String
stepFile l =
    pick l "File" "Fil"


stepColumns : Locale -> String
stepColumns l =
    pick l "Columns" "Kolonner"


stepReview : Locale -> String
stepReview l =
    pick l "Review" "Gjennomgang"


stepDone : Locale -> String
stepDone l =
    pick l "Done" "Ferdig"


project : Locale -> String
project l =
    pick l "Project" "Prosjekt"


projectMissing : Locale -> String
projectMissing l =
    pick l "Choose a project." "Velg et prosjekt."


noProjects : Locale -> String
noProjects l =
    pick l "Choose a project" "Velg et prosjekt"


file : Locale -> String
file l =
    pick l "CSV file" "CSV-fil"


fileHint : Locale -> String
fileHint l =
    pick l
        "The first line has the column names, and one column is the title. At most 2 000 rows and 1 MB. A file from Download CSV on the issue list fits as it is."
        "Første linje har kolonnenavnene, og én kolonne er tittelen. Høyst 2 000 rader og 1 MB. En fil fra Last ned CSV i sakslisten passer som den er."


fileMissing : Locale -> String
fileMissing l =
    pick l "Choose a CSV file." "Velg en CSV-fil."


continue : Locale -> String
continue l =
    pick l "Continue" "Fortsett"


columnsHint : Locale -> String -> String
columnsHint l name =
    pick l
        ("Choose which column of " ++ name ++ " fills each field. A field without a column is left empty.")
        ("Velg hvilken kolonne i " ++ name ++ " som fyller hvert felt. Et felt uten kolonne blir stående tomt.")


notImported : Locale -> String
notImported l =
    pick l "Not imported" "Importeres ikke"


chooseColumn : Locale -> String
chooseColumn l =
    pick l "Choose a column" "Velg en kolonne"


titleMissing : Locale -> String
titleMissing l =
    pick l "Choose the column that holds the title." "Velg kolonnen som har tittelen."


example : Locale -> String -> String
example l sample =
    pick l "Example: " "Eksempel: " ++ sample


{-| The name of a field, as the header of its column in the review and as its label in the mapping.
-}
field : Locale -> String -> String
field l name =
    if name == "assigneeId" then
        Copy.assignee l

    else
        Copy.fieldName l name


line : Locale -> String
line l =
    pick l "Line" "Linje"


sameAs : Locale -> String
sameAs l =
    pick l "Same title as" "Samme tittel som"


issues : Locale -> Int -> String
issues l n =
    Format.int l n ++ " " ++ Format.plural l n { one = pick l "issue" "sak", other = pick l "issues" "saker" }


importRows : Locale -> Int -> String
importRows l n =
    pick l "Import " "Importer " ++ issues l n


ready : Locale -> { file : String, project : String, rows : Int } -> String
ready l r =
    pick l
        (r.file ++ " gives " ++ issues l r.rows ++ " in " ++ r.project ++ ". Change a cell in the grid, or remove a row that is not to come along.")
        (r.file ++ " gir " ++ issues l r.rows ++ " i " ++ r.project ++ ". Endre en celle i rutenettet, eller fjern en rad som ikke skal være med.")


needsAttention : Locale -> Int -> String
needsAttention l n =
    Format.int l n
        ++ " "
        ++ Format.plural l
            n
            { one = pick l "cell must be corrected before the import" "celle må rettes før importen"
            , other = pick l "cells must be corrected before the import" "celler må rettes før importen"
            }


problemsTitle : Locale -> String
problemsTitle l =
    pick l "Go to the first" "Gå til den første"


moreProblems : Locale -> Int -> String
moreProblems l n =
    pick l ("And " ++ Format.int l n ++ " more.") ("Og " ++ Format.int l n ++ " til.")


onlyProblems : Locale -> Int -> String
onlyProblems l n =
    pick l ("Show only the rows that had problems (" ++ Format.int l n ++ ")") ("Vis bare radene som hadde problemer (" ++ Format.int l n ++ ")")


sameTitles : Locale -> Int -> String
sameTitles l n =
    pick l
        (Format.int l n ++ Format.plural l n { one = " row has the title of an issue the project already has.", other = " rows have the title of an issue the project already has." } ++ " The last column of the grid says which. They are imported unless you remove them.")
        (Format.int l n ++ Format.plural l n { one = " rad har tittelen til en sak prosjektet allerede har.", other = " rader har tittelen til en sak prosjektet allerede har." } ++ " Siste kolonne i rutenettet sier hvilken. De blir importert hvis du ikke fjerner dem.")


triage : Locale -> String
triage l =
    pick l "Send the issues to triage" "Send sakene til triage"


triageHint : Locale -> String
triageHint l =
    pick l "They wait in the queue and stay off the board until someone accepts them." "De venter i køen og holdes unna tavlen til noen godtar dem."


noRows : Locale -> String
noRows l =
    pick l "No rows are left" "Det er ingen rader igjen"


noRowsHint : Locale -> String
noRowsHint l =
    pick l "Every row is removed. Choose the file again to start over." "Alle radene er fjernet. Velg filen på nytt for å begynne forfra."


kept : Locale -> String
kept l =
    pick l "Nothing was imported." "Ingenting ble importert."


done : Locale -> { created : Int, first : String, last : String, project : String } -> String
done l r =
    if r.created == 1 then
        pick l ("1 issue is imported into " ++ r.project ++ ": " ++ r.first ++ ".") ("1 sak er importert til " ++ r.project ++ ": " ++ r.first ++ ".")

    else
        pick l
            (issues l r.created ++ " are imported into " ++ r.project ++ ": " ++ r.first ++ " to " ++ r.last ++ ".")
            (issues l r.created ++ " er importert til " ++ r.project ++ ": " ++ r.first ++ " til " ++ r.last ++ ".")


doneTriage : Locale -> String
doneTriage l =
    pick l "They wait in the triage queue." "De venter i triagekøen."


showIssues : Locale -> String
showIssues l =
    pick l "Show the issues" "Vis sakene"


showTriage : Locale -> String
showTriage l =
    pick l "Open the triage queue" "Åpne triagekøen"


another : Locale -> String
another l =
    pick l "Import another file" "Importer en fil til"
