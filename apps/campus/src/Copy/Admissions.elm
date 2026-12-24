module Copy.Admissions exposing (documentName, longText, sourceName, stageName)

{-| The words of admissions that more than one page uses, in both languages.
-}

import Klar.Locale as Locale exposing (Locale)


say : Locale -> String -> String -> String
say locale nb en =
    Locale.pick locale { nb = nb, en = en }


stageName : Locale -> String -> String
stageName locale stage =
    case stage of
        "inquiry" ->
            say locale "Forespørsel" "Inquiry"

        "applied" ->
            say locale "Søkt" "Applied"

        "reviewing" ->
            say locale "Vurderes" "Reviewing"

        "interview" ->
            say locale "Intervju" "Interview"

        "waitlisted" ->
            say locale "Venteliste" "Waitlisted"

        "offered" ->
            say locale "Tilbud" "Offered"

        "accepted" ->
            say locale "Takket ja" "Accepted"

        "enrolled" ->
            say locale "Tatt opp" "Enrolled"

        "declined" ->
            say locale "Avslag" "Declined"

        "withdrawn" ->
            say locale "Trukket" "Withdrawn"

        other ->
            other


documentName : Locale -> String -> String
documentName locale kind =
    case kind of
        "form" ->
            say locale "Søknadsskjema" "Application form"

        "birthCertificate" ->
            say locale "Fødselsattest" "Birth certificate"

        "schoolReport" ->
            say locale "Karakterutskrift" "School report"

        "reference" ->
            say locale "Referanse" "Reference"

        "photo" ->
            say locale "Bilde" "Photo"

        other ->
            other


sourceName : Locale -> String -> String
sourceName locale source =
    case source of
        "web" ->
            say locale "Nettsiden" "Website"

        "referral" ->
            say locale "Anbefaling" "Referral"

        "fair" ->
            say locale "Skolemesse" "School fair"

        "sibling" ->
            say locale "Søsken" "Sibling"

        other ->
            other


{-| Why a move is refused before it is sent.
-}
longText : Locale -> { illegal : String -> String -> String, decide : String }
longText locale =
    { illegal =
        \from to ->
            say locale
                ("En søknad kan ikke gå fra " ++ stageName locale from ++ " til " ++ stageName locale to ++ ".")
                ("An application cannot go from " ++ stageName locale from ++ " to " ++ stageName locale to ++ ".")
    , decide = say locale "Bare en administrator avgjør tilbud og avslag." "Only an administrator decides offers and refusals."
    }
