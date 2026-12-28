module Copy exposing
    ( apiKeyNew
    , apiKeys
    , appName
    , appearance
    , auditLog
    , checkingSession
    , country
    , dashboard
    , demoCustomers
    , demoStaff
    , demoUsersHint
    , demoUsersTitle
    , editTenant
    , email
    , goToStart
    , invitations
    , inviteMembers
    , member
    , members
    , navOrganisation
    , navPlatform
    , navSettings
    , needs
    , newTenant
    , noAccess
    , noAccessText
    , notFound
    , notFoundText
    , overview
    , password
    , planName
    , profile
    , readOnlyPage
    , retry
    , roleName
    , roleTitle
    , roles
    , sessionEnded
    , signIn
    , signInFailed
    , signInIntro
    , signOut
    , signOutFailed
    , signingIn
    , statusName
    , supportAccess
    , supportSessions
    , switchFailed
    , switchTo
    , tenantRoleName
    , tenants
    , undo
    , userMenu
    )

{-| The texts several pages share, one function per text (COMMON 1.13): the application name,
the frame, the sign-in, the status pages and the names of codes the server sends.
-}

import Klar.Locale as Locale exposing (Locale)


appName : Locale -> String
appName _ =
    "Console"


navPlatform : Locale -> String
navPlatform locale =
    Locale.pick locale { nb = "Plattform", en = "Platform" }


tenants : Locale -> String
tenants locale =
    Locale.pick locale { nb = "Kunder", en = "Tenants" }


signIn : Locale -> String
signIn locale =
    Locale.pick locale { nb = "Logg inn", en = "Sign in" }


signingIn : Locale -> String
signingIn locale =
    Locale.pick locale { nb = "Logger inn", en = "Signing in" }


signOut : Locale -> String
signOut locale =
    Locale.pick locale { nb = "Logg ut", en = "Sign out" }


{-| Also when no answer came: then the server may have done it, or not.
-}
signOutFailed : Locale -> String -> String
signOutFailed locale why =
    Locale.pick locale { nb = "Du kan fortsatt være innlogget. Prøv å logge ut igjen. ", en = "You may still be signed in. Try to sign out again. " } ++ why


switchFailed : Locale -> String -> String
switchFailed locale why =
    Locale.pick locale { nb = "Kunne ikke bytte bruker. ", en = "Could not switch user. " } ++ why


userMenu : Locale -> String
userMenu locale =
    Locale.pick locale { nb = "Brukermeny", en = "User menu" }


signInIntro : Locale -> String
signInIntro locale =
    Locale.pick locale { nb = "Administrasjonskonsollen til Fjordbase AS.", en = "The admin console of Fjordbase AS." }


signInFailed : Locale -> String
signInFailed locale =
    Locale.pick locale { nb = "Innloggingen mislyktes", en = "Could not sign in" }


sessionEnded : Locale -> String
sessionEnded locale =
    Locale.pick locale { nb = "Økten din er avsluttet. Logg inn igjen.", en = "Your session has ended. Sign in again." }


checkingSession : Locale -> String
checkingSession locale =
    Locale.pick locale { nb = "Sjekker innloggingen", en = "Checking your session" }


email : Locale -> String
email locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


password : Locale -> String
password locale =
    Locale.pick locale { nb = "Passord", en = "Password" }


demoUsersTitle : Locale -> String
demoUsersTitle locale =
    Locale.pick locale { nb = "Demobrukere", en = "Demo users" }


demoUsersHint : Locale -> String
demoUsersHint locale =
    Locale.pick locale { nb = "Velg en person for å fylle ut skjemaet.", en = "Pick a person to fill in the form." }


demoStaff : Locale -> String
demoStaff locale =
    Locale.pick locale { nb = "Fjordbase-ansatte", en = "Fjordbase staff" }


demoCustomers : Locale -> String -> String
demoCustomers locale tenant =
    Locale.pick locale { nb = "Kunde: ", en = "Customer: " } ++ tenant


notFound : Locale -> String
notFound locale =
    Locale.pick locale { nb = "Fant ikke siden", en = "Not found" }


notFoundText : Locale -> String
notFoundText locale =
    Locale.pick locale { nb = "Adressen er ikke en side i Console.", en = "This address is not a page in Console." }


noAccess : Locale -> String
noAccess locale =
    Locale.pick locale { nb = "Ingen tilgang", en = "No access" }


noAccessText : Locale -> String
noAccessText locale =
    Locale.pick locale { nb = "Rollen din har ikke tilgang til denne siden.", en = "Your role may not open this page." }


{-| Above the controls that are disabled for the role.
-}
readOnlyPage : Locale -> String
readOnlyPage locale =
    Locale.pick locale { nb = "Rollen din kan se denne siden, men ikke endre alt på den. Det du ikke kan bruke, er grått.", en = "Your role can see this page but not change everything on it. What you cannot use is grey." }


needs : Locale -> String -> String
needs locale permission =
    Locale.pick locale { nb = "Krever tillatelsen \"" ++ permission ++ "\".", en = "It needs the permission \"" ++ permission ++ "\"." }


goToStart : Locale -> String
goToStart locale =
    Locale.pick locale { nb = "Til startsiden", en = "Go to the start" }


retry : Locale -> String
retry locale =
    Locale.pick locale { nb = "Prøv igjen", en = "Try again" }


