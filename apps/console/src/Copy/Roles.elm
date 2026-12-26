module Copy.Roles exposing
    ( addMembers
    , addMembersPlaceholder
    , addMembersSave
    , addMembersTitle
    , affected
    , alreadySaved
    , baseLabel
    , confirmSave
    , created
    , deleteAsk
    , deleteLabel
    , deleted
    , descriptionLabel
    , discard
    , effectiveHint
    , effectiveTitle
    , fromOwn
    , fromRole
    , groupLabel
    , impactTitle
    , matrixIntro
    , matrixLabel
    , membersAdded
    , membersTitle
    , nameLabel
    , newRole
    , newRoleCreate
    , newRoleTitle
    , noMembers
    , noPermission
    , ownLockout
    , permissionLabel
    , roleGone
    , save
    , saveRole
    , saved
    , systemLocked
    , systemRoleNote
    )

{-| The texts of the roles pages, one function per text. The permission and group names are the
catalogue of the server (`apikey.create`, `webhooks`), written for people here.
-}

import Copy.Count exposing (counted)
import Klar.Locale as Locale exposing (Locale)


matrixIntro : Locale -> String
matrixIntro locale =
    Locale.pick locale
        { nb = "Hva hver rolle kan gjøre i organisasjonen. Endringer gjelder med en gang etter lagring."
        , en = "What each role may do in the organisation. A save applies at once."
        }


matrixLabel : Locale -> String
matrixLabel locale =
    Locale.pick locale { nb = "Tilganger per rolle", en = "Permissions per role" }


systemLocked : Locale -> String -> String
systemLocked locale name =
    Locale.pick locale
        { nb = name ++ " er en systemrolle og kan ikke endres."
        , en = name ++ " is a system role and cannot be changed."
        }


save : Locale -> String
save locale =
    Locale.pick locale { nb = "Lagre", en = "Save" }


discard : Locale -> String
discard locale =
    Locale.pick locale { nb = "Forkast", en = "Discard" }


newRole : Locale -> String
newRole locale =
    Locale.pick locale { nb = "Ny rolle", en = "New role" }


newRoleTitle : Locale -> String
newRoleTitle locale =
    Locale.pick locale { nb = "Ny rolle", en = "New role" }


newRoleCreate : Locale -> String
newRoleCreate locale =
    Locale.pick locale { nb = "Opprett rolle", en = "Create role" }


nameLabel : Locale -> String
nameLabel locale =
    Locale.pick locale { nb = "Navn", en = "Name" }


descriptionLabel : Locale -> String
descriptionLabel locale =
    Locale.pick locale { nb = "Beskrivelse", en = "Description" }


baseLabel : Locale -> String
baseLabel locale =
    Locale.pick locale { nb = "Basert på", en = "Based on" }


created : Locale -> String -> String
created locale name =
    Locale.pick locale { nb = "Rollen " ++ name ++ " ble opprettet.", en = "The role " ++ name ++ " was created." }


saved : Locale -> String
saved locale =
    Locale.pick locale { nb = "Tilgangene er lagret.", en = "The permissions were saved." }


alreadySaved : Locale -> String
alreadySaved locale =
    Locale.pick locale
        { nb = "Noen andre har allerede lagret de samme endringene. Det er ingenting igjen å lagre."
        , en = "Someone else has already saved the same changes. There is nothing left to save."
        }


roleGone : Locale -> String
roleGone locale =
    Locale.pick locale
        { nb = "En rolle du endret, er slettet av noen andre. Endringene av den er borte, og de andre endringene dine er beholdt."
        , en = "Someone else has deleted a role you changed. The changes to it are gone, and your other changes are kept."
        }


saveRole : Locale -> String
saveRole locale =
    Locale.pick locale { nb = "Lagre rolle", en = "Save role" }


ownLockout : Locale -> String
ownLockout locale =
    Locale.pick locale
        { nb = "Du kan ikke fjerne Administrer roller fra din egen rolle. Endringen ble ikke gjort."
        , en = "You cannot remove Manage roles from your own role. The change was not made."
        }


impactTitle : Locale -> Int -> String
impactTitle locale n =
    Locale.pick locale
        { nb = "Lagre " ++ counted locale n "endring" "endringer" ++ "?"
        , en = "Save " ++ counted locale n "change" "changes" ++ "?"
        }


confirmSave : Locale -> String
confirmSave locale =
    Locale.pick locale { nb = "Lagre endringene", en = "Save the changes" }


affected : Locale -> String -> String -> String -> Int -> String
affected locale role permission access n =
    let
        what =
            case access of
                "granted" ->
                    Locale.pick locale { nb = "gis", en = "granted" }

                "denied" ->
                    Locale.pick locale { nb = "nektes", en = "denied" }

                _ ->
                    Locale.pick locale { nb = "arves igjen", en = "inherited again" }
    in
    Locale.pick locale
        { nb = role ++ ": " ++ permissionLabel locale permission ++ " " ++ what ++ ". " ++ counted locale n "medlem berørt" "medlemmer berørt" ++ "."
        , en = role ++ ": " ++ permissionLabel locale permission ++ " " ++ what ++ ". " ++ counted locale n "member affected" "members affected" ++ "."
        }


