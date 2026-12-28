module Copy.Audit exposing
    ( actionName
    , actorName
    , allFromIp
    , allFromUser
    , behalfName
    , change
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
    , filterBehalf
    , filterDate
    , filterEntity
    , filterLabel
    , ipLabel
    , listIntro
    , noChanges
    , onBehalfOf
    , searchPlaceholder
    , tableLabel
    , tenantIntro
    , trailLabel
    , yes
    )

{-| The texts of the audit log, platform and tenant: one function per text (COMMON 1.13).
-}

import Copy.AuditSentence as AuditSentence
import Copy.Settings as Settings
import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme


listIntro : Locale -> String
listIntro locale =
    Locale.pick locale { nb = "Alt som er gjort i Console, av hvem og når.", en = "Everything done in Console, by whom and when." }


tenantIntro : Locale -> Bool -> String
tenantIntro locale staff =
    if staff then
        Locale.pick locale { nb = "Hva som er gjort i organisasjonen, av hvem og når.", en = "What was done in the organisation, by whom and when." }

    else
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


filterDate : Locale -> String
filterDate locale =
    Locale.pick locale { nb = "Dato", en = "Date" }


filterEntity : Locale -> String
filterEntity locale =
    Locale.pick locale { nb = "Enhet", en = "Entity" }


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


{-| One changed field of a row about this entity. The preferences are told in the words of the Appearance
page; the fields of everything else keep their names and values.
-}
change : Locale -> String -> { field : String, before : Maybe String, after : Maybe String } -> { field : String, before : Maybe String, after : Maybe String }
change locale entity { field, before, after } =
    let
        worded label word =
            { field = label locale, before = Maybe.andThen (chosen word) before, after = Maybe.andThen (chosen word) after }

        chosen word code =
            if String.isEmpty code then
                Nothing

            else
                Just (word locale code)

        themeName _ code =
            Theme.fromKey code |> Maybe.map (Theme.name locale) |> Maybe.withDefault code
    in
    case ( entity, field ) of
        ( "preferences", "locale" ) ->
            worded Settings.language Settings.languageName

        ( "preferences", "mode" ) ->
            worded Settings.mode Settings.modeName

        ( "preferences", "density" ) ->
            worded Settings.density Settings.densityName

        ( "preferences", "theme" ) ->
            worded Settings.theme themeName

        ( "preferences", "zone" ) ->
            worded Settings.zone Settings.zoneName

        _ ->
            { field = field, before = before, after = after }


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


emptyTitle : Locale -> String
emptyTitle locale =
    Locale.pick locale { nb = "Ingen hendelser", en = "No events" }


emptyText : Locale -> String
emptyText locale =
    Locale.pick locale { nb = "Ingen hendelser passer til filteret.", en = "No event matches the filter." }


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

        "apiKey" ->
            Locale.pick locale { nb = "API-nøkkel", en = "API key" }

        "webhookEndpoint" ->
            Locale.pick locale { nb = "Webhook-endepunkt", en = "Webhook endpoint" }

        "delivery" ->
            Locale.pick locale { nb = "Leveranse", en = "Delivery" }

        "flag" ->
            Locale.pick locale { nb = "Flagg", en = "Flag" }

        "rollout" ->
            Locale.pick locale { nb = "Utrulling", en = "Rollout" }

        "plan" ->
            Locale.pick locale { nb = "Plan", en = "Plan" }

        "subscription" ->
            Locale.pick locale { nb = "Abonnement", en = "Subscription" }

        "invoice" ->
            Locale.pick locale { nb = "Faktura", en = "Invoice" }

        "creditNote" ->
            Locale.pick locale { nb = "Kreditnota", en = "Credit note" }

        "billing" ->
            Locale.pick locale { nb = "Fakturering", en = "Billing" }

        "domain" ->
            Locale.pick locale { nb = "Domene", en = "Domain" }

        "session" ->
            Locale.pick locale { nb = "Økt", en = "Session" }

        "note" ->
            Locale.pick locale { nb = "Internt notat", en = "Internal note" }

        "platform" ->
            Locale.pick locale { nb = "Plattform", en = "Platform" }

        "export" ->
            Locale.pick locale { nb = "Eksport", en = "Export" }

        "savedViews" ->
            Locale.pick locale { nb = "Lagrede visninger", en = "Saved views" }

        "preferences" ->
            Locale.pick locale { nb = "Egne innstillinger", en = "Own settings" }

        _ ->
            entity


