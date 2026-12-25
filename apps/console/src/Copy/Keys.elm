module Copy.Keys exposing
    ( ackLabel
    , anyAddress
    , back
    , checkAction
    , checkFound
    , checkIntro
    , checkLabel
    , checkNone
    , checkTitle
    , closeLabel
    , colCreated
    , colEnv
    , colExpires
    , colLastUsed
    , colName
    , colPrefix
    , colScopes
    , colStatus
    , created
    , createdByLabel
    , curlLine
    , doneLabel
    , drawerTitle
    , emptyAction
    , emptyText
    , emptyTitle
    , envLabel
    , envName
    , expiryHint
    , expiryLabel
    , graceLabel
    , ipsHint
    , ipsLabel
    , limitLine
    , listIntro
    , nameLabel
    , neverUsed
    , newIntro
    , newTitle
    , noExpiry
    , noTrail
    , pillName
    , pills
    , revokeLabel
    , revokeMessage
    , revokeQuestion
    , revoked
    , rotateItem
    , rotateQuestion
    , rotated
    , saveLabel
    , scopesLabel
    , secretIntro
    , secretLabel
    , secretLost
    , secretStoreFirst
    , secretStored
    , secretTitle
    , statusName
    , tableLabel
    , throughDay
    , trailTitle
    )

{-| The texts of the API keys pages.
-}

import Copy.Count exposing (counted)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


tableLabel : Locale -> String
tableLabel locale =
    pick locale "API-nøkler" "API keys"


listIntro : Locale -> String
listIntro locale =
    pick locale "Nøklene produktet ditt bruker mot API-et. Hemmeligheten vises bare én gang." "The keys your product uses against the API. A secret is shown only once."


limitLine : Locale -> Int -> Int -> String
limitLine locale active limit =
    pick locale (Format.int locale active ++ " av " ++ Format.int locale limit ++ " aktive nøkler") (Format.int locale active ++ " of " ++ Format.int locale limit ++ " active keys")


emptyTitle : Locale -> String
emptyTitle locale =
    pick locale "Ingen API-nøkler ennå" "No API keys yet"


emptyText : Locale -> String
emptyText locale =
    pick locale "En API-nøkkel lar koden din snakke med API-et uten at noen logger inn." "An API key lets your code talk to the API without anyone signing in."


emptyAction : Locale -> String
emptyAction locale =
    pick locale "Ny nøkkel" "New key"


colName : Locale -> String
colName locale =
    pick locale "Navn" "Name"


colPrefix : Locale -> String
colPrefix locale =
    pick locale "Nøkkel" "Key"


colEnv : Locale -> String
colEnv locale =
    pick locale "Miljø" "Environment"


colScopes : Locale -> String
colScopes locale =
    pick locale "Omfang" "Scopes"


colStatus : Locale -> String
colStatus locale =
    pick locale "Status" "Status"


colCreated : Locale -> String
colCreated locale =
    pick locale "Opprettet" "Created"


colExpires : Locale -> String
colExpires locale =
    pick locale "Utløper" "Expires"


colLastUsed : Locale -> String
colLastUsed locale =
    pick locale "Sist brukt" "Last used"


neverUsed : Locale -> String
neverUsed locale =
    pick locale "Aldri brukt" "Never used"


noExpiry : Locale -> String
noExpiry locale =
    pick locale "Aldri" "Never"


statusName : Locale -> String -> String
statusName locale status =
    case status of
        "active" ->
            pick locale "Aktiv" "Active"

        "rotating" ->
            pick locale "Roterer" "Rotating"

        "revoked" ->
            pick locale "Trukket tilbake" "Revoked"

        _ ->
            pick locale "Utløpt" "Expired"


pills : List String
pills =
    [ "all", "active", "soon", "never", "revoked" ]


pillName : Locale -> String -> String
pillName locale pill =
    case pill of
        "active" ->
            pick locale "Aktive" "Active"

        "soon" ->
            pick locale "Utløper snart" "Expiring soon"

        "never" ->
            neverUsed locale

        "revoked" ->
            pick locale "Trukket tilbake" "Revoked"

        _ ->
            pick locale "Alle" "All"


rotateItem : Locale -> Int -> String
rotateItem locale hours =
    case hours of
        0 ->
            pick locale "Roter nå (gammel nøkkel stopper)" "Rotate now (old key stops)"

        1 ->
            pick locale "Roter, gammel nøkkel virker i 1 time" "Rotate, old key works for 1 hour"

        _ ->
            pick locale ("Roter, gammel nøkkel virker i " ++ counted locale hours "time" "timer") ("Rotate, old key works for " ++ counted locale hours "hour" "hours")


rotateQuestion : Locale -> String -> { question : String, message : String, consequences : List String, confirm : String }
rotateQuestion locale name =
    { question = pick locale ("Rotere " ++ name ++ " nå?") ("Rotate " ++ name ++ " now?")
    , message = pick locale "Den gamle nøkkelen slutter å virke med en gang. Det kan ikke angres." "The old key stops working at once. This cannot be undone."
    , consequences =
        [ pick locale "Alt som bruker den gamle nøkkelen, får feil til det har fått den nye." "Everything that uses the old key fails until it has the new one."
        , pick locale "Velg en rotering med overlapping hvis nøkkelen er i bruk." "Choose a rotation with an overlap if the key is in use."
        ]
    , confirm = pick locale "Roter nå" "Rotate now"
    }


throughDay : Locale -> String -> String
throughDay locale day =
    pick locale (day ++ ", ut dagen (UTC)") (day ++ ", end of the day (UTC)")


secretStored : Locale -> String
secretStored locale =
    pick locale "Jeg har lagret hemmeligheten" "I have stored the secret"


