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
memory of the keys just pressed: the component keeps a `Recent` in its `State` (from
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


{-| What the component remembers of the keys pressed on it: the steps it left to the page
that may be the start of a sequence, when the last of them was pressed, and which key it
let through last (whose repeats, while the key is held, go the same way).
-}
type Recent
    = Recent { pending : List String, at : Float, passed : String }


{-| No key in memory.
-}
nothingRecent : Recent
nothingRecent =
    Recent { pending = [], at = 0, passed = "" }


{-| How long after its first key a sequence can go on, as in `Klar.Shortcut`.
-}
sequenceTimeout : Float
sequenceTimeout =
    1200


{-| The message for a `keydown`, and whether the browser's own action is prevented.

  - `own` are the component's keys that fire again while the key is held, `ownOnce` those that
    do not, and `app` the application's, which fire once a press, as in `Klar.Shortcut` (the
    repeats send `ignore`, so that a held `d` cannot act on the next row too).
  - With the application's `shortcuts` known, a key that goes on with a sequence under way is
    left to the page (`remember`, not prevented) whatever is bound to it, and so is an unbound
    key that starts one. The rules are those of `decide` in `Klar.Shortcut`: a shortcut of one
    step fires at once and is never the start of a sequence.
  - Without them (`Nothing`) any unbound character may have started a sequence, so a character
    of `app` within 1.2 seconds after one is left to the page: an action lost is better than an
    action nobody asked for. The component's own keys only move or check, and always work.

Fails for every other key, so a component's further keys can come next (`Decode.oneOf`).

-}
hear :
    { recent : Recent, shortcuts : Maybe (List Notation.Keys), remember : Recent -> msg, ignore : msg }
    -> { own : List ( String, msg ), ownOnce : List ( String, msg ), app : List ( String, msg ) }
    -> Decoder ( msg, Bool )
hear { recent, shortcuts, remember, ignore } { own, ownOnce, app } =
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

                    keyName =
                        String.toLower info.key

                    steps =
                        Notation.pressed info

                    character =
                        (String.length info.key == 1)
                            && (info.key /= " ")
                            && (Notation.typedAsText info || not (info.ctrl || info.meta || info.alt))

                    earlier =
                        if time - memory.at < sequenceTimeout then
                            memory.pending

                        else
                            []

                    leave pending =
                        Decode.succeed ( remember (Recent { pending = pending, at = time, passed = keyName }), False )

                    unbound =
                        Decode.fail "not a key of the component or the application"

                    ownKey =
                        firstBinding steps (own ++ ownOnce)

                    anyKey =
                        firstBinding steps (own ++ ownOnce ++ app)
                in
                if Notation.isModifierOnly info.key then
                    -- the Ctrl of Ctrl+D neither starts nor ends a sequence
                    unbound

                else if repeat then
                    if memory.passed == keyName then
                        Decode.fail "a held key that was left to the page"

                    else
                        case ( firstBinding steps own, anyKey ) of
                            ( Just msg, _ ) ->
                                Decode.succeed ( msg, True )

                            ( Nothing, Just _ ) ->
                                Decode.succeed ( ignore, True )

                            ( Nothing, Nothing ) ->
                                unbound

                else
                    case shortcuts of
                        Just known ->
                            case ( sequenceStep known earlier steps, anyKey ) of
                                ( GoesOn pending, _ ) ->
                                    leave pending

                                ( _, Just msg ) ->
                                    Decode.succeed ( msg, True )

                                ( Starts pending, Nothing ) ->
                                    leave pending

                                ( NoSequence, Nothing ) ->
                                    if List.isEmpty earlier then
                                        unbound

                                    else
                                        -- a wrong key ends the sequence, for the page too
                                        leave []

                        Nothing ->
                            case ( ownKey, anyKey ) of
                                ( Just msg, _ ) ->
                                    Decode.succeed ( msg, True )

                                ( Nothing, Just msg ) ->
                                    if character && not (List.isEmpty earlier) then
                                        leave []

                                    else
                                        Decode.succeed ( msg, True )

                                ( Nothing, Nothing ) ->
                                    if character then
                                        leave [ keyName ]

                                    else
                                        unbound
            )


{-| What a key press is to the sequences of the application, with the steps that are then
under way (none when it completes one).
-}
type SequenceStep
    = GoesOn (List String)
    | Starts (List String)
    | NoSequence


sequenceStep : List Notation.Keys -> List String -> List String -> SequenceStep
sequenceStep shortcuts earlier pressed =
    let
        all =
            List.map (\(Notation.Keys notation) -> Notation.steps notation) shortcuts

        isStartOf longer start =
            List.length longer > List.length start && List.take (List.length start) longer == start

        startsOne start =
            List.any (\one -> isStartOf one start) all

        sofar =
            if List.isEmpty earlier then
                []

            else
                List.map (\step -> earlier ++ [ step ]) pressed
    in
    if List.any (\one -> List.member one all) sofar then
        GoesOn []

    else if List.any (\step -> List.member [ step ] all) pressed then
        NoSequence

    else
        case ( List.filter startsOne sofar, List.filter startsOne (List.map List.singleton pressed) ) of
            ( pending :: _, _ ) ->
                GoesOn pending

            ( [], pending :: _ ) ->
                Starts pending

            ( [], [] ) ->
                NoSequence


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
