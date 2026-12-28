module Klar.Internal.Keys exposing
    ( Keys(..)
    , Press
    , canonical
    , isModifierOnly
    , normalizeStep
    , onMac
    , physical
    , pressed
    , shiftedSymbol
    , steps
    , typedAsText
    , words
    )

{-| The keys of a shortcut, shared by [Klar.Shortcut](Klar-Shortcut) (which makes
and listens to them) and [Klar.Kbd](Klar-Kbd) (which draws them). `Shortcut.Keys`
is an alias of this type, so the application never sees the text inside.

The text is the notation of the keys: `"mod+k"`, `"g o"` (a sequence), `"shift+enter"`,
`"mod++"` (the plus key with Ctrl), always normalized by `normalizeStep`.

It is also the one matcher from a key press to that notation (`canonical`, `physical`, `shiftedSymbol`),
shared by `Klar.Shortcut` and the components that take `Keys` of the application
(`Klar.WorkQueue`), so the same `Keys` fire the same way everywhere.

-}

import Json.Decode as Decode exposing (Decoder)


{-| The keys, in the notation above.
-}
type Keys
    = Keys String


{-| `"g m"` -> `[ "g", "m" ]`; `"mod+k"` -> `[ "mod+k" ]`.
-}
steps : String -> List String
steps keys =
    keys
        |> String.words
        |> List.map normalizeStep


{-| One step with its modifiers in a fixed order (`mod`, `alt`, `shift`) and the
other names of the modifiers (`ctrl`, `cmd`, `option` ...) replaced.
-}
normalizeStep : String -> String
normalizeStep original =
    let
        step =
            String.toLower original

        parts =
            String.split "+" step
                |> List.filter (\part -> part /= "")
                |> List.map modifierName

        isModifier part =
            part == "mod" || part == "alt" || part == "shift"

        key =
            -- the plus key itself: "+", "mod++", "shift++"
            if step == "+" || String.endsWith "++" step then
                "+"

            else
                parts |> List.filter (not << isModifier) |> List.reverse |> List.head |> Maybe.withDefault ""

        has modifier =
            List.member modifier parts
    in
    String.concat
        [ if has "mod" then
            "mod+"

          else
            ""
        , if has "alt" then
            "alt+"

          else
            ""
        , if has "shift" then
            "shift+"

          else
            ""
        , key
        ]


{-| Other names for the modifiers: `ctrl` and `cmd` are `mod`, `option` is `alt`. A
modifier that is not known would otherwise be taken for the key and swallowed.
-}
modifierName : String -> String
modifierName part =
    case part of
        "ctrl" ->
            "mod"

        "control" ->
            "mod"

        "cmd" ->
            "mod"

        "command" ->
            "mod"

        "meta" ->
            "mod"

        "option" ->
            "alt"

        _ ->
            part


{-| The words of the keys, one list for each step of a sequence: the modifiers in
the order Ctrl, Alt, Shift and then the key. These are the words that
[Klar.Kbd](Klar-Kbd) turns into caps and spoken names, so this is the one table
of key names; nothing else draws them.

    words (Keys "mod+k") == [ [ "Ctrl", "K" ] ]

    words (Keys "g m") == [ [ "G" ], [ "M" ] ]

    words (Keys "pageup") == [ [ "PageUp" ] ]

-}
words : Keys -> List (List String)
words (Keys keys) =
    steps keys
        |> List.map (\step -> List.map capName (stepParts step))


{-| The modifiers and the key of a step, as `steps` normalizes it: `"mod+k"` is
`[ "mod", "k" ]`, `"mod++"` is `[ "mod", "+" ]` and `"+"` is `[ "+" ]`.
-}
stepParts : String -> List String
stepParts step =
    if step == "+" then
        [ "+" ]

    else if String.endsWith "++" step then
        (String.dropRight 2 step |> String.split "+" |> List.filter (\part -> part /= "")) ++ [ "+" ]

    else
        String.split "+" step |> List.filter (\part -> part /= "")


