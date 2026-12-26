module Copy.Releases exposing (..)

{-| The words of releases.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


releases : Locale -> String
releases l =
    pick l "Releases" "Utgivelser"


release : Locale -> String
release l =
    pick l "Release" "Utgivelse"


noRelease : Locale -> String
noRelease l =
    pick l "No release" "Ingen utgivelse"


newRelease : Locale -> String
newRelease l =
    pick l "New release" "Ny utgivelse"


editRelease : Locale -> String
editRelease l =
    pick l "Edit release" "Rediger utgivelsen"


targetDate : Locale -> String
targetDate l =
    pick l "Target date" "Måldato"


releasedOn : Locale -> String
releasedOn l =
    pick l "Released" "Utgitt"


state : Locale -> String -> String
state l code =
    case code of
        "released" ->
            releasedOn l

        "archived" ->
            pick l "Archived" "Arkivert"

        _ ->
            pick l "Planned" "Planlagt"


stateLabel : Locale -> String
stateLabel l =
    pick l "State" "Tilstand"


progress : Locale -> String
progress l =
    pick l "Issues done" "Saker ferdig"


ofIssues : Locale -> Int -> Int -> String
ofIssues l finished total =
    String.fromInt finished ++ pick l " of " " av " ++ String.fromInt total


empty : Locale -> String
empty l =
    pick l "No releases yet" "Ingen utgivelser ennå"


emptyHint : Locale -> String
emptyHint l =
    pick l "A release collects the issues that go out together, with notes for the readers." "En utgivelse samler sakene som går ut sammen, med notater til leserne."


notes : Locale -> String
notes l =
    pick l "Release notes" "Utgivelsesnotater"


noNotes : Locale -> String
noNotes l =
    pick l "No notes yet." "Ingen notater ennå."


draft : Locale -> String
draft l =
    pick l "Draft from issues" "Utkast fra sakene"


draftHint : Locale -> String
draftHint l =
    pick l "Puts a generated list of the finished issues at the end of the notes. Read it before you save." "Setter en generert liste over de ferdige sakene sist i notatene. Les den før du lagrer."


draftEmpty : Locale -> String
draftEmpty l =
    pick l "No finished issues in this release yet." "Ingen ferdige saker i denne utgivelsen ennå."


issues : Locale -> String
issues l =
    pick l "Issues" "Saker"


openIssues : Locale -> String
openIssues l =
    pick l "Open" "Åpne"


doneIssues : Locale -> String
doneIssues l =
    pick l "Done" "Ferdig"


points : Locale -> String
points l =
    pick l "Points done" "Poeng ferdig"


noIssues : Locale -> String
noIssues l =
    pick l "No issues in this release" "Ingen saker i denne utgivelsen"


noIssuesHint : Locale -> String
noIssuesHint l =
    pick l "Set the release of an issue on its page." "Sett utgivelsen for en sak på sakens side."


truncated : Locale -> String
truncated l =
    pick l "Only the first 500 issues are shown." "Bare de første 500 sakene vises."


markReleased : Locale -> String
markReleased l =
    pick l "Mark released" "Merk som utgitt"


markTitle : Locale -> String -> String
markTitle l name =
    pick l ("Mark " ++ name ++ " as released") ("Merk " ++ name ++ " som utgitt")


markMessage : Locale -> String
markMessage l =
    pick l "After this the release cannot change and takes no more issues." "Etter dette kan utgivelsen ikke endres, og den tar ikke imot flere saker."


openLeft : Locale -> Int -> String
openLeft l n =
    if n == 1 then
        pick l "1 issue is still open. Choose where it goes." "1 sak er fortsatt åpen. Velg hvor den skal."

    else
        String.fromInt n ++ pick l " issues are still open. Choose where they go." " saker er fortsatt åpne. Velg hvor de skal."


moveTo : Locale -> String
moveTo l =
    pick l "Move open issues to" "Flytt åpne saker til"


moveToRequired : Locale -> String
moveToRequired l =
    pick l "Choose where the open issues go." "Velg hvor de åpne sakene skal."


readOnly : Locale -> String
readOnly l =
    pick l "This release is out. It can no longer change." "Denne utgivelsen er ute. Den kan ikke lenger endres."


print : Locale -> String
print l =
    pick l "Print notes" "Skriv ut notatene"


doneList : Locale -> String
doneList l =
    pick l "Finished issues" "Ferdige saker"


sectionHint : Locale -> String
sectionHint l =
    pick l "The name is unique in the project." "Navnet er unikt i prosjektet."


behindTitle : Locale -> String
behindTitle l =
    pick l "Someone else changed this release" "Noen andre har endret utgivelsen"


{-| What an open form shows after a save that came second. The fields are those that both have changed.
-}
behind : Locale -> List String -> String
behind l both =
    pick l "Nothing is saved yet. The fields you have not changed show their version. " "Ingenting er lagret ennå. Feltene du ikke har endret, viser deres versjon. "
        ++ (if List.isEmpty both then
                pick l "Check the form and save again." "Se over skjemaet og lagre på nytt."

            else
                pick l "You have both changed: " "Dere har begge endret: "
                    ++ String.join ", " both
                    ++ pick l ". The form has your text, the page behind it has theirs. If you save, yours replaces it." ". Skjemaet har din tekst, siden bak har deres. Hvis du lagrer, erstatter din den."
           )


saved : Locale -> String
saved l =
    pick l "Release saved" "Utgivelsen er lagret"


released : Locale -> String -> String
released l name =
    pick l (name ++ " is released") (name ++ " er utgitt")
