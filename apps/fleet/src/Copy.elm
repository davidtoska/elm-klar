module Copy exposing
    ( administration
    , appName
    , checkingSession
    , comfortable
    , compact
    , count
    , dark
    , dashboard
    , demoSynthetic
    , demoUsers
    , demoUsersHint
    , density
    , densityHint
    , email
    , fleet
    , historyHidden
    , language
    , languageHint
    , light
    , normal
    , notFoundBody
    , notFoundTitle
    , onlyForRole
    , operations
    , orders
    , otherDepot
    , password
    , pick
    , priority
    , refresh
    , reports
    , role
    , sessionExpired
    , settingsTitle
    , signIn
    , signInIntro
    , signInTitle
    , signOut
    , signOutFailed
    , status
    , statusLabel
    , switchDemoUser
    , switchFailed
    , themeMode
    , themeModeHint
    , vehicles
    , welcomeBack
    , wrongCredentials
    )

{-| The application's own texts that every page shares, in English and Norwegian: the shell,
sign-in, settings, the dashboard and the words of the server's fixed vocabulary. The texts of
the orders and vehicles lists are in `Copy.Orders`.

Every text is a function of the language; Klar's built-in texts follow `Settings.locale` on
their own, these are the texts Klar does not own.

-}

import Klar.Locale as Locale exposing (Locale)


{-| Norwegian first, then English.
-}
pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| A number with its word: one form for one, another for the rest. Norwegian first.
-}
count : Locale -> Int -> String -> String -> String -> String -> String
count locale n nbOne nbMany enOne enMany =
    String.fromInt n
        ++ " "
        ++ (if n == 1 then
                pick locale nbOne enOne

            else
                pick locale nbMany enMany
           )


{-| A record of a depot the dispatcher does not dispatch for: what the page says where its actions
would be.
-}
otherDepot : Locale -> String -> String
otherDepot locale depot =
    pick locale
        ("Dette tilhører " ++ depot ++ ". Du kan se det, ikke endre det.")
        ("This belongs to " ++ depot ++ ". You can see it, not change it.")


{-| The history comes from the audit log, which only some roles may read.
-}
historyHidden : Locale -> String
historyHidden locale =
    pick locale "Rollen din kan ikke se endringshistorikken." "Your role cannot see the history of changes."



-- SHELL


appName : Locale -> String
appName locale =
    pick locale "Fleet" "Fleet"


dashboard : Locale -> String
dashboard locale =
    pick locale "Oversikt" "Dashboard"


orders : Locale -> String
orders locale =
    pick locale "Ordrer" "Orders"


vehicles : Locale -> String
vehicles locale =
    pick locale "Kjøretøy" "Vehicles"


settingsTitle : Locale -> String
settingsTitle locale =
    pick locale "Innstillinger" "Settings"


operations : Locale -> String
operations locale =
    pick locale "Drift" "Operations"


fleet : Locale -> String
fleet locale =
    pick locale "Bilpark" "Fleet"


reports : Locale -> String
reports locale =
    pick locale "Rapporter" "Reports"


administration : Locale -> String
administration locale =
    pick locale "Innstillinger" "Preferences"


refresh : Locale -> String
refresh locale =
    pick locale "Oppdater" "Refresh"


signOut : Locale -> String
signOut locale =
    pick locale "Logg ut" "Sign out"


{-| Also when no answer came: then the server may have done it, or not.
-}
signOutFailed : Locale -> String
signOutFailed locale =
    pick locale "Du kan fortsatt være innlogget. Prøv å logge ut igjen." "You may still be signed in. Try to sign out again."


switchFailed : Locale -> String
switchFailed locale =
    pick locale "Kunne ikke bytte bruker" "Could not switch user"


switchDemoUser : Locale -> String
switchDemoUser locale =
    pick locale "Bytt demobruker" "Switch demo user"


demoSynthetic : Locale -> String
demoSynthetic locale =
    pick locale "Syntetiske data · lokal demo" "Synthetic data · local demo"


onlyForRole : Locale -> String
onlyForRole locale =
    pick locale "Denne siden er ikke tilgjengelig for din rolle." "This page is not available for your role."


notFoundTitle : Locale -> String
notFoundTitle locale =
    pick locale "Siden finnes ikke" "Page not found"


notFoundBody : Locale -> String
notFoundBody locale =
    pick locale "Adressen peker ikke på noen side i Fleet." "This address does not lead to a page in Fleet."



-- SIGN-IN


signInTitle : Locale -> String
signInTitle locale =
    pick locale "Logg inn i Fleet" "Sign in to Fleet"


signInIntro : Locale -> String
signInIntro locale =
    pick locale "Planlegg ruter, følg opp leveranser og hold flåten i gang." "Plan routes, follow deliveries and keep the fleet moving."


email : Locale -> String
email locale =
    pick locale "E-post" "Email"


password : Locale -> String
password locale =
    pick locale "Passord" "Password"


signIn : Locale -> String
signIn locale =
    pick locale "Logg inn" "Sign in"


checkingSession : Locale -> String
checkingSession locale =
    pick locale "Sjekker innloggingen" "Checking the session"


demoUsers : Locale -> String
demoUsers locale =
    pick locale "Demobrukere" "Demo users"


demoUsersHint : Locale -> String
demoUsersHint locale =
    pick locale "Velg en bruker for å fylle ut e-posten. Passordene står i README." "Choose a user to fill in the email. The passwords are in the README."


