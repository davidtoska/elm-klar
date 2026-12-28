module Klar.CommandPalette.Ids exposing (..)

{-| The DOM ids of the parts of a `Klar.CommandPalette`. Not exposed.
-}


inputId : String -> String
inputId id =
    id ++ "-input"


listboxId : String -> String
listboxId id =
    id ++ "-listbox"


listId : String -> String
listId id =
    id ++ "-list"


retryId : String -> String
retryId id =
    id ++ "-retry"


optionId : String -> Int -> String
optionId id index =
    id ++ "-option-" ++ String.fromInt index
