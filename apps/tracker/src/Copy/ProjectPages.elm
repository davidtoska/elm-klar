module Copy.ProjectPages exposing
    ( activity
    , add
    , addMember
    , archive
    , archiveHint
    , archiveMessage
    , archiveTitle
    , archived
    , archivedBanner
    , archivedDone
    , atRisk
    , atRiskWhy
    , blue
    , choosePerson
    , color
    , conflictTitle
    , deactivated
    , delete
    , deleteLabel
    , deleteLabelMessage
    , doneIssues
    , doneShare
    , flowTitle
    , general
    , generalHint
    , gray
    , green
    , health
    , labels
    , labelsSaved
    , leadStays
    , members
    , membersSaved
    , noAccess
    , noAccessHint
    , offTrack
    , offTrackWhy
    , onIssues
    , onTrack
    , openIssues
    , openPoints
    , orange
    , overdue
    , overview
    , people
    , projectTabs
    , projects
    , purple
    , red
    , remove
    , removeMember
    , rename
    , renameLabel
    , resolverLabel
    , saved
    , searchProjects
    , unarchive
    , unarchivedDone
    , unassignAndRemove
    , unassignMessage
    , unassigned
    , visibility
    , visibilityPrivate
    , visibilityWorkspace
    )

{-| The texts of the project overview and settings pages (S21), both languages.
-}

import Copy
import Copy.Count as Count
import Klar.Locale exposing (Locale)


conflictTitle : Locale -> String
conflictTitle l =
    Copy.pick l "Someone else changed this project" "Noen andre har endret prosjektet"


resolverLabel : Locale -> String
resolverLabel l =
    Copy.pick l "Resolve the changes to this project" "Løs endringene i dette prosjektet"


archived : Locale -> String
archived l =
    Copy.pick l "Archived" "Arkivert"


overview : Locale -> String
overview l =
    Copy.pick l "Overview" "Oversikt"


general : Locale -> String
general l =
    Copy.pick l "General" "Generelt"


members : Locale -> String
members l =
    Copy.pick l "Members" "Medlemmer"


labels : Locale -> String
labels l =
    Copy.pick l "Labels" "Etiketter"


projects : Locale -> String
projects l =
    Copy.pick l "Projects" "Prosjekter"


projectTabs : Locale -> String
projectTabs l =
    Copy.pick l "Project pages" "Prosjektsider"


archivedBanner : Locale -> String
archivedBanner l =
    Copy.pick l "This project is archived. Nothing in it can change until it is unarchived." "Dette prosjektet er arkivert. Ingenting i det kan endres før det er tatt ut av arkivet."


offTrack : Locale -> String
offTrack l =
    Copy.pick l "Off track" "Av kurs"


atRisk : Locale -> String
atRisk l =
    Copy.pick l "At risk" "I fare"


onTrack : Locale -> String
onTrack l =
    Copy.pick l "On track" "På sporet"


openIssues : Locale -> String
openIssues l =
    Copy.pick l "Open issues" "Åpne saker"


doneIssues : Locale -> String
doneIssues l =
    Copy.pick l "Done" "Ferdige"


overdue : Locale -> String
overdue l =
    Copy.pick l "Overdue" "Forfalt"


unassigned : Locale -> String
unassigned l =
    Copy.pick l "Unassigned" "Uten ansvarlig"


openPoints : Locale -> String
openPoints l =
    Copy.pick l "Open points" "Åpne poeng"


flowTitle : Locale -> String
flowTitle l =
    Copy.pick l "Created and closed, last 30 days" "Opprettet og lukket, siste 30 dager"


offTrackWhy : Locale -> String
offTrackWhy l =
    Copy.pick l "Off track: the sprint is well behind its ideal line with few working days left, or an epic is overdue." "Av kurs: sprinten ligger langt bak idéllinjen med få arbeidsdager igjen, eller en epic har passert fristen."


atRiskWhy : Locale -> String
atRiskWhy l =
    Copy.pick l "At risk: the active sprint has more points left than the ideal line allows, or an epic is projected to finish after its due date." "I fare: den aktive sprinten har flere poeng igjen enn idéllinjen tillater, eller en epic er ventet ferdig etter fristen."


deactivated : Locale -> String
deactivated l =
    Copy.pick l "Deactivated" "Deaktivert"


activity : Locale -> String
activity l =
    Copy.pick l "Latest activity" "Siste aktivitet"


saved : Locale -> String
saved l =
    Copy.pick l "Project saved." "Prosjektet er lagret."


archivedDone : Locale -> String
archivedDone l =
    Copy.pick l "Project archived." "Prosjektet er arkivert."


unarchivedDone : Locale -> String
unarchivedDone l =
    Copy.pick l "Project unarchived." "Prosjektet er tatt ut av arkivet."


