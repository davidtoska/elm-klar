module Klar.SavedViews.Ids exposing (..)

{-| The DOM ids of the controls of a `Klar.SavedViews`. Not exposed.
-}


triggerDomId : String -> String
triggerDomId id =
    id ++ "-trigger"


popupDomId : String -> String
popupDomId id =
    id ++ "-popup"


itemDomId : String -> Int -> String
itemDomId id index =
    id ++ "-item-" ++ String.fromInt index


statusDomId : String -> String
statusDomId id =
    id ++ "-status"


nameDomId : String -> String
nameDomId id =
    id ++ "-name"


noteDomId : String -> String
noteDomId id =
    id ++ "-note"


renameDomId : String -> String
renameDomId id =
    id ++ "-rename"


confirmDomId : String -> String
confirmDomId id =
    id ++ "-confirm"


saveDomId : String -> String
saveDomId id =
    id ++ "-save"


resetDomId : String -> String
resetDomId id =
    id ++ "-reset"


questionDomId : String -> String
questionDomId id =
    id ++ "-question"
