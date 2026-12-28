module Copy.Admin exposing
    ( actionName
    , activeLabel
    , adminSection
    , allLabel
    , auditHint
    , auditTitle
    , changedField
    , changedValue
    , changesTitle
    , createUser
    , deactivate
    , deactivateBody
    , deactivateTitle
    , deactivated
    , downloadCsv
    , editUser
    , entityName
    , from
    , grantedTo
    , groupName
    , needs
    , newUser
    , noAccessTitle
    , noAuditRows
    , noPasswordHint
    , noPermissions
    , noRoles
    , noUsers
    , openIssues
    , peopleLabel
    , permissionLabel
    , rawDetail
    , reactivate
    , request
    , roleHint
    , roleLabel
    , roleName
    , rolesHint
    , rolesTitle
    , searchAudit
    , searchUsers
    , titleLabel
    , to
    , unassign
    , userCreated
    , userSaved
    , usersHint
    , usersTitle
    , whoLabel
    )

{-| The texts of Administration (users, roles, audit log), both languages.
-}

import Copy exposing (pick)
import Klar.Format as Format
import Klar.Locale exposing (Locale)


adminSection : Locale -> String
adminSection l =
    pick l "Administration" "Administrasjon"


usersTitle : Locale -> String
usersTitle l =
    pick l "Users" "Brukere"


rolesTitle : Locale -> String
rolesTitle l =
    pick l "Roles" "Roller"


auditTitle : Locale -> String
auditTitle l =
    pick l "Audit log" "Revisjonslogg"


usersHint : Locale -> String
usersHint l =
    pick l "The people of the workspace, their role and whether they can sign in." "Menneskene i arbeidsområdet, rollen deres og om de kan logge inn."


rolesHint : Locale -> String
rolesHint l =
    pick l "What each role may do. The roles are fixed; this table only shows them." "Hva hver rolle kan gjøre. Rollene er faste; tabellen viser dem bare."


auditHint : Locale -> String
auditHint l =
    pick l "Every write to the workspace: who, what and when. Open a row to see the fields that changed." "Hver skriving i arbeidsområdet: hvem, hva og når. Åpne en rad for å se feltene som ble endret."


newUser : Locale -> String
newUser l =
    pick l "New user" "Ny bruker"


editUser : Locale -> String
editUser l =
    pick l "Edit user" "Rediger bruker"


createUser : Locale -> String
createUser l =
    pick l "Create user" "Opprett bruker"


noPasswordHint : Locale -> String
noPasswordHint l =
    pick l "In the demo the person gets no password and cannot sign in until one is set." "I demoen får personen ikke noe passord og kan ikke logge inn før et er satt."


titleLabel : Locale -> String
titleLabel l =
    pick l "Job title" "Stillingstittel"


roleLabel : Locale -> String
roleLabel l =
    pick l "Role" "Rolle"


roleHint : Locale -> String -> String
roleHint l role =
    case role of
        "guest" ->
            pick l "Sees only the requests of their own project." "Ser bare forespørslene i sitt eget prosjekt."

        "viewer" ->
            pick l "Reads everything visible, changes nothing." "Leser alt som er synlig, endrer ingenting."

        "member" ->
            pick l "Creates and edits issues." "Oppretter og redigerer saker."

        "lead" ->
            pick l "Manages the projects they lead." "Styrer prosjektene de leder."

        _ ->
            pick l "Manages the whole workspace." "Styrer hele arbeidsområdet."


roleName : Locale -> String -> String
roleName l role =
    case role of
        "guest" ->
            pick l "Guest" "Gjest"

        "viewer" ->
            pick l "Viewer" "Leser"

        "member" ->
            pick l "Member" "Medlem"

        "lead" ->
            pick l "Lead" "Leder"

        "admin" ->
            pick l "Admin" "Administrator"

        other ->
            other


activeLabel : Locale -> String
activeLabel l =
    pick l "Can sign in" "Kan logge inn"


deactivated : Locale -> String
deactivated l =
    pick l "Deactivated" "Deaktivert"


openIssues : Locale -> String
openIssues l =
    pick l "Open issues" "Åpne saker"


