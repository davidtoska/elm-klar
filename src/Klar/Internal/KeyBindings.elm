module Klar.Internal.KeyBindings exposing (ariaKeyShortcuts, match, press, usable)

{-| The application's keys on an element of a component (`Klar.WorkQueue.onKey`,
`Klar.Table.onKey`): which bindings can fire, the one matcher from a `keydown` to
them, and their `aria-keyshortcuts`.

The matching is that of `Klar.Internal.Keys` (`Notation.pressed`), as `Klar.Shortcut`
matches, so the same `Keys` fire the same way everywhere. Each component gives the
steps it keeps for itself (`reserved`); a binding for one of them is dropped, so a
component's own keyboard never changes behind the application's back.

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