noPermission : Locale -> String
noPermission locale =
    Locale.pick locale { nb = "Du kan se tilgangene, men ikke endre dem.", en = "You can see the permissions but not change them." }


systemRoleNote : Locale -> String
systemRoleNote locale =
    Locale.pick locale
        { nb = "Dette er en systemrolle: navn, grunnlag og tilganger er låst."
        , en = "This is a system role: its name, base and permissions are locked."
        }


membersTitle : Locale -> String
membersTitle locale =
    Locale.pick locale { nb = "Medlemmer med rollen", en = "Members with this role" }


noMembers : Locale -> String
noMembers locale =
    Locale.pick locale { nb = "Ingen medlemmer har denne rollen ennå.", en = "No member has this role yet." }


addMembers : Locale -> String
addMembers locale =
    Locale.pick locale { nb = "Legg til medlemmer", en = "Add members" }


addMembersTitle : Locale -> String
addMembersTitle locale =
    Locale.pick locale { nb = "Legg til medlemmer i rollen", en = "Add members to the role" }


addMembersPlaceholder : Locale -> String
addMembersPlaceholder locale =
    Locale.pick locale { nb = "Søk etter navn eller e-post", en = "Search by name or email" }


addMembersSave : Locale -> String
addMembersSave locale =
    Locale.pick locale { nb = "Gi rollen", en = "Give the role" }


membersAdded : Locale -> Int -> String
membersAdded locale n =
    Locale.pick locale { nb = counted locale n "medlem fikk rollen" "medlemmer fikk rollen" ++ ".", en = counted locale n "member got the role" "members got the role" ++ "." }


deleteLabel : Locale -> String
deleteLabel locale =
    Locale.pick locale { nb = "Slett rolle", en = "Delete role" }


deleteAsk : Locale -> String -> String
deleteAsk locale name =
    Locale.pick locale { nb = "Slette rollen " ++ name ++ "?", en = "Delete the role " ++ name ++ "?" }


deleted : Locale -> String
deleted locale =
    Locale.pick locale { nb = "Rollen ble slettet.", en = "The role was deleted." }


effectiveTitle : Locale -> String
effectiveTitle locale =
    Locale.pick locale { nb = "Effektiv tilgang", en = "Effective access" }


effectiveHint : Locale -> String
effectiveHint locale =
    Locale.pick locale
        { nb = "Det rollen gir i dag, fra rollen selv eller fra grunnrollen."
        , en = "What the role gives today, from the role itself or from its base role."
        }


fromRole : Locale -> String -> String
fromRole locale name =
    Locale.pick locale { nb = "fra " ++ name, en = "from " ++ name }


fromOwn : Locale -> String
fromOwn locale =
    Locale.pick locale { nb = "egen", en = "own" }


groupLabel : Locale -> String -> String
groupLabel locale key =
    case key of
        "organisation" ->
            Locale.pick locale { nb = "Organisasjon", en = "Organisation" }

        "members" ->
            Locale.pick locale { nb = "Medlemmer", en = "Members" }

        "roles" ->
            Locale.pick locale { nb = "Roller", en = "Roles" }

        "security" ->
            Locale.pick locale { nb = "Sikkerhet", en = "Security" }

        "apiKeys" ->
            Locale.pick locale { nb = "API-nøkler", en = "API keys" }

        "webhooks" ->
            Locale.pick locale { nb = "Webhooks", en = "Webhooks" }

        "usage" ->
            Locale.pick locale { nb = "Bruk", en = "Usage" }

        "billing" ->
            Locale.pick locale { nb = "Fakturering", en = "Billing" }

        "features" ->
            Locale.pick locale { nb = "Funksjoner", en = "Features" }

        _ ->
            key


