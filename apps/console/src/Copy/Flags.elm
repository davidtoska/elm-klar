module Copy.Flags exposing
    ( archivedBadge
    , audienceName
    , bucketLine
    , bucketOnly
    , cancel
    , colAudience
    , colFlag
    , colKind
    , colOwner
    , colProduction
    , colStaging
    , colStatus
    , colTags
    , colUpdated
    , create
    , createdToast
    , descriptionLabel
    , differsBadge
    , emptyText
    , emptyTitle
    , enabledOff
    , enabledOn
    , envName
    , envTabsLabel
    , evaluating
    , exposureLabel
    , exposureLine
    , fallthroughTitle
    , filterAudience
    , filterBarLabel
    , filterDiffers
    , filterProduction
    , filterStaging
    , filterStale
    , flagsTitle
    , intro
    , keyAvailable
    , keyChecking
    , keyFormat
    , keyHint
    , keyLabel
    , keyTaken
    , kindName
    , nameLabel
    , newFlag
    , newFlagTitle
    , noOwner
    , noRules
    , offVariation
    , overridesLine
    , reasonLine
    , ruleLine
    , ruleMatches
    , ruleServes
    , rulesTitle
    , searchPlaceholder
    , serveVariation
    , staleBadge
    , stateOn
    , tableLabel
    , tenantLabel
    , tenantSearching
    , title
    , tryItHint
    , tryItTitle
    , variationsHint
    , variationsLabel
    , versionLine
    , yes
    )

