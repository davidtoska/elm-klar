module Klar.Tree.DomIds exposing (..)

{-| The DOM ids of the rows of `Klar.Tree`. Not exposed.
-}


{-| The DOM id of the element of a node: the `li` with `role="treeitem"`, which
is what takes the keyboard focus. It is the id of the tree, `-n-` and the encoded
node id.
-}
rowDomId : String -> String -> String
rowDomId treeId nodeId =
    treeId ++ "-n-" ++ encodeId nodeId


{-| The DOM id of the row inside the element of a node, the part that names the
node (`aria-labelledby`). It is the id of the tree, `-l-` and the encoded node
id. The element of a node has `-n-` in the same place, so the two kinds of id
can never be mistaken for each other, whatever the node ids look like. (A check
on how an id ends, such as `_row`, would not be safe: an encoded node id can end
in the same letters.)
-}
nameDomId : String -> String -> String
nameDomId treeId nodeId =
    treeId ++ "-l-" ++ encodeId nodeId


{-| A node id as something that is safe in a DOM id: letters, digits and "-"
stay; every other character becomes `_` + its code point + `_`. Two different
node ids never give the same result, because `_` only ever starts or ends such a
code.
-}
encodeId : String -> String
encodeId raw =
    -- Every row needs it on every render: most ids are already safe, and
    -- those cost one pass without building anything.
    if String.all safeInId raw then
        raw

    else
        String.foldr
            (\c encoded ->
                if safeInId c then
                    String.cons c encoded

                else
                    "_" ++ String.fromInt (Char.toCode c) ++ "_" ++ encoded
            )
            ""
            raw


safeInId : Char -> Bool
safeInId c =
    let
        code =
            Char.toCode c
    in
    (code >= 97 && code <= 122) || (code >= 65 && code <= 90) || (code >= 48 && code <= 57) || code == 45
