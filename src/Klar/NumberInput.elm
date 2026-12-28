module Klar.NumberInput exposing
    ( view, Attribute
    , State, Msg, init, update
    , value, text, setValue, setLimits, clear, isValid, isTouched, problem
    , parse
    , label, labelHidden, hint, error, errorMaybe, required, optionalText
    , min, max, step, noSteppers
    , decimals, grouped, prefixText, suffixText, alignRight, placeholder, size
    , disabled, readOnly, name
    , settings
    )

{-| A number field that understands how people write numbers. It keeps the
text the user types ("1 234,5" or "12.5") and turns it into a number, so it is
stateful.

Use when: the value is a number that people type in their own way, with limits, decimals or a unit.
Do not use when: the value is plain text (use `Klar.TextInput`).
Quick path: `init`, `update`, `view`, `value`

    import Klar.NumberInput as NumberInput

    type alias Model =
        { quantity : NumberInput.State }

    init : Model
    init =
        { quantity = NumberInput.init "line-quantity" }

    -- update
    QuantityMsg inner ->
        let
            ( quantity, cmd ) =
                NumberInput.update inner model.quantity
        in
        ( { model | quantity = quantity }, Cmd.map QuantityMsg cmd )

    -- view
    NumberInput.view QuantityMsg
        [ NumberInput.label "Quantity"
        , NumberInput.min 1
        , NumberInput.max 500
        , NumberInput.suffixText "pcs"
        ]
        model.quantity

    -- read the number
    NumberInput.value model.quantity -- Maybe Float

The `String` given to `init` is the DOM id of the input, so there is no `id`
attribute. The application reads the number with `value`, reacts to changes by
comparing `value` before and after `update`, and uses `isTouched` to show errors
only after the user has been in the field once.

The input is a text input with a numeric keyboard hint, not the browser's
`type="number"`, so what the user types is kept as typed until the field is
left.

`label`, `labelHidden`, `hint`, `error`, `errorMaybe`, `required` and
`optionalText` are the common field attributes. They come with the field
wrapper ([Klar.Field](Klar-Field)) that most Klar inputs are built on, so they
mean the same in all of them: the wrapper draws the label, the required marker,
the hint and the error message around the input and connects them for screen
readers (`for`, `aria-describedby`, `aria-invalid`, `aria-required`). The number
field is always inside the wrapper, so it does not move when an error comes and
goes.

**Typing.** The field reads what is typed in the language of the field
(`settings`), the way `Klar.Format` writes numbers. In English a point is the
decimal point and a comma groups thousands: `1,234.5` and `1234.5` are both
1234.5, and `1,234` is 1234. In Norwegian a comma is the decimal comma, and a
space or a point groups thousands, as people write them: `1 234,5`, `1.234,5`
and `1234,5` are all 1234.5 and `1,234` is 1.234. A lone point before three
digits (`10.000`) is refused as unclear, ten or ten thousand, and the error says
how to write it; the text stays as typed.
Spaces and apostrophes are ignored in both. The other separator than the
decimal one that cannot group thousands is read as the decimal separator: `1,5`,
`12,34` and `0,500` in English, `1.5`, `12.25` and `0.500` in Norwegian. A
number written with both separators is read with the last one as the decimal
separator, so `1.234,56` and `1,234.56` are both 1234.56. Whatever the field
reads, it shows when it is left, so a reading the user did not mean is seen at
once. See `parse`.

**What the field shows.** The number is written by `Klar.Format` when the user
leaves the field, with the separators of the language: a point as the decimal
point in English and a comma in Norwegian, and with `grouped` a comma between
the thousands in English (`100,000`) and a no-break space in Norwegian
(`100 000`). The range error writes its limits in the same way. A negative
number begins with the minus sign of the keyboard, so that the text can be
edited and copied into a spreadsheet.

**Errors.** Text that is not a number shows the built-in error "Must be a
number". A number outside `min` and `max` shows the built-in range error, such
as "Must be between 1 and 500 pcs" ("Must be at least ..." or "Must be at most
..." when only one limit is set, with the `suffixText` unit added). Both replace
the application's own `error` until they are fixed. While the user is typing the
messages wait until the field is left, because "-" or "1," may be the start of a
number; only text with letters in it is reported at once.

**A typed number is never changed.** A number outside `min` and `max` is never
moved into the range behind the user's back. If someone types a discount of 55 %
where the highest allowed is 50, the field keeps 55 (it does not quietly become
50), shows the built-in error "Must be between 0 and 50" once the field is left,
and `isValid` is `False` from the first keystroke until it is fixed. The same
holds for a number you put in with `setValue`. Only stepping, with the + and -
buttons or the keyboard, moves a number into the range, because the user asked
for exactly that.

`isValid` knows the limits from the attributes of the view, which the field
learns when the user focuses, types in, leaves or steps it. A number that you
put in with `setValue` before any of that, such as one loaded from a server,
needs `setLimits` once, with the same attributes you give to `view`.

**Keyboard.** Arrow up and down change the number by `step`, and with Shift (or
with page up and page down) by ten steps. Stepping keeps to the grid of the steps
from `min` (or 0), as the browser's own number field does: with a step of 5, 3
goes up to 5. Stepping never leaves `min` and `max`. Home puts in `min` and End
puts in `max`, as in a spin button; a field without that limit leaves the key to
the caret, and so does Shift with it (to select text). The mouse wheel never
changes the number. A pasted number that
carries the unit of the field (`12 kg`, `USD 12`) is read without it.
Leaving the field, or pressing Enter, rounds the number to `decimals` (half
away from zero, on the decimal digits, as `Klar.Format` rounds: `1.005` is
`1.01`) and formats it; Enter still lets a surrounding form submit. Escape
throws away the text being typed and brings back the number from before; its
default is then prevented, so a dialog around the field stays open. The + and -
buttons are not in the Tab order; held down with the mouse, they step again and
again (after 400 ms, every 60 ms) until they are let go, the field is left, a
limit is reached or 15 seconds have passed.

**Phones.** The field asks for the numeric keyboard (`inputmode` decimal, or
numeric with `decimals 0`), also when it has no `min`. A field whose `min` is
below zero gets the full keyboard instead, because the numeric keyboard of an
iPhone has no minus key (Android's has one); a field without `min` keeps the
numeric keyboard, so an iPhone user cannot type a minus sign there.

**Accessibility.** The input has the role `spinbutton` with `aria-valuemin`,
`aria-valuemax` and `aria-valuenow`, and an `aria-valuetext` that is the text
of the field with its unit, so a screen reader reads "1 234,5 kg" as the field
shows it and not "1234.5".

**In a browser test.** The field is an ordinary text input and takes no part in
selecting: its key handler ignores every key pressed with Ctrl, Cmd or Alt, so the
browser's own Select all works for a person. A test driven by the Chrome DevTools
Protocol is different: `Input.dispatchKeyEvent` with the Ctrl modifier is only a
key event, and Chrome does not run "select all" for it unless the event also
carries `commands: ["selectAll"]`. The text is then not selected, and a following
`Input.insertText` writes into the old text, not over it. Select the text yourself
(`element.select()`, or a triple click) before inserting, then leave the field (Tab
or a blur) so that it formats and commits the number. The same is true of
`Klar.TextInput`.

The built-in texts (the errors, the names of the + and - buttons) and the number
format (the decimal and thousands separators, in what is shown and what is read)
follow `settings`.


# View

@docs view, Attribute


# State

@docs State, Msg, init, update


# The number

@docs value, text, setValue, setLimits, clear, isValid, isTouched, problem


# Reading numbers

@docs parse


# Label, hint and error

@docs label, labelHidden, hint, error, errorMaybe, required, optionalText


# Range and steps

@docs min, max, step, noSteppers


# Display

@docs decimals, grouped, prefixText, suffixText, alignRight, placeholder, size


# State and browser hints

@docs disabled, readOnly, name


# Language

@docs settings

-}

import Browser.Dom as Dom
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Number as Number
import Klar.Internal.TextField as TextField
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..))
import Process
import Task



