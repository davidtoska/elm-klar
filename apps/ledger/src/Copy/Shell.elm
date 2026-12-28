module Copy.Shell exposing
    ( aboutYou
    , appearance
    , backTo
    , checkingSession
    , demoUsersHint
    , demoUsersTitle
    , density
    , densityComfortable
    , densityCompact
    , densityNormal
    , email
    , english
    , goToStart
    , language
    , modeDark
    , modeLight
    , modeSystem
    , needs
    , noAccessText
    , norwegian
    , notFoundText
    , notifications
    , password
    , permissions
    , recordNotFound
    , recordNotFoundText
    , role
    , search
    , sessionEnded
    , signIn
    , signInFailed
    , signInIntro
    , signOut
    , signOutFailed
    , signedInAs
    , signingIn
    , switchDemoUser
    , switchFailed
    )

{-| The texts of the frame: sign-in, the user menu, settings and the two status pages.
-}

import Klar.Locale as Locale exposing (Locale)


signIn : Locale -> String
signIn locale =
    Locale.pick locale { nb = "Logg inn", en = "Sign in" }


signingIn : Locale -> String
signingIn locale =
    Locale.pick locale { nb = "Logger inn", en = "Signing in" }


switchDemoUser : Locale -> String
switchDemoUser locale =
    Locale.pick locale { nb = "Bytt demobruker", en = "Switch demo user" }


signOut : Locale -> String
signOut locale =
    Locale.pick locale { nb = "Logg ut", en = "Sign out" }


{-| Also when no answer came: then the server may have done it, or not.
-}
signOutFailed : Locale -> String
signOutFailed locale =
    Locale.pick locale { nb = "Du kan fortsatt være innlogget. Prøv å logge ut igjen.", en = "You may still be signed in. Try to sign out again." }


switchFailed : Locale -> String
switchFailed locale =
    Locale.pick locale { nb = "Kunne ikke bytte bruker", en = "Could not switch user" }


signInIntro : Locale -> String
signInIntro locale =
    Locale.pick locale { nb = "Regnskap og fakturering for et lite selskap.", en = "Accounting and invoicing for a small company." }


signInFailed : Locale -> String
signInFailed locale =
    Locale.pick locale { nb = "Innloggingen mislyktes", en = "Could not sign in" }


checkingSession : Locale -> String
checkingSession locale =
    Locale.pick locale { nb = "Sjekker innlogging", en = "Checking your session" }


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
    Locale.pick locale { nb = "Passordene står i README.md. Velg en bruker for å fylle ut e-posten.", en = "The passwords are in README.md. Choose a user to fill in the email." }


language : Locale -> String
language locale =
    Locale.pick locale { nb = "Språk", en = "Language" }


appearance : Locale -> String
appearance locale =
    Locale.pick locale { nb = "Utseende", en = "Appearance" }


density : Locale -> String
density locale =
    Locale.pick locale { nb = "Tetthet", en = "Density" }


densityCompact : Locale -> String
densityCompact locale =
    Locale.pick locale { nb = "Kompakt", en = "Compact" }


densityNormal : Locale -> String
densityNormal locale =
    Locale.pick locale { nb = "Normal", en = "Normal" }


densityComfortable : Locale -> String
densityComfortable locale =
    Locale.pick locale { nb = "Luftig", en = "Comfortable" }


aboutYou : Locale -> String
aboutYou locale =
    Locale.pick locale { nb = "Om deg", en = "About you" }


english : Locale -> String
english locale =
    Locale.pick locale { nb = "Engelsk", en = "English" }


norwegian : Locale -> String
norwegian locale =
    Locale.pick locale { nb = "Norsk", en = "Norwegian" }


modeLight : Locale -> String
modeLight locale =
    Locale.pick locale { nb = "Lys", en = "Light" }


modeDark : Locale -> String
modeDark locale =
    Locale.pick locale { nb = "Mørk", en = "Dark" }


modeSystem : Locale -> String
modeSystem locale =
    Locale.pick locale { nb = "Følg systemet", en = "Follow the system" }


signedInAs : Locale -> String
signedInAs locale =
    Locale.pick locale { nb = "Innlogget som", en = "Signed in as" }


role : Locale -> String
role locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


permissions : Locale -> String
permissions locale =
    Locale.pick locale { nb = "Rettigheter", en = "Permissions" }


backTo : Locale -> String -> String
backTo locale place =
    Locale.pick locale { nb = "Tilbake til " ++ place, en = "Back to " ++ place }


recordNotFound : Locale -> String
recordNotFound locale =
    Locale.pick locale { nb = "Finnes ikke", en = "Not found" }


recordNotFoundText : Locale -> String
recordNotFoundText locale =
    Locale.pick locale
        { nb = "Det er ingenting på denne adressen. Det kan være slettet, eller adressen er feil."
        , en = "There is nothing at this address. It may have been deleted, or the address is wrong."
        }


notFoundText : Locale -> String
notFoundText locale =
    Locale.pick locale
        { nb = "Adressen er ikke en side i Hovedbok. Sjekk adressen eller gå til startsiden."
        , en = "This address is not a page in Ledger. Check the address or go to the start page."
        }


noAccessText : Locale -> String
noAccessText locale =
    Locale.pick locale { nb = "Du har ikke tilgang til denne siden.", en = "You do not have access to this page." }


{-| "Needs the permission audit": which permission a forbidden page asks for.
-}
needs : Locale -> String -> String
needs locale permission =
    Locale.pick locale { nb = "Krever rettigheten «" ++ permission ++ "».", en = "Needs the permission \"" ++ permission ++ "\"." }


goToStart : Locale -> String
goToStart locale =
    Locale.pick locale { nb = "Gå til startsiden", en = "Go to the start page" }


search : Locale -> String
search locale =
    Locale.pick locale { nb = "Søk", en = "Search" }


notifications : Locale -> String
notifications locale =
    Locale.pick locale { nb = "Varsler", en = "Notifications" }


sessionEnded : Locale -> String
sessionEnded locale =
    Locale.pick locale { nb = "Økten din er utløpt. Logg inn igjen: arbeidet ditt er beholdt.", en = "Your session ended. Sign in again: your work is kept." }
