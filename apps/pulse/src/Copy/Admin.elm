module Copy.Admin exposing
    ( actionColumn
    , actionFilter
    , activeBadge
    , actorFilter
    , addTeam
    , adminGroup
    , auditAria
    , auditLead
    , auditTitle
    , backToUsers
    , changesTitle
    , confirmDeactivate
    , conflictBody
    , dateFilter
    , deactivate
    , deactivateBody
    , deactivated
    , deactivatedToast
    , drawerFacts
    , edit
    , editTitle
    , emailColumn
    , emailLabel
    , entityFilter
    , exportCsv
    , inactiveBadge
    , isLead
    , lastAdminHint
    , lastSignInColumn
    , loadFailed
    , nameLabel
    , navAudit
    , navRoles
    , navTeams
    , navUsers
    , neverSignedIn
    , newTitle
    , newUser
    , noChanges
    , noMembers
    , peopleOf
    , permissionColumn
    , personColumn
    , recordColumn
    , roleColumn
    , roleFilter
    , roleLabel
    , rolesAria
    , rolesLead
    , rolesTitle
    , save
    , saved
    , savedMembers
    , savedUser
    , searchPlaceholder
    , sectionAccess
    , sectionPerson
    , sectionTeams
    , sectionTeamsHint
    , stateFilter
    , summaryColumn
    , teamColumn
    , teamFilter
    , teamLabel
    , teamsAria
    , teamsAvailable
    , teamsChosen
    , teamsLead
    , teamsMembersLabel
    , teamsTitle
    , timeColumn
    , timeZoneLabel
    , titleLabel
    , useTheirs
    , usersAria
    , usersLead
    , usersTitle
    )

