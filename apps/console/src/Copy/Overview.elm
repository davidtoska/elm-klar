module Copy.Overview exposing
    ( actionName
    , colJoined
    , colLastSeen
    , colMember
    , colMfa
    , colRole
    , colStatus
    , confirmLabel
    , dashboardIntro
    , factBillingEmail
    , factCountry
    , factCreated
    , factOrgNumber
    , factPlan
    , factSeats
    , factSlug
    , factVatId
    , facts
    , filterMfa
    , filterStatus
    , lifecycle
    , memberStatus
    , membersFilterLabel
    , membersIntro
    , membersTableLabel
    , mfaName
    , moreActions
    , neverSeen
    , noActivity
    , overviewIntro
    , reasonHint
    , reasonLabel
    , recentActivity
    , searchMembers
    , statActiveMembers
    , statMrr
    , statOpenInvoices
    , statPending
    , suspendedBy
    , tileActiveCaption
    , tileActiveTenants
    , tileInvitations
    , tileInvitationsCaption
    , tileMembers
    , tileMembersCaption
    , tileTrials
    , tileTrialsCaption
    , transitionDone
    , transitionMessage
    , transitionQuestion
    )

{-| The texts of the dashboard, the tenant overview and the Members list.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


dashboardIntro : Locale -> String
dashboardIntro locale =
    Locale.pick locale
        { nb = "Hvordan går det med plattformen akkurat nå."
        , en = "How the platform is doing right now."
        }


tileActiveTenants : Locale -> String
tileActiveTenants locale =
    Locale.pick locale { nb = "Aktive kunder", en = "Active tenants" }


tileActiveCaption : Locale -> Int -> String
tileActiveCaption locale total =
    Locale.pick locale
        { nb = "av " ++ Format.int locale total ++ " kunder totalt"
        , en = "of " ++ Format.int locale total ++ " tenants in all"
        }


tileTrials : Locale -> String
tileTrials locale =
    Locale.pick locale { nb = "Prøveperioder som slutter", en = "Trials ending" }


tileTrialsCaption : Locale -> Int -> String
tileTrialsCaption locale total =
    Locale.pick locale
        { nb = "innen 7 dager, av " ++ Format.int locale total ++ " prøveperioder"
        , en = "within 7 days, of " ++ Format.int locale total ++ " trials"
        }


tileMembers : Locale -> String
tileMembers locale =
    Locale.pick locale { nb = "Aktive medlemmer", en = "Active members" }


tileMembersCaption : Locale -> Int -> String
tileMembersCaption locale total =
    Locale.pick locale
        { nb = "av " ++ Format.int locale total ++ " medlemmer totalt"
        , en = "of " ++ Format.int locale total ++ " members in all"
        }


tileInvitations : Locale -> String
tileInvitations locale =
    Locale.pick locale { nb = "Ventende invitasjoner", en = "Pending invitations" }


tileInvitationsCaption : Locale -> Int -> String
tileInvitationsCaption locale old =
    Locale.pick locale
        { nb = Format.int locale old ++ " har ventet i over 3 dager"
        , en = Format.int locale old ++ " waiting for more than 3 days"
        }


overviewIntro : Locale -> String
overviewIntro locale =
    Locale.pick locale { nb = "Det viktigste om organisasjonen.", en = "The essentials of the organisation." }


facts : Locale -> String
facts locale =
    Locale.pick locale { nb = "Fakta", en = "Facts" }


lifecycle : Locale -> String
lifecycle locale =
    Locale.pick locale { nb = "Livssyklus", en = "Lifecycle" }


actionName : Locale -> String -> String
actionName locale event =
    case event of
        "activate" ->
            Locale.pick locale { nb = "Aktiver", en = "Activate" }

        "suspend" ->
            Locale.pick locale { nb = "Suspender", en = "Suspend" }

        "reactivate" ->
            Locale.pick locale { nb = "Gjenaktiver", en = "Reactivate" }

        "cancel" ->
            Locale.pick locale { nb = "Avslutt", en = "Cancel" }

        "restore" ->
            Locale.pick locale { nb = "Gjenopprett", en = "Restore" }

        "delete" ->
            Locale.pick locale { nb = "Slett", en = "Delete" }

        other ->
            other


statActiveMembers : Locale -> String
statActiveMembers locale =
    Locale.pick locale { nb = "Aktive medlemmer", en = "Active members" }


statMrr : Locale -> String
statMrr locale =
    Locale.pick locale { nb = "Månedlig inntekt (MRR)", en = "Monthly revenue (MRR)" }


statOpenInvoices : Locale -> String
statOpenInvoices locale =
    Locale.pick locale { nb = "Åpne fakturaer", en = "Open invoices" }


statPending : Locale -> String
statPending locale =
    Locale.pick locale { nb = "Ventende invitasjoner", en = "Pending invitations" }


suspendedBy : Locale -> String -> String -> String
suspendedBy locale reason by =
    Locale.pick locale
        { nb = "Suspendert av " ++ by ++ ": " ++ reason
        , en = "Suspended by " ++ by ++ ": " ++ reason
        }


factSlug : Locale -> String
factSlug locale =
    Locale.pick locale { nb = "Kortnavn", en = "Slug" }


factPlan : Locale -> String
factPlan locale =
    Locale.pick locale { nb = "Abonnement", en = "Plan" }


factCountry : Locale -> String
factCountry locale =
    Locale.pick locale { nb = "Land", en = "Country" }


factSeats : Locale -> String
factSeats locale =
    Locale.pick locale { nb = "Plasser", en = "Seats" }


factOrgNumber : Locale -> String
factOrgNumber locale =
    Locale.pick locale { nb = "Organisasjonsnummer", en = "Organisation number" }


factVatId : Locale -> String
factVatId locale =
    Locale.pick locale { nb = "MVA-nummer", en = "VAT id" }


factBillingEmail : Locale -> String
factBillingEmail locale =
    Locale.pick locale { nb = "E-post for faktura", en = "Billing email" }


factCreated : Locale -> String
factCreated locale =
    Locale.pick locale { nb = "Opprettet", en = "Created" }



-- MEMBERS


membersIntro : Locale -> String
membersIntro locale =
    Locale.pick locale
        { nb = "Alle som har tilgang til organisasjonen."
        , en = "Everyone with access to the organisation."
        }


membersTableLabel : Locale -> String
membersTableLabel locale =
    Locale.pick locale { nb = "Medlemmer", en = "Members" }


membersFilterLabel : Locale -> String
membersFilterLabel locale =
    Locale.pick locale { nb = "Filtrer medlemmer", en = "Filter members" }


searchMembers : Locale -> String
searchMembers locale =
    Locale.pick locale { nb = "Søk etter navn eller e-post", en = "Search by name or email" }


colMember : Locale -> String
colMember locale =
    Locale.pick locale { nb = "Medlem", en = "Member" }


colRole : Locale -> String
colRole locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


colStatus : Locale -> String
colStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


colMfa : Locale -> String
colMfa locale =
    Locale.pick locale { nb = "To-faktor", en = "Second factor" }


neverSeen : Locale -> String
neverSeen locale =
    Locale.pick locale { nb = "Aldri", en = "Never" }


colLastSeen : Locale -> String
colLastSeen locale =
    Locale.pick locale { nb = "Sist sett", en = "Last seen" }


colJoined : Locale -> String
colJoined locale =
    Locale.pick locale { nb = "Ble med", en = "Joined" }


filterStatus : Locale -> String
filterStatus locale =
    Locale.pick locale { nb = "Status", en = "Status" }


filterMfa : Locale -> String
filterMfa locale =
    Locale.pick locale { nb = "To-faktor", en = "Second factor" }


memberStatus : Locale -> String -> String
memberStatus locale status =
    case status of
        "active" ->
            Locale.pick locale { nb = "Aktiv", en = "Active" }

        _ ->
            Locale.pick locale { nb = "Deaktivert", en = "Deactivated" }


mfaName : Locale -> String -> String
mfaName locale kind =
    case kind of
        "totp" ->
            Locale.pick locale { nb = "Autentiseringsapp", en = "Authenticator app" }

        _ ->
            Locale.pick locale { nb = "Ingen", en = "None" }



-- LIFECYCLE ACTIONS AND RECENT ACTIVITY


recentActivity : Locale -> String
recentActivity locale =
    Locale.pick locale { nb = "Siste aktivitet", en = "Recent activity" }


noActivity : Locale -> String
noActivity locale =
    Locale.pick locale { nb = "Ingen endringer ennå.", en = "No changes yet." }


moreActions : Locale -> String
moreActions locale =
    Locale.pick locale { nb = "Flere handlinger", en = "More actions" }


transitionQuestion : Locale -> String -> String -> String
transitionQuestion locale event name =
    case event of
        "suspend" ->
            Locale.pick locale { nb = "Suspendere " ++ name ++ "?", en = "Suspend " ++ name ++ "?" }

        "cancel" ->
            Locale.pick locale { nb = "Avslutte " ++ name ++ "?", en = "Cancel " ++ name ++ "?" }

        "activate" ->
            Locale.pick locale { nb = "Aktivere " ++ name ++ "?", en = "Activate " ++ name ++ "?" }

        "reactivate" ->
            Locale.pick locale { nb = "Gjenaktivere " ++ name ++ "?", en = "Reactivate " ++ name ++ "?" }

        _ ->
            Locale.pick locale { nb = "Gjenopprette " ++ name ++ "?", en = "Restore " ++ name ++ "?" }


transitionMessage : Locale -> String -> String
transitionMessage locale event =
    case event of
        "suspend" ->
            Locale.pick locale { nb = "Medlemmene kan ikke logge inn mens organisasjonen er suspendert.", en = "Members cannot sign in while the tenant is suspended." }

        "cancel" ->
            Locale.pick locale { nb = "Abonnementet avsluttes, og dataene slettes etter 60 dager.", en = "The subscription ends, and the data is deleted after 60 days." }

        "restore" ->
            Locale.pick locale
                { nb = "Organisasjonen blir aktiv igjen. En periode som allerede er fakturert, fortsetter til den er over. Ellers starter en ny periode i dag, og den faktureres med en gang."
                , en = "The tenant becomes active again. A period that is already invoiced goes on until it ends. Otherwise a new period starts today and is invoiced at once."
                }

        _ ->
            Locale.pick locale { nb = "Organisasjonen blir aktiv igjen.", en = "The tenant becomes active again." }


{-| The confirm button of the dialog; "Cancel" alone would read like the dialog's own cancel.
-}
confirmLabel : Locale -> String -> String
confirmLabel locale event =
    if event == "cancel" then
        Locale.pick locale { nb = "Avslutt organisasjonen", en = "Cancel tenant" }

    else
        actionName locale event


reasonLabel : Locale -> String
reasonLabel locale =
    Locale.pick locale { nb = "Begrunnelse", en = "Reason" }


reasonHint : Locale -> String
reasonHint locale =
    Locale.pick locale { nb = "Minst 10 tegn. Vises i loggen og for kunden.", en = "At least 10 characters. Shown in the log and to the customer." }


transitionDone : Locale -> String -> String
transitionDone locale status =
    Locale.pick locale { nb = "Ny status: " ++ status ++ ".", en = "New status: " ++ status ++ "." }
