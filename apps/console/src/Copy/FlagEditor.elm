module Copy.FlagEditor exposing
    ( addRule
    , builderLabel
    , commentHint
    , commentLabel
    , commentRequired
    , conflictTitle
    , conflictWho
    , diffChecking
    , diffLine
    , diffRemoves
    , discard
    , editorIntro
    , fallthroughHint
    , fallthroughTitle
    , keepMine
    , lastSaved
    , maxRules
    , noRulesYet
    , offHint
    , offLabel
    , percentOption
    , removeRule
    , ruleItem
    , ruleName
    , rulesListLabel
    , rulesTitle
    , save
    , saveFailed
    , savedText
    , serveLabel
    , shareLabel
    , splitProblem
    , switchHint
    , switchLabel
    , switchedText
    , takeTheirs
    , toggleConfirm
    , toggleTitle
    , unsaved
    )

{-| The words of the targeting editor (S14), in Norwegian and English.
-}

import Klar.Locale as Locale exposing (Locale)
import Split


pick : Locale -> String -> String -> String
pick locale nb en =
    Locale.pick locale { nb = nb, en = en }


n : Int -> String
n =
    String.fromInt


editorIntro : Locale -> String
editorIntro locale =
    pick locale
        "Reglene prøves ovenfra og ned; den første som passer, bestemmer. Alle andre får standardregelen. Ingenting endres før du lagrer."
        "Rules are tried top to bottom; the first that matches decides. Everyone else gets the default rule. Nothing changes until you save."


switchLabel : Locale -> String -> String
switchLabel locale env =
    pick locale ("Flagget er i bruk i " ++ envWord locale env) ("Flag is serving in " ++ envWord locale env)


envWord : Locale -> String -> String
envWord locale env =
    if env == "production" then
        pick locale "produksjon" "production"

    else
        pick locale "test" "staging"


switchHint : Locale -> Bool -> String
switchHint locale production =
    if production then
        pick locale "Slås av eller på med en gang, med en kommentar. Utkastet ditt beholdes." "Takes effect at once, with a comment. Your draft is kept."

    else
        pick locale "Slås av eller på med en gang. Utkastet ditt beholdes." "Takes effect at once. Your draft is kept."


lastSaved : Locale -> { n : Int, by : String, at : String, comment : String } -> String
lastSaved locale l =
    let
        why =
            if String.isEmpty l.comment then
                ""

            else
                ": «" ++ l.comment ++ "»"
    in
    pick locale ("Versjon " ++ n l.n ++ ", lagret av " ++ l.by ++ " " ++ l.at ++ why) ("Version " ++ n l.n ++ ", saved by " ++ l.by ++ " " ++ l.at ++ why)


rulesTitle : Locale -> String
rulesTitle locale =
    pick locale "Regler" "Rules"


rulesListLabel : Locale -> String
rulesListLabel locale =
    pick locale "Rekkefølgen på reglene" "Order of the rules"


noRulesYet : Locale -> String
noRulesYet locale =
    pick locale "Ingen regler ennå: alle får standardregelen." "No rules yet: everyone gets the default rule."


ruleItem : Locale -> Int -> String -> String
ruleItem locale index name =
    let
        base =
            pick locale ("Regel " ++ n index) ("Rule " ++ n index)
    in
    if String.isEmpty (String.trim name) then
        base

    else
        base ++ ": " ++ name


ruleName : Locale -> Int -> String
ruleName locale index =
    pick locale ("Navn på regel " ++ n index) ("Name of rule " ++ n index)


builderLabel : Locale -> Int -> String
builderLabel locale index =
    pick locale ("Vilkår for regel " ++ n index) ("Conditions of rule " ++ n index)


removeRule : Locale -> Int -> String
removeRule locale index =
    pick locale ("Fjern regel " ++ n index) ("Remove rule " ++ n index)


addRule : Locale -> String
addRule locale =
    pick locale "Legg til regel" "Add rule"


maxRules : Locale -> String
maxRules locale =
    pick locale "Høyst 20 regler." "At most 20 rules."


serveLabel : Locale -> String
serveLabel locale =
    pick locale "Serverer" "Serve"


percentOption : Locale -> String
percentOption locale =
    pick locale "Prosentvis utrulling" "Percentage rollout"


shareLabel : Locale -> String -> String
shareLabel locale name =
    pick locale ("Andel " ++ name) ("Share " ++ name)


