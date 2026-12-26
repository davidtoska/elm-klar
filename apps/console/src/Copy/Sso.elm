module Copy.Sso exposing
    ( activate
    , activateIntro
    , activateTitle
    , active
    , backToSecurity
    , certificate
    , certificateHint
    , certificateState
    , changedMeanwhile
    , chooseMember
    , compareAndChoose
    , configureIntro
    , configureTitle
    , continueWith
    , deactivate
    , deactivateMessage
    , deactivateQuestion
    , deactivated
    , domainsUsed
    , enforce
    , enforceIntro
    , enforceMessage
    , enforceQuestion
    , enforceTitle
    , enforced
    , enforcedNow
    , entityId
    , entityIdHint
    , expires
    , fingerprint
    , intro
    , lastTest
    , neverTested
    , noDomains
    , notIncluded
    , notManaged
    , openProvider
    , outside
    , outsideMore
    , ownersKeep
    , providerGone
    , providerGoneTitle
    , providerIntro
    , providerTitle
    , relax
    , relaxMessage
    , relaxQuestion
    , relaxed
    , runTest
    , save
    , saved
    , seePlans
    , sessionsStay
    , signedIn
    , ssoUrl
    , steps
    , subject
    , testIntro
    , testResult
    , testTitle
    , title
    , usePassword
    , validFrom
    )

