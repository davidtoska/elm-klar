module Copy.Frame exposing
    ( assignTo
    , assignWord
    , commandsHelp
    , commentsTab
    , discard
    , discardMessage
    , discardTitle
    , editLabel
    , focusSearch
    , goActivity
    , goAudit
    , goBacklog
    , goBoard
    , goDashboard
    , goIssues
    , goProjects
    , goSprints
    , groupCreate
    , groupGoTo
    , groupHelp
    , groupHistory
    , groupIssue
    , groupSearch
    , helpLabel
    , keepEditing
    , moveTo
    , newIssue
    , noProject
    , openIssue
    , paletteHint
    , paletteLabel
    , palettePlaceholder
    , peopleTab
    , projectsTab
    , recentIssues
    , searchAll
    , searchFailed
    , searchHint
    , searchIssuesTab
    , searchLabel
    , searchNothing
    , searchPlaceholder
    , searchTitle
    , sectionIssues
    , sectionPeople
    , sectionProjects
    , sectionThisIssue
    , statusWord
    , switchProject
    , switchWord
    , thisProject
    , undoLabel
    , watchLabel
    )

{-| The texts of the frame: shortcuts, the command palette and the search screen, both languages.
-}

import Copy exposing (pick)
import Klar.Locale exposing (Locale)


groupGoTo : Locale -> String
groupGoTo l =
    pick l "Go to" "Gå til"


groupCreate : Locale -> String
groupCreate l =
    pick l "Create" "Opprett"


groupHistory : Locale -> String
groupHistory l =
    pick l "History" "Historikk"


discardTitle : Locale -> String
discardTitle l =
    pick l "Discard the changes?" "Forkaste endringene?"


discardMessage : Locale -> String
discardMessage l =
    pick l "What you have typed is not saved." "Det du har skrevet, er ikke lagret."


discard : Locale -> String
discard l =
    pick l "Discard" "Forkast"


keepEditing : Locale -> String
keepEditing l =
    pick l "Keep editing" "Fortsett å redigere"


undoLabel : Locale -> String
undoLabel l =
    pick l "Undo the last change" "Angre siste endring"


groupHelp : Locale -> String
groupHelp l =
    pick l "Help" "Hjelp"


groupSearch : Locale -> String
groupSearch l =
    pick l "Search" "Søk"


groupIssue : Locale -> String
groupIssue l =
    pick l "Issue" "Sak"


goDashboard : Locale -> String
goDashboard l =
    pick l "Go to the dashboard" "Gå til oversikten"


goIssues : Locale -> String
goIssues l =
    pick l "Go to all issues" "Gå til alle saker"


goBacklog : Locale -> String
goBacklog l =
    pick l "Go to the backlog" "Gå til backlog"


goBoard : Locale -> String
goBoard l =
    pick l "Go to the board" "Gå til tavlen"


goSprints : Locale -> String
goSprints l =
    pick l "Go to sprints" "Gå til sprinter"


goProjects : Locale -> String
goProjects l =
    pick l "Go to projects" "Gå til prosjekter"


goActivity : Locale -> String
goActivity l =
    pick l "Go to activity" "Gå til aktivitet"


goAudit : Locale -> String
goAudit l =
    pick l "Go to the audit log" "Gå til revisjonsloggen"


newIssue : Locale -> String
newIssue l =
    pick l "Create an issue" "Opprett en sak"


helpLabel : Locale -> String
helpLabel l =
    pick l "Show the keyboard shortcuts" "Vis hurtigtastene"


paletteLabel : Locale -> String
paletteLabel l =
    pick l "Open the command palette" "Åpne kommandopaletten"


focusSearch : Locale -> String
focusSearch l =
    pick l "Search the list" "Søk i listen"


palettePlaceholder : Locale -> String
palettePlaceholder l =
    pick l "Type a command, a key such as WEB-5, or words from a title" "Skriv en kommando, en nøkkel som WEB-5 eller ord fra en tittel"


paletteHint : Locale -> String
paletteHint l =
    pick l "Command palette" "Kommandopalett"


commandsHelp : Locale -> String
commandsHelp l =
    pick l "Tracker shortcuts" "Hurtigtaster i Tracker"


sectionIssues : Locale -> String
sectionIssues l =
    pick l "Issues" "Saker"


sectionProjects : Locale -> String
sectionProjects l =
    pick l "Projects" "Prosjekter"


sectionPeople : Locale -> String
sectionPeople l =
    pick l "People" "Personer"


sectionThisIssue : Locale -> String -> String
sectionThisIssue l key =
    pick l ("This issue, " ++ key) ("Denne saken, " ++ key)


recentIssues : Locale -> String
recentIssues l =
    pick l "Recent issues" "Nylige saker"


switchProject : Locale -> String -> String
switchProject l name =
    pick l ("Switch project " ++ name) ("Bytt prosjekt " ++ name)


switchWord : Locale -> String
switchWord l =
    pick l "switch project" "bytt prosjekt"


assignWord : Locale -> String
assignWord l =
    pick l "assign" "tildel"


statusWord : Locale -> String
statusWord l =
    pick l "status" "status"


assignTo : Locale -> String -> String
assignTo l name =
    pick l ("Assign to " ++ name) ("Tildel til " ++ name)


moveTo : Locale -> String -> String
moveTo l name =
    pick l ("Move to " ++ name) ("Flytt til " ++ name)


openIssue : Locale -> String
openIssue l =
    pick l "Open an issue" "Åpne en sak"


editLabel : Locale -> String
editLabel l =
    pick l "Edit this issue" "Rediger denne saken"


watchLabel : Locale -> String
watchLabel l =
    pick l "Watch or stop watching" "Følg eller slutt å følge"


searchAll : Locale -> String -> String
searchAll l text =
    pick l ("See all results for \"" ++ text ++ "\"") ("Se alle treff på \"" ++ text ++ "\"")


noProject : Locale -> String
noProject l =
    pick l "You have no project yet. Open the projects to pick one." "Du har ikke noe prosjekt ennå. Åpne prosjektene for å velge ett."


thisProject : Locale -> String -> String
thisProject l name =
    pick l ("Working in " ++ name) ("Jobber i " ++ name)


searchTitle : Locale -> String
searchTitle l =
    pick l "Search" "Søk"


searchHint : Locale -> String
searchHint l =
    pick l "Issues, projects, people and comments you may see. Issues are found by title and description." "Saker, prosjekter, personer og kommentarer du har lov til å se. Saker finnes på tittel og beskrivelse."


searchLabel : Locale -> String
searchLabel l =
    pick l "Search the workspace" "Søk i arbeidsområdet"


searchPlaceholder : Locale -> String
searchPlaceholder l =
    pick l "At least two characters" "Minst to tegn"


searchNothing : Locale -> String
searchNothing l =
    pick l "Nothing matches. Check the spelling or try fewer words." "Ingen treff. Sjekk stavemåten eller prøv færre ord."


searchFailed : Locale -> String
searchFailed l =
    pick l "The search failed." "Søket mislyktes."


commentsTab : Locale -> String
commentsTab l =
    pick l "Comments" "Kommentarer"


searchIssuesTab : Locale -> String
searchIssuesTab l =
    pick l "Issues" "Saker"


projectsTab : Locale -> String
projectsTab l =
    pick l "Projects" "Prosjekter"


peopleTab : Locale -> String
peopleTab l =
    pick l "People" "Personer"
