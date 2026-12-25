module Copy.Work exposing
    ( Need(..)
    , aboutFlow
    , aboutRoles
    , aboutTitle
    , actions
    , addComment
    , approvals
    , assignTask
    , assignTitle
    , assignedTo
    , assignee
    , auditor
    , awaiting
    , checklist
    , checklistStart
    , clearProject
    , closeTask
    , comment
    , completed
    , create
    , department
    , description
    , destination
    , directory
    , due
    , dueDate
    , editRole
    , email
    , employee
    , employees
    , eventElsewhere
    , eventGone
    , findPerson
    , id
    , independentAdmin
    , independentManager
    , latest
    , latestHelp
    , leadership
    , leftList
    , mine
    , myInvitations
    , myOpen
    , needed
    , newProject
    , nextPage
    , notSubmitted
    , openCalendar
    , openProject
    , openTask
    , operations
    , orgRole
    , overview
    , pageOf
    , pageTitle
    , previousPage
    , priority
    , priorityName
    , project
    , projectHint
    , projectLine
    , projects
    , readOnlyRole
    , reassign
    , refresh
    , rejectedBy
    , reopen
    , request
    , reviewHelp
    , role
    , roleAndDepartment
    , roleName
    , saveEmployee
    , saved
    , schedule
    , scheduled
    , search
    , searchLabel
    , searchPeople
    , searchPeopleLabel
    , sections
    , signedInAs
    , size
    , start
    , status
    , statusLabel
    , statusName
    , subtitle
    , tableLabel
    , task
    , taskLine
    , taskTitle
    , tasks
    , trail
    , twoDecisions
    , viewCalendar
    , workItems
    )

{-| The texts of the company workspace, in English and Norwegian. The English ones are read by the
frozen browser files, letter for letter.
-}

import Copy.People
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    if l == Locale.nb then
        nb

    else
        en


id : Locale -> String
id =
    t "ID" "ID"


{-| "Signed in as ada@example.com · admin"
-}
signedInAs : Locale -> String -> String -> String
signedInAs l address key =
    t "Signed in as " "Logget inn som " l ++ address ++ " · " ++ roleName l key


size : Locale -> { employees : Int, tasks : Int, projects : Int } -> String
size l n =
    Format.int l n.employees
        ++ t " employees · " " ansatte · " l
        ++ Format.int l n.tasks
        ++ t " work items · " " oppgaver · " l
        ++ Format.int l n.projects
        ++ t " projects. Search across the company or open a project to focus on its work." " prosjekter. Søk i hele bedriften, eller åpne et prosjekt for å se arbeidet i det." l


clearProject : Locale -> String -> String
clearProject l project_ =
    t "Clear project: " "Vis alle, ikke bare " l ++ project_


pageOf : Locale -> Int -> Int -> String
pageOf l page total =
    t "Page " "Side " l ++ Format.int l page ++ " · " ++ Format.int l total ++ t " results · 25 per page" " treff · 25 per side" l


taskLine : Locale -> String -> String -> String -> String
taskLine l key project_ date =
    key ++ " · " ++ project_ ++ t " · due " " · frist " l ++ date


assignedTo : Locale -> String -> String
assignedTo l address =
    t "Assigned to " "Tildelt " l ++ address


roleAndDepartment : Locale -> String -> String
roleAndDepartment l name =
    t "Role and department · " "Rolle og avdeling · " l ++ name


projectLine : Locale -> Int -> Int -> String
projectLine l done review =
    Format.int l done ++ t " completed · " " fullført · " l ++ Format.int l review ++ t " in review" " til godkjenning" l


{-| A role of the server, by its key.
-}
roleName : Locale -> String -> String
roleName =
    Copy.People.roleName


statusName : Locale -> String -> String
statusName l key =
    case key of
        "" ->
            t "All" "Alle" l

        "todo" ->
            t "To do" "Å gjøre" l

        "in-progress" ->
            t "In progress" "Pågår" l

        "review" ->
            t "In review" "Til godkjenning" l

        "done" ->
            t "Done" "Ferdig" l

        "rejected" ->
            t "Rejected" "Avvist" l

        _ ->
            key


priorityName : Locale -> String -> String
priorityName l key =
    case key of
        "normal" ->
            t "Normal" "Normal" l

        "high" ->
            t "High" "Høy" l

        "urgent" ->
            t "Urgent" "Haster" l

        _ ->
            key


pageTitle : Locale -> String
pageTitle =
    t "Northstar · Company workspace" "Northstar · Bedriftsområde"


subtitle : Locale -> String
subtitle =
    t "People, projects and work — connected to your calendars." "Personer, prosjekter og arbeid, knyttet til kalenderne dine."


assignTask : Locale -> String
assignTask =
    t "Assign task" "Tildel oppgave"


refresh : Locale -> String
refresh =
    t "Refresh data" "Oppdater data"


openCalendar : Locale -> String
openCalendar =
    t "Open calendar" "Åpne kalenderen"