splitProblem : Locale -> Split.Problem -> String
splitProblem locale problem =
    case problem of
        Split.Negative ->
            pick locale "En andel kan ikke være under 0 %." "A share cannot be below 0 %."

        Split.TooLarge ->
            pick locale "En andel kan ikke være over 100 %." "A share cannot be above 100 %."

        Split.SumIsNot100 sum ->
            pick locale
                ("Andelene blir " ++ n sum ++ " %, de må bli 100 %.")
                ("The shares add up to " ++ n sum ++ " %; they must add up to 100 %.")


fallthroughTitle : Locale -> String
fallthroughTitle locale =
    pick locale "Standardregel" "Default rule"


fallthroughHint : Locale -> String
fallthroughHint locale =
    pick locale
        "Kunder som ingen regel passer for. En kunde beholder plassen sin i utrullingen: å øke andelen legger bare til kunder."
        "Tenants no rule matches. A tenant keeps its place in a rollout: raising a share only adds tenants."


offLabel : Locale -> String
offLabel locale =
    pick locale "Når flagget er av, server" "When the flag is off, serve"


offHint : Locale -> String
offHint locale =
    pick locale "Også for et arkivert flagg." "Also for an archived flag."


unsaved : Locale -> String
unsaved locale =
    pick locale "Ulagrede endringer" "Unsaved changes"


diffChecking : Locale -> String
diffChecking locale =
    pick locale "Regner ut hvem endringen treffer …" "Working out whom the change reaches …"


diffLine : Locale -> { before : Int, after : Int, added : Int, removed : Int } -> String
diffLine locale d =
    pick locale
        (n d.before ++ " → " ++ n d.after ++ " kunder: legger til " ++ n d.added ++ ", fjerner " ++ n d.removed)
        (n d.before ++ " → " ++ n d.after ++ " tenants: adds " ++ n d.added ++ ", removes " ++ n d.removed)


diffRemoves : Locale -> Int -> String
diffRemoves locale removed =
    pick locale
        (n removed ++ " kunder mister det de har nå.")
        (n removed ++ " tenants lose what they get now.")


commentLabel : Locale -> String
commentLabel locale =
    pick locale "Kommentar" "Comment"


commentHint : Locale -> Bool -> String
commentHint locale production =
    if production then
        pick locale "Hva endres og hvorfor. Står i historikken." "What changes and why. Kept in the history."

    else
        pick locale "Valgfri. Står i historikken." "Optional. Kept in the history."


commentRequired : Locale -> String
commentRequired locale =
    pick locale "Produksjon krever en kommentar på minst 5 tegn." "Production needs a comment of at least 5 characters."


save : Locale -> String
save locale =
    pick locale "Lagre" "Save"


discard : Locale -> String
discard locale =
    pick locale "Forkast" "Discard"


saveFailed : Locale -> String
saveFailed locale =
    pick locale "Endringen ble ikke lagret" "The change was not saved"


conflictTitle : Locale -> String
conflictTitle locale =
    pick locale "Noen andre lagret mens du redigerte" "Someone else saved while you edited"


conflictWho : Locale -> { by : String, n : Int, comment : String } -> String
conflictWho locale c =
    let
        why =
            if String.isEmpty c.comment then
                pick locale " uten kommentar." " without a comment."

            else
                ": «" ++ c.comment ++ "»."
    in
    pick locale
        (c.by ++ " lagret versjon " ++ n c.n ++ why ++ " Under ser du forskjellen fra deres versjon til utkastet ditt. Utkastet ditt er beholdt.")
        (c.by ++ " saved version " ++ n c.n ++ why ++ " Below is the difference from their version to your draft. Your draft is kept.")


takeTheirs : Locale -> String
takeTheirs locale =
    pick locale "Bruk deres versjon" "Use their version"


keepMine : Locale -> String
keepMine locale =
    pick locale "Behold utkastet mitt" "Keep my draft"


toggleTitle : Locale -> Bool -> String
toggleTitle locale on =
    if on then
        pick locale "Slå på flagget i produksjon?" "Turn the flag on in production?"

    else
        pick locale "Slå av flagget i produksjon?" "Turn the flag off in production?"


toggleConfirm : Locale -> Bool -> String
toggleConfirm locale on =
    if on then
        pick locale "Slå på" "Turn on"

    else
        pick locale "Slå av" "Turn off"


savedText : Locale -> Int -> String
savedText locale version =
    pick locale ("Lagret som versjon " ++ n version) ("Saved as version " ++ n version)


switchedText : Locale -> Bool -> String
switchedText locale on =
    if on then
        Locale.pick locale { nb = "Flagget er på", en = "The flag is on" }

    else
        Locale.pick locale { nb = "Flagget er av", en = "The flag is off" }
