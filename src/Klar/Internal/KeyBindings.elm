module Klar.Internal.KeyBindings exposing (Recent, ariaKeyShortcuts, hear, match, nothingRecent, press, usable)

{-| The application's keys on an element of a component (`Klar.WorkQueue.onKey`,
`Klar.Table.onKey`): which bindings can fire, the one matcher from a `keydown` to
them, and their `aria-keyshortcuts`.

The matching is that of `Klar.Internal.Keys` (`Notation.pressed`), as `Klar.Shortcut`
matches, so the same `Keys` fire the same way everywhere. Each component gives the
steps it keeps for itself (`reserved`); a binding for one of them is dropped, so a
component's own keyboard never changes behind the application's back.

**Sequences.** An application shortcut can be two keys, `g` then `d`
(`Shortcut.sequence`). The component hears both before the root element does, so a
binding for `d` alone would take the end of the sequence. `hear` is `match` with a
memory of the last key: the component keeps a `Recent` in its `State` (from
`nothingRecent`), stores the one that `remember` carries, and puts `nothingRecent` back
when one of its own messages moves something. The memory is that of the last drawn view,
since the browser must be answered at once: a second key within the same frame is not
known to follow the first.

-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Internal.Composition as Composition
import Klar.Internal.Keys as Notation
import Klar.Kbd.Aria as Aria


{-| The bindings that can fire, each with its one step: no sequences, no reserved
steps (in the notation of `Klar.Internal.Keys`), and the first of two bindings for
the same keys.
-}
usable : List String -> List { a | keys : Notation.Keys } -> List { step : String, binding : { a | keys : Notation.Keys } }
usable reserved bindings =
    List.foldl
        (\binding acc ->
            case Notation.steps ((\(Notation.Keys notation) -> notation) binding.keys) of
                [ step ] ->
                    if step == "" || List.member step reserved || List.any (\taken -> taken.step == step) acc then
                        acc

                    else
                        acc ++ [ { step = step, binding = binding } ]

                _ ->
                    acc
        )
        []
        bindings


{-| The message of the first binding whose step the `keydown` stands for. Fails for
any other key, for a key of an input method composition, and when there are no
bindings, so a component's own keys can come next (`Decode.oneOf`).
-}
match : List ( String, msg ) -> Decoder msg
match bindings =
    if List.isEmpty bindings then
        Decode.fail "no keys of the application"

    else
        Composition.unlessComposing press
            |> Decode.andThen
                (\info ->
                    case firstBinding (Notation.pressed info) bindings of
                        Just msg ->
                            Decode.succeed msg

                        Nothing ->
                            Decode.fail "not a key of the application"
                )


{-| What the component remembers of the keys pressed on it: when a character that it
does not bind was pressed, and which bound character it let through after that (whose
repeats, while the key is held, go the same way).
-}
type Recent
    = Recent { at : Maybe Float, passed : String }


{-| No key in memory.
-}
nothingRecent : Recent
nothingRecent =
    Recent { at = Nothing, passed = "" }


{-| How long after its first key a sequence can go on, as in `Klar.Shortcut`.
-}
sequenceTimeout : Float
sequenceTimeout =
    1200


{-| The message for a `keydown`, and whether the browser's own action is prevented.

  - `own` are the component's keys and fire again while the key is held; `app` are the
    application's and fire once a press, as in `Klar.Shortcut` (the repeats send `ignore`,
    so that a held `d` cannot act on the next row too).
  - A character typed without Ctrl, Alt or Cmd that nothing binds is remembered
    (`remember`, not prevented). A bound one within 1.2 seconds after it is left to the page
    (the same message, not prevented) and empties the memory.
  - A key with Ctrl, Alt or Cmd and a named key (Enter, the arrows, Space) always work.

Fails for every other key, so a component's further keys can come next (`Decode.oneOf`).

-}
hear : { recent : Recent, remember : Recent -> msg, ignore : msg } -> { own : List ( String, msg ), app : List ( String, msg ) } -> Decoder ( msg, Bool )
hear { recent, remember, ignore } { own, app } =
    Composition.unlessComposing
        (Decode.map3 (\info repeat time -> { info = info, repeat = repeat, time = time })
            press
            (Decode.oneOf [ Decode.field "repeat" Decode.bool, Decode.succeed False ])
            (Decode.oneOf [ Decode.field "timeStamp" Decode.float, Decode.succeed 0 ])
        )
        |> Decode.andThen
            (\{ info, repeat, time } ->
                let
                    (Recent memory) =
                        recent

                    steps =
                        Notation.pressed info

                    character =
                        (String.length info.key == 1)
                            && (info.key /= " ")
                            && (Notation.typedAsText info || not (info.ctrl || info.meta || info.alt))

                    follows =
                        case memory.at of
                            Just at ->
                                time - at < sequenceTimeout

                            Nothing ->
                                False

                    bound msg =
                        if character && not repeat && follows then
                            Decode.succeed ( remember (Recent { at = Nothing, passed = String.toLower info.key }), False )

                        else if character && repeat && memory.passed == String.toLower info.key then
                            Decode.fail "a held key that was left to the page"

                        else
                            Decode.succeed ( msg, True )
                in
                case ( firstBinding steps own, firstBinding steps app ) of
                    ( Just msg, _ ) ->
                        bound msg

                    ( Nothing, Just msg ) ->
                        bound
                            (if repeat then
                                ignore

                             else
                                msg
                            )

                    ( Nothing, Nothing ) ->
                        if character && not repeat then
                            Decode.succeed ( remember (Recent { at = Just time, passed = "" }), False )

                        else
                            Decode.fail "not a key of the component or the application"
            )


{-| What the matcher reads of a `keydown`. A missing modifier is not held.
-}
press : Decoder (Notation.Press {})
press =
    Decode.map7 (\key code ctrl metaKey alt shift mac -> { key = key, code = code, ctrl = ctrl, meta = metaKey, alt = alt, shift = shift, mac = mac })
        (Decode.field "key" Decode.string)
        (Decode.oneOf [ Decode.field "code" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "ctrlKey" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.field "metaKey" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.field "altKey" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.field "shiftKey" Decode.bool, Decode.succeed False ])
        Notation.onMac


{-| The value of `aria-keyshortcuts` for the usable bindings ("" for none).
-}
ariaKeyShortcuts : { mac : Bool } -> List String -> List { a | keys : Notation.Keys } -> String
ariaKeyShortcuts platform reserved bindings =
    usable reserved bindings
        |> List.filterMap (\{ binding } -> Aria.keyShortcuts platform binding.keys)
        |> String.join " "


firstBinding : List String -> List ( String, msg ) -> Maybe msg
firstBinding steps bindings =
    case bindings of
        [] ->
            Nothing

        ( step, msg ) :: rest ->
            if List.member step steps then
                Just msg

            else
                firstBinding steps rest
