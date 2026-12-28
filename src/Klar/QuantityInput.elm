module Klar.QuantityInput exposing
    ( view
    , Unit, unit
    , State, Msg, init, update, raw, selected, setValue, setUnit, touch, reset, value
    , Limits, between, atLeast, atMost
    , Attribute, label, labelHidden, hint, error, errorMaybe, required, optionalText, limits, placeholder, disabled, readOnly, name, settings
    )

{-| A quantity with an application's own unit type, keeping exactly the number
text entered until the application explicitly changes it.

Use when: a number must be entered together with a unit such as kg, m or percent.
Do not use when: the unit is fixed (one unit, nothing to choose), use `Klar.NumberInput` with `suffixText`, which needs no `Ids` table or unit list; for currency use `Klar.MoneyInput`.
Quick path: `unit`, `init`, `setUnit`, `update`, `view`, `value`

    import Klar.QuantityInput as Quantity

    -- in the model: quantity : Quantity.State
    -- initial value: Quantity.init "order-weight" |> Quantity.setUnit unitIds Kilograms
    -- in update:
    QuantityMsg inner ->
        let
            ( quantity, cmd ) =
                Quantity.update inner model.quantity
        in
        ( { model | quantity = quantity }, Cmd.map QuantityMsg cmd )

    -- use the same attributes and catalogue when drawing and reading:
    Quantity.view QuantityMsg attributes catalogue model.quantity

    Quantity.value attributes catalogue model.quantity
    -- Result String (Maybe { amount : Float, unit : UnitId })

`catalogue` is `{ ids = unitIds, units = [ Quantity.unit Kilograms "Kilograms" "kg", ... ] }`.
The unit select is native: keyboard arrows, typeahead and platform accessibility
are supplied by the browser. A change of unit changes only the unit, never the
number text. The application decides whether and how to convert a measurement;
there is no implicit factor, percent scaling or dimension conversion.

`value` validates with the current attributes and catalogue, so a language change,
a new limit or a removed unit cannot leave a previously valid cached value behind.
It returns `Ok Nothing` for a blank optional quantity, a complete typed quantity
for valid input, and a localized `Err` for incomplete, invalid, out-of-range or
unavailable-unit input. A trailing decimal separator is incomplete, not silently
accepted as a whole number. Numeric parsing otherwise follows `Klar.NumberInput.parse`.
The number may carry the symbol of the selected unit, as typed or pasted: `12 kg`,
`12kg` and `12 KG` all read as 12 in kilograms (the text itself is never changed). The
symbol of another unit in the catalogue is refused with a message naming that unit, so a
pasted `12 lb` is never read as kilograms; the unit select is the only way to change unit.
Limits in the range message are written like `Klar.NumberInput` does, with the grouping
and the minus sign of the language. The number is a finite Float; use `Klar.MoneyInput` for exact currency arithmetic.

Validation is shown after blur or `touch`; `value` is strict immediately, also
before the first blur. Built-in errors are delayed during IME composition, and composing
text is never returned as a valid quantity. No blur rounding, formatting, stepping
or range clamping is performed. Limits describe the numeric amount in the selected
unit; supply different attributes when different units have different bounds.
The number asks phones for the decimal keyboard, unless its `limits` go below zero:
the decimal pad of an iPhone has no minus key, so that field gets the full keyboard.

@docs view


# Units

@docs Unit, unit


# State and values

@docs State, Msg, init, update, raw, selected, setValue, setUnit, touch, reset, value


# Valid limits

@docs Limits, between, atLeast, atMost


# Attributes

@docs Attribute, label, labelHidden, hint, error, errorMaybe, required, optionalText, limits, placeholder, disabled, readOnly, name, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Quantity as Quantity
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)


{-| A unit with your own id, a human label and a compact symbol. Ids must be unique.
-}
type alias Unit id =
    Quantity.Unit id


{-| Creates an option, for example `unit Kilograms "Kilograms" "kg"`. Percent is
an ordinary unit: an entered 25 means `{ amount = 25, unit = Percent }`, not 0.25.
-}
unit : id -> String -> String -> Unit id
unit id label_ symbol =
    Quantity.Unit { id = id, label = label_, symbol = symbol }


{-| Exact raw text, a unit key and interaction state; never contains functions.
-}
type alias State =
    Quantity.State