{-| The action code in words; a code the screen does not know shows the server's own sentence, in the reader's language when the phrase book has it.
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

        "preferences.update" ->
            Locale.pick locale { nb = "Egne innstillinger endret", en = "Own settings changed" }

        "settings.update" ->
            Locale.pick locale { nb = "Innstillinger endret", en = "Settings changed" }

        "savedViews.update" ->
            Locale.pick locale { nb = "Lagrede visninger endret", en = "Saved views changed" }

        "profile.update" ->
            Locale.pick locale { nb = "Profil endret", en = "Profile changed" }

        "profile.password" ->
            Locale.pick locale { nb = "Passord endret", en = "Password changed" }

        "security.update" ->
            Locale.pick locale { nb = "Sikkerhet endret", en = "Security changed" }

        "session.revoke" ->
            Locale.pick locale { nb = "Økt avsluttet", en = "Session ended" }

        "role.create" ->
            Locale.pick locale { nb = "Rolle opprettet", en = "Role created" }

        "role.update" ->
            Locale.pick locale { nb = "Rolle endret", en = "Role changed" }

        "role.delete" ->
            Locale.pick locale { nb = "Rolle slettet", en = "Role deleted" }

        "apikey.create" ->
            Locale.pick locale { nb = "API-nøkkel opprettet", en = "API key created" }

        "apikey.rename" ->
            Locale.pick locale { nb = "API-nøkkel endret navn", en = "API key renamed" }

        "apikey.rotate" ->
            Locale.pick locale { nb = "API-nøkkel rotert", en = "API key rotated" }

        "apikey.revoke" ->
            Locale.pick locale { nb = "API-nøkkel trukket tilbake", en = "API key revoked" }

        "webhook.create" ->
            Locale.pick locale { nb = "Endepunkt opprettet", en = "Endpoint created" }

        "webhook.update" ->
            Locale.pick locale { nb = "Endepunkt endret", en = "Endpoint changed" }

        "webhook.delete" ->
            Locale.pick locale { nb = "Endepunkt slettet", en = "Endpoint deleted" }

        "domain.add" ->
            Locale.pick locale { nb = "Domene lagt til", en = "Domain added" }

        "domain.verify" ->
            Locale.pick locale { nb = "Domene bekreftet", en = "Domain verified" }

        "domain.delete" ->
            Locale.pick locale { nb = "Domene fjernet", en = "Domain removed" }

        "mfa.enrol" ->
            Locale.pick locale { nb = "Tostegsinnlogging satt opp", en = "Two-step sign-in set up" }

        "subscription.change" ->
            Locale.pick locale { nb = "Abonnement endret", en = "Subscription changed" }

        "subscription.schedule" ->
            Locale.pick locale { nb = "Endring av abonnement planlagt", en = "Subscription change scheduled" }

        "subscription.apply" ->
            Locale.pick locale { nb = "Planlagt endring gjennomført", en = "Scheduled change applied" }

        "subscription.cancel" ->
            Locale.pick locale { nb = "Abonnement avsluttes", en = "Subscription cancelled" }

        "subscription.resume" ->
            Locale.pick locale { nb = "Abonnement gjenopptatt", en = "Subscription resumed" }

        "subscription.extendTrial" ->
            Locale.pick locale { nb = "Prøveperiode forlenget", en = "Trial extended" }

        "subscription.trialToFree" ->
            Locale.pick locale { nb = "Prøveperiode avsluttet", en = "Trial ended" }

        "subscription.cancelChange" ->
            Locale.pick locale { nb = "Planlagt endring avbrutt", en = "Scheduled change cancelled" }

        "invitation.restore" ->
            Locale.pick locale { nb = "Invitasjon gjenopprettet", en = "Invitation restored" }

        "member.sessions.revoke" ->
            Locale.pick locale { nb = "Økter avsluttet for medlem", en = "Member sessions ended" }

        "role.matrix" ->
            Locale.pick locale { nb = "Tilgangsmatrise endret", en = "Permission matrix changed" }

        _ ->
            AuditSentence.sentence locale summary