secretStoreFirst : Locale -> String
secretStoreFirst locale =
    pick locale "Lagre hemmeligheten først. Den vises ikke igjen." "Store the secret first. It is not shown again."


revokeLabel : Locale -> String
revokeLabel locale =
    pick locale "Trekk tilbake" "Revoke"


revokeQuestion : Locale -> String -> String
revokeQuestion locale name =
    pick locale ("Trekke tilbake " ++ name ++ "?") ("Revoke " ++ name ++ "?")


revokeMessage : Locale -> String
revokeMessage locale =
    pick locale "Dette kan ikke angres. Skriv navnet på nøkkelen for å bekrefte." "This cannot be undone. Type the name of the key to confirm."


revoked : Locale -> String -> String
revoked locale name =
    pick locale ("Trakk tilbake " ++ name) ("Revoked " ++ name)


secretLost : Locale -> String
secretLost locale =
    pick locale
        "Den nye nøkkelen ble opprettet, men svaret med hemmeligheten kom aldri frem, og den vises bare én gang. Trekk tilbake den nye nøkkelen og lag en ny."
        "The new key was created, but the answer with its secret never arrived, and it is shown only once. Revoke the new key and create another."


rotated : Locale -> String -> String
rotated locale name =
    pick locale ("Roterte " ++ name) ("Rotated " ++ name)


checkAction : Locale -> String
checkAction locale =
    pick locale "Sjekk en nøkkel" "Check a key"


checkTitle : Locale -> String
checkTitle locale =
    pick locale "Sjekk en nøkkel" "Check a key"


checkIntro : Locale -> String
checkIntro locale =
    pick locale "Lim inn en nøkkel for å se hvilken den er. Verdien lagres ikke." "Paste a key to see which one it is. The value is not stored."


checkLabel : Locale -> String
checkLabel locale =
    pick locale "Nøkkelverdi" "Key value"


checkFound : Locale -> String -> String -> String -> String
checkFound locale name prefix status =
    pick locale ("Dette er " ++ name ++ " (" ++ prefix ++ "), status: " ++ statusName locale status) ("This is " ++ name ++ " (" ++ prefix ++ "), status: " ++ statusName locale status)


checkNone : Locale -> String
checkNone locale =
    pick locale "Ingen nøkkel i denne organisasjonen har denne verdien." "No key in this organisation has this value."


newTitle : Locale -> String
newTitle locale =
    pick locale "Ny API-nøkkel" "New API key"


newIntro : Locale -> String
newIntro locale =
    pick locale "Velg navn, miljø og hva nøkkelen får gjøre." "Choose a name, an environment and what the key may do."


nameLabel : Locale -> String
nameLabel locale =
    pick locale "Navn" "Name"


envLabel : Locale -> String
envLabel locale =
    pick locale "Miljø" "Environment"


envName : Locale -> String -> String
envName locale env =
    if env == "live" then
        "Live"

    else
        pick locale "Test" "Test"


scopesLabel : Locale -> String
scopesLabel locale =
    pick locale "Omfang" "Scopes"


expiryLabel : Locale -> String
expiryLabel locale =
    pick locale "Utløper" "Expires"


expiryHint : Locale -> String
expiryHint locale =
    pick locale "Nøkkelen virker ut denne dagen (UTC). Tom betyr at den aldri utløper." "The key works through this day (UTC). Empty means it never expires."


ipsLabel : Locale -> String
ipsLabel locale =
    pick locale "Tillatte IP-adresser" "Allowed IP addresses"


ipsHint : Locale -> String
ipsHint locale =
    pick locale "Adresser eller områder som 203.0.113.0/24. Tomt betyr alle." "Addresses or ranges like 203.0.113.0/24. Empty means all."


saveLabel : Locale -> String
saveLabel locale =
    pick locale "Opprett nøkkel" "Create key"


back : Locale -> String
back locale =
    pick locale "Tilbake til nøklene" "Back to the keys"


created : Locale -> String
created locale =
    pick locale "Nøkkelen er opprettet" "The key was created"


secretTitle : Locale -> String
secretTitle locale =
    pick locale "Kopier nøkkelen nå" "Copy your key now"


secretIntro : Locale -> String
secretIntro locale =
    pick locale "Dette er eneste gang hemmeligheten vises. Lagre den på et trygt sted." "This is the only time the secret is shown. Store it somewhere safe."


secretLabel : Locale -> String
secretLabel locale =
    pick locale "Hemmelighet" "Secret"


ackLabel : Locale -> String
ackLabel locale =
    pick locale "Jeg har lagret nøkkelen" "I have stored this key"


doneLabel : Locale -> String
doneLabel locale =
    pick locale "Ferdig" "Done"


curlLine : String -> String -> String
curlLine origin secret =
    "curl -H \"Authorization: Bearer " ++ secret ++ "\" " ++ origin ++ "/v1/whoami"


anyAddress : Locale -> String
anyAddress locale =
    pick locale "Alle adresser" "Any address"


closeLabel : Locale -> String
closeLabel locale =
    pick locale "Lukk" "Close"


createdByLabel : Locale -> String
createdByLabel locale =
    pick locale "Opprettet av" "Created by"


drawerTitle : Locale -> String
drawerTitle locale =
    pick locale "Nøkkel" "API key"


graceLabel : Locale -> String
graceLabel locale =
    pick locale "Gammel nøkkel virker til" "Old key works until"


trailTitle : Locale -> String
trailTitle locale =
    pick locale "Historikk" "Trail"


noTrail : Locale -> String
noTrail locale =
    pick locale "Ingen hendelser ennå." "No events yet."
