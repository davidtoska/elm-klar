module Copy.Audit exposing
    ( actionName
    , actorName
    , allFromIp
    , allFromUser
    , behalfName
    , changesTitle
    , close
    , colAction
    , colActor
    , colEntity
    , colTenant
    , colTime
    , colUser
    , detailTitle
    , device
    , emptyText
    , emptyTitle
    , entityName
    , exportCsv
    , filterActor
    , filterBehalf
    , filterEntity
    , filterLabel
    , ipLabel
    , listIntro
    , loadMore
    , noChanges
    , onBehalfOf
    , searchPlaceholder
    , tableLabel
    , tenantEmptyText
    , tenantIntro
    , trailLabel
    , yes
    )

{-| The texts of the audit log, platform and tenant: one function per text (COMMON 1.13).
-}

import Klar.Locale as Locale exposing (Locale)


listIntro : Locale -> String
listIntro locale =
    Locale.pick locale { nb = "Alt som er gjort i Console, av hvem og når.", en = "Everything done in Console, by whom and when." }


tenantIntro : Locale -> String
tenantIntro locale =
    Locale.pick locale { nb = "Hva som er gjort i organisasjonen din, av hvem og når.", en = "What was done in your organisation, by whom and when." }


tableLabel : Locale -> String
tableLabel locale =
    Locale.pick locale { nb = "Revisjonslogg", en = "Audit log" }


trailLabel : Locale -> String
trailLabel locale =
    Locale.pick locale { nb = "Revisjonslogg for organisasjonen", en = "Audit log of the organisation" }


filterLabel : Locale -> String
filterLabel locale =
    Locale.pick locale { nb = "Filtrer revisjonsloggen", en = "Filter the audit log" }


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    Locale.pick locale { nb = "Søk i sammendrag, navn og IP", en = "Search summary, name and IP" }


filterEntity : Locale -> String
filterEntity locale =
    Locale.pick locale { nb = "Enhet", en = "Entity" }


filterActor : Locale -> String
filterActor locale =
    Locale.pick locale { nb = "Utført av", en = "Done by" }


filterBehalf : Locale -> String
filterBehalf locale =
    Locale.pick locale { nb = "På vegne av", en = "On behalf of" }


yes : Locale -> String
yes locale =
    Locale.pick locale { nb = "Ja", en = "Yes" }


onBehalfOf : Locale -> String
onBehalfOf locale =
    Locale.pick locale { nb = "På vegne av", en = "On behalf of" }


colTime : Locale -> String
colTime locale =
    Locale.pick locale { nb = "Tid", en = "Time" }


colUser : Locale -> String
colUser locale =
    Locale.pick locale { nb = "Bruker", en = "User" }


colAction : Locale -> String
colAction locale =
    Locale.pick locale { nb = "Handling", en = "Action" }


colEntity : Locale -> String
colEntity locale =
    Locale.pick locale { nb = "Enhet", en = "Entity" }


colTenant : Locale -> String
colTenant locale =
    Locale.pick locale { nb = "Organisasjon", en = "Organisation" }


colActor : Locale -> String
colActor locale =
    Locale.pick locale { nb = "Type", en = "Kind" }


detailTitle : Locale -> String
detailTitle locale =
    Locale.pick locale { nb = "Hendelse", en = "Event" }


changesTitle : Locale -> String
changesTitle locale =
    Locale.pick locale { nb = "Endringer", en = "Changes" }


noChanges : Locale -> String
noChanges locale =
    Locale.pick locale { nb = "Denne hendelsen har ingen registrerte feltendringer.", en = "This event has no recorded field changes." }


ipLabel : Locale -> String
ipLabel locale =
    Locale.pick locale { nb = "IP-adresse", en = "IP address" }


device : Locale -> String
device locale =
    Locale.pick locale { nb = "Enhet (nettleser)", en = "Device (browser)" }


allFromUser : Locale -> String -> String
allFromUser locale name =
    Locale.pick locale { nb = "Alt fra " ++ name, en = "All from " ++ name }


allFromIp : Locale -> String -> String
allFromIp locale ip =
    Locale.pick locale { nb = "Alt fra " ++ ip, en = "All from " ++ ip }


close : Locale -> String
close locale =
    Locale.pick locale { nb = "Lukk", en = "Close" }


exportCsv : Locale -> String
exportCsv locale =
    Locale.pick locale { nb = "Eksporter CSV", en = "Export CSV" }


loadMore : Locale -> String
loadMore locale =
    Locale.pick locale { nb = "Vis flere", en = "Show more" }


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingen hendelser", en = "No events" }


emptyText : Locale -> String
emptyText locale =
    Locale.pick locale { nb = "Ingen hendelser passer til filteret.", en = "No event matches the filter." }


tenantEmptyText : Locale -> String
tenantEmptyText locale =
    Locale.pick locale { nb = "Det er ikke registrert noe i denne organisasjonen ennå.", en = "Nothing has been recorded in this organisation yet." }