deactivateTitle : Locale -> String -> String
deactivateTitle l name =
    pick l ("Deactivate " ++ name ++ "?") ("Deaktivere " ++ name ++ "?")


deactivateBody : Locale -> Int -> String
deactivateBody l n =
    if n == 0 then
        pick l "They own no open issues. They keep their authorship and can no longer sign in." "De eier ingen åpne saker. De beholder forfatterskapet og kan ikke lenger logge inn."

    else
        pick l
            ("They own " ++ String.fromInt n ++ " open " ++ Format.plural l n { one = "issue. Choose what happens to it.", other = "issues. Choose what happens to them." })
            ("De eier " ++ String.fromInt n ++ Format.plural l n { one = " åpen sak. Velg hva som skjer med den.", other = " åpne saker. Velg hva som skjer med dem." })


deactivate : Locale -> String
deactivate l =
    pick l "Deactivate" "Deaktiver"


reactivate : Locale -> String
reactivate l =
    pick l "Reactivate" "Aktiver igjen"


unassign : Locale -> String
unassign l =
    pick l "Deactivate and unassign their open issues" "Deaktiver og fjern dem fra de åpne sakene"


userCreated : Locale -> String -> String
userCreated l name =
    pick l ("Created " ++ name) ("Opprettet " ++ name)


userSaved : Locale -> String -> String
userSaved l name =
    pick l ("Saved " ++ name) ("Lagret " ++ name)


noUsers : Locale -> String
noUsers l =
    pick l "No users match." "Ingen brukere passer."


searchUsers : Locale -> String
searchUsers l =
    pick l "Search name or email" "Søk i navn eller e-post"


noRoles : Locale -> String
noRoles l =
    pick l "No roles." "Ingen roller."


noPermissions : Locale -> String
noPermissions l =
    pick l "No permissions." "Ingen tillatelser."


peopleLabel : Locale -> Int -> String
peopleLabel l n =
    pick l (String.fromInt n ++ " people") (String.fromInt n ++ " personer")


permissionLabel : Locale -> String -> String
permissionLabel _ name =
    name


groupName : Locale -> String -> String
groupName l name =
    case List.head (String.split "." name) of
        Just "issue" ->
            pick l "Issues" "Saker"

        Just "board" ->
            pick l "Board" "Tavle"

        Just "sprint" ->
            pick l "Planning" "Planlegging"

        Just "release" ->
            pick l "Planning" "Planlegging"

        Just "project" ->
            pick l "Projects" "Prosjekter"

        Just "workflow" ->
            pick l "Projects" "Prosjekter"

        Just "report" ->
            pick l "Reports and views" "Rapporter og visninger"

        Just "view" ->
            pick l "Reports and views" "Rapporter og visninger"

        Just "trash" ->
            pick l "Issues" "Saker"

        _ ->
            pick l "Administration" "Administrasjon"


grantedTo : Locale -> String
grantedTo l =
    pick l "Own projects only" "Bare egne prosjekter"


noAccessTitle : Locale -> String
noAccessTitle l =
    pick l "No access" "Ingen tilgang"


needs : Locale -> String -> String
needs l permission =
    pick l ("This page needs the permission " ++ permission ++ ".") ("Denne siden krever tillatelsen " ++ permission ++ ".")


changesTitle : Locale -> String
changesTitle l =
    pick l "Changed fields" "Endrede felt"


from : Locale -> String
from l =
    pick l "From" "Fra"


to : Locale -> String
to l =
    pick l "To" "Til"


rawDetail : Locale -> String
rawDetail l =
    pick l "Detail" "Detaljer"


request : Locale -> String
request l =
    pick l "Request" "Forespørsel"


whoLabel : Locale -> String
whoLabel l =
    pick l "Who" "Hvem"


downloadCsv : Locale -> String
downloadCsv l =
    pick l "Download CSV" "Last ned CSV"


searchAudit : Locale -> String
searchAudit l =
    pick l "Search the summary" "Søk i sammendraget"


noAuditRows : Locale -> String
noAuditRows l =
    pick l "No audit rows match." "Ingen rader i loggen passer."


