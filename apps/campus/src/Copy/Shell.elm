module Copy.Shell exposing
    ( aboutYou
    , appearance
    , checkingSession
    , demoUsersHint
    , demoUsersTitle
    , density
    , densityName
    , email
    , emailRequired
    , english
    , goToStart
    , language
    , modeDark
    , modeLight
    , modeSystem
    , navigation
    , needs
    , noAccessText
    , norwegian
    , notFoundText
    , notSwitched
    , password
    , passwordRequired
    , permissions
    , role
    , savedPreferences
    , signIn
    , signInFailed
    , signInIntro
    , signOut
    , signedInAs
    , signingIn
    , stillSignedIn
    , switchDemoUser
    , userMenu
    )

{-| The texts of the frame: sign-in, the user menu, settings and the two status pages.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme


signIn : Locale -> String
signIn locale =
    Locale.pick locale { nb = "Logg inn", en = "Sign in" }


signingIn : Locale -> String
signingIn locale =
    Locale.pick locale { nb = "Logger inn …", en = "Signing in …" }


switchDemoUser : Locale -> String
switchDemoUser locale =
    Locale.pick locale { nb = "Bytt demobruker", en = "Switch demo user" }


stillSignedIn : Locale -> String
stillSignedIn locale =
    Locale.pick locale { nb = "Du er fortsatt innlogget", en = "You are still signed in" }


notSwitched : Locale -> String
notSwitched locale =
    Locale.pick locale { nb = "Brukeren ble ikke byttet", en = "The user was not switched" }


signOut : Locale -> String
signOut locale =
    Locale.pick locale { nb = "Logg ut", en = "Sign out" }


signInIntro : Locale -> String
signInIntro locale =
    Locale.pick locale
        { nb = "Skolekontorets system for Solbakken International School."
        , en = "The school office system of Solbakken International School."
        }


signInFailed : Locale -> String
signInFailed locale =
    Locale.pick locale { nb = "Innloggingen mislyktes", en = "Sign-in failed" }


checkingSession : Locale -> String
checkingSession locale =
    Locale.pick locale { nb = "Sjekker innloggingen …", en = "Checking your session …" }


email : Locale -> String
email locale =
    Locale.pick locale { nb = "E-post", en = "Email" }


password : Locale -> String
password locale =
    Locale.pick locale { nb = "Passord", en = "Password" }


emailRequired : Locale -> String
emailRequired locale =
    Locale.pick locale { nb = "Skriv inn e-postadressen din.", en = "Enter your email address." }


passwordRequired : Locale -> String
passwordRequired locale =
    Locale.pick locale { nb = "Skriv inn passordet ditt.", en = "Enter your password." }


demoUsersTitle : Locale -> String
demoUsersTitle locale =
    Locale.pick locale { nb = "Demobrukere", en = "Demo users" }


demoUsersHint : Locale -> String
demoUsersHint locale =
    Locale.pick locale
        { nb = "Velg en person for å fylle ut e-posten. Passordet står i README."
        , en = "Choose a person to fill in the email. The password is in the README."
        }


userMenu : Locale -> String
userMenu locale =
    Locale.pick locale { nb = "Brukermeny", en = "User menu" }


navigation : Locale -> String
navigation locale =
    Locale.pick locale { nb = "Skolen", en = "School" }


language : Locale -> String
language locale =
    Locale.pick locale { nb = "Språk", en = "Language" }


english : Locale -> String
english _ =
    "English"


norwegian : Locale -> String
norwegian _ =
    "Norsk"


appearance : Locale -> String
appearance locale =
    Locale.pick locale { nb = "Utseende", en = "Appearance" }


modeLight : Locale -> String
modeLight locale =
    Locale.pick locale { nb = "Lys", en = "Light" }


modeDark : Locale -> String
modeDark locale =
    Locale.pick locale { nb = "Mørk", en = "Dark" }


modeSystem : Locale -> String
modeSystem locale =
    Locale.pick locale { nb = "Som systemet", en = "System" }


density : Locale -> String
density locale =
    Locale.pick locale { nb = "Tetthet", en = "Density" }


densityName : Locale -> Theme.Density -> String
densityName locale d =
    case d of
        Theme.Compact ->
            Locale.pick locale { nb = "Kompakt", en = "Compact" }

        Theme.Normal ->
            Locale.pick locale { nb = "Normal", en = "Normal" }

        Theme.Comfortable ->
            Locale.pick locale { nb = "Romslig", en = "Comfortable" }


savedPreferences : Locale -> String
savedPreferences locale =
    Locale.pick locale
        { nb = "Valgene dine lagres på serveren og i nettleseren."
        , en = "Your choices are kept on the server and in the browser."
        }


aboutYou : Locale -> String
aboutYou locale =
    Locale.pick locale { nb = "Om deg", en = "About you" }


signedInAs : Locale -> String
signedInAs locale =
    Locale.pick locale { nb = "Innlogget som", en = "Signed in as" }


role : Locale -> String
role locale =
    Locale.pick locale { nb = "Rolle", en = "Role" }


permissions : Locale -> String
permissions locale =
    Locale.pick locale { nb = "Tillatelser", en = "Permissions" }


noAccessText : Locale -> String
noAccessText locale =
    Locale.pick locale
        { nb = "Rollen din har ikke tilgang til denne siden."
        , en = "Your role may not open this page."
        }


needs : Locale -> String -> String
needs locale permission =
    Locale.pick locale { nb = "Krever tillatelsen ", en = "It needs the permission " } ++ permission ++ "."


notFoundText : Locale -> String
notFoundText locale =
    Locale.pick locale
        { nb = "Adressen er ikke en side i Campus."
        , en = "This address is not a page in Campus."
        }


goToStart : Locale -> String
goToStart locale =
    Locale.pick locale { nb = "Gå til startsiden", en = "Go to the start page" }