-- STATE


{-| The state of a number field: the text being typed, the number read from it
and whether the user has been in the field. Make one with `init`, keep it in
your model and give it to `view` and `update`.
-}
type State
    = State Fields


type alias Fields =
    { id : String
    , value : Maybe Float
    , draft : Maybe String
    , touched : Bool
    , focused : Bool

    -- the number before the text being typed, for Escape
    , before : Maybe Float

    -- a stepper button that is held down, and a counter that drops old timers
    , holding : Maybe Hold
    , presses : Int

    -- the `min` and `max` the field last saw (in a message of the view, or from
    -- `setLimits`), so that `isValid` can tell whether the number is inside them
    , range : ( Maybe Float, Maybe Float )
    }


{-| An empty field. The `String` is the DOM id of the input; it must be unique
on the page, because the label, hint and error point at it. To start with a
number, use `setValue`.

    NumberInput.init "line-quantity" |> NumberInput.setValue (Just 12)

-}
init : String -> State
init id =
    State
        { id = id
        , value = Nothing
        , draft = Nothing
        , touched = False
        , focused = False
        , before = Nothing
        , holding = Nothing
        , presses = 0
        , range = ( Nothing, Nothing )
        }


{-| The number in the field, or `Nothing` when the field is empty or the text
is not a number. A number outside `min` and `max` is returned as it was typed;
`isValid` tells whether it is inside them. While the user types it is the number as typed; it is
rounded to `decimals` when the user leaves the field or presses Enter. A field that is taken off
the page while the user is in it is not left until it is drawn again, so round the number
yourself when you save from there.
-}
value : State -> Maybe Float
value (State state) =
    state.value


{-| The text in the field that has not been replaced by the formatted number yet:
text the user is still typing, or text that is not a number (it stays as typed
when the field is left). `""` once the field has formatted its number, and for an
empty field (or one holding only spaces). Together with `value` it tells an empty field from garbage:
`value == Nothing && text /= ""` means the person typed something that is not a
number, so send that text (not an empty string) to a server that checks it, and
the person is not told the field is required. What to send for the field: the
number, or the text that is not one:

    quantityWire : NumberInput.State -> String
    quantityWire quantity =
        case NumberInput.value quantity of
            Just number ->
                String.fromFloat number

            Nothing ->
                NumberInput.text quantity

-}
text : State -> String
text (State state) =
    case state.draft of
        Just raw ->
            if String.trim raw == "" then
                ""

            else
                raw

        Nothing ->
            ""


{-| Shows a number, or an empty field for `Nothing`, and throws away any text
that was being typed. The number is not moved into `min` and `max`: `isValid`
tells whether it is inside the limits the field knows (see `setLimits`). It is
shown as the attributes of the view say (`decimals`, `grouped`, `settings`), so
the decimal separator matches the language.
-}
setValue : Maybe Float -> State -> State
setValue maybe (State state) =
    State { state | value = maybe, draft = Nothing }


{-| Tells the state the limits (`min` and `max`) in the given attributes, so that
`isValid` knows them before the user has touched the field. Pass the list you
give to `view`; the other attributes in it are ignored. The number is never
changed.

A field learns its limits by itself when the user focuses, types in, leaves or
steps it. This is for a number that you put in with `setValue` before that, such
as a value loaded from a server, and for limits that change while the field is
on the screen.

    quantity : List (NumberInput.Attribute Msg)
    quantity =
        [ NumberInput.label "Quantity", NumberInput.min 1, NumberInput.max 500 ]

    NumberInput.init "line-quantity"
        |> NumberInput.setLimits quantity
        |> NumberInput.setValue (Just 700)
        |> NumberInput.isValid
    --> False

-}
setLimits : List (Attribute msg) -> State -> State
setLimits attributes (State state) =
    let
        config =
            configure attributes
    in
    State { state | range = ( config.min, config.max ) }


{-| Empties the field and forgets that the user has been in it (`isTouched` is
`False` again), for example for a "Clear form" button.
-}
clear : State -> State
clear (State state) =
    State { state | value = Nothing, draft = Nothing, touched = False }