{-| The texts of the administration screens (audit, users, teams, roles).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


adminGroup : Locale -> String
adminGroup l =
    pick l "Administration" "Administrasjon"


navAudit : Locale -> String
navAudit l =
    pick l "Audit log" "Revisjonslogg"


navUsers : Locale -> String
navUsers l =
    pick l "Users" "Brukere"


navTeams : Locale -> String
navTeams l =
    pick l "Teams" "Team"


navRoles : Locale -> String
navRoles l =
    pick l "Roles" "Roller"


save : Locale -> String
save l =
    pick l "Save" "Lagre"


saved : Locale -> String
saved l =
    pick l "Saved." "Lagret."


exportCsv : Locale -> String
exportCsv l =
    pick l "Export CSV" "Eksporter CSV"


searchPlaceholder : Locale -> String
searchPlaceholder l =
    pick l "Search" "Søk"


loadFailed : Locale -> String
loadFailed l =
    pick l "Could not load this." "Kunne ikke laste dette."



-- AUDIT


auditTitle : Locale -> String
auditTitle l =
    pick l "Audit log" "Revisjonslogg"


auditLead : Locale -> String
auditLead l =
    pick l "Every change anyone made, newest first. Open a row to see what changed." "Hver endring noen har gjort, nyeste først. Åpne en rad for å se hva som ble endret."


auditAria : Locale -> String
auditAria l =
    pick l "Audit log" "Revisjonslogg"


timeColumn : Locale -> String
timeColumn l =
    pick l "Time" "Tid"


personColumn : Locale -> String
personColumn l =
    pick l "Person" "Person"


actionColumn : Locale -> String
actionColumn l =
    pick l "Action" "Handling"


recordColumn : Locale -> String
recordColumn l =
    pick l "Record" "Post"


summaryColumn : Locale -> String
summaryColumn l =
    pick l "Summary" "Sammendrag"


actorFilter : Locale -> String
actorFilter l =
    pick l "Person" "Person"


actionFilter : Locale -> String
actionFilter l =
    pick l "Action" "Handling"


entityFilter : Locale -> String
entityFilter l =
    pick l "Record type" "Posttype"


dateFilter : Locale -> String
dateFilter l =
    pick l "Date" "Dato"


changesTitle : Locale -> String
changesTitle l =
    pick l "What changed" "Hva som ble endret"


noChanges : Locale -> String
noChanges l =
    pick l "This action recorded no field changes." "Denne handlingen registrerte ingen feltendringer."


drawerFacts : Locale -> { person : String, action : String, record : String } -> String
drawerFacts l v =
    pick l (v.person ++ " did " ++ v.action ++ " on " ++ v.record ++ ".") (v.person ++ " utførte " ++ v.action ++ " på " ++ v.record ++ ".")



-- USERS


usersTitle : Locale -> String
usersTitle l =
    pick l "Users" "Brukere"


usersLead : Locale -> String
usersLead l =
    pick l "Everyone who can sign in, with their role and teams." "Alle som kan logge inn, med rolle og team."


usersAria : Locale -> String
usersAria l =
    pick l "Users" "Brukere"


newUser : Locale -> String
newUser l =
    pick l "New user" "Ny bruker"


emailColumn : Locale -> String
emailColumn l =
    pick l "Email" "E-post"


roleColumn : Locale -> String
roleColumn l =
    pick l "Role" "Rolle"


teamColumn : Locale -> String
teamColumn l =
    pick l "Teams" "Team"


lastSignInColumn : Locale -> String
lastSignInColumn l =
    pick l "Last sign-in" "Sist innlogget"


neverSignedIn : Locale -> String
neverSignedIn l =
    pick l "Never" "Aldri"


activeBadge : Locale -> String
activeBadge l =
    pick l "Active" "Aktiv"


inactiveBadge : Locale -> String
inactiveBadge l =
    pick l "Deactivated" "Deaktivert"


roleFilter : Locale -> String
roleFilter l =
    pick l "Role" "Rolle"


stateFilter : Locale -> String
stateFilter l =
    pick l "State" "Tilstand"


teamFilter : Locale -> String
teamFilter l =
    pick l "Team" "Team"


deactivated : Locale -> String
deactivated l =
    pick l "deactivated" "deaktivert"


edit : Locale -> String
edit l =
    pick l "Edit" "Endre"


deactivate : Locale -> String
deactivate l =
    pick l "Deactivate" "Deaktiver"


confirmDeactivate : Locale -> String -> String
confirmDeactivate l name =
    pick l ("Deactivate " ++ name ++ "?") ("Deaktivere " ++ name ++ "?")


deactivateBody : Locale -> String
deactivateBody l =
    pick l "They are signed out everywhere and can no longer sign in. Type the name to confirm." "De logges ut overalt og kan ikke logge inn lenger. Skriv navnet for å bekrefte."


deactivatedToast : Locale -> String -> String
deactivatedToast l name =
    pick l ("Deactivated " ++ name ++ ".") ("Deaktiverte " ++ name ++ ".")



-- USER FORM


newTitle : Locale -> String
newTitle l =
    pick l "New user" "Ny bruker"


editTitle : Locale -> String -> String
editTitle l name =
    pick l ("Edit " ++ name) ("Endre " ++ name)


backToUsers : Locale -> String
backToUsers l =
    pick l "Users" "Brukere"


nameLabel : Locale -> String
nameLabel l =
    pick l "Name" "Navn"


emailLabel : Locale -> String
emailLabel l =
    pick l "Email" "E-post"


roleLabel : Locale -> String
roleLabel l =
    pick l "Role" "Rolle"


titleLabel : Locale -> String
titleLabel l =
    pick l "Job title" "Stilling"


timeZoneLabel : Locale -> String
timeZoneLabel l =
    pick l "Time zone" "Tidssone"


teamLabel : Locale -> String
teamLabel l =
    pick l "Team" "Team"


isLead : Locale -> String
isLead l =
    pick l "Lead of this team" "Leder for dette teamet"


addTeam : Locale -> String
addTeam l =
    pick l "Add team" "Legg til team"


sectionPerson : Locale -> String
sectionPerson l =
    pick l "The person" "Personen"


sectionAccess : Locale -> String
sectionAccess l =
    pick l "Access" "Tilgang"


sectionTeams : Locale -> String
sectionTeams l =
    pick l "Team memberships" "Teammedlemskap"


sectionTeamsHint : Locale -> String
sectionTeamsHint l =
    pick l "A person can be in several teams and lead some of them." "En person kan være i flere team og lede noen av dem."


lastAdminHint : Locale -> String
lastAdminHint l =
    pick l "The last administrator cannot be given another role." "Den siste administratoren kan ikke få en annen rolle."


savedUser : Locale -> String -> String
savedUser l name =
    pick l ("Saved " ++ name ++ ".") ("Lagret " ++ name ++ ".")


conflictBody : Locale -> String
conflictBody l =
    pick l "Someone else saved this person first. Choose what to keep." "Noen andre lagret denne personen først. Velg hva som skal beholdes."



-- TEAMS


teamsTitle : Locale -> String
teamsTitle l =
    pick l "Teams" "Team"


teamsLead : Locale -> String
teamsLead l =
    pick l "Who is in each team, seen from the team." "Hvem som er med i hvert team, sett fra teamet."


teamsAria : Locale -> String
teamsAria l =
    pick l "Teams" "Team"


teamsMembersLabel : Locale -> String -> String
teamsMembersLabel l name =
    pick l ("Members of " ++ name) ("Medlemmer av " ++ name)


teamsAvailable : Locale -> String
teamsAvailable l =
    pick l "People" "Personer"


teamsChosen : Locale -> String
teamsChosen l =
    pick l "In the team" "I teamet"


noMembers : Locale -> String
noMembers l =
    pick l "This team has no members." "Dette teamet har ingen medlemmer."


savedMembers : Locale -> String -> String
savedMembers l name =
    pick l ("Saved the members of " ++ name ++ ".") ("Lagret medlemmene av " ++ name ++ ".")



-- ROLES


rolesTitle : Locale -> String
rolesTitle l =
    pick l "Roles and permissions" "Roller og tillatelser"


rolesLead : Locale -> String
rolesLead l =
    pick l "What each role may do. This table is read-only: the roles are part of the application." "Hva hver rolle har lov til. Tabellen er skrivebeskyttet: rollene er en del av applikasjonen."


rolesAria : Locale -> String
rolesAria l =
    pick l "Roles and permissions" "Roller og tillatelser"


permissionColumn : Locale -> String
permissionColumn l =
    pick l "Permission" "Tillatelse"


peopleOf : Locale -> String -> Int -> String
peopleOf l role n =
    pick l (role ++ ": " ++ String.fromInt n ++ " people") (role ++ ": " ++ String.fromInt n ++ " personer")


useTheirs : Locale -> String
useTheirs l =
    pick l "Load their version" "Last inn deres versjon"
