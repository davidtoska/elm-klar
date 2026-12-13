module Klar.Internal.Fuzzy exposing (Match, best, inOrder)

{-| The match of letters in order that `Klar.Search` and the select family share, so a
select and a search find the same texts: the letters of a word appear in this order,
close together.

Close together means within `3n` characters (n letters) in a text of at most 60
characters (a label), and within `2n + 2` in a longer one (a description, where
letters spread over many words would match nearly anything). The width runs from
the first letter to the last.

`best` also says how good the match is, as a quality from 0 (best) to 3, over the
best place in the text. The place it gives is the place to highlight, so a mark
always shows why the text ranked where it did.

-}


{-| A match of letters in order: where each letter is, and its quality (0 to 3).
-}
type alias Match =
    { positions : List Int
    , quality : Int
    }


{-| Every place of one letter of the query in the text, in order.
-}
type alias Places =
    { size : Int
    , at : List Int
    }


places : List String -> String -> List Places
places letters haystack =
    List.map (\letter -> { size = String.length letter, at = String.indexes letter haystack }) letters


{-| Whether the letters appear in this order and close together, so "brgn" finds
"Bergen" but "aron" does not find "Navigation and structure". The same texts as
`best` finds, found more cheaply: the first place that fits is enough.
-}
inOrder : List String -> String -> Bool
inOrder letters haystack =
    case places letters haystack of
        first :: rest ->
            anyFits (limitFor letters haystack) first.size (List.take maxStarts first.at) rest

        [] ->
            False


anyFits : Int -> Int -> List Int -> List Places -> Bool
anyFits limit size starts rest =
    case starts of
        [] ->
            False

        start :: laterStarts ->
            case walk (start + size) rest [] [ start ] of
                Just ( positions, advanced ) ->
                    width start positions <= limit || anyFits limit size laterStarts advanced

                Nothing ->
                    -- a walk from a later start can only end later
                    False


{-| The best place where the letters appear in order and close together, and its
quality:

  - 0: every run of adjacent letters starts a word ("gtord" in "Go to orders":
    G, To, ORDers)
  - 1: the first letter starts a word and the letters lie within `2n` characters
    ("brgn" in "Bergen")
  - 2: the first letter starts a word, or the letters lie within `2n` characters
  - 3: letters scattered inside a word ("gto" in "Agitator")

Of the places with the best quality, the narrowest wins, then the first. A word
starts at the start of the text or after a character that is neither an ASCII
letter nor a digit (a space, `-`, `/`, `.`, `(` ...); letters beyond ASCII count
as letters.

The texts it finds are exactly those of `inOrder`: the walk from each start of the
first letter (at most `maxStarts`) gives the narrowest place from that start, which
settles qualities 1 to 3 and whether there is a match at all. Only then is quality 0
looked for, over every place of every letter (`wordRuns`, one merge per letter).

-}
best : List String -> String -> Maybe Match
best letters haystack =
    case places letters haystack of
        first :: rest ->
            let
                limit =
                    limitFor letters haystack

                search =
                    { haystack = haystack, limit = limit, close = 2 * List.length letters, size = first.size }
            in
            case bestStart search (List.take maxStarts first.at) rest Nothing of
                Just found ->
                    case wordRuns { limit = limit, haystack = haystack } first rest of
                        Just positions ->
                            Just { positions = positions, quality = 0 }

                        Nothing ->
                            Just { positions = found.positions, quality = found.quality }

                Nothing ->
                    Nothing

        [] ->
            Nothing


{-| How wide a match may be: `3n` in a text of at most 60 characters, `2n + 2` in a
longer one.
-}
limitFor : List String -> String -> Int
limitFor letters haystack =
    let
        n =
            List.length letters
    in
    if String.length haystack <= 60 then
        max (3 * n) (2 * n + 2)

    else
        2 * n + 2


{-| How many places of the first letter are tried: enough for any label of a
list, and a limit for a long text full of one letter.
-}
maxStarts : Int
maxStarts =
    16


width : Int -> List Int -> Int
width start positions =
    List.foldl (\position _ -> position) start positions - start + 1


type alias Found =
    { quality : Int
    , width : Int
    , positions : List Int
    }


bestStart :
    { haystack : String, limit : Int, close : Int, size : Int }
    -> List Int
    -> List Places
    -> Maybe Found
    -> Maybe Found
bestStart search starts rest found =
    case starts of
        [] ->
            found

        start :: laterStarts ->
            case walk (start + search.size) rest [] [ start ] of
                Just ( positions, advanced ) ->
                    let
                        wide =
                            width start positions

                        atWord =
                            startsWord search.haystack start

                        quality =
                            if atWord && wide <= search.close then
                                1

                            else if atWord || wide <= search.close then
                                2

                            else
                                3

                        better =
                            case found of
                                Just previous ->
                                    quality < previous.quality || (quality == previous.quality && wide < previous.width)

                                Nothing ->
                                    True
                    in
                    if wide <= search.limit && better then
                        bestStart search laterStarts advanced (Just { quality = quality, width = wide, positions = positions })

                    else
                        bestStart search laterStarts advanced found

                Nothing ->
                    -- a walk from a later start can only end later
                    found


