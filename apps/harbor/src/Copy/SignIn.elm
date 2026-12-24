module Copy.SignIn exposing (fictional, intro, lead, pickUser, signInToContinue)

{-| Texts of the sign-in page.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale en nb =
    Locale.pick locale { en = en, nb = nb }


lead : Locale -> String
lead locale =
    pick locale "Clear commitments. Connected operations." "Klare avtaler. Sammenhengende drift."


intro : Locale -> String
intro locale =
    pick locale "From the first customer request to the final delivery. A shared workspace for the people who make work happen." "Fra kundens første forespørsel til siste levering. Et felles arbeidsområde for dem som får arbeidet gjort."


signInToContinue : Locale -> String
signInToContinue locale =
    pick locale "Sign in to continue." "Logg inn for å fortsette."


fictional : Locale -> String
fictional locale =
    pick locale "All people, documents and transactions are fictional. Persona selection is a local demo feature; permissions are checked by the Go service on every request." "Alle personer, dokumenter og transaksjoner er oppdiktet. Valg av demobruker finnes bare i demoen; serveren kontrollerer rettighetene ved hver forespørsel."


pickUser : Locale -> String
pickUser locale =
    pick locale "Choose one to fill in the address. Demo passwords are listed in the README (harbor-<role>-1)." "Velg en for å fylle inn adressen. Demopassordene står i README (harbor-<rolle>-1)."