{-| Creates a blank quantity without choosing a unit. The string is a unique DOM id.
-}
init : String -> State
init =
    Quantity.init


{-| Internal editing messages; pass them to `update`.
-}
type Msg
    = Typed String
    | UnitPicked String
    | Blurred
    | CompositionStarted
    | CompositionFinished String


{-| Keeps text and unit changes exactly as entered. Never converts or reformats.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (Quantity.State state) =
    ( Quantity.State
        (case msg of
            Typed text ->
                { state | raw = text, typing = True }

            UnitPicked key ->
                { state
                    | typing = True
                    , unit =
                        if key == "" then
                            Nothing

                        else
                            Just (String.dropLeft 5 key)
                }

            Blurred ->
                { state | touched = True, typing = False }

            CompositionStarted ->
                { state | composing = True }

            CompositionFinished text ->
                { state | composing = False, raw = text, typing = True }
        )
    , Cmd.none
    )


{-| Exact number text, including invalid or incomplete input.
-}
raw : State -> String
raw (Quantity.State state) =
    state.raw


{-| The selected application's unit id, if its key decodes. Use `value` to check
that the unit still exists in the current catalogue.
-}
selected : Ids id -> State -> Maybe id
selected ids (Quantity.State state) =
    state.unit |> Maybe.andThen (Ids.fromKey ids)


{-| Explicitly replaces raw number text without changing its unit or formatting it.
-}
setValue : String -> State -> State
setValue text (Quantity.State state) =
    Quantity.State { state | raw = text, composing = False }


{-| Explicitly selects a unit without converting or changing the number text.
-}
setUnit : Ids id -> id -> State -> State
setUnit ids id (Quantity.State state) =
    Quantity.State { state | unit = Just (Ids.toKey ids id) }


{-| Shows current validation, for example after an attempted submit.
-}
touch : State -> State
touch (Quantity.State state) =
    Quantity.State { state | touched = True }


{-| Clears number text, unit and touched state, preserving the DOM id.
-}
reset : State -> State
reset (Quantity.State state) =
    init state.id


{-| A valid finite numeric interval. Construct one with `between`, `atLeast` or `atMost`.
-}
type Limits
    = Limits { minimum : Maybe Float, maximum : Maybe Float }


{-| Limits whose lower bound is below zero: the quantity may be negative. The
decimal pad of an iPhone has no minus key, so such a field asks for no keyboard
and gets the full one.
-}
allowsNegative : Maybe Limits -> Bool
allowsNegative bounds =
    case bounds of
        Just (Limits { minimum }) ->
            Maybe.map (\low -> low < 0) minimum |> Maybe.withDefault False

        Nothing ->
            False


finite : Float -> Bool
finite number =
    not (isNaN number || isInfinite number)


{-| Inclusive finite bounds. Returns `Nothing` for reversed bounds or NaN/infinity.
-}
between : Float -> Float -> Maybe Limits
between low high =
    if finite low && finite high && low <= high then
        Just (Limits { minimum = Just low, maximum = Just high })

    else
        Nothing


{-| An inclusive lower bound. Returns `Nothing` for NaN or infinity.
-}
atLeast : Float -> Maybe Limits
atLeast low =
    if finite low then
        Just (Limits { minimum = Just low, maximum = Nothing })

    else
        Nothing


{-| An inclusive upper bound. Returns `Nothing` for NaN or infinity.
-}
atMost : Float -> Maybe Limits
atMost high =
    if finite high then
        Just (Limits { minimum = Nothing, maximum = Just high })

    else
        Nothing


{-| Display and validation settings. Later attributes win; no limits by default.
-}
type Attribute msg
    = Attribute (Config -> Config)


type alias Config =
    { field : Field.Config, limits : Maybe Limits, placeholder : String, disabled : Bool, readOnly : Bool, name : Maybe String, locale : Locale }


configure : List (Attribute msg) -> Config
configure attributes =
    List.foldl (\(Attribute change) acc -> change acc)
        { field = Field.empty, limits = Nothing, placeholder = "", disabled = False, readOnly = False, name = Nothing, locale = Locale.default }
        attributes


fieldAttribute : (Field.Config -> Field.Config) -> Attribute msg
fieldAttribute change =
    Attribute (\c -> { c | field = change c.field })


{-| The field label. Defaults to the localized word "Quantity".
-}
label : String -> Attribute msg
label text =
    fieldAttribute (Field.setLabel text)


{-| Hides the label visually while retaining its accessible name.
-}
labelHidden : Attribute msg
labelHidden =
    fieldAttribute Field.setLabelHidden


{-| Help text shared by the number input and the unit select. None by default.
-}
hint : String -> Attribute msg
hint text =
    fieldAttribute (Field.setHint text)


{-| An application error, also rejected by `value`. None by default.
-}
error : String -> Attribute msg
error text =
    errorMaybe (Just text)


{-| Sets or clears an application error. `value` rejects it immediately; it is
shown without waiting for blur. Built-in validation takes precedence when touched.
-}
errorMaybe : Maybe String -> Attribute msg
errorMaybe maybe =
    fieldAttribute (Field.setError maybe)


{-| Requires both a number and a unit. Optional by default.
-}
required : Attribute msg
required =
    fieldAttribute (Field.setRequired True)


{-| Text after an optional label, for example "(optional)". None by default.
-}
optionalText : String -> Attribute msg
optionalText text =
    fieldAttribute (Field.setOptionalText text)


{-| Numeric limits, interpreted in the selected unit. No limits by default.
-}
limits : Limits -> Attribute msg
limits bounds =
    Attribute (\c -> { c | limits = Just bounds })


{-| Number input placeholder. Empty by default.
-}
placeholder : String -> Attribute msg
placeholder text =
    Attribute (\c -> { c | placeholder = text })


{-| Disables both controls. Defaults to `False`.
-}
disabled : Bool -> Attribute msg
disabled value_ =
    Attribute (\c -> { c | disabled = value_ })


{-| Makes the number read only and disables changing the unit. Defaults to `False`.
-}
readOnly : Bool -> Attribute msg
readOnly value_ =
    Attribute (\c -> { c | readOnly = value_ })


{-| Native form field name for the raw number; the unit uses `<name>-unit`.
Neither name is set by default. Application submission should use `value`.
-}
name : String -> Attribute msg
name text =
    Attribute (\c -> { c | name = Just text })


{-| The settings of the application (`Klar.Settings`): the language of number parsing and the built-in error texts, English by default.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\c -> { c | locale = Settings.locale given })


{-| Reads and validates using the current settings and unit catalogue. Returns
`Ok Nothing` for a blank optional input, or the complete quantity, or a localized
error. Errors include external `error`, missing units and unfinished composition.
-}
value : List (Attribute msg) -> { ids : Ids id, units : List (Unit id) } -> State -> Result String (Maybe { amount : Float, unit : id })
value attributes catalogue state =
    validate (configure attributes) catalogue state


type SymbolReading
    = NoSymbol
    | SelectedUnit String
    | OtherUnit { label : String, symbol : String }


{-| Reads a unit symbol written around the number (`12 kg`, `12kg`, `12 KG`, `kg 12`).
The longest symbol the text starts or ends with wins, so `g` never eats the end of
`kg`. The selected unit's symbol is taken away; another unit's is refused, because
the number would silently change its meaning.
-}
readSymbol : List { label : String, symbol : String, selected : Bool } -> State -> SymbolReading
readSymbol units (Quantity.State state) =
    let
        text =
            String.trim state.raw

        lower =
            String.toLower text

        matching =
            units
                |> List.filter (\option -> String.trim option.symbol /= "")
                |> List.filterMap
                    (\option ->
                        let
                            mark =
                                String.toLower (String.trim option.symbol)

                            size =
                                String.length mark

                            written =
                                String.trim option.symbol
                        in
                        if String.endsWith mark lower && String.length text > size then
                            Just
                                { size = size
                                , exact = String.endsWith written text
                                , option = option
                                , rest = String.trim (String.dropRight size text)
                                }

                        else if String.startsWith mark lower && String.length text > size then
                            Just
                                { size = size
                                , exact = String.startsWith written text
                                , option = option
                                , rest = String.trim (String.dropLeft size text)
                                }

                        else
                            Nothing
                    )
                -- What is left must hold a digit, so a lone "kg" is not read as "k" in grams.
                |> List.filter (\found -> String.any Char.isDigit found.rest)
                -- The longest symbol, then the one written in the same case, then the
                -- selected unit ("Mb" and "MB", or two units that share a symbol).
                |> List.sortBy
                    (\found ->
                        ( negate found.size
                        , if found.exact then
                            0

                          else
                            1
                        , if found.option.selected then
                            0

                          else
                            1
                        )
                    )
    in
    if state.composing then
        NoSymbol

    else
        case matching of
            { option, rest } :: _ ->
                if option.selected then
                    SelectedUnit rest

                else
                    OtherUnit { label = option.label, symbol = option.symbol }

            [] ->
                NoSymbol


decimalPlaces : Float -> Int
decimalPlaces number =
    case String.split "." (String.fromFloat (abs number)) of
        [ _, fraction ] ->
            if String.contains "e" fraction then
                10

            else
                Basics.min 10 (String.length fraction)

        _ ->
            0


validate : Config -> { ids : Ids id, units : List (Unit id) } -> State -> Result String (Maybe { amount : Float, unit : id })
validate c catalogue state_ =
    let
        (Quantity.State state) =
            state_

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        chosen =
            List.filter (\(Quantity.Unit option) -> Just (Ids.toKey catalogue.ids option.id) == state.unit) catalogue.units |> List.head

        rangeError amount =
            case c.limits of
                Nothing ->
                    Nothing

                Just (Limits bounds) ->
                    let
                        lowBad =
                            Maybe.map (\low -> amount < low) bounds.minimum |> Maybe.withDefault False

                        highBad =
                            Maybe.map (\high -> amount > high) bounds.maximum |> Maybe.withDefault False

                        number value_ =
                            Format.decimal c.locale (decimalPlaces value_) value_
                    in
                    if lowBad || highBad then
                        Just
                            (case ( bounds.minimum, bounds.maximum ) of
                                ( Just low, Just high ) ->
                                    pick ("Must be between " ++ number low ++ " and " ++ number high) ("Må være mellom " ++ number low ++ " og " ++ number high)

                                ( Just low, Nothing ) ->
                                    pick ("Must be at least " ++ number low) ("Må være minst " ++ number low)

                                ( Nothing, Just high ) ->
                                    pick ("Must be at most " ++ number high) ("Må være høyst " ++ number high)

                                _ ->
                                    ""
                            )

                    else
                        Nothing
    in
    case readSymbol (List.map (\(Quantity.Unit option) -> { label = option.label, symbol = option.symbol, selected = Just (Ids.toKey catalogue.ids option.id) == state.unit }) catalogue.units) state_ of
        OtherUnit other ->
            Err
                (pick
                    ("The number is written in " ++ other.label ++ " (" ++ other.symbol ++ "): choose that unit, or write the number without a unit")
                    ("Tallet er skrevet i " ++ other.label ++ " (" ++ other.symbol ++ "): velg den enheten, eller skriv tallet uten enhet")
                )

        SelectedUnit stripped ->
            validateAmount c (Quantity.State { state | raw = stripped }) chosen rangeError

        NoSymbol ->
            validateAmount c state_ chosen rangeError


validateAmount : Config -> State -> Maybe (Unit id) -> (Float -> Maybe String) -> Result String (Maybe { amount : Float, unit : id })
validateAmount c state_ chosen rangeError =
    let
        (Quantity.State state) =
            state_
    in
    case Quantity.amount c.locale state_ of
        Err message ->
            Err message

        Ok Nothing ->
            if FieldConfig.isRequired c.field then
                Err (Quantity.missingText c.locale)

            else
                Maybe.map Err (FieldConfig.error c.field) |> Maybe.withDefault (Ok Nothing)

        Ok (Just amount) ->
            case chosen of
                Nothing ->
                    Err
                        (if state.unit == Nothing then
                            Quantity.chooseUnitText c.locale

                         else
                            Quantity.unavailableUnitText c.locale
                        )

                Just (Quantity.Unit option) ->
                    case rangeError amount of
                        Just message ->
                            Err message

                        Nothing ->
                            case FieldConfig.error c.field of
                                Just message ->
                                    Err message

                                Nothing ->
                                    Ok (Just { amount = amount, unit = option.id })


{-| The field, with a number textbox and a native unit select. Both controls keep
their DOM position while validation changes. Unit ids must be unique in the catalogue.
-}
view : (Msg -> msg) -> List (Attribute msg) -> { ids : Ids id, units : List (Unit id) } -> State -> Html msg
view toMsg attributes catalogue state_ =
    let
        (Quantity.State state) =
            state_

        c =
            configure attributes

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        problem =
            case validate c catalogue state_ of
                Err message ->
                    if state.touched && not state.composing then
                        Just message

                    else
                        FieldConfig.error c.field

                Ok _ ->
                    FieldConfig.error c.field

        baseField =
            c.field |> Field.setId state.id |> Field.setError problem

        field =
            if FieldConfig.label baseField == Nothing then
                Field.setLabel (pick "Quantity" "Mengde") baseField

            else
                baseField

        known =
            List.any (\(Quantity.Unit option) -> Just (Ids.toKey catalogue.ids option.id) == state.unit) catalogue.units

        unitName =
            pick "Unit for " "Enhet for " ++ Maybe.withDefault (pick "quantity" "mengde") (FieldConfig.label field)

        select =
            Html.select
                ([ Attr.id (state.id ++ "-unit"), Internal.cls [ "klar-quantity__unit" ], Attr.attribute "aria-label" unitName, Attr.disabled (c.disabled || c.readOnly), Attr.value (Maybe.map ((++) "unit:") state.unit |> Maybe.withDefault ""), Events.onInput (UnitPicked >> toMsg), Event.onBlur (Decode.succeed (toMsg Blurred)), Internal.attrMaybe (Attr.name << (\text -> text ++ "-unit")) c.name ]
                    ++ Field.describedByAttributes field
                    ++ [ Internal.attrIf (problem /= Nothing) (Attr.attribute "aria-invalid" "true")
                       , Internal.attrIf (FieldConfig.isRequired field || String.trim state.raw /= "") (Attr.attribute "aria-required" "true")
                       ]
                )
                ((if state.unit /= Nothing && not known then
                    [ Html.option [ Attr.value (Maybe.map ((++) "unit:") state.unit |> Maybe.withDefault ""), Attr.disabled True, Attr.selected True ] [ Html.text (pick "Unavailable unit" "Utilgjengelig enhet") ] ]

                  else
                    []
                 )
                    ++ [ Html.option [ Attr.value "", Attr.selected (state.unit == Nothing) ] [ Html.text (pick "Choose unit" "Velg enhet") ] ]
                    ++ List.map
                        (\(Quantity.Unit option) ->
                            Html.option [ Attr.value ("unit:" ++ Ids.toKey catalogue.ids option.id), Attr.selected (state.unit == Just (Ids.toKey catalogue.ids option.id)) ]
                                [ Html.text
                                    (option.label
                                        ++ (if option.symbol == "" then
                                                ""

                                            else
                                                " (" ++ option.symbol ++ ")"
                                           )
                                    )
                                ]
                        )
                        catalogue.units
                )
    in
    Field.view field
        (Html.div [ Internal.classes [ ( "klar-quantity", True ), ( "klar-quantity--invalid", problem /= Nothing ), ( "klar-quantity--disabled", c.disabled ) ] ]
            [ Html.input
                (Field.controlAttributes field
                    ++ [ Attr.type_ "text"
                       , Internal.attrIf (not (allowsNegative c.limits)) (Attr.attribute "inputmode" "decimal")
                       , Internal.cls [ "klar-quantity__number" ]
                       , Attr.value state.raw
                       , Attr.placeholder c.placeholder
                       , Attr.disabled c.disabled
                       , Attr.readonly c.readOnly
                       , Internal.attrMaybe Attr.name c.name
                       , Events.onInput (Typed >> toMsg)
                       , Event.onBlur (Decode.succeed (toMsg Blurred))
                       , Event.on "compositionstart" (Decode.succeed (toMsg CompositionStarted))
                       , Event.on "compositionend" (Decode.map (CompositionFinished >> toMsg) (Decode.at [ "target", "value" ] Decode.string))
                       ]
                )
                []
            , select
            , Internal.viewIf state.typing (Focus.watch (\id -> id == state.id || id == state.id ++ "-unit") (toMsg Blurred))
            ]
        )
