module Copy exposing
    ( accountMenu
    , activityLine
    , allIssues
    , appName
    , apply
    , assignee
    , attemptsFailed
    , backlog
    , backlogHint
    , bulkDone
    , bulkHint
    , bulkNeedsChoice
    , bulkSelectSelected
    , bulkTitle
    , cancel
    , children
    , comfortable
    , comment
    , commentAdded
    , commentMarkdown
    , commentPlaceholder
    , comments
    , compact
    , conflictBody
    , conflictTitle
    , dark
    , demoHint
    , density
    , description
    , dueBeforeStart
    , dueDate
    , edit
    , editIssue
    , editSelected
    , email
    , endDate
    , estimate
    , fieldName
    , filterAll
    , filterMine
    , filterOpen
    , firstStatus
    , forbiddenEdit
    , goal
    , history
    , issueSection
    , issueSectionHint
    , issueType
    , keepAsIs
    , key
    , labelsHint
    , labelsLabel
    , language
    , light
    , loading
    , name
    , newIssue
    , newIssueShort
    , noActivity
    , noChildren
    , noComments
    , noIssues
    , noParent
    , noSprint
    , notFound
    , notFoundHint
    , openIssues
    , parent
    , password
    , pick
    , planning
    , planningHint
    , priority
    , priorityAll
    , priorityName
    , project
    , projectAll
    , projects
    , reloadCurrent
    , reporter
    , retry
    , save
    , saveComment
    , scope
    , searchIssues
    , settings
    , settingsHint
    , signIn
    , signInHint
    , signInTitle
    , signOut
    , sprint
    , sprints
    , startDate
    , status
    , statusChanged
    , switchDemoUser
    , system
    , theme
    , title
    , typeAll
    , unassigned
    , updated
    )