{-| `True` when the field is empty or holds a number inside `min` and `max`, and
`False` when the text is not a number or the number is outside them. It answers
at once, also while the user is still typing, although the field's own messages
wait until the field is left. A number outside the limits is never moved into
them (only stepping does that), so the application decides what to do.

The limits are the ones the field was last given: by the attributes of the view,
which the field learns when the user focuses, types in, leaves or steps it, or
by `setLimits`. An empty field counts as valid: for a number that is required,
also check `value` for `Nothing`.

-}
isValid : State -> Bool
isValid ((State state) as current) =
    isReadable current && withinRange state.range state.value


{-| The text in the field is empty or a number (whatever its size). The number
was read from the text as it was typed (`readTyped`).
-}
isReadable : State -> Bool
isReadable (State state) =
    case state.draft of
        Nothing ->
            True

        Just raw ->
            String.trim raw == "" || state.value /= Nothing


withinRange : ( Maybe Float, Maybe Float ) -> Maybe Float -> Bool
withinRange ( low, high ) maybeNumber =
    case maybeNumber of
        Nothing ->
            True

        Just number ->
            not (isBelow low number) && not (isAbove high number)


isBelow : Maybe Float -> Float -> Bool
isBelow low number =
    Maybe.map (\bound -> number < bound) low |> Maybe.withDefault False


isAbove : Maybe Float -> Float -> Bool
isAbove high number =
    Maybe.map (\bound -> number > bound) high |> Maybe.withDefault False


{-| `True` once the user has left the field, pressed Enter in it or used one of
the stepper buttons. Use it to show errors only after the first visit. `clear`
makes it `False` again.
-}
isTouched : State -> Bool
isTouched (State state) =
    state.touched



-- UPDATE


type alias Rules =
    { min : Maybe Float
    , max : Maybe Float
    , step : Float
    , decimals : Maybe Int

    -- the language the text is read in: a comma groups thousands in English
    -- and is the decimal comma in Norwegian
    , locale : Locale

    -- the prefix and suffix texts, which a pasted number may carry ("12 kg")
    , units : List String
    }


{-| A stepper button held down: which press it is, and how it steps.
-}
type alias Hold =
    { press : Int
    , rules : Rules
    , multiplier : Float
    , repeats : Int
    }


{-| The most steps one hold makes (15 seconds), in case the release of the mouse
button never comes (the window lost the focus, a context menu opened, or the
buttons went away while held).
-}
maxRepeats : Int
maxRepeats =
    250


{-| The messages a number field sends: typing, focus, leaving the field and the
steppers. `view` wraps them with the function you give it; hand them to `update`
when they come back.
-}
type Msg
    = Typed Rules String
    | Focused Rules
    | Committed Rules
    | Entered Rules
    | Stepped Rules Float
    | Jumped Rules Float
    | Pressed Rules Float
    | Held Int
    | Released
    | Reverted
    | Noop


