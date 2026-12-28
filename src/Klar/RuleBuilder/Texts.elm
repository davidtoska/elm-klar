module Klar.RuleBuilder.Texts exposing (Texts, texts)

{-| The built-in texts of the rule builder, in each locale.
-}

import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule exposing (Condition, Group, Rule(..))


type alias Texts =
    { builder : String
    , all : String
    , any : String
    , ofTheFollowing : String
    , combine : String
    , not : String
    , and : String
    , or : String
    , conditions : Int -> String
    , issues : Int -> String
    , addRule : String
    , addRuleLong : String
    , addGroup : String
    , addGroupLong : String
    , moveUp : String
    , moveDown : String
    , duplicate : String
    , remove : String
    , moveGroupUp : String
    , moveGroupDown : String
    , duplicateGroup : String
    , removeGroup : String
    , groupActions : String
    , collapse : String
    , expand : String
    , rootEmpty : String
    , groupEmpty : String
    , noComplete : String
    , ruleOf : Int -> Int -> String
    , ruleN : Int -> String
    , groupN : Int -> String
    , negateRule : String
    , negateGroup : String
    , summary : String
    , reset : String
    , showJson : String
    , hideJson : String
    , importJson : String
    , importLabel : String
    , importHint : String
    , apply : String
    , cancel : String
    , download : String
    , fileName : String
    , notJson : String
    , notARule : String
    , tooDeep : Int -> Int -> String
    , negated : String
    , undo : String
    , removedRule : String
    , removedGroup : String
    , cleared : String
    , imported : String
    }