{-| Texts of the Single sign-on screen (47) and of the simulated identity provider (E7).
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


title : Locale -> String
title locale =
    pick locale "Enkel pålogging" "Single sign-on"


intro : Locale -> String
intro locale =
    pick locale
        "La medlemmene logge inn med organisasjonens egen identitetsleverandør."
        "Let members sign in with the organisation's own identity provider."


steps : Locale -> List String
steps locale =
    [ configureTitle locale, testTitle locale, activateTitle locale, enforceTitle locale ]


configureTitle : Locale -> String
configureTitle locale =
    pick locale "Sett opp" "Configure"


configureIntro : Locale -> String
configureIntro locale =
    pick locale
        "Du finner disse verdiene hos identitetsleverandøren. Når du lagrer, blir tilkoblingen et utkast som må testes på nytt."
        "Your identity provider shows these values. A saved connection is a draft and has to be tested again."


entityId : Locale -> String
entityId locale =
    pick locale "Entitets-ID" "Entity ID"


entityIdHint : Locale -> String
entityIdHint locale =
    pick locale "Kalles også utsteder (issuer)." "Also called the issuer."


ssoUrl : Locale -> String
ssoUrl locale =
    pick locale "Innloggingsadresse" "Sign-in address"


certificate : Locale -> String
certificate locale =
    pick locale "Sertifikat (PEM)" "Certificate (PEM)"


certificateHint : Locale -> String
certificateHint locale =
    pick locale
        "Lim inn hele teksten, fra BEGIN CERTIFICATE til END CERTIFICATE."
        "Paste the whole text, from BEGIN CERTIFICATE to END CERTIFICATE."


save : Locale -> String
save locale =
    pick locale "Lagre tilkoblingen" "Save connection"


saved : Locale -> String
saved locale =
    pick locale "Tilkoblingen er lagret. Test den før du aktiverer." "The connection is saved. Test it before you activate it."


subject : Locale -> String
subject locale =
    pick locale "Utstedt til" "Subject"


fingerprint : Locale -> String
fingerprint locale =
    pick locale "Fingeravtrykk (SHA-256)" "Fingerprint (SHA-256)"


validFrom : Locale -> String
validFrom locale =
    pick locale "Gyldig fra" "Valid from"


expires : Locale -> String
expires locale =
    pick locale "Utløper" "Expires"


certificateState : Locale -> String -> String
certificateState locale state =
    case state of
        "valid" ->
            pick locale "Gyldig" "Valid"

        "expiring" ->
            pick locale "Utløper snart" "Expires soon"

        "expired" ->
            pick locale "Utløpt" "Expired"

        _ ->
            pick locale "Ikke gyldig ennå" "Not valid yet"


testTitle : Locale -> String
testTitle locale =
    pick locale "Test" "Test"


testIntro : Locale -> String
testIntro locale =
    pick locale
        "Testen leser sertifikatet og kontrollerer datoene. Et utløpt sertifikat blir avvist."
        "The test reads the certificate and checks its dates. An expired certificate is refused."


runTest : Locale -> String
runTest locale =
    pick locale "Kjør testen" "Run test"


neverTested : Locale -> String
neverTested locale =
    pick locale "Tilkoblingen er ikke testet." "The connection has not been tested."


lastTest : Locale -> String -> String
lastTest locale at =
    pick locale "Sist testet " "Last tested " ++ at


testResult : Locale -> String -> String
testResult locale result =
    case result of
        "passed" ->
            pick locale "Testen besto." "The test passed."

        "expiring" ->
            pick locale
                "Testen besto, men sertifikatet utløper om mindre enn 30 dager. Bytt det i god tid."
                "The test passed, but the certificate expires in less than 30 days. Replace it in good time."

        "expired" ->
            pick locale "Testen feilet: sertifikatet er utløpt." "The test failed: the certificate has expired."

        "notYetValid" ->
            pick locale "Testen feilet: sertifikatet er ikke gyldig ennå." "The test failed: the certificate is not valid yet."

        _ ->
            pick locale "Testen feilet: sertifikatet kan ikke leses." "The test failed: the certificate cannot be read."


activateTitle : Locale -> String
activateTitle locale =
    pick locale "Aktiver" "Activate"


activateIntro : Locale -> String
activateIntro locale =
    pick locale
        "En aktiv tilkobling gir medlemmene en egen innloggingsside. Passord virker fortsatt."
        "An active connection gives members their own sign-in page. Passwords still work."


activate : Locale -> String
activate locale =
    pick locale "Aktiver tilkoblingen" "Activate connection"


active : Locale -> String
active locale =
    pick locale "Tilkoblingen er aktiv." "The connection is active."


deactivate : Locale -> String
deactivate locale =
    pick locale "Deaktiver" "Deactivate"


deactivateQuestion : Locale -> String
deactivateQuestion locale =
    pick locale "Deaktivere enkel pålogging?" "Deactivate single sign-on?"


deactivateMessage : Locale -> String
deactivateMessage locale =
    pick locale
        "Innloggingssiden slutter å virke. Medlemmene logger inn med passord igjen."
        "The sign-in page stops working. Members sign in with a password again."


deactivated : Locale -> String
deactivated locale =
    pick locale "Enkel pålogging er deaktivert." "Single sign-on is deactivated."


openProvider : Locale -> String
openProvider locale =
    pick locale "Innloggingsside for medlemmer" "Sign-in page for members"


enforceTitle : Locale -> String
enforceTitle locale =
    pick locale "Krev" "Require"


enforceIntro : Locale -> String
enforceIntro locale =
    pick locale
        "Når enkel pålogging er påkrevd, blir passord avvist for alle medlemmer unntatt eierne."
        "When single sign-on is required, passwords are refused for every member except the owners."


enforce : Locale -> String
enforce locale =
    pick locale "Krev enkel pålogging" "Require single sign-on"


enforceQuestion : Locale -> String
enforceQuestion locale =
    pick locale "Kreve enkel pålogging?" "Require single sign-on?"


enforceMessage : Locale -> String
enforceMessage locale =
    pick locale "Fra nå av avvises passordet ved innlogging." "From now on a password is refused at sign-in."


ownersKeep : Locale -> String
ownersKeep locale =
    pick locale "Eierne beholder passordet, så ingen feil hos leverandøren kan låse dere ute." "Owners keep their password, so a fault at the provider cannot lock you out."


sessionsStay : Locale -> String
sessionsStay locale =
    pick locale "Økter som allerede er åpne, fortsetter til de utløper." "Sessions that are already open go on until they end."


enforced : Locale -> String
enforced locale =
    pick locale "Enkel pålogging er nå påkrevd." "Single sign-on is now required."


{-| Someone else changed what the person is writing, and that came with a new reading, not with a refused save.
-}
compareAndChoose : Locale -> String
compareAndChoose locale =
    pick locale "Noen andre har endret tilkoblingen. Sammenlign og velg." "Someone else changed the connection. Compare and choose."


changedMeanwhile : Locale -> String
changedMeanwhile locale =
    pick locale "Noen andre har endret tilkoblingen. Den vises nå slik den er lagret." "Someone else changed the connection. It is now shown as it is saved."


enforcedNow : Locale -> String
enforcedNow locale =
    pick locale
        "Enkel pålogging er påkrevd. Slutt å kreve den hvis du vil endre tilkoblingen."
        "Single sign-on is required. Stop requiring it if you want to change the connection."


relax : Locale -> String
relax locale =
    pick locale "Slutt å kreve" "Stop requiring"


relaxQuestion : Locale -> String
relaxQuestion locale =
    pick locale "Slutte å kreve enkel pålogging?" "Stop requiring single sign-on?"


relaxMessage : Locale -> String
relaxMessage locale =
    pick locale "Medlemmene kan logge inn med passord igjen." "Members can sign in with a password again."


relaxed : Locale -> String
relaxed locale =
    pick locale "Enkel pålogging er ikke lenger påkrevd." "Single sign-on is no longer required."


domainsUsed : Locale -> List String -> String
domainsUsed locale names =
    pick locale "Bekreftede domener: " "Verified domains: " ++ String.join ", " names


noDomains : Locale -> String
noDomains locale =
    pick locale
        "Ingen bekreftede domener. Bekreft et domene under Sikkerhet først."
        "No verified domains. Verify a domain under Security first."


outside : Locale -> Int -> String
outside locale count =
    if count == 0 then
        pick locale "Alle aktive medlemmer har adresse i et bekreftet domene." "Every active member has an address in a verified domain."

    else if count == 1 then
        pick locale "1 medlem har adresse utenfor de bekreftede domenene:" "1 member has an address outside the verified domains:"

    else
        Format.int locale count
            ++ pick locale " medlemmer har adresse utenfor de bekreftede domenene:" " members have an address outside the verified domains:"


outsideMore : Locale -> Int -> String
outsideMore locale count =
    pick locale "og " "and " ++ Format.int locale count ++ pick locale " til" " more"


notIncluded : Locale -> String
notIncluded locale =
    pick locale "Planen til organisasjonen inkluderer ikke enkel pålogging." "The organisation's plan does not include single sign-on."


seePlans : Locale -> String
seePlans locale =
    pick locale "Se planene" "See the plans"


notManaged : Locale -> String
notManaged locale =
    pick locale "Bare en eier kan endre enkel pålogging." "Only an owner can change single sign-on."


continueWith : Locale -> String
continueWith locale =
    pick locale "Fortsett med enkel pålogging" "Continue with SSO"


providerTitle : Locale -> String
providerTitle locale =
    pick locale "Simulert identitetsleverandør" "Simulated identity provider"


providerIntro : Locale -> String -> String
providerIntro locale name =
    pick locale
        ("Denne siden etterligner innloggingen til " ++ name ++ ". Ingenting forlater maskinen.")
        ("This page stands in for the sign-in of " ++ name ++ ". Nothing leaves the machine.")


chooseMember : Locale -> String
chooseMember locale =
    pick locale "Velg hvem du logger inn som" "Choose who signs in"


providerGoneTitle : Locale -> String
providerGoneTitle locale =
    pick locale "Ingen enkel pålogging her" "No single sign-on here"


providerGone : Locale -> String
providerGone locale =
    pick locale
        "Organisasjonen har ingen aktiv tilkobling, eller adressen er feil."
        "The organisation has no active connection, or the address is wrong."


signedIn : Locale -> String
signedIn locale =
    pick locale "Du er allerede logget inn. Logg ut for å logge inn som en annen." "You are already signed in. Sign out to sign in as someone else."


usePassword : Locale -> String
usePassword locale =
    pick locale "Logg inn med passord i stedet" "Sign in with a password instead"


backToSecurity : Locale -> String
backToSecurity locale =
    pick locale "Sikkerhet" "Security"
