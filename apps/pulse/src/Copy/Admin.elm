module Copy.Admin exposing
    ( actionColumn
    , actionFilter
    , actionName
    , activate
    , activatedToast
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
    , duty
    , dutyPolicy
    , edit
    , editTitle
    , emailColumn
    , emailLabel
    , entityFilter
    , entityName
    , exportCsv
    , inactiveBadge
    , isLead
    , lastAdminHint
    , lastSignInColumn
    , leaveTeam
    , leaveTeamBody
    , leaveTeamTitle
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
    , ownRoleBody
    , ownRoleConfirm
    , ownRoleTitle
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
    , stay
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
    pick l "They are signed out everywhere and cannot sign in or be paged until an administrator activates the account again. Type the name to confirm." "De logges ut overalt og kan ikke logge inn eller varsles før en administrator aktiverer kontoen igjen. Skriv navnet for å bekrefte."


{-| What a schedule loses, in the dialog.
-}
duty : Locale -> Bool -> String -> String
duty l now schedule =
    if now then
        pick l ("On call for " ++ schedule ++ " now: nobody answers its pages until someone takes the shift.") ("Har vakt i " ++ schedule ++ " nå: ingen svarer på varslene før noen tar vakten.")

    else
        pick l ("Stands in the rotation of " ++ schedule ++ ": those shifts are empty.") ("Står i vaktrekken til " ++ schedule ++ ": de vaktene blir tomme.")


dutyPolicy : Locale -> String -> String
dutyPolicy l policy =
    pick l ("Is a level of the escalation policy " ++ policy ++ ", which skips it.") ("Er et nivå i eskaleringsregelen " ++ policy ++ ", som hopper over det.")


activate : Locale -> String
activate l =
    pick l "Activate" "Aktiver"


activatedToast : Locale -> String -> String
activatedToast l name =
    pick l ("Activated " ++ name ++ ".") ("Aktiverte " ++ name ++ ".")


ownRoleTitle : Locale -> String
ownRoleTitle l =
    pick l "Give up your own administrator role?" "Gi fra deg din egen administratorrolle?"


ownRoleBody : Locale -> String
ownRoleBody l =
    pick l "You lose the administration at once, and only another administrator can give it back." "Du mister administrasjonen med en gang, og bare en annen administrator kan gi den tilbake."


ownRoleConfirm : Locale -> String
ownRoleConfirm l =
    pick l "Give up the role" "Gi fra meg rollen"


leaveTeamTitle : Locale -> String
leaveTeamTitle l =
    pick l "Leave without saving?" "Gå videre uten å lagre?"


leaveTeamBody : Locale -> String
leaveTeamBody l =
    pick l "The members you moved are not saved." "Medlemmene du flyttet, er ikke lagret."


leaveTeam : Locale -> String
leaveTeam l =
    pick l "Leave" "Gå videre"


stay : Locale -> String
stay l =
    pick l "Stay" "Bli her"


{-| An action of the audit log, from its code: the record is in the column beside it.
-}
actionName : Locale -> String -> String
actionName l code =
    case String.split "." code of
        [ "auth", "login" ] ->
            pick l "Signed in" "Logget inn"

        [ "auth", "logout" ] ->
            pick l "Signed out" "Logget ut"

        [ "auth", "switch" ] ->
            pick l "Switched person" "Byttet person"

        [ "simulator", "step" ] ->
            pick l "Moved the clock" "Stilte klokken frem"

        [ "simulator", "scenario" ] ->
            pick l "Started a scenario" "Startet et scenario"

        [ "team", "members" ] ->
            pick l "Changed the members" "Endret medlemmene"

        [ "user", "profile" ] ->
            pick l "Changed the profile" "Endret profilen"

        [ "dashboard", "panel", "add" ] ->
            pick l "Added a panel" "La til et panel"

        [ "dashboard", "panel", "update" ] ->
            pick l "Changed a panel" "Endret et panel"

        parts ->
            case List.reverse parts |> List.head |> Maybe.withDefault code of
                "create" ->
                    pick l "Created" "Opprettet"

                "update" ->
                    pick l "Changed" "Endret"

                "delete" ->
                    pick l "Deleted" "Slettet"

                "archive" ->
                    pick l "Archived" "Arkiverte"

                "activate" ->
                    pick l "Activated" "Aktiverte"

                "deactivate" ->
                    pick l "Deactivated" "Deaktiverte"

                "enabled" ->
                    pick l "Switched on or off" "Slo av eller på"

                "end" ->
                    pick l "Ended" "Avsluttet"

                "bulk" ->
                    pick l "Changed several" "Endret flere"

                "firing" ->
                    pick l "Started firing" "Slo ut"

                "recovered" ->
                    pick l "Recovered" "Gikk tilbake til normalen"

                "record" ->
                    pick l "Recorded" "Registrerte"

                "start" ->
                    pick l "Started" "Startet"

                "comment" ->
                    pick l "Commented" "Kommenterte"

                "publish" ->
                    pick l "Published" "Publiserte"

                "requestReview" ->
                    pick l "Asked for a review" "Ba om gjennomgang"

                "review" ->
                    pick l "Reviewed" "Gikk gjennom"

                "ack" ->
                    pick l "Acknowledged" "Bekreftet"

                "unack" ->
                    pick l "Took back the acknowledgement" "Tok tilbake bekreftelsen"

                "rollback" ->
                    pick l "Rolled back" "Rullet tilbake"

                "csv" ->
                    pick l "Exported" "Eksporterte"

                "open" ->
                    pick l "Opened" "Åpnet"

                "declare" ->
                    pick l "Declared" "Erklærte"

                "escalate" ->
                    pick l "Escalated" "Eskalerte"

                "merge" ->
                    pick l "Merged" "Slo sammen"

                "mitigate" ->
                    pick l "Marked as mitigated" "Merket som begrenset"

                "note" ->
                    pick l "Wrote a note" "Skrev et notat"

                "resolve" ->
                    pick l "Resolved" "Løste"

                "reopen" ->
                    pick l "Reopened" "Gjenåpnet"

                "responder" ->
                    pick l "Added a responder" "La til en ansvarlig"

                "post" ->
                    pick l "Published" "Publiserte"

                _ ->
                    code


{-| A record type of the audit log, from its code.
-}
entityName : Locale -> String -> String
entityName l code =
    case code of
        "actionItem" ->
            pick l "Action item" "Tiltak"

        "alert" ->
            pick l "Alert" "Varsel"

        "alertRule" ->
            pick l "Alert rule" "Varselregel"

        "user" ->
            pick l "Person" "Person"

        "session" ->
            pick l "Session" "Økt"

        "dashboard" ->
            pick l "Dashboard" "Dashbord"

        "deploy" ->
            pick l "Deploy" "Utrulling"

        "error" ->
            pick l "Error" "Feil"

        "incident" ->
            pick l "Incident" "Hendelse"

        "audit" ->
            pick l "Audit log" "Revisjonslogg"

        "log" ->
            pick l "Logs" "Logger"

        "report" ->
            pick l "Report" "Rapport"

        "service" ->
            pick l "Service" "Tjeneste"

        "schedule" ->
            pick l "Schedule" "Vaktplan"

        "policy" ->
            pick l "Escalation policy" "Eskaleringsregel"

        "savedView" ->
            pick l "Saved view" "Lagret visning"

        "savedViews" ->
            pick l "Saved views" "Lagrede visninger"

        "preferences" ->
            pick l "Preferences" "Innstillinger"

        "silence" ->
            pick l "Silence" "Demping"

        "episode" ->
            pick l "Simulated fault" "Simulert feil"

        "simulator" ->
            pick l "Simulator" "Simulator"

        "slo" ->
            pick l "SLO" "Tjenestemål"

        "status_post" ->
            pick l "Status post" "Statusmelding"

        "statusPage" ->
            pick l "Status page" "Statusside"

        "team" ->
            pick l "Team" "Team"

        "postmortem" ->
            pick l "Postmortem" "Etteranalyse"

        other ->
            other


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