texts : Locale -> Texts
texts lang =
    Locale.pick lang
        { nb =
            { builder = "Regelbygger"
            , all = "Alle"
            , any = "Minst én"
            , ofTheFollowing = "av følgende"
            , combine = "Hvilke betingelser må stemme"
            , not = "Ikke"
            , and = "og"
            , or = "eller"
            , conditions =
                \n ->
                    if n == 1 then
                        "1 betingelse"

                    else
                        String.fromInt n ++ " betingelser"
            , issues =
                \n ->
                    if n == 1 then
                        "1 feil"

                    else
                        String.fromInt n ++ " feil"

            -- One line is a "betingelse", as it is a "condition" in English; "regel" is the whole
            , addRule = "Betingelse"
            , addRuleLong = "Legg til betingelse"
            , addGroup = "Gruppe"
            , addGroupLong = "Legg til gruppe"
            , moveUp = "Flytt opp"
            , moveDown = "Flytt ned"
            , duplicate = "Dupliser"
            , remove = "Fjern"
            , moveGroupUp = "Flytt gruppen opp"
            , moveGroupDown = "Flytt gruppen ned"
            , duplicateGroup = "Dupliser gruppen"
            , removeGroup = "Fjern gruppen"
            , groupActions = "Handlinger for gruppen"
            , collapse = "Skjul gruppen"
            , expand = "Vis gruppen"
            , rootEmpty = "Ingen betingelser ennå. Alle rader tas med."
            , groupEmpty = "Gruppen er tom."
            , noComplete = "Ingen fullstendige betingelser"
            , ruleOf = \n count -> "Betingelse " ++ String.fromInt n ++ " av " ++ String.fromInt count

            -- the same word as ruleOf, after the name of a control ("Felt, betingelse 2")
            , ruleN = \n -> "betingelse " ++ String.fromInt n
            , groupN = \n -> "Gruppe " ++ String.fromInt n
            , negateRule = "Ikke: snu hele regelen"
            , negateGroup = "Ikke: snu gruppen"
            , summary = "Sammendrag"
            , reset = "Nullstill"
            , showJson = "Vis JSON"
            , hideJson = "Skjul JSON"
            , importJson = "Importer JSON"
            , importLabel = "Lim inn en regel som JSON"
            , importHint = "Regelen erstatter den du har nå. Du kan angre etterpå."
            , apply = "Bruk"
            , cancel = "Avbryt"
            , download = "Last ned"
            , fileName = "regel.json"
            , notJson = "Teksten er ikke gyldig JSON."
            , notARule = "JSON-en beskriver ikke en regel (type, combinator, children ...)."
            , tooDeep =
                \depth limit ->
                    "Regelen har "
                        ++ levelsNb depth
                        ++ " med grupper, men høyst "
                        ++ levelsNb limit
                        ++ " er tillatt. Forenkle regelen og prøv igjen."
            , negated = "Regelen snur en gruppe (\"not\": true), og det kan ikke brukes her. Fjern det og prøv igjen."
            , undo = "Angre"
            , removedRule = "Betingelsen ble fjernet."
            , removedGroup = "Gruppen ble fjernet."
            , cleared = "Alle betingelser ble fjernet."
            , imported = "Regelen ble importert."
            }
        , en =
            { builder = "Rule builder"
            , all = "All"
            , any = "Any"
            , ofTheFollowing = "of the following"
            , combine = "Which conditions must match"
            , not = "Not"
            , and = "and"
            , or = "or"
            , conditions =
                \n ->
                    if n == 1 then
                        "1 condition"

                    else
                        String.fromInt n ++ " conditions"
            , issues =
                \n ->
                    if n == 1 then
                        "1 issue"

                    else
                        String.fromInt n ++ " issues"
            , addRule = "Condition"
            , addRuleLong = "Add condition"
            , addGroup = "Group"
            , addGroupLong = "Add group"
            , moveUp = "Move up"
            , moveDown = "Move down"
            , duplicate = "Duplicate"
            , remove = "Remove"
            , moveGroupUp = "Move group up"
            , moveGroupDown = "Move group down"
            , duplicateGroup = "Duplicate group"
            , removeGroup = "Remove group"
            , groupActions = "Group actions"
            , collapse = "Collapse group"
            , expand = "Expand group"
            , rootEmpty = "No conditions yet. Every row is included."
            , groupEmpty = "The group is empty."
            , noComplete = "No complete conditions"
            , ruleOf = \n count -> "Condition " ++ String.fromInt n ++ " of " ++ String.fromInt count

            -- the same word as ruleOf, after the name of a control ("Field, condition 2")
            , ruleN = \n -> "condition " ++ String.fromInt n
            , groupN = \n -> "Group " ++ String.fromInt n
            , negateRule = "Not: negate the whole rule"
            , negateGroup = "Not: negate the group"
            , summary = "Summary"
            , reset = "Reset"
            , showJson = "Show JSON"
            , hideJson = "Hide JSON"
            , importJson = "Import JSON"
            , importLabel = "Paste a rule as JSON"
            , importHint = "It replaces the current rule. You can undo it afterwards."
            , apply = "Apply"
            , cancel = "Cancel"
            , download = "Download"
            , fileName = "rule.json"
            , notJson = "The text is not valid JSON."
            , notARule = "The JSON does not describe a rule (type, combinator, children ...)."
            , tooDeep =
                \depth limit ->
                    "The rule has "
                        ++ levelsEn depth
                        ++ " of groups, but at most "
                        ++ levelsEn limit
                        ++ " are allowed. Simplify the rule and try again."
            , negated = "The rule negates a group (\"not\": true), which cannot be used here. Remove the negation and try again."
            , undo = "Undo"
            , removedRule = "The condition was removed."
            , removedGroup = "The group was removed."
            , cleared = "All conditions were removed."
            , imported = "The rule was imported."
            }
        }


{-| The number of levels as text for the `Locale.nb` locale, in the singular or the
plural.
-}
levelsNb : Int -> String
levelsNb n =
    if n == 1 then
        "1 nivå"

    else
        String.fromInt n ++ " nivåer"


{-| "1 level", "4 levels"
-}
levelsEn : Int -> String
levelsEn n =
    if n == 1 then
        "1 level"

    else
        String.fromInt n ++ " levels"
