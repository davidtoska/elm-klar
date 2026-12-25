module Copy.IssueForm exposing
    ( addAnother
    , applyMerged
    , conflictBody
    , conflictLabel
    , conflictTitle
    , created
    , draftBack
    , guestHint
    , myRequests
    , myRequestsHint
    , newRequest
    , noProjects
    , quickCreate
    , quickHint
    , quickOpen
    , reloadForm
    , required
    , resolverLabel
    , saved
    , typeLabel
    )

{-| The texts of the issue form, the conflict view and the quick-create dialog.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


typeLabel : Locale -> String
typeLabel l =
    pick l "Type" "Type"


addAnother : Locale -> String
addAnother l =
    pick l "Create and add another" "Opprett og legg til en til"


created : Locale -> String -> String
created l key =
    pick l ("Created " ++ key) ("Opprettet " ++ key)


saved : Locale -> String -> String
saved l key =
    pick l (key ++ " is saved") (key ++ " er lagret")


draftBack : Locale -> String
draftBack l =
    pick l "Your unsaved draft is back." "Det ulagrede utkastet ditt er tilbake."


conflictTitle : Locale -> String
conflictTitle l =
    pick l "Someone else changed this issue" "Noen andre har endret saken"


conflictBody : Locale -> String
conflictBody l =
    pick l "Nothing of yours is lost. Choose which version of each changed field to keep, then save again." "Ingenting av ditt er tapt. Velg hvilken versjon av hvert endrede felt som skal beholdes, og lagre på nytt."


conflictLabel : Locale -> String
conflictLabel l =
    pick l "Resolve the changes" "Løs endringene"


resolverLabel : Locale -> String
resolverLabel l =
    pick l "Resolve the changes to this issue" "Løs endringene i denne saken"


applyMerged : Locale -> String
applyMerged l =
    pick l "Apply and save" "Bruk og lagre"


reloadForm : Locale -> String
reloadForm l =
    pick l "Discard my changes and load the current version" "Forkast mine endringer og last inn nåværende versjon"


newRequest : Locale -> String
newRequest l =
    pick l "New request" "Ny henvendelse"


guestHint : Locale -> String
guestHint l =
    pick l "Describe what you need. The team reads every request and answers on the issue." "Beskriv hva du trenger. Teamet leser alle henvendelser og svarer på saken."


noProjects : Locale -> String
noProjects l =
    pick l "You are not a member of any project, so there is nowhere to create an issue." "Du er ikke medlem av noe prosjekt, så det er ikke noe sted å opprette en sak."


quickCreate : Locale -> String
quickCreate l =
    pick l "Quick create" "Rask oppretting"


quickHint : Locale -> String
quickHint l =
    pick l "A title is enough. Open the full form for the rest." "En tittel er nok. Åpne hele skjemaet for resten."


quickOpen : Locale -> String
quickOpen l =
    pick l "Open the full form" "Åpne hele skjemaet"


required : Locale -> String
required l =
    pick l "is required" "må fylles ut"


myRequests : Locale -> String
myRequests l =
    pick l "My requests" "Mine henvendelser"


myRequestsHint : Locale -> String
myRequestsHint l =
    pick l "The requests you have sent to the team. Nobody else's are shown." "Henvendelsene du har sendt til teamet. Andres vises ikke."
