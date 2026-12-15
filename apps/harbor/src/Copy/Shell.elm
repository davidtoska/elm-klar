module Copy.Shell exposing
    ( accountMenu
    , appName
    , comfortableHint
    , dark
    , densityHint
    , densityTitle
    , goHome
    , languageHint
    , languageTitle
    , light
    , modeHint
    , modeTitle
    , needsPermission
    , noAccessBody
    , noAccessTitle
    , normal
    , notFoundBody
    , notFoundTitle
    , profile
    , profileHint
    , signedInAs
    , switchDemoUser
    , system
    , themeLine
    , welcome
    )

{-| Texts of the shell, the settings page and the two edge pages.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


appName : String
appName =
    "Harbor"


accountMenu : Locale -> String
accountMenu locale =
    pick locale "Account menu" "Kontomeny"


switchDemoUser : Locale -> String
switchDemoUser locale =
    pick locale "Switch demo user" "Bytt demobruker"


welcome : Locale -> String -> String
welcome locale name =
    pick locale ("Good work starts here, " ++ name ++ ".") ("God jobbing starter her, " ++ name ++ ".")


signedInAs : Locale -> String -> String -> String -> String
signedInAs locale organisation name role =
    organisation ++ " · " ++ name ++ " · " ++ role ++ " · " ++ pick locale "Synthetic data · local demo" "Syntetiske data · lokal demo"


goHome : Locale -> String
goHome locale =
    pick locale "Go to My work" "Gå til Mitt arbeid"


notFoundTitle : Locale -> String
notFoundTitle locale =
    pick locale "Page not found" "Siden finnes ikke"


notFoundBody : Locale -> String -> String
notFoundBody locale path =
    pick locale ("Nothing in Harbor has the address " ++ path ++ ". Check the address or go back to your work.") ("Ingenting i Harbor har adressen " ++ path ++ ". Kontroller adressen eller gå tilbake til arbeidet ditt.")


noAccessTitle : Locale -> String
noAccessTitle locale =
    pick locale "No access" "Ingen tilgang"


noAccessBody : Locale -> String
noAccessBody locale =
    pick locale "Your role does not include this screen." "Rollen din gir ikke tilgang til denne siden."


needsPermission : Locale -> String -> String
needsPermission locale permission =
    pick locale ("It needs the permission " ++ permission ++ ".") ("Den krever tilgangen " ++ permission ++ ".")


languageTitle : Locale -> String
languageTitle locale =
    pick locale "Language" "Språk"


languageHint : Locale -> String
languageHint locale =
    pick locale "The language of every text, date and amount. Saved for you." "Språket for alle tekster, datoer og beløp. Lagres for deg."


modeTitle : Locale -> String
modeTitle locale =
    pick locale "Appearance" "Utseende"


modeHint : Locale -> String
modeHint locale =
    pick locale "Light, dark, or follow the device." "Lyst, mørkt, eller følg enheten."


light : Locale -> String
light locale =
    pick locale "Light" "Lyst"


dark : Locale -> String
dark locale =
    pick locale "Dark" "Mørkt"


system : Locale -> String
system locale =
    pick locale "System" "System"


densityTitle : Locale -> String
densityTitle locale =
    pick locale "Density" "Tetthet"


densityHint : Locale -> String
densityHint locale =
    pick locale "How much fits on a screen." "Hvor mye som får plass på en skjerm."


normal : Locale -> String
normal locale =
    pick locale "Normal" "Normal"


comfortableHint : Locale -> String
comfortableHint locale =
    pick locale "Comfortable gives lists more air." "Romslig gir listene mer luft."


profile : Locale -> String
profile locale =
    pick locale "Profile" "Profil"


profileHint : Locale -> String
profileHint locale =
    pick locale "Who you are signed in as. Your role decides what you can open." "Hvem du er logget inn som. Rollen din avgjør hva du kan åpne."


themeLine : Locale -> String
themeLine locale =
    pick locale "Theme: Ocean (fixed for Harbor)" "Tema: Ocean (fast for Harbor)"
