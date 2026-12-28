module Klar.PinInput.Code exposing
    ( Kind(..), Code, Change
    , empty, resize, accepts, clean
    , enter, fromInput, fromComposition, entered, backspace, delete, fill
    , isComplete, value, charAt, firstEmpty
    )

{-| The pure logic of `Klar.PinInput`: the boxes as a list, and what a key, a typed
character or a paste does to them. Nothing here knows about the DOM; the view turns
a `Change` into a focus command.

Invariants: a `Code` has one entry per box, and an edit either is refused (`Nothing`,
the boxes stay exactly as they were) or gives the new boxes and, when focus must
move, the index of the box that gets it.

@docs Kind, Code, Change
@docs empty, resize, accepts, clean
@docs enter, fromInput, fromComposition, entered, backspace, delete, fill
@docs isComplete, value, charAt, firstEmpty

-}


{-| Which characters a box takes.
-}
type Kind
    = Digits
    | Alphanumeric


{-| One entry per box, `Nothing` for an empty one.
-}
type alias Code =
    List (Maybe Char)


{-| The boxes after an edit, and the box that gets focus (`Nothing`: focus stays).
-}
type alias Change =
    { code : Code, focus : Maybe Int }


{-| `n` empty boxes.
-}
empty : Int -> Code
empty n =
    List.repeat n Nothing


{-| The same boxes, cut or padded to `n`.
-}
resize : Int -> Code -> Code
resize n code =
    List.take n code ++ List.repeat (n - List.length code) Nothing


{-| Does a box of this kind take the character? ASCII digits, and for
`Alphanumeric` also the ASCII letters A to Z in either case.
-}
accepts : Kind -> Char -> Bool
accepts kind char =
    case kind of
        Digits ->
            Char.isDigit char

        Alphanumeric ->
            Char.isDigit char || Char.isUpper char || Char.isLower char


{-| The characters of a typed or pasted text, as the boxes would take them: the
full-width digits and letters of an input method (`１２３`) count as the ordinary
ones, and the separators people write codes with (spaces, hyphens, dashes) are
dropped. Every other character is kept, so a caller can refuse it.
-}
clean : String -> List Char
clean text =
    String.toList text
        |> List.map halfWidth
        |> List.filter (not << isSeparator)


halfWidth : Char -> Char
halfWidth char =
    let
        code =
            Char.toCode char
    in
    if code >= 0xFF10 && code <= 0xFF19 || code >= 0xFF21 && code <= 0xFF3A || code >= 0xFF41 && code <= 0xFF5A then
        Char.fromCode (code - 0xFEE0)

    else
        char


isSeparator : Char -> Bool
isSeparator char =
    List.member char [ ' ', '\t', '\n', '\u{00A0}', '\u{202F}', '\u{3000}', '-', '‐', '‑', '‒', '–', '—', '−' ]


{-| Text put into box `index`: one character fills that box and moves focus to the
next box (none after the last); several (a paste, a code filled in by the phone)
fill the boxes from `index` on, or from the first box when there are exactly as many
characters as boxes, and focus goes to the box after the last one filled. Refused
(`Nothing`) when there is nothing left after `clean`, when a character does not
belong, or when the characters do not fit: nothing is cut off or dropped.
-}
enter : Kind -> Int -> String -> Code -> Maybe Change
enter kind index text code =
    let
        chars =
            clean text

        n =
            List.length chars

        size =
            List.length code

        start =
            if n == size then
                0

            else
                index
    in
    if n == 0 || index < 0 || index >= size || not (List.all (accepts kind) chars) || start + n > size then
        Nothing

    else
        Just
            { code = List.indexedMap (\i box -> pick (i - start) chars |> Maybe.map Just |> Maybe.withDefault box) code
            , focus =
                if n == 1 then
                    if index + 1 < size then
                        Just (index + 1)

                    else
                        Nothing

                else
                    Just (Basics.min (start + n) (size - 1))
            }


pick : Int -> List a -> Maybe a
pick i list =
    if i < 0 then
        Nothing

    else
        List.head (List.drop i list)


