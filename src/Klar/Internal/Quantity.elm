module Klar.Internal.Quantity exposing
    ( Fields
    , State(..)
    , Unit(..)
    , amount
    , amountIn
    , chooseUnitText
    , init
    , isTouched
    , mapUnit
    , missingText
    , rawText
    , setText
    , setUnitKey
    , setUntouched
    , unavailableUnitText
    , unitKey
    )

{-| The state and the reading of `Klar.QuantityInput`, shared with `Klar.Form`.
`QuantityInput.State` and `QuantityInput.Unit` are aliases of the types here, so
the form can keep a quantity in a slot, read its text and unit key, and say what
is wrong with it in the control's own words. Not exposed.
-}

import Klar.Internal.Number as Number
import Klar.Locale as Locale exposing (Locale)


{-| Exact raw text, a unit key and interaction state; never contains functions.
-}
type State
    = State Fields


{-| `typing`: changed by the user since they came into the field, and not left yet.
-}
type alias Fields =
    { id : String, raw : String, unit : Maybe String, touched : Bool, composing : Bool, typing : Bool }


init : String -> State
init id =
    State { id = id, raw = "", unit = Nothing, touched = False, composing = False, typing = False }


rawText : State -> String
rawText (State state) =
    state.raw


unitKey : State -> Maybe String
unitKey (State state) =
    state.unit


setText : String -> State -> State
setText text (State state) =
    State { state | raw = text, composing = False }


setUnitKey : Maybe String -> State -> State
setUnitKey key (State state) =
    State { state | unit = key }


{-| Hides the control's own validation, so its field shows only the error it is given.
-}
setUntouched : State -> State
setUntouched (State state) =
    State { state | touched = False }


isTouched : State -> Bool
isTouched (State state) =
    state.touched


{-| A unit with your own id, a human label and a compact symbol. Ids must be unique.
-}
type Unit id
    = Unit { id : id, label : String, symbol : String }


mapUnit : (a -> b) -> Unit a -> Unit b
mapUnit change (Unit option) =
    Unit { id = change option.id, label = option.label, symbol = option.symbol }


{-| The amount the text says, read in a language: `Ok Nothing` for blank text,
or why it is no amount (unfinished, not a number, not finite).
-}
amount : Locale -> State -> Result String (Maybe Float)
amount locale =
    amountIn { reading = locale, words = locale }


{-| As `amount`, with the text read in one language and the problem said in another.
-}
amountIn : { reading : Locale, words : Locale } -> State -> Result String (Maybe Float)
amountIn languages (State state) =
    let
        pick en nb =
            Locale.pick languages.words { en = en, nb = nb }

        text =
            String.trim state.raw
    in
    if state.composing then
        Err (pick "Finish entering the number" "Skriv ferdig tallet")

    else if text == "" then
        Ok Nothing

    else if String.endsWith "." text || String.endsWith "," text then
        Err (pick "Finish entering the number" "Skriv ferdig tallet")

    else
        case Number.read languages.reading text of
            Err _ ->
                Err (pick "Must be a number" "Må være et tall")

            Ok number ->
                if isNaN number || isInfinite number then
                    Err (pick "Must be a finite number" "Må være et endelig tall")

                else
                    Ok (Just number)


chooseUnitText : Locale -> String
chooseUnitText locale =
    Locale.pick locale { en = "Choose a unit", nb = "Velg en enhet" }


unavailableUnitText : Locale -> String
unavailableUnitText locale =
    Locale.pick locale { en = "The selected unit is unavailable", nb = "Den valgte enheten er utilgjengelig" }


missingText : Locale -> String
missingText locale =
    Locale.pick locale { en = "Enter a quantity", nb = "Oppgi en mengde" }