{-| All text of the application, in both languages. Domain words that come from the server
(a status name) are shown as sent; fixed vocabularies are translated here.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


appName : String
appName =
    "Tracker"


signIn : Locale -> String
signIn l =
    pick l "Sign in" "Logg inn"


signInTitle : Locale -> String
signInTitle l =
    pick l "Sign in to Tracker" "Logg inn i Tracker"


signInHint : Locale -> String
signInHint l =
    pick l "Projects and issues for the whole company." "Prosjekter og saker for hele selskapet."


demoHint : Locale -> String
demoHint l =
    pick l "Demo data. Pick a person, then enter the password from the README (tracker-<role>-<n>)." "Demodata. Velg en person og skriv passordet fra README (tracker-<rolle>-<n>)."


attemptsFailed : Locale -> String
attemptsFailed l =
    pick l "The email or password is not right." "E-posten eller passordet stemmer ikke."


accountMenu : Locale -> String
accountMenu l =
    pick l "Account menu" "Kontomeny"


switchDemoUser : Locale -> String
switchDemoUser l =
    pick l "Switch demo user" "Bytt demobruker"


signOut : Locale -> String
signOut l =
    pick l "Sign out" "Logg ut"


email : Locale -> String
email l =
    pick l "Email" "E-post"


password : Locale -> String
password l =
    pick l "Password" "Passord"


allIssues : Locale -> String
allIssues l =
    pick l "All issues" "Alle saker"


backlog : Locale -> String
backlog l =
    pick l "Backlog" "Backlog"


backlogHint : Locale -> String
backlogHint l =
    pick l "All issues of the workspace. Sort, search and filter on the server." "Alle saker i arbeidsområdet. Sortering, søk og filtre skjer på serveren."


searchIssues : Locale -> String
searchIssues l =
    pick l "Search title or key" "Søk i tittel eller nøkkel"


noIssues : Locale -> String
noIssues l =
    pick l "No issues match" "Ingen saker passer"


settings : Locale -> String
settings l =
    pick l "Settings" "Innstillinger"


settingsHint : Locale -> String
settingsHint l =
    pick l "Language, appearance and density. Saved on your account." "Språk, utseende og tetthet. Lagres på kontoen din."


language : Locale -> String
language l =
    pick l "Language" "Språk"


theme : Locale -> String
theme l =
    pick l "Appearance" "Utseende"


light : Locale -> String
light l =
    pick l "Light" "Lyst"


dark : Locale -> String
dark l =
    pick l "Dark" "Mørkt"


system : Locale -> String
system l =
    pick l "System" "System"


density : Locale -> String
density l =
    pick l "Density" "Tetthet"


comfortable : Locale -> String
comfortable l =
    pick l "Comfortable" "Romslig"


compact : Locale -> String
compact l =
    pick l "Compact" "Kompakt"


retry : Locale -> String
retry l =
    pick l "Try again" "Prøv igjen"


loading : Locale -> String
loading l =
    pick l "Loading" "Laster"


cancel : Locale -> String
cancel l =
    pick l "Cancel" "Avbryt"


notFound : Locale -> String
notFound l =
    pick l "This page does not exist" "Siden finnes ikke"


notFoundHint : Locale -> String
notFoundHint l =
    pick l "Check the address or go back to the backlog." "Sjekk adressen eller gå tilbake til backlog."


filterAll : Locale -> String
filterAll l =
    pick l "All" "Alle"


filterOpen : Locale -> String
filterOpen l =
    pick l "Open" "Åpne"


filterMine : Locale -> String
filterMine l =
    pick l "Assigned to me" "Tildelt meg"


openIssues : Locale -> String
openIssues l =
    pick l "Show" "Vis"


scope : Locale -> String
scope =
    openIssues


project : Locale -> String
project l =
    pick l "Project" "Prosjekt"


projectAll : Locale -> String
projectAll l =
    pick l "All projects" "Alle prosjekter"


typeAll : Locale -> String
typeAll l =
    pick l "Any type" "Alle typer"


priorityAll : Locale -> String
priorityAll l =
    pick l "Any priority" "Alle prioriteter"


key : Locale -> String
key l =
    pick l "Key" "Nøkkel"


title : Locale -> String
title l =
    pick l "Title" "Tittel"


status : Locale -> String
status l =
    pick l "Status" "Status"


priority : Locale -> String
priority l =
    pick l "Priority" "Prioritet"


estimate : Locale -> String
estimate l =
    pick l "Points" "Poeng"


assignee : Locale -> String
assignee l =
    pick l "Assignee" "Ansvarlig"


reporter : Locale -> String
reporter l =
    pick l "Reporter" "Meldt av"


sprint : Locale -> String
sprint l =
    pick l "Sprint" "Sprint"


parent : Locale -> String
parent l =
    pick l "Epic" "Epic"


updated : Locale -> String
updated l =
    pick l "Updated" "Oppdatert"


dueDate : Locale -> String
dueDate l =
    pick l "Due" "Frist"


description : Locale -> String
description l =
    pick l "Description" "Beskrivelse"


labelsLabel : Locale -> String
labelsLabel l =
    pick l "Labels" "Etiketter"


unassigned : Locale -> String
unassigned l =
    pick l "Unassigned" "Ikke tildelt"


children : Locale -> String
children l =
    pick l "Issues in this epic" "Saker i denne epicen"


noChildren : Locale -> String
noChildren l =
    pick l "This epic has no issues yet." "Denne epicen har ingen saker ennå."


comments : Locale -> String
comments l =
    pick l "Comments" "Kommentarer"


comment : Locale -> String
comment l =
    pick l "Comment" "Kommentar"


noComments : Locale -> String
noComments l =
    pick l "No comments yet." "Ingen kommentarer ennå."


commentPlaceholder : Locale -> String
commentPlaceholder l =
    pick l "Write a comment. Ctrl+Enter sends." "Skriv en kommentar. Ctrl+Enter sender."


saveComment : Locale -> String
saveComment l =
    pick l "Add comment" "Legg til kommentar"


commentAdded : Locale -> String
commentAdded l =
    pick l "Comment added" "Kommentar lagt til"


history : Locale -> String
history l =
    pick l "History" "Historikk"


statusChanged : Locale -> String
statusChanged l =
    pick l "Status changed" "Status endret"


{-| The word for an issue type from the server (epic, story, task, bug).
-}
issueType : Locale -> String -> String
issueType l kind =
    case kind of
        "epic" ->
            pick l "Epic" "Epic"

        "story" ->
            pick l "Story" "Historie"

        "task" ->
            pick l "Task" "Oppgave"

        "bug" ->
            pick l "Bug" "Feil"

        other ->
            other


{-| The word for a priority from the server (low, medium, high, urgent).
-}
priorityName : Locale -> String -> String
priorityName l p =
    case p of
        "low" ->
            pick l "Low" "Lav"

        "medium" ->
            pick l "Medium" "Middels"

        "high" ->
            pick l "High" "Høy"

        "urgent" ->
            pick l "Urgent" "Haster"

        other ->
            other


{-| The label of a changed field in the history.
-}
fieldName : Locale -> String -> String
fieldName l field =
    case field of
        "status" ->
            status l

        "priority" ->
            priority l

        "assignee" ->
            assignee l

        "sprint" ->
            sprint l

        "release" ->
            pick l "Release" "Utgivelse"

        "estimate" ->
            estimate l

        "title" ->
            title l

        "type" ->
            pick l "Type" "Type"

        "description" ->
            description l

        "parent" ->
            parent l

        "labels" ->
            labelsLabel l

        "dueDate" ->
            dueDate l

        "startDate" ->
            pick l "Start" "Start"

        other ->
            other


{-| One line of the history: who did what.
-}
activityLine : Locale -> { actor : String, kind : String, field : String, old : String, new : String } -> String
activityLine l a =
    case a.kind of
        "created" ->
            a.actor ++ pick l " created the issue" " opprettet saken"

        "commented" ->
            a.actor ++ pick l " commented" " kommenterte"

        _ ->
            if a.field == "description" then
                a.actor ++ pick l " edited the description" " endret beskrivelsen"

            else
                a.actor
                    ++ pick l " changed " " endret "
                    ++ String.toLower (fieldName l a.field)
                    ++ pick l " from " " fra "
                    ++ show l a.field a.old
                    ++ pick l " to " " til "
                    ++ show l a.field a.new


show : Locale -> String -> String -> String
show l field value =
    if value == "" then
        pick l "none" "ingen"

    else if field == "priority" then
        priorityName l value

    else if field == "type" then
        issueType l value

    else
        value



-- SLICE 3: forms, projects, sprints, bulk edit


save : Locale -> String
save l =
    pick l "Save" "Lagre"


edit : Locale -> String
edit l =
    pick l "Edit" "Rediger"


name : Locale -> String
name l =
    pick l "Name" "Navn"


goal : Locale -> String
goal l =
    pick l "Goal" "Mål"


newIssue : Locale -> String
newIssue l =
    pick l "New issue" "Ny sak"


editIssue : Locale -> String
editIssue l =
    pick l "Edit" "Rediger"


issueSection : Locale -> String
issueSection l =
    pick l "Issue" "Sak"


issueSectionHint : Locale -> String
issueSectionHint l =
    pick l "What is to be done. The description is Markdown." "Hva som skal gjøres. Beskrivelsen er Markdown."


planning : Locale -> String
planning l =
    pick l "Planning" "Planlegging"


planningHint : Locale -> String
planningHint l =
    pick l "Status, owner, sprint and dates." "Status, ansvarlig, sprint og datoer."


firstStatus : Locale -> String
firstStatus l =
    pick l "First status of the project" "Første status i prosjektet"


noSprint : Locale -> String
noSprint l =
    pick l "Backlog (no sprint)" "Backlog (ingen sprint)"


noParent : Locale -> String
noParent l =
    pick l "No parent epic" "Ingen overordnet epic"


startDate : Locale -> String
startDate l =
    pick l "Start date" "Startdato"


endDate : Locale -> String
endDate l =
    pick l "End date" "Sluttdato"


dueBeforeStart : Locale -> String
dueBeforeStart l =
    pick l "The due date is before the start date." "Fristen er før startdatoen."


labelsHint : Locale -> String
labelsHint l =
    pick l "Press Enter after each label. Labels must exist in the project." "Trykk Enter etter hver etikett. Etikettene må finnes i prosjektet."


conflictTitle : Locale -> String
conflictTitle l =
    pick l "Someone else changed this issue" "Noen andre har endret saken"


conflictBody : Locale -> String
conflictBody l =
    pick l "Your changes were not saved. Load the current version and apply your changes again." "Endringene dine er ikke lagret. Last inn nåværende versjon og gjør endringene på nytt."


reloadCurrent : Locale -> String
reloadCurrent l =
    pick l "Load current version" "Last inn nåværende versjon"


projects : Locale -> String
projects l =
    pick l "Projects" "Prosjekter"


sprints : Locale -> String
sprints l =
    pick l "Sprints" "Sprinter"


newIssueShort : Locale -> String
newIssueShort l =
    pick l "New issue" "Ny sak"


editSelected : Locale -> String
editSelected l =
    pick l "Edit selected" "Rediger valgte"


bulkTitle : Locale -> Int -> String
bulkTitle l count =
    pick l ("Edit " ++ String.fromInt count ++ " issues") ("Rediger " ++ String.fromInt count ++ " saker")


bulkHint : Locale -> String
bulkHint l =
    pick l "Only the fields you choose change. If one issue breaks a rule, nothing changes." "Bare feltene du velger endres. Hvis én sak bryter en regel, endres ingenting."


keepAsIs : Locale -> String
keepAsIs l =
    pick l "Keep as is" "La stå"


apply : Locale -> String
apply l =
    pick l "Apply" "Bruk"


bulkDone : Locale -> Int -> String
bulkDone l count =
    pick l (String.fromInt count ++ " issues updated.") (String.fromInt count ++ " saker oppdatert.")


bulkNeedsChoice : Locale -> String
bulkNeedsChoice l =
    pick l "Choose at least one field to change." "Velg minst ett felt som skal endres."


bulkSelectSelected : Locale -> String
bulkSelectSelected l =
    pick l "Select issues with the checkboxes to edit them together." "Velg saker med avkrysningsboksene for å redigere dem sammen."


commentMarkdown : Locale -> String
commentMarkdown l =
    pick l "Markdown is supported. Ctrl+Enter sends." "Markdown støttes. Ctrl+Enter sender."


noActivity : Locale -> String
noActivity l =
    pick l "No history yet." "Ingen historikk ennå."


forbiddenEdit : Locale -> String
forbiddenEdit l =
    pick l "Your role can read this but not change it." "Rollen din kan lese dette, men ikke endre det."