membersSaved : Locale -> String
membersSaved l =
    Copy.pick l "Members saved." "Medlemmene er lagret."


labelsSaved : Locale -> String
labelsSaved l =
    Copy.pick l "Labels saved." "Etikettene er lagret."


archiveMessage : Locale -> String
archiveMessage l =
    Copy.pick l "The project and everything in it become read only. Type its key to confirm." "Prosjektet og alt i det blir skrivebeskyttet. Skriv nøkkelen for å bekrefte."


archive : Locale -> String
archive l =
    Copy.pick l "Archive project" "Arkiver prosjekt"


unassignMessage : Locale -> String
unassignMessage l =
    Copy.pick l "This person has open issues in the project. Remove them and clear the assignee on those issues?" "Denne personen har åpne saker i prosjektet. Fjerne personen og fjerne ansvarlig på de sakene?"


unassignAndRemove : Locale -> String
unassignAndRemove l =
    Copy.pick l "Unassign and remove" "Fjern ansvarlig og fjern person"


removeMember : Locale -> String
removeMember l =
    Copy.pick l "Remove member" "Fjern medlem"


deleteLabel : Locale -> String
deleteLabel l =
    Copy.pick l "Delete label" "Slett etikett"


noAccess : Locale -> String
noAccess l =
    Copy.pick l "No access" "Ingen tilgang"


noAccessHint : Locale -> String
noAccessHint l =
    Copy.pick l "Only the lead of a project and the administrators may change its settings." "Bare lederen av et prosjekt og administratorene kan endre innstillingene."


generalHint : Locale -> String
generalHint l =
    Copy.pick l "The name, who may see the project and who leads it." "Navnet, hvem som ser prosjektet og hvem som leder det."


visibility : Locale -> String
visibility l =
    Copy.pick l "Visibility" "Synlighet"


visibilityWorkspace : Locale -> String
visibilityWorkspace l =
    Copy.pick l "Everyone in the workspace" "Alle i arbeidsområdet"


visibilityPrivate : Locale -> String
visibilityPrivate l =
    Copy.pick l "Members only" "Bare medlemmer"


archiveTitle : Locale -> String
archiveTitle l =
    Copy.pick l "Archive" "Arkiv"


archiveHint : Locale -> String
archiveHint l =
    Copy.pick l "An archived project stays readable and keeps its history. Unarchiving opens it again." "Et arkivert prosjekt kan leses og beholder historikken. Å ta det ut av arkivet åpner det igjen."


unarchive : Locale -> String
unarchive l =
    Copy.pick l "Unarchive project" "Ta ut av arkivet"


addMember : Locale -> String
addMember l =
    Copy.pick l "Add a person" "Legg til en person"


choosePerson : Locale -> String
choosePerson l =
    Copy.pick l "Choose a person" "Velg en person"


add : Locale -> String
add l =
    Copy.pick l "Add" "Legg til"


leadStays : Locale -> String
leadStays l =
    Copy.pick l "The lead cannot be removed. Choose another lead first." "Lederen kan ikke fjernes. Velg en annen leder først."


remove : Locale -> String
remove l =
    Copy.pick l "Remove" "Fjern"


blue : Locale -> String
blue l =
    Copy.pick l "Blue" "Blå"


green : Locale -> String
green l =
    Copy.pick l "Green" "Grønn"


red : Locale -> String
red l =
    Copy.pick l "Red" "Rød"


orange : Locale -> String
orange l =
    Copy.pick l "Orange" "Oransje"


purple : Locale -> String
purple l =
    Copy.pick l "Purple" "Lilla"


gray : Locale -> String
gray l =
    Copy.pick l "Gray" "Grå"


color : Locale -> String
color l =
    Copy.pick l "Colour" "Farge"


renameLabel : Locale -> String
renameLabel l =
    Copy.pick l "New name" "Nytt navn"


rename : Locale -> String
rename l =
    Copy.pick l "Rename" "Gi nytt navn"


delete : Locale -> String
delete l =
    Copy.pick l "Delete" "Slett"


searchProjects : Locale -> String
searchProjects l =
    Copy.pick l "Search projects" "Søk i prosjekter"


health : Locale -> String
health l =
    Copy.pick l "Health" "Helse"


people : Locale -> String
people l =
    Copy.pick l "People" "Personer"


doneShare : Locale -> String
doneShare l =
    Copy.pick l "Share of issues done" "Andel saker ferdige"


onIssues : Locale -> Int -> String
onIssues l n =
    Count.issues l n


deleteLabelMessage : Locale -> Int -> String
deleteLabelMessage l n =
    if n == 0 then
        Copy.pick l "Delete this label?" "Slette denne etiketten?"

    else
        Copy.pick l "The label is on " "Etiketten er på " ++ Count.issues l n ++ Copy.pick l ". Deleting it takes it off." ". Sletting tar den bort."