{-| The new value of a box as the browser reports it after an `input` event (on a
phone, or a paste), with the caret. `box` is the box the event came from, `at` the
box the text goes to: the same one, unless focus is still on its way to the next box
(keys faster than a frame), when it is that next box.

  - An empty value is the box emptied (a phone's backspace); focus stays.
  - Text the boxes already hold from where it would go is the same commit reported
    twice (`compositionend` and then `input` in some browsers): nothing happens.
  - A whole code (as many characters as boxes, all accepted) is taken as it is, also
    when it was pasted over a selected character it starts or ends with.
  - Otherwise the text that was added is worked out with `entered` and put in with
    `enter`.

-}
fromInput : Kind -> { box : Int, at : Int } -> { text : String, caret : Int } -> Code -> Maybe Change
fromInput kind { box, at } input code =
    let
        chars =
            clean input.text

        size =
            List.length code
    in
    if input.text == "" then
        if box >= 0 && box < size then
            Just { code = setAt box Nothing code, focus = Nothing }

        else
            Nothing

    else if holds box chars code then
        Nothing

    else if List.length chars == size && List.all (accepts kind) chars then
        enter kind 0 input.text code

    else
        enter kind at (entered (charAt box code) input) code


{-| An `input` event while an input method composes (Android keyboards compose in a
box for letters, so every key arrives this way). When what was added is one
character the box takes, it is put in at once, as a key would be; anything else
waits for the end of the composition.
-}
fromComposition : Kind -> { box : Int, at : Int } -> { text : String, caret : Int } -> Code -> Maybe Change
fromComposition kind { box, at } input code =
    if holds box (clean input.text) code then
        Nothing

    else
        case clean (entered (charAt box code) input) of
            [ char ] ->
                if accepts kind char then
                    enter kind at (String.fromChar char) code

                else
                    Nothing

            _ ->
                Nothing


{-| Do the boxes already hold these characters from where they would go (the first
box for a whole code, `box` otherwise)?
-}
holds : Int -> List Char -> Code -> Bool
holds box chars code =
    let
        n =
            List.length chars

        start =
            if n == List.length code then
                0

            else
                box
    in
    n > 0 && List.map Just chars == List.take n (List.drop start code)


{-| What was added to a box that held `old` and now holds `text` with the caret at
`caret` (`-1` when unknown): the old character is taken out on the side where it
still is. A box whose old character was replaced (it was selected) gives the whole
text.
-}
entered : Maybe Char -> { text : String, caret : Int } -> String
entered old { text, caret } =
    case old of
        Nothing ->
            text

        Just char ->
            let
                was =
                    String.fromChar char

                w =
                    String.length was

                n =
                    String.length text
            in
            if n <= w then
                text

            else if caret == n && String.startsWith was text then
                -- typed after the old character
                String.dropLeft w text

            else if caret >= 0 && caret < n && String.slice caret (caret + w) text == was then
                -- typed before it: the old character follows the caret
                String.left caret text ++ String.dropLeft (caret + w) text

            else if String.startsWith was text then
                String.dropLeft w text

            else if String.endsWith was text then
                String.dropRight w text

            else
                text


{-| Backspace in box `index`: a filled box is emptied and keeps focus; in an empty
box the box before it is emptied and gets focus. Nothing happens in the first box
when it is empty.
-}
backspace : Int -> Code -> Change
backspace index code =
    if charAt index code /= Nothing then
        { code = setAt index Nothing code, focus = Nothing }

    else if index > 0 then
        { code = setAt (index - 1) Nothing code, focus = Just (index - 1) }

    else
        { code = code, focus = Nothing }


{-| Delete in box `index`: the box is emptied and keeps focus.
-}
delete : Int -> Code -> Change
delete index code =
    { code = setAt index Nothing code, focus = Nothing }


{-| A code given by the application, from the first box on, with `clean` applied.
Fewer characters than boxes leave the last boxes empty; `""` empties them all.
`Nothing` when a character does not belong or there are more characters than boxes.
-}
fill : Kind -> String -> Code -> Maybe Code
fill kind text code =
    let
        chars =
            clean text

        size =
            List.length code
    in
    if List.length chars > size || not (List.all (accepts kind) chars) then
        Nothing

    else
        Just (List.map Just chars ++ List.repeat (size - List.length chars) Nothing)


{-| Every box holds a character the kind takes.
-}
isComplete : Kind -> Code -> Bool
isComplete kind code =
    not (List.isEmpty code)
        && List.all
            (\box ->
                case box of
                    Just char ->
                        accepts kind char

                    Nothing ->
                        False
            )
            code


{-| The code when it is complete, otherwise `Nothing`.
-}
value : Kind -> Code -> Maybe String
value kind code =
    if isComplete kind code then
        Just (String.fromList (List.filterMap identity code))

    else
        Nothing


{-| The character in box `index`.
-}
charAt : Int -> Code -> Maybe Char
charAt index code =
    pick index code |> Maybe.andThen identity


{-| The first empty box, or `Nothing` when all are filled.
-}
firstEmpty : Code -> Maybe Int
firstEmpty code =
    code
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, box ) -> box == Nothing)
        |> List.head
        |> Maybe.map Tuple.first


setAt : Int -> Maybe Char -> Code -> Code
setAt index box code =
    List.indexedMap
        (\i old ->
            if i == index then
                box

            else
                old
        )
        code