myInvitations : Locale -> String
myInvitations =
    t "My invitations" "Invitasjonene mine"


sections : Locale -> String
sections =
    t "Company workspace sections" "Deler av bedriftsområdet"


overview : Locale -> String
overview =
    t "Overview" "Oversikt"


tasks : Locale -> String
tasks =
    t "Tasks" "Oppgaver"


approvals : Locale -> String
approvals =
    t "Approvals" "Godkjenninger"


employees : Locale -> String
employees =
    t "Employees" "Ansatte"


projects : Locale -> String
projects =
    t "Projects" "Prosjekter"


trail : Locale -> String
trail =
    t "Audit trail" "Endringslogg"


workItems : Locale -> String
workItems =
    t "Work items" "Oppgaver totalt"


awaiting : Locale -> String
awaiting =
    t "Awaiting approval" "Venter på godkjenning"


completed : Locale -> String
completed =
    t "Completed" "Fullført"


myOpen : Locale -> String
myOpen =
    t "My open tasks" "Mine åpne oppgaver"


aboutTitle : Locale -> String
aboutTitle =
    t "A working company, at demonstration scale" "En bedrift i arbeid, i demostørrelse"


aboutFlow : Locale -> String
aboutFlow =
    t "Managers assign work and schedule deadline events with invitations. Assignees complete checklists and request approval. An independent manager approves operations, then an administrator approves leadership. Rejection includes a reason and can be reopened." "Ledere tildeler arbeid og legger frister i kalenderen med invitasjon. Den som har oppgaven, fullfører sjekklisten og ber om godkjenning. En uavhengig leder godkjenner driften, deretter godkjenner en administrator for ledelsen. En avvisning har en grunn, og oppgaven kan åpnes igjen."


aboutRoles : Locale -> String
aboutRoles =
    t "Organization roles and calendar sharing are independent. An administrator still needs write access to a calendar to schedule into it. The audit trail records successful changes." "Roller i organisasjonen og deling av kalendere er uavhengige av hverandre. Også en administrator trenger skrivetilgang til en kalender for å legge noe i den. Endringsloggen viser endringene som er gjort."


readOnlyRole : Locale -> String
readOnlyRole =
    t "Your role can inspect work; assignees can update their own work. Managers create and assign tasks." "Rollen din kan se arbeid, og den som har en oppgave, kan oppdatere den. Ledere oppretter og tildeler oppgaver."


assignTitle : Locale -> String
assignTitle =
    t "Assign a work item" "Tildel en oppgave"


taskTitle : Locale -> String
taskTitle =
    t "Task title" "Oppgavens tittel"


project : Locale -> String
project =
    t "Project" "Prosjekt"


dueDate : Locale -> String
dueDate =
    t "Due date" "Frist"


description : Locale -> String
description =
    t "Description" "Beskrivelse"


checklist : Locale -> String
checklist =
    t "Checklist — one item per line" "Sjekkliste, ett punkt per linje"


priority : Locale -> String
priority =
    t "Priority" "Prioritet"


create : Locale -> String
create =
    t "Create task" "Opprett oppgave"


assignee : Locale -> String
assignee =
    t "Assignee" "Ansvarlig"


findPerson : Locale -> String
findPerson =
    t "Search employees by name or email" "Søk etter ansatte med navn eller e-post"


searchLabel : Locale -> String
searchLabel =
    t "Search task title or ID" "Søk i tittel eller ID"


search : Locale -> String
search =
    t "Search tasks" "Søk i oppgaver"


mine : Locale -> String
mine =
    t "Assigned to me" "Tildelt meg"


reviewHelp : Locale -> String
reviewHelp =
    t "Review queue: operations first, leadership second. You cannot approve your own work." "Til godkjenning: først drift, så ledelse. Du kan ikke godkjenne ditt eget arbeid."


statusLabel : Locale -> String
statusLabel =
    t "Task status" "Oppgavens status"


tableLabel : Locale -> String
tableLabel =
    t "Company work items" "Oppgaver i bedriften"


task : Locale -> String
task =
    t "Task" "Oppgave"


due : Locale -> String
due =
    t "Due" "Frist"


status : Locale -> String
status =
    t "Status" "Status"


actions : Locale -> String
actions =
    t "Actions" "Handlinger"


openTask : Locale -> String
openTask =
    t "Open task" "Åpne oppgave"


closeTask : Locale -> String
closeTask =
    t "Close details" "Lukk detaljer"


previousPage : Locale -> String
previousPage =
    t "Previous page" "Forrige side"


nextPage : Locale -> String
nextPage =
    t "Next page" "Neste side"


operations : Locale -> String
operations =
    t "Operations manager" "Driftsleder"


leadership : Locale -> String
leadership =
    t "Leadership" "Ledelsen"


start : Locale -> String
start =
    t "Start work" "Start arbeidet"


request : Locale -> String
request =
    t "Request approval" "Be om godkjenning"


reopen : Locale -> String
reopen =
    t "Reopen for changes" "Åpne igjen for endringer"


