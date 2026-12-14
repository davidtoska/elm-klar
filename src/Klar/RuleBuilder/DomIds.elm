module Klar.RuleBuilder.DomIds exposing (addGroupDomId, addRuleDomId, anchorDomId, bodyDomId, clearDomId, importButtonDomId, importDomId, importPanelDomId, jsonDomId, menuDomId, nodeDomId, toggleDomId, undoDomId)

{-| The DOM ids of the builder's controls.
-}

import Klar.Rule exposing (Rule(..))


nodeDomId : String -> Int -> String
nodeDomId prefix id =
    prefix ++ "-n" ++ String.fromInt id


toggleDomId : String -> Int -> String
toggleDomId prefix id =
    nodeDomId prefix id ++ "-toggle"


bodyDomId : String -> Int -> String
bodyDomId prefix id =
    nodeDomId prefix id ++ "-body"


menuDomId : String -> Int -> String
menuDomId prefix id =
    nodeDomId prefix id ++ "-menu"


addRuleDomId : String -> Int -> String
addRuleDomId prefix id =
    nodeDomId prefix id ++ "-add-rule"


addGroupDomId : String -> Int -> String
addGroupDomId prefix id =
    nodeDomId prefix id ++ "-add-group"


{-| The control that stands for a node when focus has to go to it.
-}
anchorDomId : String -> Rule -> String
anchorDomId prefix node =
    case node of
        GroupRule group ->
            toggleDomId prefix group.id

        ConditionRule condition ->
            nodeDomId prefix condition.id ++ "-remove"


clearDomId : String -> String
clearDomId prefix =
    prefix ++ "-clear"


undoDomId : String -> String
undoDomId prefix =
    prefix ++ "-undo"


importDomId : String -> String
importDomId prefix =
    prefix ++ "-import"


importButtonDomId : String -> String
importButtonDomId prefix =
    prefix ++ "-import-toggle"


jsonDomId : String -> String
jsonDomId prefix =
    prefix ++ "-json"


importPanelDomId : String -> String
importPanelDomId prefix =
    prefix ++ "-import-panel"
