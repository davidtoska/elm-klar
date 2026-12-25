module Copy.FlagExtras exposing
    ( addOverride
    , addedToast
    , availableOn
    , chooseTenant
    , colBucket
    , colBy
    , colFlag
    , colNote
    , colReason
    , colRemove
    , colTenant
    , colVariation
    , colVersion
    , colWhen
    , commentError
    , commentHint
    , commentLabel
    , compareEmpty
    , compareTitle
    , copiedToast
    , copyFromStaging
    , currentVersion
    , featuresIncluded
    , featuresIntro
    , featuresNotIncluded
    , featuresTitle
    , historyLabel
    , historyTab
    , noOverrides
    , noteLabel
    , overrideAction
    , overrideCommentLabel
    , overrideTenantLabel
    , overridesLabel
    , overridesTitle
    , reasonLabel
    , reasonText
    , removeOverride
    , removedToast
    , revert
    , revertAction
    , revertTitle
    , revertedToast
    , staffEnvLabel
    , staffIntro
    , tenantLabel
    , variationLabel
    , versionAction
    )

{-| The texts S15 adds to the flag page and the Features page.
-}

import Klar.Locale as Locale exposing (Locale)


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


overridesTitle : Locale -> String
overridesTitle locale =
    pick locale "Unntak per kunde" "Overrides per tenant"


overridesLabel : Locale -> String
overridesLabel locale =
    pick locale "Unntak for dette miljøet" "Overrides of this environment"


noOverrides : Locale -> String
noOverrides locale =
    pick locale "Ingen unntak: alle følger reglene." "No overrides: everyone follows the rules."


addOverride : Locale -> String
addOverride locale =
    pick locale "Legg til unntak" "Add override"


chooseTenant : Locale -> String
chooseTenant locale =
    pick locale "Velg en kunde." "Choose a tenant."


removeOverride : Locale -> String -> String
removeOverride locale tenant =
    pick locale ("Fjern unntaket for " ++ tenant) ("Remove the override of " ++ tenant)


tenantLabel : Locale -> String
tenantLabel locale =
    pick locale "Kunde" "Tenant"


variationLabel : Locale -> String
variationLabel locale =
    pick locale "Variant" "Variation"


noteLabel : Locale -> String
noteLabel locale =
    pick locale "Notat" "Note"


commentLabel : Locale -> String
commentLabel locale =
    pick locale "Kommentar" "Comment"


overrideTenantLabel : Locale -> String
overrideTenantLabel locale =
    pick locale "Kunde som får unntak" "Tenant to override"


overrideCommentLabel : Locale -> String
overrideCommentLabel locale =
    pick locale "Kommentar til unntaket" "Override comment"


reasonLabel : Locale -> String
reasonLabel locale =
    pick locale "Begrunnelse" "Reason"


commentError : Locale -> String
commentError locale =
    pick locale "Skriv en kommentar på minst 5 tegn." "Write a comment of at least 5 characters."


commentHint : Locale -> String
commentHint locale =
    pick locale "Produksjon krever en kommentar på minst 5 tegn." "Production needs a comment of at least 5 characters."


colTenant : Locale -> String
colTenant =
    tenantLabel


colVariation : Locale -> String
colVariation =
    variationLabel


colNote : Locale -> String
colNote =
    noteLabel


colBy : Locale -> String
colBy locale =
    pick locale "Satt av" "Set by"


colVersion : Locale -> String
colVersion locale =
    pick locale "Versjon" "Version"


colWhen : Locale -> String
colWhen locale =
    pick locale "Når" "When"


colRemove : Locale -> String
colRemove locale =
    pick locale "Fjern" "Remove"


addedToast : Locale -> String -> String
addedToast locale tenant =
    pick locale ("Unntak lagt til for " ++ tenant ++ ".") ("Override added for " ++ tenant ++ ".")


removedToast : Locale -> String
removedToast locale =
    pick locale "Unntaket er fjernet." "The override is removed."


overrideAction : Locale -> String
overrideAction =
    addOverride



-- HISTORY


historyTab : Locale -> String
historyTab locale =
    pick locale "Historikk" "History"


historyLabel : Locale -> String -> String
historyLabel locale env =
    pick locale ("Versjoner i " ++ env) ("Versions in " ++ env)


currentVersion : Locale -> Int -> String
currentVersion locale n =
    pick locale ("Versjon " ++ String.fromInt n ++ " (gjeldende)") ("Version " ++ String.fromInt n ++ " (current)")


versionAction : Locale -> Int -> String -> String
versionAction locale n comment =
    pick locale ("Versjon " ++ String.fromInt n ++ ": " ++ comment) ("Version " ++ String.fromInt n ++ ": " ++ comment)


revert : Locale -> String
revert locale =
    pick locale "Tilbakestill til denne" "Revert to this"


revertAction : Locale -> Int -> String
revertAction locale n =
    pick locale ("Tilbakestill til versjon " ++ String.fromInt n) ("Revert to version " ++ String.fromInt n)


revertTitle : Locale -> Int -> String
revertTitle =
    revertAction


revertedToast : Locale -> Int -> String
revertedToast locale n =
    pick locale ("Tilbakestilt til versjon " ++ String.fromInt n ++ ".") ("Reverted to version " ++ String.fromInt n ++ ".")


compareTitle : Locale -> String
compareTitle locale =
    pick locale "Sammenlign miljøene" "Compare environments"


compareEmpty : Locale -> String
compareEmpty locale =
    pick locale "Produksjon og staging er like." "Production and staging are the same."


copyFromStaging : Locale -> String
copyFromStaging locale =
    pick locale "Kopier målretting fra staging" "Copy targeting from staging"


copiedToast : Locale -> String
copiedToast locale =
    pick locale "Målrettingen fra staging ligger i utkastet. Lagre med en kommentar." "Staging's targeting is in the draft. Save it with a comment."



-- FEATURES


featuresTitle : Locale -> String
featuresTitle locale =
    pick locale "Funksjoner" "Features"


featuresIntro : Locale -> String
featuresIntro locale =
    pick locale "Hva abonnementet ditt inneholder." "What your plan includes."


featuresIncluded : Locale -> String
featuresIncluded locale =
    pick locale "Inkludert i abonnementet" "Included in your plan"


featuresNotIncluded : Locale -> String
featuresNotIncluded locale =
    pick locale "Ikke inkludert" "Not included"


availableOn : Locale -> String -> String
availableOn locale plan =
    pick locale ("Tilgjengelig på " ++ plan) ("Available on " ++ plan)


staffIntro : Locale -> String
staffIntro locale =
    pick locale "Hvert flagg vurdert for denne kunden, med årsak." "Every flag evaluated for this tenant, with the reason."


staffEnvLabel : Locale -> String
staffEnvLabel locale =
    pick locale "Miljø" "Environment"


colFlag : Locale -> String
colFlag locale =
    pick locale "Flagg" "Flag"


colReason : Locale -> String
colReason locale =
    pick locale "Årsak" "Reason"


colBucket : Locale -> String
colBucket locale =
    pick locale "Bøtte" "Bucket"


reasonText : Locale -> { a | reason : String, ruleIndex : Maybe Int } -> String
reasonText locale r =
    case ( r.reason, r.ruleIndex ) of
        ( "off", _ ) ->
            pick locale "Av" "Off"

        ( "override", _ ) ->
            pick locale "Unntak" "Override"

        ( "rule", Just n ) ->
            pick locale ("Regel " ++ String.fromInt n) ("Rule " ++ String.fromInt n)

        _ ->
            pick locale "Standard" "Fallthrough"