entityName : Locale -> String -> String
entityName l entity =
    case entity of
        "user" ->
            pick l "User" "Bruker"

        "report" ->
            pick l "Report" "Rapport"

        "link" ->
            pick l "Link" "Lenke"

        "audit" ->
            pick l "Audit log" "Revisjonslogg"

        "notification" ->
            pick l "Notification" "Varsel"

        "import" ->
            pick l "Import" "Import"

        "attachment" ->
            pick l "File" "Fil"

        "release" ->
            pick l "Release" "Utgivelse"

        "workspace" ->
            pick l "Workspace" "Arbeidsområde"

        "notification-settings" ->
            pick l "Notification settings" "Varselinnstillinger"

        other ->
            other


{-| The name of a changed field in an audit row: a field of an issue, or one of the person's preferences.
-}
changedField : Locale -> String -> String
changedField l field =
    case field of
        "locale" ->
            Copy.language l

        "mode" ->
            Copy.theme l

        "density" ->
            Copy.density l

        _ ->
            Copy.fieldName l field


{-| A value in an audit row. The preferences are stored as codes and shown as the words of Settings.
-}
changedValue : Locale -> String -> String -> String
changedValue l field value =
    case ( field, value ) of
        ( "locale", "nb" ) ->
            "Norsk"

        ( "locale", "en" ) ->
            "English"

        ( "mode", "light" ) ->
            Copy.light l

        ( "mode", "dark" ) ->
            Copy.dark l

        ( "mode", "system" ) ->
            Copy.system l

        ( "density", "comfortable" ) ->
            Copy.comfortable l

        ( "density", "normal" ) ->
            Copy.normalDensity l

        ( "density", "compact" ) ->
            Copy.compact l

        _ ->
            value


actionName : Locale -> String -> String
actionName l action =
    case action of
        "create" ->
            pick l "Created" "Opprettet"

        "update" ->
            pick l "Updated" "Endret"

        "preferences.update" ->
            pick l "Changed preferences" "Endret innstillinger"

        "delete" ->
            pick l "Deleted" "Slettet"

        "restore" ->
            pick l "Restored" "Gjenopprettet"

        "purge" ->
            pick l "Deleted for good" "Slettet for godt"

        "export.csv" ->
            pick l "Exported" "Eksportert"

        "auth.login" ->
            pick l "Signed in" "Logget inn"

        "auth.logout" ->
            pick l "Signed out" "Logget ut"

        "auth.failed" ->
            pick l "Failed sign-in" "Mislykket innlogging"

        "auth.switch" ->
            pick l "Switched demo person" "Byttet demoperson"

        "bulk.undo" ->
            pick l "Undid a bulk change" "Angret en masseendring"

        "undo" ->
            pick l "Undid a change" "Angret en endring"

        "start" ->
            pick l "Started" "Startet"

        "close" ->
            pick l "Closed" "Lukket"

        "sprint.start" ->
            pick l "Sprint started" "Sprint startet"

        "sprint.close" ->
            pick l "Sprint closed" "Sprint avsluttet"

        "workflow.update" ->
            pick l "Workflow changed" "Arbeidsflyt endret"

        "comment.add" ->
            pick l "Commented" "Kommenterte"

        "release" ->
            pick l "Released" "Utgitt"

        "reorder" ->
            pick l "Reordered" "Endret rekkefølge"

        "triage" ->
            pick l "Triaged" "Triagert"

        "seed" ->
            pick l "Demo data written" "Demodata skrevet"

        "import" ->
            pick l "Imported" "Importert"

        "import.preview" ->
            pick l "Import file read" "Importfil lest"

        "import.mapping" ->
            pick l "Import columns chosen" "Importkolonner valgt"

        "board.override" ->
            pick l "WIP override" "WIP-unntak"

        "watch" ->
            pick l "Watching" "Følger"

        "unwatch" ->
            pick l "Stopped watching" "Sluttet å følge"

        "bulk" ->
            pick l "Bulk change" "Masseendring"

        "bulk.delete" ->
            pick l "Bulk deletion" "Massesletting"

        "notification.read" ->
            pick l "Read notifications" "Leste varsler"

        "notification.dismissed" ->
            pick l "Dismissed notifications" "Fjernet varsler"

        other ->
            other


allLabel : Locale -> String
allLabel l =
    pick l "All" "Alle"
