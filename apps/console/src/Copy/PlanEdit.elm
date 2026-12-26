module Copy.PlanEdit exposing
    ( addTier
    , addVersion
    , annual
    , archive
    , archived
    , badLimit
    , badTiers
    , changedMeanwhile
    , compareA
    , compareB
    , compareTitle
    , description
    , detailsTitle
    , editButton
    , editTitle
    , effective
    , effectiveHint
    , hardLimit
    , intro
    , limitLabel
    , monthly
    , moveButton
    , moveMessage
    , moveQuestion
    , moved
    , name
    , noStragglers
    , openEnded
    , price
    , prices
    , removeTier
    , saveDetails
    , saved
    , seat
    , stayOn
    , tierCurrency
    , tierLine
    , tierMetric
    , tierUnit
    , tierUpTo
    , tiersTitle
    , versionAdded
    , versionIntro
    , versionTitle
    , versionWord
    )

import Copy.Count exposing (counted)
import Klar.Date exposing (Date)
import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


editTitle : Locale -> String
editTitle locale =
    pick locale "Rediger plan" "Edit plan"


editButton : Locale -> String
editButton locale =
    pick locale "Rediger" "Edit"


hardLimit : Locale -> String
hardLimit locale =
    pick locale "fast grense" "hard limit"


intro : Locale -> String
intro locale =
    pick locale "En prisendring er en ny versjon med en dato. Eksisterende abonnement beholder prisen de har til du flytter dem." "A price change is a new version with a date. Existing subscriptions keep their price until you move them."


detailsTitle : Locale -> String
detailsTitle locale =
    pick locale "Detaljer og grenser" "Details and limits"


name : Locale -> String
name locale =
    pick locale "Navn" "Name"


description : Locale -> String
description locale =
    pick locale "Beskrivelse" "Description"


limitLabel : Locale -> String -> String
limitLabel locale metric =
    case metric of
        "api_calls" ->
            pick locale "Inkluderte API-kall" "Included API calls"

        "events_delivered" ->
            pick locale "Inkluderte leverte hendelser" "Included delivered events"

        _ ->
            pick locale "Inkludert lagring (GB)" "Included storage (GB)"


saveDetails : Locale -> String
saveDetails locale =
    pick locale "Lagre detaljer" "Save details"


saved : Locale -> String
saved locale =
    pick locale "Planen er lagret." "The plan is saved."


stayOn : Locale -> Int -> Int -> String
stayOn locale n version =
    if n == 1 then
        pick locale ("1 abonnement blir på versjon " ++ String.fromInt version) ("1 subscription stays on version " ++ String.fromInt version)

    else
        pick locale (Format.int locale n ++ " abonnement blir på versjon " ++ String.fromInt version) (Format.int locale n ++ " subscriptions stay on version " ++ String.fromInt version)


noStragglers : Locale -> String
noStragglers locale =
    pick locale "Alle abonnementer er på den nyeste versjonen." "Every subscription is on the newest version."


moveButton : Locale -> String
moveButton locale =
    pick locale "Flytt til nyeste versjon" "Move to the newest version"


moveQuestion : Locale -> String
moveQuestion locale =
    pick locale "Flytte abonnementene til nyeste prisversjon?" "Move the subscriptions to the newest price version?"


moveMessage : Locale -> String
moveMessage locale =
    pick locale "Neste faktura for hvert abonnement på en eldre versjon blir priset med den nyeste prisen som gjelder da. Fakturaer som er utstedt, endres ikke." "The next invoice of each subscription on an older version is priced at the newest price in effect then. Invoices already issued do not change."


moved : Locale -> Int -> String
moved locale n =
    pick locale (counted locale n "abonnement flyttet" "abonnement flyttet" ++ ".") (counted locale n "subscription moved" "subscriptions moved" ++ ".")


versionTitle : Locale -> String
versionTitle locale =
    pick locale "Ny prisversjon" "New price version"