{-| Follows the letters through the text from `offset`, each at its first place
after the one before: the narrowest place from the first letter's start. Gives the
positions (the start included in `found`) and the places with those before each
letter's position dropped: a walk from a later start finds every letter at or after
where this one did, so it can go on from them, and all the walks of one text cost
one pass over the places.
-}
walk : Int -> List Places -> List Places -> List Int -> Maybe ( List Int, List Places )
walk offset rest advanced found =
    case rest of
        [] ->
            Just ( List.reverse found, List.reverse advanced )

        letter :: others ->
            case dropBefore offset letter.at of
                (position :: _) as remaining ->
                    walk (position + letter.size) others ({ letter | at = remaining } :: advanced) (position :: found)

                [] ->
                    Nothing


dropBefore : Int -> List Int -> List Int
dropBefore offset positions =
    case positions of
        position :: others ->
            if position < offset then
                dropBefore offset others

            else
                positions

        [] ->
            []


{-| Whether a word starts at this position.
-}
startsWord : String -> Int -> Bool
startsWord haystack position =
    if position <= 0 then
        True

    else
        case String.uncons (String.slice (position - 1) position haystack) of
            Just ( before, _ ) ->
                Char.toCode before < 128 && not (Char.isAlphaNum before)

            Nothing ->
                True



-- EVERY RUN AT A WORD START


{-| A partial match that ends with a letter at `at`: where it started, where the
next letter would be adjacent, and the positions so far (last first).
-}
type alias Chain =
    { at : Int
    , start : Int
    , next : Int
    , path : List Int
    }


type alias Context =
    { limit : Int
    , haystack : String
    }


{-| The narrowest place where every run of adjacent letters starts a word, within
the limit. Letter by letter, each place of the letter gets the chain that ends
there with the latest start (so the narrowest): it continues the chain of the
letter just before it, or, at a word start, the best chain that ends anywhere
before it. One merge of two sorted lists per letter.
-}
wordRuns : Context -> Places -> List Places -> Maybe (List Int)
wordRuns context first rest =
    first.at
        |> List.filter (startsWord context.haystack)
        |> List.map (\position -> { at = position, start = position, next = position + first.size, path = [ position ] })
        |> extendRuns context rest
        |> List.foldl narrower Nothing
        |> Maybe.map (\chain -> List.reverse chain.path)


narrower : Chain -> Maybe Chain -> Maybe Chain
narrower chain found =
    case found of
        Just previous ->
            if chain.at - chain.start < previous.at - previous.start then
                Just chain

            else
                found

        Nothing ->
            Just chain


extendRuns : Context -> List Places -> List Chain -> List Chain
extendRuns context rest chains =
    case rest of
        [] ->
            chains

        letter :: others ->
            if List.isEmpty chains then
                []

            else
                extendRuns context others (sweep context letter.size letter.at chains Nothing Nothing [])


{-| Goes through the places of the letter and the chains together, both sorted.
`last` is the chain that ends last before the place, `latest` the one with the
latest start among those that end before it.
-}
sweep : Context -> Int -> List Int -> List Chain -> Maybe Chain -> Maybe Chain -> List Chain -> List Chain
sweep context size positions chains last latest made =
    case positions of
        [] ->
            List.reverse made

        position :: laterPositions ->
            case chains of
                chain :: laterChains ->
                    if chain.at < position then
                        sweep context size positions laterChains (Just chain) (Just (latestStart chain latest)) made

                    else
                        sweep context size laterPositions chains last latest (place context size position last latest made)

                [] ->
                    case latest of
                        Nothing ->
                            -- no chain before any later place either
                            List.reverse made

                        Just chain ->
                            if position - chain.start + 1 > context.limit then
                                -- every later place is wider still
                                List.reverse made

                            else
                                sweep context size laterPositions chains last latest (place context size position last latest made)


{-| Of two chains, the one that started later (the narrower); the second on a tie.
-}
latestStart : Chain -> Maybe Chain -> Chain
latestStart chain latest =
    case latest of
        Just other ->
            if chain.start > other.start then
                chain

            else
                other

        Nothing ->
            chain


place : Context -> Int -> Int -> Maybe Chain -> Maybe Chain -> List Chain -> List Chain
place context size position last latest made =
    let
        adjacent =
            case last of
                Just chain ->
                    if chain.next == position then
                        Just chain

                    else
                        Nothing

                Nothing ->
                    Nothing

        jump =
            case latest of
                Just chain ->
                    if startsWord context.haystack position then
                        Just chain

                    else
                        Nothing

                Nothing ->
                    Nothing

        from =
            case ( adjacent, jump ) of
                ( Just a, Just j ) ->
                    -- on a tie the adjacent letter, so the run stays one mark
                    Just (latestStart j (Just a))

                ( Just a, Nothing ) ->
                    Just a

                ( Nothing, j ) ->
                    j
    in
    case from of
        Just chain ->
            if position - chain.start + 1 <= context.limit then
                { at = position, start = chain.start, next = position + size, path = position :: chain.path } :: made

            else
                made

        Nothing ->
            made
