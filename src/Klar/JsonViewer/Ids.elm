module Klar.JsonViewer.Ids exposing (..)

{-| Paths and DOM ids of `Klar.JsonViewer`. Not exposed.
-}

import Set exposing (Set)


{-| The paths above a node, from the root down: `"/a/b/c"` has `""`, `"/a"` and
`"/a/b"`.
-}
ancestorsOf : String -> List String
ancestorsOf at =
    let
        parts =
            String.split "/" at |> List.drop 1
    in
    List.range 0 (List.length parts - 1)
        |> List.map (\n -> List.take n parts |> List.map (\part -> "/" ++ part) |> String.concat)


openAt : Int -> Set String -> String -> Int -> Bool
openAt openDepth flipped at depth =
    (depth < openDepth) /= Set.member at flipped


pathDepth : String -> Int
pathDepth at =
    if at == "" then
        0

    else
        List.length (String.indexes "/" at)


pathOf : String -> String -> String
pathOf parent name =
    parent
        ++ "/"
        ++ (name
                |> String.replace "~" "~0"
                |> String.replace "/" "~1"
           )


{-| The DOM id of a row: a node by its path, a "Show more" row by "+" and the path
of its node.
-}
rowDomId : String -> String -> String
rowDomId viewerId key =
    if String.startsWith "+" key then
        domId viewerId "more" (String.dropLeft 1 key)

    else
        domId viewerId "row" key


{-| A DOM id for a button of the node at `path`: letters and digits stay, every
other character becomes `_` + its code point + `_`.
-}
domId : String -> String -> String -> String
domId viewerId kind at =
    viewerId
        ++ "-"
        ++ kind
        ++ "-"
        ++ (at
                |> String.toList
                |> List.map
                    (\c ->
                        if Char.isAlphaNum c && Char.toCode c < 128 then
                            String.fromChar c

                        else
                            "_" ++ String.fromInt (Char.toCode c) ++ "_"
                    )
                |> String.concat
           )
