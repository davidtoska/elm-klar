module Klar.Cascader.Ids exposing
    ( columnId
    , groupId
    , itemDomId
    , popupId
    , resultDomId
    , resultsId
    , searchId
    , treeId
    )

{-| The DOM ids of `Klar.Cascader`, all derived from the id of the field.

Not for application code.

-}


treeId : String -> String
treeId domId =
    domId ++ "-tree"


searchId : String -> String
searchId domId =
    domId ++ "-search"


popupId : String -> String
popupId domId =
    domId ++ "-popup"


resultsId : String -> String
resultsId domId =
    domId ++ "-results"


columnId : String -> Int -> String
columnId domId depth =
    domId ++ "-col-" ++ String.fromInt depth


{-| The group of the nodes of a column after the first (owned by the open branch
before it).
-}
groupId : String -> Int -> String
groupId domId depth =
    domId ++ "-group-" ++ String.fromInt depth


itemDomId : String -> Int -> Int -> String
itemDomId domId depth index =
    domId ++ "-c" ++ String.fromInt depth ++ "-" ++ String.fromInt index


resultDomId : String -> Int -> String
resultDomId domId index =
    domId ++ "-r" ++ String.fromInt index
