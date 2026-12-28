module Klar.JsonViewer.Helpers exposing (..)

{-| Pure helpers of `Klar.JsonViewer`: searching, marking and cutting text. Not exposed.
-}

import Html exposing (Html)
import Json.Encode as Encode
import Klar.Internal as Internal
import Klar.JsonViewer.Ids exposing (pathOf)
import Klar.JsonViewer.Types exposing (Config, Node(..))


{-| One walk of the value: the rows (below `maxDepth`) whose key or scalar value
contains the query, in document order. The query is already lower-cased.
-}
findMatches : Config -> String -> Node -> List String
findMatches config needle root =
    let
        -- what the row shows, so that what is marked is what was counted
        has text =
            String.contains needle (Internal.normalize text)

        hasText text =
            has (shownText text)

        walk at depth key node rest =
            let
                hit =
                    (case key of
                        Just name ->
                            hasText name

                        Nothing ->
                            False
                    )
                        || (case node of
                                JString text ->
                                    hasText text

                                JNumber number ->
                                    has (numberText number)

                                JBool flag ->
                                    has
                                        (if flag then
                                            "true"

                                         else
                                            "false"
                                        )

                                JNull ->
                                    has "null"

                                _ ->
                                    False
                           )

                below =
                    if depth >= config.maxDepth then
                        rest

                    else
                        case node of
                            JObject members ->
                                List.foldr (\( name, child ) acc -> walk (pathOf at name) (depth + 1) (Just name) child acc) rest members

                            JArray items ->
                                List.foldr (\( i, child ) acc -> walk (pathOf at (String.fromInt i)) (depth + 1) Nothing child acc) rest (List.indexedMap Tuple.pair items)

                            _ ->
                                rest
            in
            if hit then
                at :: below

            else
                below
    in
    walk "" 0 Nothing root []


{-| What the row shows for a key or a string: the text as JSON writes it, without the quotes.
-}
shownText : String -> String
shownText text =
    String.slice 1 -1 (Encode.encode 0 (Encode.string text))


{-| A path written for a person: "customer › name". The root is "JSON".
-}
spokenPath : String -> String -> String
spokenPath rootName at =
    if at == "" then
        rootName

    else
        at
            |> String.split "/"
            |> List.drop 1
            |> List.map (\part -> part |> String.replace "~1" "/" |> String.replace "~0" "~")
            |> String.join " › "


{-| Is this node above the current match, so that it must be open to show it?
-}
aboveCurrent : Maybe String -> String -> Bool
aboveCurrent current at =
    case current of
        Just found ->
            found /= at && (at == "" || String.startsWith (at ++ "/") found)

        Nothing ->
            False


{-| How many children of a node must be drawn to reach the current match, which may
lie past the "Show more" row.
-}
neededChildren : Maybe String -> List String -> Int
neededChildren current childPaths =
    case current of
        Nothing ->
            0

        Just found ->
            childPaths
                |> List.indexedMap
                    (\i childPath ->
                        if childPath == found || aboveCurrent current childPath then
                            i + 1

                        else
                            0
                    )
                |> List.maximum
                |> Maybe.withDefault 0


{-| The text cut into plain parts and `<mark>` parts for the (normalized) query.
`Internal.normalize` keeps the length of the text, so a position in the folded text
is the same in the original.
-}
marked : String -> String -> List (Html msg)
marked needle text =
    let
        lowered =
            Internal.normalize text

        width =
            String.length needle
    in
    if needle == "" || String.length lowered /= String.length text then
        [ Html.text text ]

    else
        let
            starts =
                String.indexes needle lowered
                    |> List.foldl
                        (\start ( kept, end ) ->
                            if start >= end then
                                ( start :: kept, start + width )

                            else
                                ( kept, end )
                        )
                        ( [], 0 )
                    |> Tuple.first
                    |> List.reverse

            build start ( position, parts ) =
                ( start + width
                , Html.mark [ Internal.cls [ "klar-highlight" ] ] [ Html.text (String.slice start (start + width) text) ]
                    :: (if start > position then
                            [ Html.text (String.slice position start text) ]

                        else
                            []
                       )
                    ++ parts
                )

            ( last, reversed ) =
                List.foldl build ( 0, [] ) starts
        in
        if List.isEmpty starts then
            [ Html.text text ]

        else
            List.reverse
                (if last < String.length text then
                    Html.text (String.dropLeft last text) :: reversed

                 else
                    reversed
                )


{-| A string as JSON writes it, in quotes, with the matches marked.
-}
quoted : String -> String -> List (Html msg)
quoted needle text =
    if needle == "" then
        [ Html.text (Encode.encode 0 (Encode.string text)) ]

    else
        Html.text "\"" :: marked needle (shownText text) ++ [ Html.text "\"" ]


{-| `String.left` counts UTF-16 units: a cut must not leave the first half of an
emoji (a surrogate pair) at the end.
-}
safeLeft : Int -> String -> String
safeLeft count text =
    let
        cut =
            String.left count text

        lastChar =
            String.foldr
                (\c found ->
                    case found of
                        Nothing ->
                            Just c

                        Just _ ->
                            found
                )
                Nothing
                cut
    in
    case lastChar of
        Just c ->
            if Char.toCode c >= 0xD800 && Char.toCode c <= 0xDBFF then
                String.dropRight 1 cut

            else
                cut

        Nothing ->
            cut


numberText : Float -> String
numberText number =
    if isNaN number || isInfinite number then
        "null"

    else
        String.fromFloat number


{-| `{ id, name, status, ... }`: the first keys of a collapsed object.
-}
previewKeys : List String -> String
previewKeys names =
    let
        take =
            names |> List.take 4 |> String.join ", "

        more =
            if List.length names > 4 || String.length take > 48 then
                ", ..."

            else
                ""
    in
    (if String.length take > 48 then
        String.left 48 take

     else
        take
    )
        ++ more