sessionExpired : Locale -> String
sessionExpired locale =
    pick locale "Økten er utløpt. Logg inn igjen." "Your session has ended. Sign in again."


wrongCredentials : Locale -> String
wrongCredentials locale =
    pick locale "E-post eller passord er feil." "Email or password is wrong."



-- SETTINGS


language : Locale -> String
language locale =
    pick locale "Språk" "Language"


languageHint : Locale -> String
languageHint locale =
    pick locale "Gjelder hele applikasjonen, også Klars egne tekster." "Applies to the whole application, including Klar's own texts."


themeMode : Locale -> String
themeMode locale =
    pick locale "Fargemodus" "Colour mode"


themeModeHint : Locale -> String
themeModeHint locale =
    pick locale "Lys, mørk eller etter systemet." "Light, dark or follow the system."


light : Locale -> String
light locale =
    pick locale "Lys" "Light"


dark : Locale -> String
dark locale =
    pick locale "Mørk" "Dark"


density : Locale -> String
density locale =
    pick locale "Tetthet" "Density"


densityHint : Locale -> String
densityHint locale =
    pick locale "Hvor tett tabeller og skjemaer pakkes." "How tightly tables and forms are packed."


compact : Locale -> String
compact locale =
    pick locale "Kompakt" "Compact"


normal : Locale -> String
normal locale =
    pick locale "Normal" "Normal"


comfortable : Locale -> String
comfortable locale =
    pick locale "Romslig" "Comfortable"



-- DASHBOARD


welcomeBack : Locale -> String -> String
welcomeBack locale name =
    pick locale ("Hei, " ++ name) ("Welcome back, " ++ name)



-- THE SERVER'S FIXED VOCABULARY


{-| The column heading "Status" (the words of the values are `status`).
-}
statusLabel : Locale -> String
statusLabel locale =
    pick locale "Status" "Status"


{-| The words of the server's fixed vocabulary: order and vehicle statuses and kinds.
-}
status : Locale -> String -> String
status locale value =
    case value of
        "new" ->
            pick locale "Ny" "New"

        "planned" ->
            pick locale "Planlagt" "Planned"

        "dispatched" ->
            pick locale "Sendt ut" "Dispatched"

        "delivered" ->
            pick locale "Levert" "Delivered"

        "failed" ->
            pick locale "Mislyktes" "Failed"

        "out" ->
            pick locale "Ute" "Out"

        "on_hold" ->
            pick locale "På vent" "On hold"

        "returned" ->
            pick locale "Returnert" "Returned"

        "cancelled" ->
            pick locale "Kansellert" "Cancelled"

        "in_service" ->
            pick locale "I drift" "In service"

        "workshop" ->
            pick locale "På verksted" "In the workshop"

        "cargo_bike" ->
            pick locale "Lastesykkel" "Cargo bike"

        "electric_van" ->
            pick locale "Elektrisk varebil" "Electric van"

        "box_truck" ->
            pick locale "Skapbil" "Box truck"

        "reefer_van" ->
            pick locale "Kjølebil (vare)" "Refrigerated van"

        "reefer_truck" ->
            pick locale "Kjølebil (lastebil)" "Refrigerated truck"

        "available" ->
            pick locale "Ledig" "Available"

        "maintenance" ->
            pick locale "På verksted" "In maintenance"

        "retired" ->
            pick locale "Utrangert" "Retired"

        "van" ->
            pick locale "Varebil" "Van"

        "truck" ->
            pick locale "Lastebil" "Truck"

        "refrigerated" ->
            pick locale "Kjølebil" "Refrigerated"

        "cargo-bike" ->
            pick locale "Lastesykkel" "Cargo bike"

        "draft" ->
            pick locale "Utkast" "Draft"

        "in_progress" ->
            pick locale "Underveis" "In progress"

        "completed" ->
            pick locale "Fullført" "Completed"

        "pending" ->
            pick locale "Venter" "Pending"

        "late" ->
            pick locale "For sen" "Late"

        "damaged" ->
            pick locale "Skadet" "Damaged"

        "open" ->
            pick locale "Åpen" "Open"

        "resolved" ->
            pick locale "Løst" "Resolved"

        "service" ->
            pick locale "Service" "Service"

        "inspection" ->
            pick locale "Kontroll" "Inspection"

        "repair" ->
            pick locale "Reparasjon" "Repair"

        "tires" ->
            pick locale "Dekk" "Tires"

        other ->
            other


priority : Locale -> String -> String
priority locale value =
    case value of
        "low" ->
            pick locale "Lav" "Low"

        "normal" ->
            pick locale "Normal" "Normal"

        "high" ->
            pick locale "Høy" "High"

        "express" ->
            pick locale "Ekspress" "Express"

        "critical" ->
            pick locale "Kritisk" "Critical"

        "urgent" ->
            pick locale "Haster" "Urgent"

        other ->
            other


role : Locale -> String -> String
role locale value =
    case value of
        "dispatcher" ->
            pick locale "Disponent" "Dispatcher"

        "driver" ->
            pick locale "Sjåfør" "Driver"

        "manager" ->
            pick locale "Leder" "Manager"

        "admin" ->
            pick locale "Administrator" "Administrator"

        "mechanic" ->
            pick locale "Mekaniker" "Mechanic"

        "viewer" ->
            pick locale "Leser" "Viewer"

        other ->
            other