independentManager : Locale -> String
independentManager =
    t "Independent manager" "Uavhengig leder"


independentAdmin : Locale -> String
independentAdmin =
    t "Independent administrator" "Uavhengig administrator"


{-| What a write of the workspace misses.
-}
type Need
    = Title
    | Project
    | Assignee
    | Due
    | Checklist
    | Reason
    | CommentText


needed : Locale -> Need -> String
needed l need =
    case need of
        Title ->
            t "Give the task a title." "Gi oppgaven en tittel." l

        Project ->
            t "Say which project the task belongs to." "Skriv hvilket prosjekt oppgaven hører til." l

        Assignee ->
            t "Choose who is to do the task." "Velg hvem som skal utføre oppgaven." l

        Due ->
            t "Choose a due date." "Velg en frist." l

        Checklist ->
            t "Write at least one item, and at most 50." "Skriv minst ett punkt, og høyst 50." l

        Reason ->
            t "Write why you reject the task." "Skriv hvorfor du avviser oppgaven." l

        CommentText ->
            t "Write a comment first." "Skriv en kommentar først." l


projectHint : Locale -> String
projectHint =
    t "Choose a project, or write the name of a new one." "Velg et prosjekt, eller skriv navnet på et nytt."


newProject : Locale -> String -> String
newProject l name =
    t "There is no such project yet. A new one is made: " "Prosjektet finnes ikke ennå. Et nytt blir laget: " l ++ name


notSubmitted : Locale -> String
notSubmitted =
    t "Not sent for approval yet." "Ikke sendt til godkjenning ennå."


{-| Above the reason that a reopened task was rejected for.
-}
rejectedBy : Locale -> String -> String -> String
rejectedBy l who time =
    t "Rejected by " "Avvist av " l ++ who ++ ", " ++ time


twoDecisions : Locale -> String
twoDecisions =
    t "Two independent decisions are required. A rejection reason uses the comment field below." "To uavhengige avgjørelser kreves. Grunnen til en avvisning skrives i kommentarfeltet under."


auditor : Locale -> String
auditor =
    t "Auditor: read-only access" "Revisor: bare lesetilgang"


comment : Locale -> String
comment =
    t "Comment / rejection reason" "Kommentar eller grunn til avvisning"


addComment : Locale -> String
addComment =
    t "Add comment" "Legg til kommentar"


scheduled : Locale -> String
scheduled =
    t "Deadline scheduled; assignee invited" "Fristen er i kalenderen, og den ansvarlige er invitert"


eventElsewhere : Locale -> String
eventElsewhere =
    t "The event is in a calendar you do not have access to." "Hendelsen ligger i en kalender du ikke har tilgang til."


eventGone : Locale -> String
eventGone =
    t "The event with the deadline was removed from the calendar." "Hendelsen med fristen er fjernet fra kalenderen."


viewCalendar : Locale -> String
viewCalendar =
    t "View calendar" "Se kalenderen"


destination : Locale -> String
destination =
    t "Destination calendar" "Kalender for fristen"


schedule : Locale -> String
schedule =
    t "Schedule deadline & invite assignee" "Legg fristen i kalenderen og inviter den ansvarlige"


reassign : Locale -> String
reassign =
    t "Reassign task" "Gi oppgaven videre"


searchPeopleLabel : Locale -> String
searchPeopleLabel =
    t "Search employees, email or department" "Søk på ansatt, e-post eller avdeling"


searchPeople : Locale -> String
searchPeople =
    t "Search employees" "Søk i ansatte"


directory : Locale -> String
directory =
    t "Employee directory" "Ansattkatalog"


employee : Locale -> String
employee =
    t "Employee" "Ansatt"


email : Locale -> String
email =
    t "Email" "E-post"


department : Locale -> String
department =
    t "Department" "Avdeling"


role : Locale -> String
role =
    t "Role" "Rolle"


editRole : Locale -> String
editRole =
    t "Edit role" "Endre rolle"


orgRole : Locale -> String
orgRole =
    t "Organization role" "Rolle i organisasjonen"


saveEmployee : Locale -> String
saveEmployee =
    t "Save employee" "Lagre ansatt"


openProject : Locale -> String
openProject =
    t "Open project work" "Åpne arbeidet i prosjektet"


latest : Locale -> String
latest =
    t "Latest 50 changes" "De 50 siste endringene"


latestHelp : Locale -> String
latestHelp =
    t "Recorded in the same transaction as the change." "Lagret i samme transaksjon som endringen."


checklistStart : Locale -> String
checklistStart =
    t "Prepare deliverable\nVerify with the team" "Forbered leveransen\nKontroller med teamet"


leftList : Locale -> String -> String
leftList l now =
    t ("This task has left the list above, where the filters no longer match it. Its status is now: " ++ now ++ ".")
        ("Oppgaven er ute av listen over, for filtrene passer ikke lenger. Statusen er nå: " ++ now ++ ".")
        l


saved : Locale -> String
saved =
    t "Saved. Refreshing server data." "Lagret. Henter data på nytt."
