module Copy.Security exposing
    ( addDomain
    , allowedIps
    , allowedIpsHint
    , changePassword
    , codeLabel
    , codeTitle
    , colDomain
    , colRecord
    , colStatus
    , colUser
    , currentPassword
    , demoLabel
    , domainName
    , domainStatus
    , domainsTitle
    , enrolIntro
    , enrolTitle
    , gracedays
    , idleMinutes
    , impact
    , ipsTitle
    , mfaTitle
    , minLength
    , navSecurity
    , newPassword
    , noDomains
    , noSessions
    , passwordChanged
    , passwordTitle
    , remove
    , requireMfa
    , revoke
    , save
    , saved
    , secretLabel
    , sessionHours
    , sessionsRuleTitle
    , sessionsTitle
    , startEnrol
    , txtHint
    , verify
    , verifyCode
    )

{-| Texts of the Security screen (41), the second-factor page and the password form (E2).
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


navSecurity : Locale -> String
navSecurity locale =
    pick locale "Sikkerhet" "Security"


passwordTitle : Locale -> String
passwordTitle locale =
    pick locale "Passord" "Password"


minLength : Locale -> String
minLength locale =
    pick locale "Minste passordlengde" "Minimum password length"


mfaTitle : Locale -> String
mfaTitle locale =
    pick locale "Tostegsinnlogging" "Second factor"


requireMfa : Locale -> String
requireMfa locale =
    pick locale "Krev tostegsinnlogging" "Require two-step sign-in"


gracedays : Locale -> String
gracedays locale =
    pick locale "Frist i dager" "Grace period in days"


impact : Locale -> Int -> Int -> String
impact locale without total =
    pick locale
        (String.fromInt without ++ " av " ++ String.fromInt total ++ " medlemmer må sette opp tostegsinnlogging.")
        (String.fromInt without ++ " of " ++ String.fromInt total ++ " members must set up two-step sign-in.")


sessionsRuleTitle : Locale -> String
sessionsRuleTitle locale =
    pick locale "Økter" "Sessions"


sessionHours : Locale -> String
sessionHours locale =
    pick locale "Levetid i timer (1 til 12)" "Lifetime in hours (1 to 12)"


idleMinutes : Locale -> String
idleMinutes locale =
    pick locale "Inaktiv etter minutter (5 til 720)" "Idle after minutes (5 to 720)"


ipsTitle : Locale -> String
ipsTitle locale =
    pick locale "Tillatte adresser" "Allowed addresses"


allowedIps : Locale -> String
allowedIps locale =
    pick locale "Adresser og områder" "Addresses and ranges"


allowedIpsHint : Locale -> String
allowedIpsHint locale =
    pick locale "Tom liste tillater alle. Eksempel: 203.0.113.0/24" "An empty list allows everyone. Example: 203.0.113.0/24"


save : Locale -> String
save locale =
    pick locale "Lagre" "Save"


saved : Locale -> String
saved locale =
    pick locale "Sikkerhetsinnstillingene er lagret." "The security settings are saved."


domainsTitle : Locale -> String
domainsTitle locale =
    pick locale "Domener" "Domains"


domainName : Locale -> String
domainName locale =
    pick locale "Domenenavn" "Domain name"


addDomain : Locale -> String
addDomain locale =
    pick locale "Legg til domene" "Add domain"


noDomains : Locale -> String
noDomains locale =
    pick locale "Ingen domener ennå." "No domains yet."


colDomain : Locale -> String
colDomain locale =
    pick locale "Domene" "Domain"


colStatus : Locale -> String
colStatus locale =
    pick locale "Status" "Status"


colRecord : Locale -> String
colRecord locale =
    pick locale "TXT-post" "TXT record"


colUser : Locale -> String
colUser locale =
    pick locale "Medlem" "Member"


domainStatus : Locale -> String -> String
domainStatus locale status =
    case status of
        "verified" ->
            pick locale "Bekreftet" "Verified"

        "failed" ->
            pick locale "Ikke funnet" "Not found"

        _ ->
            pick locale "Venter" "Pending"


txtHint : Locale -> String
txtHint locale =
    pick locale "Legg denne TXT-posten i DNS og trykk Bekreft." "Add this TXT record in DNS and press Verify."


verify : Locale -> String
verify locale =
    pick locale "Bekreft" "Verify"


remove : Locale -> String
remove locale =
    pick locale "Fjern" "Remove"


sessionsTitle : Locale -> String
sessionsTitle locale =
    pick locale "Aktive økter" "Active sessions"


noSessions : Locale -> String
noSessions locale =
    pick locale "Ingen aktive økter." "No active sessions."


revoke : Locale -> String
revoke locale =
    pick locale "Avslutt" "End"


enrolTitle : Locale -> String
enrolTitle locale =
    pick locale "Sett opp tostegsinnlogging" "Set up two-step sign-in"


codeTitle : Locale -> String
codeTitle locale =
    pick locale "Skriv inn koden" "Enter your code"


enrolIntro : Locale -> String
enrolIntro locale =
    pick locale "Organisasjonen din krever tostegsinnlogging. Legg hemmeligheten inn i autentiseringsappen din og skriv inn de seks sifrene." "Your organisation requires two-step sign-in. Add the secret to your authenticator app and enter the six digits."


startEnrol : Locale -> String
startEnrol locale =
    pick locale "Vis hemmeligheten" "Show the secret"


secretLabel : Locale -> String
secretLabel locale =
    pick locale "Hemmelighet (vises bare nå)" "Secret (shown only now)"


demoLabel : Locale -> String -> String
demoLabel locale code =
    pick locale ("Demo: gjeldende kode er " ++ code) ("Demo: the current code is " ++ code)


codeLabel : Locale -> String
codeLabel locale =
    pick locale "Seks sifre" "Six digits"


verifyCode : Locale -> String
verifyCode locale =
    pick locale "Bekreft kode" "Confirm code"


changePassword : Locale -> String
changePassword locale =
    pick locale "Bytt passord" "Change password"


currentPassword : Locale -> String
currentPassword locale =
    pick locale "Nåværende passord" "Current password"


newPassword : Locale -> String
newPassword locale =
    pick locale "Nytt passord" "New password"


passwordChanged : Locale -> String
passwordChanged locale =
    pick locale "Passordet er endret." "The password is changed."
