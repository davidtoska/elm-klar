module Klar.Transfer.Ids exposing (filterId, listId, rowDomId, sideName)

{-| The DOM ids of the lists, the filter boxes and the rows.

Not for application code.

-}

import Klar.Remote as Remote exposing (Remote(..))
import Klar.Transfer.Types exposing (Action(..), Move(..), Side(..))


sideName : Side -> String
sideName side =
    case side of
        Available ->
            "available"

        ChosenSide ->
            "chosen"


listId : String -> Side -> String
listId domId side =
    domId ++ "-" ++ sideName side


filterId : String -> Side -> String
filterId domId side =
    case side of
        Available ->
            domId

        ChosenSide ->
            listId domId side ++ "-filter"


rowDomId : String -> Side -> Int -> String
rowDomId domId side index =
    domId
        ++ "-"
        ++ (case side of
                Available ->
                    "a"

                ChosenSide ->
                    "c"
           )
        ++ "-"
        ++ String.fromInt index