capName : String -> String
capName part =
    case part of
        "mod" ->
            "Ctrl"

        "alt" ->
            "Alt"

        "shift" ->
            "Shift"

        "esc" ->
            "Esc"

        "enter" ->
            "Enter"

        "space" ->
            "Space"

        "tab" ->
            "Tab"

        "backspace" ->
            "Backspace"

        "delete" ->
            "Delete"

        "home" ->
            "Home"

        "end" ->
            "End"

        "pageup" ->
            "PageUp"

        "pagedown" ->
            "PageDown"

        "up" ->
            "↑"

        "down" ->
            "↓"

        "left" ->
            "←"

        "right" ->
            "→"

        other ->
            String.toUpper other



-- MATCHING A KEY PRESS


{-| What the matcher reads of a `keydown`: `KeyboardEvent.key` and `code`, the
modifiers, and whether the keyboard is a Mac's (`onMac`).
-}
type alias Press a =
    { a
        | key : String
        , code : String
        , ctrl : Bool
        , meta : Bool
        , alt : Bool
        , shift : Bool
        , mac : Bool
    }


{-| The steps a key press outside a text field stands for, as `steps` writes them:
its canonical name, with Ctrl, Alt or Cmd held the place of its key, and for a
symbol with Shift the place of its key (`shiftedSymbol`). A binding of one step
matches the press when its step is one of these.
-}
pressed : Press a -> List String
pressed info =
    canonical False info
        :: List.filterMap identity [ physical False info, shiftedSymbol False info ]


{-| A symbol or a digit typed with Shift, named by the place of its key
(`KeyboardEvent.code`) as the symbol on that key without Shift on a US keyboard,
with the modifiers of `canonical`: Shift and the period key is `shift+.` whether
it types `>` (US) or `:` (Norwegian), Ctrl, Shift and 1 is `mod+shift+1`. A
symbol typed with AltGr or Option is text and has no place here; letters and
named keys already count Shift in `canonical`.
-}
shiftedSymbol : Bool -> Press a -> Maybe String
shiftedSymbol typing info =
    let
        symbol =
            case String.toList info.key of
                [ c ] ->
                    not (Char.isAlphaNum c) && c /= ' '

                _ ->
                    False
    in
    if info.shift && symbol && not (typedAsText info) then
        symbolPlace info.code
            |> Maybe.map
                (\key ->
                    -- the canonical name ends with the one-character key
                    String.dropRight 1 (canonical typing info) ++ "shift+" ++ key
                )

    else
        Nothing


{-| `"Period"` is `.`, `"Digit1"` is `1`: the unshifted US symbol of a key.
-}
symbolPlace : String -> Maybe String
symbolPlace code =
    case code of
        "Period" ->
            Just "."

        "Comma" ->
            Just ","

        "Slash" ->
            Just "/"

        "Semicolon" ->
            Just ";"

        "Quote" ->
            Just "'"

        "BracketLeft" ->
            Just "["

        "BracketRight" ->
            Just "]"

        "Backslash" ->
            Just "\\"

        "Minus" ->
            Just "-"

        "Equal" ->
            Just "="

        "Backquote" ->
            Just "`"

        _ ->
            if String.length code == 6 && String.startsWith "Digit" code then
                Just (String.dropLeft 5 code)

            else
                Nothing


{-| Is the keyboard a Mac's? Read from the window the event belongs to; an event
without one (a test) is a PC.
-}
onMac : Decoder Bool
onMac =
    Decode.map2 (++)
        (Decode.oneOf [ Decode.at [ "view", "navigator", "userAgentData", "platform" ] Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.at [ "view", "navigator", "platform" ] Decode.string, Decode.succeed "" ])
        |> Decode.map
            (\platform ->
                List.any (\word -> String.contains word (String.toLower platform)) [ "mac", "iphone", "ipad", "ipod" ]
            )