{-| The texts of the flags list, the flag page and the "Try it" panel.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


title : Locale -> String
title locale =
    pick locale "Flagg" "Flags"


flagsTitle : Locale -> String
flagsTitle =
    title


intro : Locale -> String
intro locale =
    pick locale "Funksjonsflagg for plattformen og for kundenes planer." "Feature flags for the platform and for the customers' plans."


tableLabel : Locale -> String
tableLabel locale =
    pick locale "Flagg" "Flags"


filterBarLabel : Locale -> String
filterBarLabel locale =
    pick locale "Filtrer flagg" "Filter flags"


searchPlaceholder : Locale -> String
searchPlaceholder locale =
    pick locale "Søk i nøkkel og navn" "Search key and name"


emptyTitle : Locale -> String
emptyTitle locale =
    pick locale "Ingen flagg her" "No flags here"


emptyText : Locale -> String
emptyText locale =
    pick locale "Ingen flagg passer med filtrene. Fjern filtrene eller lag et nytt flagg." "No flag matches the filters. Clear the filters or make a new flag."


colFlag : Locale -> String
colFlag locale =
    pick locale "Flagg" "Flag"


colAudience : Locale -> String
colAudience locale =
    pick locale "Målgruppe" "Audience"


colKind : Locale -> String
colKind locale =
    pick locale "Type" "Kind"


colTags : Locale -> String
colTags locale =
    pick locale "Merker" "Tags"


colOwner : Locale -> String
colOwner locale =
    pick locale "Eier" "Owner"


colProduction : Locale -> String
colProduction locale =
    pick locale "Produksjon" "Production"


colStaging : Locale -> String
colStaging locale =
    pick locale "Staging" "Staging"


colUpdated : Locale -> String
colUpdated locale =
    pick locale "Endret" "Updated"


colStatus : Locale -> String
colStatus locale =
    pick locale "Status" "Status"


filterProduction : Locale -> String
filterProduction =
    colProduction


filterStaging : Locale -> String
filterStaging =
    colStaging


filterAudience : Locale -> String
filterAudience =
    colAudience


filterStale : Locale -> String
filterStale locale =
    pick locale "Utdatert" "Stale"


filterDiffers : Locale -> String
filterDiffers locale =
    pick locale "Ulik i miljøene" "Differs between environments"


yes : Locale -> String
yes locale =
    pick locale "Ja" "Yes"


enabledOn : Locale -> Int -> String
enabledOn locale percent =
    pick locale ("På, " ++ String.fromInt percent ++ " %") ("On, " ++ String.fromInt percent ++ " %")


stateOn : Locale -> String
stateOn locale =
    pick locale "På" "On"


enabledOff : Locale -> String
enabledOff locale =
    pick locale "Av" "Off"


audienceName : Locale -> String -> String
audienceName locale audience =
    case audience of
        "customer" ->
            pick locale "Kunde" "Customer"

        _ ->
            pick locale "Intern" "Internal"


kindName : Locale -> String -> String
kindName locale kind =
    case kind of
        "string" ->
            pick locale "Tekst" "Text"

        _ ->
            pick locale "Av/på" "Boolean"


noOwner : Locale -> String
noOwner locale =
    pick locale "Ingen eier" "No owner"


staleBadge : Locale -> String
staleBadge locale =
    pick locale "Utdatert" "Stale"


differsBadge : Locale -> String
differsBadge locale =
    pick locale "Ulik" "Differs"


archivedBadge : Locale -> String
archivedBadge locale =
    pick locale "Arkivert" "Archived"


newFlag : Locale -> String
newFlag locale =
    pick locale "Nytt flagg" "New flag"


newFlagTitle : Locale -> String
newFlagTitle =
    newFlag


create : Locale -> String
create locale =
    pick locale "Lag flagg" "Create flag"


cancel : Locale -> String
cancel locale =
    pick locale "Avbryt" "Cancel"


keyLabel : Locale -> String
keyLabel locale =
    pick locale "Nøkkel" "Key"


keyHint : Locale -> String
keyHint locale =
    pick locale "Små bokstaver, tall og bindestrek, 3 til 60 tegn." "Lower-case letters, digits and dashes, 3 to 60 characters."


keyChecking : Locale -> String
keyChecking locale =
    pick locale "Sjekker nøkkelen ..." "Checking the key ..."


keyAvailable : Locale -> String
keyAvailable locale =
    pick locale "Nøkkelen er ledig." "The key is free."


keyTaken : Locale -> String
keyTaken locale =
    pick locale "Denne nøkkelen er opptatt." "This key is taken."


keyFormat : Locale -> String
keyFormat locale =
    pick locale "Bruk 3 til 60 tegn: a-z, 0-9 og bindestrek." "Use 3 to 60 characters: a-z, 0-9 and dashes."


nameLabel : Locale -> String
nameLabel locale =
    pick locale "Navn" "Name"


descriptionLabel : Locale -> String
descriptionLabel locale =
    pick locale "Beskrivelse" "Description"


variationsLabel : Locale -> String
variationsLabel locale =
    pick locale "Varianter" "Variations"


variationsHint : Locale -> String
variationsHint locale =
    pick locale "Nøkler atskilt med komma, 2 til 6." "Keys separated by commas, 2 to 6."


createdToast : Locale -> String -> String
createdToast locale key =
    pick locale ("Flagget " ++ key ++ " er laget.") ("The flag " ++ key ++ " was created.")



-- the flag page


envName : Locale -> String -> String
envName locale env =
    case env of
        "staging" ->
            pick locale "Staging" "Staging"

        _ ->
            pick locale "Produksjon" "Production"


envTabsLabel : Locale -> String
envTabsLabel locale =
    pick locale "Miljøer" "Environments"


versionLine : Locale -> Int -> String
versionLine locale version =
    pick locale ("Versjon " ++ String.fromInt version) ("Version " ++ String.fromInt version)


overridesLine : Locale -> Int -> String
overridesLine locale n =
    pick locale (String.fromInt n ++ " unntak for enkeltkunder") (String.fromInt n ++ " overrides for single tenants")


offVariation : Locale -> String -> String
offVariation locale name =
    pick locale ("Når flagget er av får alle «" ++ name ++ "».") ("When the flag is off everyone gets “" ++ name ++ "”.")


rulesTitle : Locale -> String
rulesTitle locale =
    pick locale "Regler" "Rules"


noRules : Locale -> String
noRules locale =
    pick locale "Ingen regler: alle følger fallthrough." "No rules: everyone follows the fallthrough."


ruleLine : Locale -> Int -> String -> String
ruleLine locale n name =
    pick locale ("Regel " ++ String.fromInt n ++ ": " ++ name) ("Rule " ++ String.fromInt n ++ ": " ++ name)


ruleMatches : Locale -> Int -> Int -> String
ruleMatches locale count total =
    pick locale
        (String.fromInt count ++ " av " ++ String.fromInt total ++ " kunder passer")
        (String.fromInt count ++ " of " ++ String.fromInt total ++ " tenants match")


ruleServes : Locale -> String -> String
ruleServes locale what =
    pick locale ("Gir: " ++ what) ("Serves: " ++ what)


serveVariation : Locale -> String -> String
serveVariation _ name =
    name


fallthroughTitle : Locale -> String
fallthroughTitle locale =
    pick locale "Fallthrough: alle andre" "Fallthrough: everyone else"


exposureLabel : Locale -> String
exposureLabel locale =
    pick locale "Hvem får hva" "Who gets what"


exposureLine : Locale -> String -> Int -> Int -> String
exposureLine locale name count total =
    pick locale
        (name ++ ": " ++ String.fromInt count ++ " av " ++ String.fromInt total ++ " kunder")
        (name ++ ": " ++ String.fromInt count ++ " of " ++ String.fromInt total ++ " tenants")



-- Try it


tryItTitle : Locale -> String
tryItTitle locale =
    pick locale "Prøv det" "Try it"


tryItHint : Locale -> String
tryItHint locale =
    pick locale "Velg en kunde og se hva flagget gir den, og hvorfor." "Pick a tenant and see what the flag gives it, and why."


tenantLabel : Locale -> String
tenantLabel locale =
    pick locale "Kunde" "Tenant"


tenantSearching : Locale -> String
tenantSearching locale =
    pick locale "Søk etter navn eller kortnavn" "Search by name or short name"


evaluating : Locale -> String
evaluating locale =
    pick locale "Regner ut ..." "Evaluating ..."


{-| Why a tenant got its variation, in one sentence.
-}
reasonLine : Locale -> { reason : String, ruleIndex : Maybe Int, ruleName : String, archived : Bool } -> String
reasonLine locale r =
    case r.reason of
        "off" ->
            if r.archived then
                pick locale "Flagget er arkivert, så alle får av-varianten." "The flag is archived, so everyone gets the off variation."

            else
                pick locale "Miljøet er slått av, så alle får av-varianten." "The environment is switched off, so everyone gets the off variation."

        "override" ->
            pick locale "Kunden har et eget unntak som går foran reglene." "The tenant has its own override, which goes before the rules."

        "rule" ->
            pick locale
                ("Regel " ++ String.fromInt (Maybe.withDefault 0 r.ruleIndex) ++ " (" ++ r.ruleName ++ ") passet.")
                ("Rule " ++ String.fromInt (Maybe.withDefault 0 r.ruleIndex) ++ " (" ++ r.ruleName ++ ") matched.")

        _ ->
            pick locale "Ingen regel passet, så fallthrough gjelder." "No rule matched, so the fallthrough applies."


{-| Where the tenant's bucket fell: "bucket 43.12 is under 50 %".
-}
bucketLine : Locale -> { bucket : String, from : String, to : String, inFirst : Bool, firstName : String } -> String
bucketLine locale b =
    if b.inFirst then
        pick locale
            ("Bøtte " ++ b.bucket ++ " er under " ++ b.to ++ " %.")
            ("Bucket " ++ b.bucket ++ " is under " ++ b.to ++ " %.")

    else
        pick locale
            ("Bøtte " ++ b.bucket ++ " er " ++ b.from ++ " % eller mer, så kunden er utenfor " ++ b.firstName ++ ".")
            ("Bucket " ++ b.bucket ++ " is " ++ b.from ++ " % or above, so the tenant is outside " ++ b.firstName ++ ".")


bucketOnly : Locale -> String -> String
bucketOnly locale bucket =
    pick locale ("Bøtte " ++ bucket ++ ".") ("Bucket " ++ bucket ++ ".")