permissionLabel : Locale -> String -> String
permissionLabel locale key =
    case key of
        "org.read" ->
            Locale.pick locale { nb = "Se organisasjonen", en = "View organisation" }

        "org.update" ->
            Locale.pick locale { nb = "Endre organisasjonen", en = "Edit organisation" }

        "org.audit" ->
            Locale.pick locale { nb = "Se revisjonslogg", en = "View audit log" }

        "member.read" ->
            Locale.pick locale { nb = "Se medlemmer", en = "View members" }

        "member.invite" ->
            Locale.pick locale { nb = "Invitere medlemmer", en = "Invite members" }

        "member.update" ->
            Locale.pick locale { nb = "Endre medlemmer", en = "Edit members" }

        "member.deactivate" ->
            Locale.pick locale { nb = "Deaktivere medlemmer", en = "Deactivate members" }

        "invitation.resend" ->
            Locale.pick locale { nb = "Sende invitasjoner på nytt", en = "Resend invitations" }

        "invitation.revoke" ->
            Locale.pick locale { nb = "Trekke tilbake invitasjoner", en = "Revoke invitations" }

        "role.read" ->
            Locale.pick locale { nb = "Se roller", en = "View roles" }

        "role.manage" ->
            Locale.pick locale { nb = "Administrere roller", en = "Manage roles" }

        "security.read" ->
            Locale.pick locale { nb = "Se sikkerhet", en = "View security" }

        "security.manage" ->
            Locale.pick locale { nb = "Administrere sikkerhet", en = "Manage security" }

        "sso.manage" ->
            Locale.pick locale { nb = "Administrere enkel pålogging", en = "Manage single sign-on" }

        "domain.manage" ->
            Locale.pick locale { nb = "Administrere domener", en = "Manage domains" }

        "session.revoke" ->
            Locale.pick locale { nb = "Avslutte økter", en = "Revoke sessions" }

        "apikey.read" ->
            Locale.pick locale { nb = "Se API-nøkler", en = "View API keys" }

        "apikey.create" ->
            Locale.pick locale { nb = "Opprette API-nøkler", en = "Create API keys" }

        "apikey.rotate" ->
            Locale.pick locale { nb = "Rotere API-nøkler", en = "Rotate API keys" }

        "apikey.revoke" ->
            Locale.pick locale { nb = "Trekke tilbake API-nøkler", en = "Revoke API keys" }

        "webhook.read" ->
            Locale.pick locale { nb = "Se webhooks", en = "View webhooks" }

        "webhook.manage" ->
            Locale.pick locale { nb = "Administrere webhooks", en = "Manage webhooks" }

        "webhook.secret" ->
            Locale.pick locale { nb = "Se webhook-hemmeligheter", en = "View webhook secrets" }

        "webhook.resend" ->
            Locale.pick locale { nb = "Sende leveranser på nytt", en = "Resend deliveries" }

        "usage.read" ->
            Locale.pick locale { nb = "Se bruk", en = "View usage" }

        "usage.export" ->
            Locale.pick locale { nb = "Eksportere bruk", en = "Export usage" }

        "billing.read" ->
            Locale.pick locale { nb = "Se fakturering", en = "View billing" }

        "billing.invoices" ->
            Locale.pick locale { nb = "Se fakturaer", en = "View invoices" }

        "billing.changePlan" ->
            Locale.pick locale { nb = "Bytte abonnement", en = "Change plan" }

        "billing.cancel" ->
            Locale.pick locale { nb = "Si opp abonnementet", en = "Cancel subscription" }

        "entitlement.read" ->
            Locale.pick locale { nb = "Se funksjoner i abonnementet", en = "View plan features" }

        "tenant.read" ->
            Locale.pick locale { nb = "Se kundene", en = "View tenants" }

        "tenant.create" ->
            Locale.pick locale { nb = "Opprette kunder", en = "Create tenants" }

        "tenant.update" ->
            Locale.pick locale { nb = "Endre kunder", en = "Edit tenants" }

        "tenant.transition" ->
            Locale.pick locale { nb = "Endre en kundes status", en = "Change a tenant's status" }

        "staff.read" ->
            Locale.pick locale { nb = "Se ansatte", en = "View staff" }

        "staff.manage" ->
            Locale.pick locale { nb = "Administrere ansatte", en = "Manage staff" }

        "plan.read" ->
            Locale.pick locale { nb = "Se planer", en = "View plans" }

        "plan.manage" ->
            Locale.pick locale { nb = "Administrere planer", en = "Manage plans" }

        "flag.read" ->
            Locale.pick locale { nb = "Se flagg", en = "View flags" }

        "flag.write" ->
            Locale.pick locale { nb = "Endre flagg og utrullinger", en = "Change flags and rollouts" }

        "flag.publish" ->
            Locale.pick locale { nb = "Endre flagg i produksjon", en = "Change flags in production" }

        "invoice.read" ->
            Locale.pick locale { nb = "Se fakturaer", en = "View invoices" }

        "invoice.manage" ->
            Locale.pick locale { nb = "Administrere fakturaer", en = "Manage invoices" }

        "subscription.manage" ->
            Locale.pick locale { nb = "Administrere abonnementer", en = "Manage subscriptions" }

        "billing.run" ->
            Locale.pick locale { nb = "Kjøre fakturering", en = "Run billing" }

        "report.read" ->
            Locale.pick locale { nb = "Se rapporter", en = "View reports" }

        "audit.read" ->
            Locale.pick locale { nb = "Se plattformens revisjonslogg", en = "View the platform audit log" }

        "audit.export" ->
            Locale.pick locale { nb = "Eksportere revisjonsloggen", en = "Export the audit log" }

        "impersonate.start" ->
            Locale.pick locale { nb = "Se som medlem", en = "View as a member" }

        "impersonate.write" ->
            Locale.pick locale { nb = "Se som medlem med endringer", en = "View as a member with changes" }

        "delivery.read" ->
            Locale.pick locale { nb = "Se leveranser", en = "View deliveries" }

        "delivery.resend" ->
            Locale.pick locale { nb = "Sende leveranser på nytt", en = "Resend deliveries" }

        "platform.settings" ->
            Locale.pick locale { nb = "Endre plattforminnstillingene", en = "Change the platform settings" }

        _ ->
            key