{-| Text typed through the AltGr layer, like `[` on a German keyboard (AltGr and
the eight key), or through Option on a Mac ("å" for Option and A, a dead key for
Option and N). Windows reports AltGr as Ctrl and Alt together, and the Mac's
Option key as Alt; the character that comes out is all the user meant. Alt
alone with a symbol on a PC types nothing: that is `alt` and the symbol.
-}
typedAsText : Press a -> Bool
typedAsText info =
    info.alt
        && (info.mac || info.ctrl)
        && (info.key
                == "Dead"
                || (String.length info.key == 1 && not (isAsciiLetterOrDigit info.key) && info.key /= " ")
           )


isAsciiLetterOrDigit : String -> Bool
isAsciiLetterOrDigit key =
    case String.toList key of
        [ c ] ->
            Char.isAlphaNum c

        _ ->
            False


{-| Is the key a modifier by itself (the press of Ctrl before the K of Ctrl+K)?
-}
isModifierOnly : String -> Bool
isModifierOnly key =
    key == "Control" || key == "Shift" || key == "Alt" || key == "Meta" || key == "AltGraph" || key == "CapsLock" || key == "OS" || key == "Fn"


{-| The canonical name of a key press: `mod+k`, `shift+n`, `esc`, `?`. A letter is
lower case whatever Caps Lock says; Shift counts for letters and named keys.
-}
canonical : Bool -> Press a -> String
canonical typing info =
    let
        key =
            keyName info.key

        isLetter =
            String.length key == 1 && Char.isAlpha (String.toList key |> List.head |> Maybe.withDefault ' ')

        shiftMatters =
            info.shift && (isLetter || String.length key > 1)

        altGr =
            typedAsText info
    in
    String.concat
        [ modifiersOf typing altGr info
        , if shiftMatters then
            "shift+"

          else
            ""
        , key
        ]


{-| The press named by the place of its key (`KeyK`, `Digit1`), for a letter or a
digit pressed with Ctrl, Alt or Cmd whose key is not that letter or digit: a key
of another alphabet, a symbol of an AZERTY digit row, or what Option makes of it
on a Mac.
-}
physical : Bool -> Press a -> Maybe String
physical typing info =
    if (info.ctrl || info.meta || info.alt) && not (isAsciiLetterOrDigit info.key) then
        placeOf info.code
            |> Maybe.map
                (\key ->
                    modifiersOf typing False info
                        ++ (if info.shift then
                                "shift+"

                            else
                                ""
                           )
                        ++ key
                )

    else
        Nothing


{-| `"KeyK"` is `k`, `"Digit1"` is `1`.
-}
placeOf : String -> Maybe String
placeOf code =
    if String.length code == 4 && String.startsWith "Key" code then
        Just (String.toLower (String.dropLeft 3 code))

    else if String.length code == 6 && String.startsWith "Digit" code then
        Just (String.dropLeft 5 code)

    else
        Nothing


{-| `mod+` and `alt+` for the modifiers held. On a Mac `mod` is Cmd, and Ctrl
also counts as `mod` except in a field, where Ctrl+A, Ctrl+E and Ctrl+K edit
the text: there it is a modifier of its own that no shortcut uses.
-}
modifiersOf : Bool -> Bool -> Press a -> String
modifiersOf typing altGr info =
    let
        ctrl =
            info.ctrl && not altGr

        ctrlApart =
            ctrl && info.mac && typing
    in
    String.concat
        [ if ctrlApart then
            "ctrl+"

          else
            ""
        , if (ctrl && not ctrlApart) || info.meta then
            "mod+"

          else
            ""
        , if info.alt && not altGr then
            "alt+"

          else
            ""
        ]


keyName : String -> String
keyName key =
    case key of
        "Escape" ->
            "esc"

        " " ->
            "space"

        "ArrowUp" ->
            "up"

        "ArrowDown" ->
            "down"

        "ArrowLeft" ->
            "left"

        "ArrowRight" ->
            "right"

        _ ->
            String.toLower key