{-| The name of a staff role (the code the server sends); a member's role name comes from the server.
-}
roleName : Locale -> String -> String
roleName locale role =
    case role of
        "admin" ->
            Locale.pick locale { nb = "Administrator", en = "Administrator" }

        "support" ->
            "Support"

        "billing" ->
            Locale.pick locale { nb = "Fakturering", en = "Billing" }

        "engineer" ->
            Locale.pick locale { nb = "Utvikler", en = "Engineer" }

        "viewer" ->
            Locale.pick locale { nb = "Leser", en = "Viewer" }

        other ->
            other


{-| The name of a tenant role as a person reads it. The server stores the five system roles with
their English names (a tenant cannot give a custom role one of those names); custom roles are the
tenant's own words and stay as written.
-}
tenantRoleName : Locale -> String -> String
tenantRoleName locale name =
    case name of
        "Owner" ->
            Locale.pick locale { nb = "Eier", en = "Owner" }

        "Admin" ->
            Locale.pick locale { nb = "Administrator", en = "Admin" }

        "Developer" ->
            Locale.pick locale { nb = "Utvikler", en = "Developer" }

        "Billing" ->
            Locale.pick locale { nb = "Fakturering", en = "Billing" }

        "Member" ->
            Locale.pick locale { nb = "Medlem", en = "Member" }

        other ->
            other


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "trial" ->
            Locale.pick locale { nb = "Prøveperiode", en = "Trial" }

        "active" ->
            Locale.pick locale { nb = "Aktiv", en = "Active" }

        "suspended" ->
            Locale.pick locale { nb = "Suspendert", en = "Suspended" }

        "cancelled" ->
            Locale.pick locale { nb = "Avsluttet", en = "Cancelled" }

        "pendingDeletion" ->
            Locale.pick locale { nb = "Slettes snart", en = "Pending deletion" }

        other ->
            other


planName : Locale -> String -> String
planName _ plan =
    case plan of
        "free" ->
            "Free"

        "starter" ->
            "Starter"

        "growth" ->
            "Growth"

        "scale" ->
            "Scale"

        "enterprise" ->
            "Enterprise"

        other ->
            other


country : Locale -> String -> String
country locale code =
    case code of
        "NO" ->
            Locale.pick locale { nb = "Norge", en = "Norway" }

        "SE" ->
            Locale.pick locale { nb = "Sverige", en = "Sweden" }

        "DK" ->
            Locale.pick locale { nb = "Danmark", en = "Denmark" }

        "DE" ->
            Locale.pick locale { nb = "Tyskland", en = "Germany" }

        "GB" ->
            Locale.pick locale { nb = "Storbritannia", en = "United Kingdom" }

        "US" ->
            Locale.pick locale { nb = "USA", en = "United States" }

        "NL" ->
            Locale.pick locale { nb = "Nederland", en = "Netherlands" }

        "FI" ->
            Locale.pick locale { nb = "Finland", en = "Finland" }

        other ->
            other


dashboard : Locale -> String
dashboard locale =
    Locale.pick locale { nb = "Oversikt", en = "Dashboard" }


overview : Locale -> String
overview locale =
    Locale.pick locale { nb = "Organisasjon", en = "Overview" }


editTenant : Locale -> String
editTenant locale =
    Locale.pick locale { nb = "Rediger organisasjon", en = "Edit tenant" }


newTenant : Locale -> String
newTenant locale =
    Locale.pick locale { nb = "Ny organisasjon", en = "New tenant" }


member : Locale -> String
member locale =
    Locale.pick locale { nb = "Medlem", en = "Member" }


undo : Locale -> String
undo locale =
    Locale.pick locale { nb = "Angre", en = "Undo" }


invitations : Locale -> String
invitations locale =
    Locale.pick locale { nb = "Invitasjoner", en = "Invitations" }


apiKeys : Locale -> String
apiKeys locale =
    Locale.pick locale { nb = "API-nøkler", en = "API keys" }


apiKeyNew : Locale -> String
apiKeyNew locale =
    Locale.pick locale { nb = "Ny API-nøkkel", en = "New API key" }


inviteMembers : Locale -> String
inviteMembers locale =
    Locale.pick locale { nb = "Inviter medlemmer", en = "Invite members" }


supportAccess : Locale -> String
supportAccess locale =
    Locale.pick locale { nb = "Støttetilgang", en = "Support access" }


supportSessions : Locale -> String
supportSessions locale =
    Locale.pick locale { nb = "Støttesesjoner", en = "Support sessions" }


auditLog : Locale -> String
auditLog locale =
    Locale.pick locale { nb = "Revisjonslogg", en = "Audit log" }


roles : Locale -> String
roles locale =
    Locale.pick locale { nb = "Roller og tilganger", en = "Roles and permissions" }


roleTitle : Locale -> String
roleTitle locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


members : Locale -> String
members locale =
    Locale.pick locale { nb = "Medlemmer", en = "Members" }


profile : Locale -> String
profile locale =
    Locale.pick locale { nb = "Profil", en = "Profile" }


appearance : Locale -> String
appearance locale =
    Locale.pick locale { nb = "Utseende", en = "Appearance" }


navOrganisation : Locale -> String
navOrganisation locale =
    Locale.pick locale { nb = "Organisasjonen min", en = "My organisation" }


navSettings : Locale -> String
navSettings locale =
    Locale.pick locale { nb = "Innstillinger", en = "Settings" }


switchTo : Locale -> String -> String
switchTo locale name =
    Locale.pick locale { nb = "Bytt til " ++ name, en = "Switch to " ++ name }