versionIntro : Locale -> String
versionIntro locale =
    pick locale "Hver valuta trenger en pris. Bruksnivåene er stigende, og det siste nivået har ingen grense." "Every currency needs a price. Usage tiers rise, and the last tier has no limit."


effective : Locale -> String
effective locale =
    pick locale "Gjelder fra" "Effective from"


effectiveHint : Locale -> String
effectiveHint locale =
    pick locale "Tomt betyr den første dagen i neste måned." "Empty means the first day of next month."


prices : Locale -> String
prices locale =
    pick locale "Priser" "Prices"


price : Locale -> String
price locale =
    pick locale "Pris" "Price"


badTiers : Locale -> String
badTiers locale =
    pick locale "Sjekk bruksnivåene: grenser som hele tall, enhetspriser som 0,0004." "Check the usage tiers: limits as whole numbers, unit prices like 0.0004."


monthly : Locale -> String
monthly locale =
    pick locale "Per måned" "Per month"


annual : Locale -> String
annual locale =
    pick locale "Per år" "Per year"


seat : Locale -> String
seat locale =
    pick locale "Per plass" "Per seat"


tiersTitle : Locale -> String
tiersTitle locale =
    pick locale "Bruksnivåer" "Usage tiers"


tierMetric : Locale -> String
tierMetric locale =
    pick locale "Måleenhet" "Metric"


tierCurrency : Locale -> String
tierCurrency locale =
    pick locale "Valuta" "Currency"


tierUpTo : Locale -> Int -> String
tierUpTo locale n =
    pick locale ("Opp til, nivå " ++ String.fromInt n) ("Up to, tier " ++ String.fromInt n)


tierUnit : Locale -> Int -> String
tierUnit locale n =
    pick locale ("Enhetspris, nivå " ++ String.fromInt n) ("Unit price, tier " ++ String.fromInt n)


openEnded : Locale -> String
openEnded locale =
    pick locale "ingen grense" "no limit"


addTier : Locale -> String
addTier locale =
    pick locale "Legg til nivå" "Add tier"


removeTier : Locale -> Int -> String
removeTier locale n =
    pick locale ("Fjern nivå " ++ String.fromInt n) ("Remove tier " ++ String.fromInt n)


addVersion : Locale -> String
addVersion locale =
    pick locale "Legg til versjon" "Add version"


versionAdded : Locale -> String
versionAdded locale =
    pick locale "Prisversjonen er lagt til." "The price version is added."


badLimit : Locale -> String
badLimit locale =
    pick locale "Skriv et helt tall fra 0 til 1 000 000 000 000." "Enter a whole number from 0 to 1,000,000,000,000."


{-| One tier in a line of the comparison.
-}
tierLine : Locale -> Maybe String -> String -> String
tierLine locale upTo unit =
    case upTo of
        Just limit ->
            pick locale ("opp til " ++ limit ++ ": " ++ unit) ("up to " ++ limit ++ ": " ++ unit)

        Nothing ->
            pick locale ("over: " ++ unit) ("above: " ++ unit)


changedMeanwhile : Locale -> String
changedMeanwhile locale =
    pick locale "Noen andre endret denne planen. Det du har skrevet, er beholdt." "Someone else changed this plan. What you have written is kept."


compareTitle : Locale -> String
compareTitle locale =
    pick locale "Sammenlign versjoner" "Compare versions"


compareA : Locale -> String
compareA locale =
    pick locale "Første versjon" "First version"


compareB : Locale -> String
compareB locale =
    pick locale "Andre versjon" "Second version"


versionWord : Locale -> Int -> Date -> String
versionWord locale version from =
    pick locale ("Versjon " ++ String.fromInt version ++ ", fra " ++ Format.date locale from) ("Version " ++ String.fromInt version ++ ", from " ++ Format.date locale from)


archive : Locale -> String
archive locale =
    pick locale "Arkiver planen" "Archive the plan"


archived : Locale -> String
archived locale =
    pick locale "Planen er arkivert." "The plan is archived."
