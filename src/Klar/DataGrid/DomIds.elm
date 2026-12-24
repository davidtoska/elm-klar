module Klar.DataGrid.DomIds exposing (cellDomId, footDomId, gridDomId, inputDomId, proxyDomId, saveDomId)

{-| The DOM ids of the grid's parts.
-}

import Klar.Internal as Internal


{-| The element with the grid role, which scrolls in a `virtual` grid. The id given
to `init` is on the root, which is there in every state of the data.
-}
gridDomId : String -> String
gridDomId id =
    id ++ "-grid"


{-| The DOM id of a cell: the grid id, `-c-`, the row key and the column id, each
made safe for an id.
-}
cellDomId : String -> String -> String -> String
cellDomId gridId row column =
    -- sanitizeId escapes every "_" of a key ("_" becomes "_5f_"), so a key that holds
    -- the separator cannot end early; the tests check keys that hold it
    gridId ++ "_-_c_-_" ++ Internal.sanitizeId row ++ "_-_" ++ Internal.sanitizeId column


{-| The DOM id of a cell of the footer row of totals, by its column id.
-}
footDomId : String -> String -> String
footDomId gridId column =
    gridId ++ "_-_foot_-_" ++ Internal.sanitizeId column


{-| The DOM id of the text box of a cell being edited.
-}
inputDomId : String -> String -> String -> String
inputDomId gridId row column =
    cellDomId gridId row column ++ "_-_input"


{-| The DOM id of the clipboard box: there is one, in the focused cell, so its id is the
grid's (the box of a cell the focus is leaving has another: `viewProxy`).
-}
proxyDomId : String -> String
proxyDomId gridId =
    gridId ++ "_-_clipboard"



-- VIEW


{-| The DOM id of the line that says why a row was not saved (`viewSaveProblems`).
-}
saveDomId : String -> String -> String
saveDomId gridId key =
    gridId ++ "_-_save_-_" ++ Internal.sanitizeId key