actorName : Locale -> String -> String
actorName locale kind =
    case kind of
        "staff" ->
            Locale.pick locale { nb = "Ansatt", en = "Staff" }

        "system" ->
            Locale.pick locale { nb = "System", en = "System" }

        "apiKey" ->
            Locale.pick locale { nb = "API-nøkkel", en = "API key" }

        _ ->
            Locale.pick locale { nb = "Medlem", en = "Member" }


behalfName : Locale -> String -> String
behalfName locale name =
    Locale.pick locale { nb = "som " ++ name, en = "as " ++ name }


entityName : Locale -> String -> String
entityName locale entity =
    case entity of
        "tenant" ->
            Locale.pick locale { nb = "Organisasjon", en = "Organisation" }

        "user" ->
            Locale.pick locale { nb = "Bruker", en = "User" }

        "invitation" ->
            Locale.pick locale { nb = "Invitasjon", en = "Invitation" }

        "role" ->
            Locale.pick locale { nb = "Rolle", en = "Role" }

        "impersonation" ->
            Locale.pick locale { nb = "Støttesesjon", en = "Support session" }

        "sso" ->
            Locale.pick locale { nb = "Enkel pålogging", en = "Single sign-on" }

        "savedViews" ->
            Locale.pick locale { nb = "Lagrede visninger", en = "Saved views" }

        _ ->
            entity


{-| The action code in words; a code the screen does not know shows the server's own sentence.
-}
actionName : Locale -> String -> String -> String
actionName locale action summary =
    case action of
        "auth.login" ->
            Locale.pick locale { nb = "Innlogging", en = "Signed in" }

        "auth.logout" ->
            Locale.pick locale { nb = "Utlogging", en = "Signed out" }

        "auth.failed" ->
            Locale.pick locale { nb = "Mislykket innlogging", en = "Failed sign-in" }

        "tenant.create" ->
            Locale.pick locale { nb = "Organisasjon opprettet", en = "Organisation created" }

        "tenant.update" ->
            Locale.pick locale { nb = "Organisasjon endret", en = "Organisation changed" }

        "member.update" ->
            Locale.pick locale { nb = "Medlem endret", en = "Member changed" }

        "member.role" ->
            Locale.pick locale { nb = "Rolle endret for medlem", en = "Member role changed" }

        "member.deactivate" ->
            Locale.pick locale { nb = "Medlem deaktivert", en = "Member deactivated" }

        "member.reactivate" ->
            Locale.pick locale { nb = "Medlem aktivert", en = "Member reactivated" }

        "invitation.create" ->
            Locale.pick locale { nb = "Invitasjon sendt", en = "Invitation sent" }

        "invitation.accept" ->
            Locale.pick locale { nb = "Invitasjon godtatt", en = "Invitation accepted" }

        "invitation.expire" ->
            Locale.pick locale { nb = "Invitasjoner utløpt", en = "Invitations expired" }

        "invitation.revoke" ->
            Locale.pick locale { nb = "Invitasjon trukket tilbake", en = "Invitation revoked" }

        "invitation.resend" ->
            Locale.pick locale { nb = "Invitasjon sendt på nytt", en = "Invitation sent again" }

        "impersonation.start" ->
            Locale.pick locale { nb = "Støttesesjon startet", en = "Support session started" }

        "impersonation.stop" ->
            Locale.pick locale { nb = "Støttesesjon avsluttet", en = "Support session stopped" }

        "impersonation.end" ->
            Locale.pick locale { nb = "Støttesesjon avsluttet", en = "Support session ended" }

        "impersonation.expire" ->
            Locale.pick locale { nb = "Støttesesjon utløpt", en = "Support session expired" }

        "export.csv" ->
            Locale.pick locale { nb = "CSV eksportert", en = "CSV exported" }

        "auth.sso" ->
            Locale.pick locale { nb = "Enkel pålogging", en = "Single sign-on" }

        "sso.configure" ->
            Locale.pick locale { nb = "Enkel pålogging satt opp", en = "Single sign-on configured" }

        "sso.test" ->
            Locale.pick locale { nb = "Enkel pålogging testet", en = "Single sign-on tested" }

        "sso.activate" ->
            Locale.pick locale { nb = "Enkel pålogging aktivert", en = "Single sign-on activated" }

        "sso.deactivate" ->
            Locale.pick locale { nb = "Enkel pålogging deaktivert", en = "Single sign-on deactivated" }

        "sso.enforce" ->
            Locale.pick locale { nb = "Enkel pålogging påkrevd", en = "Single sign-on required" }

        "sso.relax" ->
            Locale.pick locale { nb = "Enkel pålogging ikke lenger påkrevd", en = "Single sign-on no longer required" }

        "role.matrix" ->
            Locale.pick locale { nb = "Tilgangsmatrise endret", en = "Permission matrix changed" }

        _ ->
            summary