{-| Moves the field on after one of its messages. The `Cmd` puts the focus back
in the input after a stepper button was used, so pass it on with `Cmd.map`.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    case msg of
        Typed rules raw ->
            -- Every message brings the limits the view was given, so that
            -- `isValid` is right while the user is still typing.
            ( State
                { state
                    | draft = Just raw
                    , value = readTyped rules raw
                    , range = rangeOf rules
                    , before =
                        if state.draft == Nothing then
                            state.value

                        else
                            state.before
                }
            , Cmd.none
            )

        Focused rules ->
            ( State { state | focused = True, range = rangeOf rules }, Cmd.none )

        Committed rules ->
            -- the field was left; a held stepper stops too
            ( State (commit rules { state | focused = False, holding = Nothing }), Cmd.none )

        Entered rules ->
            -- Enter: format the number, but the cursor stays
            ( State (commit rules state), Cmd.none )

        Stepped rules multiplier ->
            ( State (stepBy rules multiplier state), Internal.focus state.id Noop )

        Jumped rules bound ->
            -- Home or End: the limit itself, asked for by the user
            ( State
                { state
                    | value = Just bound
                    , draft = Nothing
                    , touched = True
                    , range = rangeOf rules
                }
            , Cmd.none
            )

        Pressed rules multiplier ->
            let
                press =
                    state.presses + 1

                stepped =
                    stepBy rules multiplier state
            in
            ( State { stepped | presses = press, holding = Just { press = press, rules = rules, multiplier = multiplier, repeats = 0 } }
            , Cmd.batch
                [ Process.sleep 400 |> Task.perform (\_ -> Held press)
                , Internal.focus state.id Noop
                ]
            )

        Held press ->
            case state.holding of
                Just hold ->
                    if hold.press == press && hold.repeats >= maxRepeats then
                        ( State { state | holding = Nothing }, Cmd.none )

                    else if hold.press == press then
                        let
                            stepped =
                                stepBy hold.rules hold.multiplier state
                        in
                        if stepped.value == state.value then
                            -- a limit is reached
                            ( State { stepped | holding = Nothing }, Cmd.none )

                        else
                            ( State { stepped | holding = Just { hold | repeats = hold.repeats + 1 } }
                            , -- a field that was taken off the page hears no release
                              Process.sleep 60
                                |> Task.andThen (\_ -> Dom.getElement state.id)
                                |> Task.attempt
                                    (\field ->
                                        case field of
                                            Ok _ ->
                                                Held press

                                            Err _ ->
                                                Released
                                    )
                            )

                    else
                        ( State state, Cmd.none )

                Nothing ->
                    ( State state, Cmd.none )

        Released ->
            if state.holding == Nothing then
                ( State state, Cmd.none )

            else
                ( State { state | holding = Nothing }, Cmd.none )

        Reverted ->
            -- Escape: the text being typed goes, the number from before is back
            ( State { state | draft = Nothing, value = state.before }, Cmd.none )

        Noop ->
            ( State state, Cmd.none )


{-| One step (or ten) from the number in the field, on the grid of the steps and
inside the limits.
-}
stepBy : Rules -> Float -> Fields -> Fields
stepBy rules multiplier state =
    let
        base =
            case state.draft of
                Just raw ->
                    readTyped rules raw |> Maybe.withDefault (Maybe.withDefault 0 state.value)

                Nothing ->
                    Maybe.withDefault 0 state.value

        places =
            Basics.max (decimalPlaces rules.step)
                (Basics.max (decimalPlaces base) (Maybe.withDefault 0 rules.decimals))

        next =
            roundTo places (onGrid rules base multiplier)
                |> roundToDecimals rules
                |> keepInRange rules
    in
    { state | value = Just next, draft = Nothing, touched = True, range = rangeOf rules }


{-| The field was left (or Enter was pressed): the text becomes a formatted
number. The number is rounded to the decimals the field was given, but never
moved into `min` and `max`: a number outside them stays as typed and is shown
as an error.
-}
commit : Rules -> Fields -> Fields
commit rules state =
    let
        seen =
            { state | touched = True, range = rangeOf rules }
    in
    case state.draft of
        Nothing ->
            seen

        Just raw ->
            if String.trim raw == "" then
                { seen | draft = Nothing, value = Nothing }

            else
                case readTyped rules raw of
                    Just number ->
                        { seen | draft = Nothing, value = Just (roundToDecimals rules number) }

                    Nothing ->
                        seen


rangeOf : Rules -> ( Maybe Float, Maybe Float )
rangeOf rules =
    ( rules.min, rules.max )


roundToDecimals : Rules -> Float -> Float
roundToDecimals rules number =
    case rules.decimals of
        Just places ->
            roundTo places number

        Nothing ->
            number


{-| What the user typed, read in the language of the field. A unit of the field
at the start or the end (`12 kg`, `USD 12`, as a spreadsheet copies it) is
left out of the reading; the text itself is kept as it was typed.
-}
readTyped : Rules -> String -> Maybe Float
readTyped rules raw =
    Result.toMaybe (reading rules raw)


{-| Like `readTyped`, with the reason when the text is not a number: the field's
error message names an unclear separator.
-}
reading : Rules -> String -> Result Number.Failure Float
reading rules raw =
    case Number.read rules.locale raw of
        Ok number ->
            Ok number

        Err _ ->
            Number.read rules.locale (withoutUnits rules.units raw)


withoutUnits : List String -> String -> String
withoutUnits units raw =
    List.foldl
        (\unit words ->
            let
                trimmed =
                    String.trim words

                lower =
                    String.toLower trimmed

                mark =
                    String.toLower (String.trim unit)
            in
            if mark == "" then
                words

            else if String.startsWith mark lower then
                String.dropLeft (String.length mark) trimmed

            else if String.endsWith mark lower then
                String.dropRight (String.length mark) trimmed

            else
                words
        )
        raw
        units


{-| One step (or ten) up or down from `base`, on the grid of the steps: from
`min` (or 0) in steps of `step`, as the browser's own number field steps. A
number between two points of the grid goes to the next one in the direction of
the key (3 with a step of 5 goes up to 5 and down to 0), and that counts as the
first step.
-}
onGrid : Rules -> Float -> Float -> Float
onGrid rules base multiplier =
    let
        stepSize =
            safeStep rules.step

        anchor =
            Maybe.withDefault 0 rules.min

        offset =
            (base - anchor) / stepSize

        nearest =
            toFloat (round offset)

        points =
            if abs (offset - nearest) < 1.0e-9 then
                nearest + multiplier

            else if multiplier > 0 then
                toFloat (ceiling offset) + (multiplier - 1)

            else
                toFloat (floor offset) + (multiplier + 1)
    in
    anchor + points * stepSize


{-| Used by the steppers and arrow keys only: stepping stops at the limits.
-}
keepInRange : Rules -> Float -> Float
keepInRange rules number =
    let
        atLeast =
            case rules.min of
                Just low ->
                    Basics.max low number

                Nothing ->
                    number
    in
    case rules.max of
        Just high ->
            Basics.min high atLeast

        Nothing ->
            atLeast


safeStep : Float -> Float
safeStep amount =
    if amount > 0 then
        amount

    else
        1


{-| Rounds as `Klar.Format` writes the number: on its decimal digits, half away
from zero, so that `1.005` with two decimals is `1.01` (not `1.00`, as
multiplying with floating point gives) and `-0.125` is `-0.13`, and the number
that is kept is the number that is shown.
-}
roundTo : Int -> Float -> Float
roundTo places number =
    if places < 0 || isNaN number || isInfinite number then
        number

    else
        Format.decimal Locale.en places number
            |> String.replace "," ""
            |> String.replace "−" "-"
            |> String.toFloat
            |> Maybe.withDefault number



-- ATTRIBUTES


{-| A setting of a number field. Make them with the functions below and pass a
list to `view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config -> Config)


type Adornment
    = Adornment String


type alias Config =
    { field : Field.Config
    , placeholder : String
    , min : Maybe Float
    , max : Maybe Float
    , step : Float
    , decimals : Maybe Int
    , grouped : Bool
    , prefix : Maybe Adornment
    , suffix : Maybe Adornment
    , noSteppers : Bool
    , alignRight : Bool
    , disabled : Bool
    , readOnly : Bool
    , size : Size
    , name : Maybe String
    , locale : Locale
    }


configure : List (Attribute msg) -> Config
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { field = Field.empty
        , placeholder = ""
        , min = Nothing
        , max = Nothing
        , step = 1
        , decimals = Nothing
        , grouped = False
        , prefix = Nothing
        , suffix = Nothing
        , noSteppers = False
        , alignRight = False
        , disabled = False
        , readOnly = False
        , size = Medium
        , name = Nothing
        , locale = Locale.default
        }
        attributes


updateField : (Field.Config -> Field.Config) -> Attribute msg
updateField change =
    Attribute (\config -> { config | field = change config.field })


{-| The label shown above the field. It is connected to the input, so clicking
it focuses the input and screen readers read it as the name of the input. Give
every field a label, or hide it with `labelHidden`.
-}
label : String -> Attribute msg
label words =
    updateField (Field.setLabel words)


{-| Hides the `label` visually but keeps it for screen readers. Use it when the
surroundings already show what the field is for.
-}
labelHidden : Attribute msg
labelHidden =
    updateField Field.setLabelHidden


{-| Help text shown under the field, for example the format you expect. Screen
readers read it together with the label (`aria-describedby`).
-}
hint : String -> Attribute msg
hint words =
    updateField (Field.setHint words)


{-| Shows an error message under the field and marks the field invalid (red
border, `aria-invalid`). Screen readers read the message with the field (`aria-describedby`); it is not announced on its own.
To show an error only sometimes, use `errorMaybe`. The field's own messages, for
text that is not a number and for a number outside `min` and `max`, replace this
one until they are fixed: with a limit declared here, your own wording of the same
mistake never shows. So this is the place for other rules, such as a business rule.
For your own words about a limit, leave `min` and `max` out, compare the `value`
yourself and give the message here.
-}
error : String -> Attribute msg
error words =
    updateField (Field.setError (Just words))


{-| Like `error`, but takes a `Maybe`: `Just message` shows the message and
`Nothing` shows no error. It fits the result of a validator. The field's own message
for `min` and `max` wins over it (see `error`), so a limit in your own words is
checked by you, with no `max` on the field (the stepper then has no limit either):

    NumberInput.errorMaybe
        (if Maybe.withDefault 0 (NumberInput.value model.quantity) > product.inStock then
            Just "There are not that many in stock."

         else
            Nothing
        )

-}
errorMaybe : Maybe String -> Attribute msg
errorMaybe maybe =
    updateField (Field.setError maybe)


{-| Marks the field as required: an asterisk after the label and
`aria-required` on the input. This does not validate anything; an empty field
still counts as valid, so check `value` for `Nothing` yourself and show an
`error`.
-}
required : Attribute msg
required =
    updateField (Field.setRequired True)


{-| Text such as `"(optional)"` shown after the label of a field that is not
`required`. By default nothing is shown.
-}
optionalText : String -> Attribute msg
optionalText words =
    updateField (Field.setOptionalText words)


{-| Text shown inside the empty field, for example a sample value. It is not a
substitute for a `label`, and it disappears as soon as the user types. Default:
none.
-}
placeholder : String -> Attribute msg
placeholder words =
    Attribute (\config -> { config | placeholder = words })


{-| The smallest allowed number. The stepper buttons and the arrow keys stop
here, and the Home key puts it in. A smaller number that is typed is kept as it is: the field shows the
built-in error ("Must be at least ..." or "Must be between ..."), and `isValid`
is `False` until it is fixed. That error replaces one given with `error` or
`errorMaybe`. Default: no lower limit.

    NumberInput.min 1

-}
min : Float -> Attribute msg
min number =
    Attribute (\config -> { config | min = Just number })


{-| The largest allowed number, in the same way as `min`: stepping stops here,
and a larger number that is typed is kept, shown with the built-in error (which
replaces `error` and `errorMaybe`) and reported by `isValid`; the End key puts it in. Default: no upper limit.

    NumberInput.max 500

-}
max : Float -> Attribute msg
max number =
    Attribute (\config -> { config | max = Just number })


{-| How much the arrow keys and the stepper buttons change the number. With
Shift, or with page up and page down, the change is ten times as big. Default 1;
a step of zero or less counts as 1.

    NumberInput.step 0.5

-}
step : Float -> Attribute msg
step amount =
    Attribute (\config -> { config | step = amount })


{-| A fixed number of decimals: the number is rounded to it when the field is
left, and it is always shown with exactly that many (`2` shows 12.5 as `12.50`).
`0` gives whole numbers, and phones show the numeric keyboard. Without it the
number keeps the decimals it has.
-}
decimals : Int -> Attribute msg
decimals places =
    Attribute (\config -> { config | decimals = Just (Basics.max 0 places) })


{-| Shows thousands separators, as `Klar.Format` writes them: 1234567 appears as
`1,234,567` in English and as `1 234 567` (with no-break spaces) in Norwegian.
The range error writes its limits the same way. What the user types is read in
the same language (see `parse`), so `1,234.5` is a number in English and
`1 234,5` in Norwegian. Default: no separators.
-}
grouped : Attribute msg
grouped =
    Attribute (\config -> { config | grouped = True })


{-| A unit or currency shown before the number, inside the field. Screen readers
read it with the number.

    NumberInput.prefixText "USD"

-}
prefixText : String -> Attribute msg
prefixText words =
    Attribute (\config -> { config | prefix = Just (Adornment words) })


{-| A unit shown after the number, inside the field, such as `kg`, `pcs` or `%`.
Screen readers read it with the number, and the range error repeats it ("Must be
between 1 and 500 pcs"). This is the tool for a quantity in one fixed unit:
`Klar.QuantityInput` is for a number together with a unit the person chooses,
and needs a unit table even for one. A whole number of units is
`[ NumberInput.decimals 0, NumberInput.min 0, NumberInput.suffixText "pcs" ]`.

    NumberInput.suffixText "kg"

-}
suffixText : String -> Attribute msg
suffixText words =
    Attribute (\config -> { config | suffix = Just (Adornment words) })


{-| Hides the + and - buttons at the end of the field, for a field where
stepping makes no sense, such as a price. They are shown by default, and never
while the field is `disabled` or `readOnly`. The buttons are not in the Tab
order; keyboard users have the arrow keys either way.
-}
noSteppers : Attribute msg
noSteppers =
    Attribute (\config -> { config | noSteppers = True })


{-| Aligns the number to the right, for columns of amounts. Default: left.
-}
alignRight : Attribute msg
alignRight =
    Attribute (\config -> { config | alignRight = True })


{-| While `True` the field is dimmed and cannot be focused or changed. Default
`False`.
-}
disabled : Bool -> Attribute msg
disabled value_ =
    Attribute (\config -> { config | disabled = value_ })


{-| While `True` the user can focus the field and select its text, but not
change it. Default `False`.
-}
readOnly : Bool -> Attribute msg
readOnly value_ =
    Attribute (\config -> { config | readOnly = value_ })


{-| The size of the field: `Small` (26px high), `Medium` (32px) or `Large`
(40px) at the default density (see `Klar.Theme` for the others), from
[Klar.Theme](Klar-Theme). Default `Medium`.
-}
size : Size -> Attribute msg
size value_ =
    Attribute (\config -> { config | size = value_ })


{-| The HTML `name` of the input. Browsers use it to fill in saved values, and a
native form sends the value under this name. Default: none.
-}
name : String -> Attribute msg
name value_ =
    Attribute (\config -> { config | name = Just value_ })


{-| The settings of the application (`Klar.Settings`), which give the language of the built-in texts and of the number format: the error
messages, the names of the stepper buttons ("Increase value" and "Decrease
value"), the separators the number is written with (`12.5` in English, `12,5` in
Norwegian; with `grouped`, `1,234.5` and `1 234,5`) and the way what the user
types is read (see `parse`). Default `Locale.default`, which is English. Texts
you pass in yourself are shown as they are.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- VIEW


{-| The message the field shows under itself about what is in it, in the language of
the attributes, or `Nothing`: "Must be a number", "Must be at least 1", or which
separators to write when `10.000` could be read two ways. It is
judged by the limits in the attributes you pass, which are the ones you give to `view`,
and it follows the same timing as the field: the start of a number (`-`, `1,`) has no
message while the user is typing it. Your own `error` is not part of it. It is for
showing, not for deciding: `Nothing` also means a half-typed number, so check
`isValid` before you save. For an error summary of your own:

    NumberInput.problem quantityAttributes model.quantity

-}
problem : List (Attribute msg) -> State -> Maybe String
problem attributes current =
    builtInProblem (configure attributes) current


builtInProblem : Config -> State -> Maybe String
builtInProblem config ((State state) as current) =
    -- While typing, "-" or "," is just the start of a number: the message
    -- waits until the field is left, unless the text has letters in it.
    if not (isReadable current) && (not state.focused || hasForeignCharacters (Maybe.withDefault "" state.draft)) then
        Just (unreadableText config.locale (reading (rulesOf config) (Maybe.withDefault "" state.draft)))

    else
        rangeError config current


rulesOf : Config -> Rules
rulesOf config =
    { min = config.min
    , max = config.max
    , step = config.step
    , decimals = config.decimals
    , locale = config.locale
    , units = List.filter (\unit -> unit /= "") [ adornmentText config.prefix, adornmentText config.suffix ]
    }


{-| A number field with its label, hint and error message. The first argument
wraps the field's own messages in one of yours, and the state comes last.

    NumberInput.view QuantityMsg
        [ NumberInput.label "Quantity"
        , NumberInput.min 1
        ]
        model.quantity

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes ((State state) as current) =
    let
        config =
            configure attributes

        rules =
            rulesOf config

        -- Built-in errors win over the application's own until they are fixed.
        builtInError =
            builtInProblem config current

        field =
            config.field
                |> Field.setId state.id
                |> Field.setError
                    (case builtInError of
                        Just message ->
                            Just message

                        Nothing ->
                            FieldConfig.error config.field
                    )

        inactive =
            config.disabled || config.readOnly

        shown =
            displayText config current

        atMin =
            case ( state.value, config.min ) of
                ( Just number, Just low ) ->
                    number <= low

                _ ->
                    False

        atMax =
            case ( state.value, config.max ) of
                ( Just number, Just high ) ->
                    number >= high

                _ ->
                    False

        -- "12 500,00 USD" for a screen reader, as the field shows it (in the
        -- language of the field, with the unit); nothing while the field is
        -- empty (a unit alone is not a value)
        spokenValue =
            if String.trim shown == "" then
                Internal.noAttr

            else
                Attr.attribute "aria-valuetext"
                    (String.join " "
                        (List.filter (\part -> part /= "")
                            [ adornmentText config.prefix, shown, adornmentText config.suffix ]
                        )
                    )

        -- The numeric keyboard of an iPhone has no minus key, so a field
        -- whose `min` is below zero gets the full keyboard; every other field
        -- (also one without `min`) gets the numeric one.
        keyboard =
            case config.min of
                Just low ->
                    if low < 0 then
                        Internal.noAttr

                    else
                        numericKeyboard

                Nothing ->
                    numericKeyboard

        numericKeyboard =
            Attr.attribute "inputmode"
                (if config.decimals == Just 0 then
                    "numeric"

                 else
                    "decimal"
                )
    in
    -- stable: the field makes messages of its own while the user types
    Field.view field
        (Html.div
            [ Internal.cls
                [ "klar-input"
                , "klar-input--" ++ Internal.sizeSuffix config.size
                , "klar-number"
                , if FieldConfig.error field /= Nothing then
                    "klar-input--invalid"

                  else
                    ""
                , if config.disabled then
                    "klar-input--disabled"

                  else
                    ""
                , if config.readOnly then
                    "klar-input--readonly"

                  else
                    ""
                ]
            ]
            [ viewAdornment "prefix" config.prefix
            , Html.input
                (Field.controlAttributes field
                    ++ [ Internal.cls
                            [ "klar-input__control"
                            , "klar-number__control"
                            , if config.alignRight then
                                "klar-number__control--end"

                              else
                                ""
                            ]
                       , Attr.type_ "text"
                       , keyboard
                       , Attr.attribute "autocomplete" "off"
                       , Attr.attribute "role" "spinbutton"
                       , Internal.attrMaybe (\low -> Attr.attribute "aria-valuemin" (String.fromFloat low)) config.min
                       , Internal.attrMaybe (\high -> Attr.attribute "aria-valuemax" (String.fromFloat high)) config.max
                       , Internal.attrMaybe (\number -> Attr.attribute "aria-valuenow" (String.fromFloat (keepInRange rules number))) state.value
                       , spokenValue
                       , Attr.value shown
                       , Attr.placeholder config.placeholder
                       , Attr.disabled config.disabled
                       , Attr.readonly config.readOnly
                       , Internal.attrMaybe Attr.name config.name
                       , Events.onInput (\words -> toMsg (Typed rules words))
                       , Events.onFocus (toMsg (Focused rules))
                       , Event.onBlur (Decode.succeed (toMsg (Committed rules)))
                       , Internal.attrIf (not inactive) (Event.preventDefaultOn "keydown" (keyDecoder toMsg rules (state.draft /= Nothing)))
                       ]
                )
                []
            , viewAdornment "suffix" config.suffix
            , if not config.noSteppers && not inactive then
                viewSteppers toMsg config.locale rules atMin atMax

              else
                Html.text ""
            , Internal.viewIf state.focused (Focus.watch ((==) state.id) (toMsg (Committed rules)))
            ]
        )


{-| "Must be between 0 and 50 pcs" when the number is outside `min` and `max`.
It waits while the user is still typing, like the "not a number" error.
-}
rangeError : Config -> State -> Maybe String
rangeError config (State state) =
    case state.value of
        Nothing ->
            Nothing

        Just number ->
            let
                typing =
                    state.focused && state.draft /= Nothing

                unit =
                    case adornmentText config.suffix of
                        "" ->
                            ""

                        words ->
                            "\u{00A0}" ++ words

                show bound =
                    readableNumber config.locale config.grouped (decimalPlaces bound) bound

                message =
                    case ( config.min, config.max ) of
                        ( Just low, Just high ) ->
                            Locale.pick config.locale
                                { nb = "Må være mellom " ++ show low ++ " og " ++ show high ++ unit
                                , en = "Must be between " ++ show low ++ " and " ++ show high ++ unit
                                }

                        ( Just low, Nothing ) ->
                            Locale.pick config.locale
                                { nb = "Må være minst " ++ show low ++ unit
                                , en = "Must be at least " ++ show low ++ unit
                                }

                        ( Nothing, Just high ) ->
                            Locale.pick config.locale
                                { nb = "Må være høyst " ++ show high ++ unit
                                , en = "Must be at most " ++ show high ++ unit
                                }

                        ( Nothing, Nothing ) ->
                            ""
            in
            if typing || withinRange ( config.min, config.max ) (Just number) then
                Nothing

            else
                Just message


viewSteppers : (Msg -> msg) -> Locale -> Rules -> Bool -> Bool -> Html msg
viewSteppers toMsg lang rules atMin atMax =
    Html.span [ Internal.cls [ "klar-number__steps" ] ]
        [ stepper toMsg
            (Locale.pick lang { nb = "Reduser verdien", en = "Decrease value" })
            Icon.minus
            atMin
            (Pressed rules -1)
            (Stepped rules -1)
        , stepper toMsg
            (Locale.pick lang { nb = "Øk verdien", en = "Increase value" })
            Icon.plus
            atMax
            (Pressed rules 1)
            (Stepped rules 1)
        ]


{-| A stepper button. A press of the mouse steps at once and, held, again and
again (after 400 ms, then every 60 ms) until it is let go, leaves the button or
reaches a limit; the press is kept from moving the focus. A click without a press
(assistive technology) steps once.
-}
stepper : (Msg -> msg) -> String -> Icon.Icon -> Bool -> Msg -> Msg -> Html msg
stepper toMsg label_ icon blocked press once =
    Html.button
        [ Internal.cls [ "klar-number__step" ]
        , Attr.type_ "button"
        , Attr.tabindex -1
        , Attr.attribute "aria-label" label_
        , Attr.title label_
        , Attr.disabled blocked
        , Event.preventDefaultOn "mousedown"
            (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ]
                |> Decode.map
                    (\button ->
                        if button == 0 then
                            ( toMsg press, True )

                        else
                            ( toMsg Noop, True )
                    )
            )
        , Event.on "mouseup" (Decode.succeed (toMsg Released))
        , Event.on "mouseleave" (Decode.succeed (toMsg Released))
        , Event.on "pointercancel" (Decode.succeed (toMsg Released))
        , Event.on "click"
            (Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 0 ]
                |> Decode.andThen
                    (\clicks ->
                        if clicks > 0 then
                            Decode.fail "the press has stepped"

                        else
                            Decode.succeed (toMsg once)
                    )
            )
        ]
        [ Icon.sized Icon.Small icon ]


keyDecoder : (Msg -> msg) -> Rules -> Bool -> Decode.Decoder ( msg, Bool )
keyDecoder toMsg rules editing =
    Decode.map2 Tuple.pair TextField.composing Internal.keyEvent
        |> Decode.andThen
            (\( isComposing, event ) ->
                if isComposing then
                    Decode.fail "composing"

                else if event.ctrl || event.meta || event.alt then
                    Decode.fail "modifier"

                else
                    case event.key of
                        "Escape" ->
                            if editing then
                                -- prevented, so that a dialog around the field
                                -- knows the key was used and stays open
                                Decode.succeed ( toMsg Reverted, True )

                            else
                                Decode.fail "nothing to undo"

                        "ArrowUp" ->
                            Decode.succeed ( toMsg (Stepped rules (stepsFor event.shift)), True )

                        "ArrowDown" ->
                            Decode.succeed ( toMsg (Stepped rules (negate (stepsFor event.shift))), True )

                        "PageUp" ->
                            Decode.succeed ( toMsg (Stepped rules 10), True )

                        "PageDown" ->
                            Decode.succeed ( toMsg (Stepped rules -10), True )

                        "Home" ->
                            -- to `min`, as a spin button does; without a lower
                            -- limit (or with Shift, to select) the caret moves
                            case ( rules.min, event.shift ) of
                                ( Just low, False ) ->
                                    Decode.succeed ( toMsg (Jumped rules low), True )

                                _ ->
                                    Decode.fail "no lower limit"

                        "End" ->
                            case ( rules.max, event.shift ) of
                                ( Just high, False ) ->
                                    Decode.succeed ( toMsg (Jumped rules high), True )

                                _ ->
                                    Decode.fail "no upper limit"

                        "Enter" ->
                            -- Format the number, but let the form submit.
                            Decode.succeed ( toMsg (Entered rules), False )

                        _ ->
                            Decode.fail "unhandled key"
            )


stepsFor : Bool -> Float
stepsFor shift =
    if shift then
        10

    else
        1


viewAdornment : String -> Maybe Adornment -> Html msg
viewAdornment position adornment =
    case adornment of
        Just (Adornment words) ->
            Html.span
                [ Internal.cls [ "klar-input__adornment", "klar-input__adornment--text", "klar-input__" ++ position ] ]
                [ Html.text words ]

        Nothing ->
            Html.text ""


adornmentText : Maybe Adornment -> String
adornmentText adornment =
    case adornment of
        Just (Adornment words) ->
            words

        Nothing ->
            ""


displayText : Config -> State -> String
displayText config (State state) =
    case state.draft of
        Just raw ->
            raw

        Nothing ->
            case state.value of
                Just number ->
                    case config.decimals of
                        Just fixed ->
                            fieldNumber config.locale config.grouped fixed number

                        Nothing ->
                            -- the decimals the number has, but not the noise of
                            -- floating point: 0.1 + 0.2 is shown as 0.3
                            fieldNumber config.locale config.grouped (decimalPlaces number) number
                                |> withoutTrailingZeros config.locale

                Nothing ->
                    ""


{-| `0.3000000000` is `0.3`, `12.0` is `12`: the zeros at the end of the
decimals are dropped, and the decimal separator with them when nothing is left.
-}
withoutTrailingZeros : Locale -> String -> String
withoutTrailingZeros lang words =
    let
        separator =
            Locale.decimalSeparator lang
    in
    case String.split separator words of
        [ whole, fraction ] ->
            let
                kept =
                    dropTrailingZeros fraction
            in
            if kept == "" then
                whole

            else
                whole ++ separator ++ kept

        _ ->
            words


dropTrailingZeros : String -> String
dropTrailingZeros digits =
    if String.endsWith "0" digits then
        dropTrailingZeros (String.dropRight 1 digits)

    else
        digits



-- NUMBERS


{-| Number of decimals a number is written with (at most 10).
-}
decimalPlaces : Float -> Int
decimalPlaces number =
    let
        words =
            String.fromFloat (abs number)
    in
    if String.contains "e" words then
        10

    else
        case String.split "." words of
            [ _, fraction ] ->
                Basics.min 10 (String.length fraction)

            _ ->
                0


{-| A number as a person reads it in a message, written by `Klar.Format`: the
separators of the language (a comma for thousands and a point for decimals in
English, a no-break space and a comma in Norwegian). The thousands separators
are left out unless `useGrouping` says so.
-}
readableNumber : Locale -> Bool -> Int -> Float -> String
readableNumber lang useGrouping places number =
    let
        words =
            Format.decimal lang places number
    in
    if useGrouping then
        words

    else
        String.replace (Locale.thousandSeparator lang) "" words


{-| A number as the field shows it. It is the number of `readableNumber`, but
with the minus sign of the keyboard instead of the real minus sign that
`Klar.Format` writes, so that the text can be edited and copied into a
spreadsheet.
-}
fieldNumber : Locale -> Bool -> Int -> Float -> String
fieldNumber lang useGrouping places number =
    String.replace "−" "-" (readableNumber lang useGrouping places number)


{-| Reads a number the way the field does while the user types, in the language
of the field. `,` and `.` are both a decimal separator; a number written with both
is read with the last one as the decimal separator (`1.234,56` and `1,234.56` are
1234.56 in both languages), and the same separator several times groups thousands
(`1.234.567`). Spaces, no-break spaces and apostrophes are ignored, and a leading
`-`, `−` or `+` is allowed.

A lone separator before exactly three digits is what the language says it is. In
English a comma groups thousands, so `1,234` is 1234, as `Klar.Format` writes it.
In Norwegian a comma is the decimal comma, so `1,234` is 1.234; a lone point
before digits grouped like thousands (`10.000`) is refused as unclear, because
many write ten thousand that way and others ten, and the field asks the user to
write it again. `1.5`, `12.25` and `0.500` are decimals in both languages.

Gives `Nothing` for empty text, for anything that is not a number and for such
unclear text. Whatever `Klar.Format.decimal` writes in a language, `parse` reads
back with the same language.

    NumberInput.parse Locale.en "1,234.5" --> Just 1234.5

    NumberInput.parse Locale.en "1,234" --> Just 1234

    NumberInput.parse Locale.en "1,5" --> Just 1.5

    NumberInput.parse Locale.nb "1 234,5" --> Just 1234.5

    NumberInput.parse Locale.nb "1,234" --> Just 1.234

    NumberInput.parse Locale.nb "1.5" --> Just 1.5

    NumberInput.parse Locale.nb "10.000" --> Nothing

    NumberInput.parse Locale.en "twelve" --> Nothing

-}
parse : Locale -> String -> Maybe Float
parse lang raw =
    Result.toMaybe (Number.read lang raw)


{-| Why the text of the field is not a number, in the language of the field.
-}
unreadableText : Locale -> Result Number.Failure Float -> String
unreadableText lang result =
    case result of
        Err failure ->
            Maybe.withDefault (mustBeANumber lang) (Number.failureText lang failure)

        Ok _ ->
            mustBeANumber lang


mustBeANumber : Locale -> String
mustBeANumber lang =
    Locale.pick lang { nb = "Må være et tall", en = "Must be a number" }


{-| Letters and other characters that no number is written with.
-}
hasForeignCharacters : String -> Bool
hasForeignCharacters raw =
    raw
        |> String.filter (\c -> not (isSpaceLike c))
        |> String.any (\c -> not (Char.isDigit c || isSeparator c || c == '-' || c == '+' || c == '−' || c == '–'))


isSpaceLike : Char -> Bool
isSpaceLike c =
    c == ' ' || c == '\u{00A0}' || c == '\u{202F}' || c == '\u{2009}' || c == '\t' || c == '\'' || c == '’'


isSeparator : Char -> Bool
isSeparator c =
    c == ',' || c == '.'
