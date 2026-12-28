module Klar.PinInput exposing
    ( view, Attribute
    , State, Msg, init, update
    , Kind, digits, alphanumeric, setKind, setLength
    , value, isComplete, setValue, clear
    , label, labelHidden, hint, error, errorMaybe, required, optionalText
    , masked, size, disabled, readOnly, name
    , settings
    )

{-| A one-time code or PIN typed into a row of boxes, one character in each: the six
digits of a sign-in code, the code in a verification email, a four-digit PIN. It
moves focus from box to box as the user types, and takes a pasted code in one go.
It is stateful.

Use when: a short code of a fixed length that the user copies from somewhere else (a text message, an email, an authenticator app) or knows by heart (a PIN).
Do not use when: the value is a password (`Klar.PasswordInput`), an identifier with groups and a check digit (`Klar.MaskedInput`) or free text (`Klar.TextInput`).
Quick path: `init`, `update`, `view`, `value`

    import Klar.PinInput as PinInput

    type alias Model =
        { code : PinInput.State }

    init : Model
    init =
        { code = PinInput.init "sign-in-code" }

    -- update
    CodeMsg inner ->
        let
            ( code, cmd ) =
                PinInput.update inner model.code
        in
        case ( PinInput.value model.code, PinInput.value code ) of
            ( Nothing, Just entered ) ->
                -- the last box was just filled: check the code
                ( { model | code = code }, Cmd.batch [ Cmd.map CodeMsg cmd, verify entered ] )

            _ ->
                ( { model | code = code }, Cmd.map CodeMsg cmd )

    -- view
    PinInput.view CodeMsg
        [ PinInput.label "Sign-in code"
        , PinInput.hint "We sent a six-digit code to your phone."
        ]
        model.code

The `String` given to `init` is the DOM id of the first box; the label points at it,
and `Klar.focus` with that id puts the user back in the first box (after a wrong code,
for example: `PinInput.clear`, then `Klar.focus`). The other boxes have ids made from
it (`sign-in-code-pin-2` ... `sign-in-code-pin-6`).

**Knowing that the code is complete.** Like every Klar input, the field reports
through its state: `value` is `Nothing` until every box is filled, then `Just` the
code. Compare `value` before and after `update`, as above: going from `Nothing` to
`Just` is the moment the user typed or pasted the last character, the place to check
the code at once, as most sign-in screens do. `isComplete` is the same question as a
`Bool`, for a "Verify" button that is disabled until the code is there.

**Typing.** A character fills the box and moves focus to the next one. Typing in a
filled box replaces its character. Backspace empties the box, or, in an empty box,
empties the box before it and moves there; Delete empties the box and stays. The arrow
keys, Home and End move between the boxes; Enter is left to the page, so a
surrounding form submits. Tab goes into the row at the first empty box and leaves it
with the next Tab, not after one stop per box.

**Pasting.** A code pasted into any box (or put there by the phone, which offers the
code from a text message: the first box has `autocomplete="one-time-code"`) fills
the boxes. Spaces and hyphens are dropped (`123 456`, `123-456`), and the full-width
digits of an input method count as ordinary ones. A code with as many characters as
there are boxes fills them all, whichever box it was pasted into; a shorter one fills
the boxes from where it was pasted.

**What is typed is not changed behind the user's back.** A character the field does
not take (a letter in a field for digits, a symbol) is refused at once: the key does
nothing, and what is in the boxes stays as it was. A paste with such a character, or
with more characters than there are boxes, is refused as a whole, never cut or
filtered into a different code. Letters of an `alphanumeric` code are kept in the case
they were typed in. While the user is in the field, `setValue` leaves it alone.

**Keyboard and accessibility.** The boxes are a group (`role="group"`) named by the
label, and each box is named by its place: "Digit 3 of 6" ("Character 3 of 6" for an
`alphanumeric` code). The hint and the error are read with every box
(`aria-describedby`), since Tab may enter the row at any of them; every box is marked invalid while there is an error and
required when the field is `required`. Codes read from left to right in every
language, so the row is always left to right. A field for digits asks for the numeric
keyboard on a phone. The built-in texts (the names of the boxes) follow `settings`.


# View

@docs view, Attribute


# State

@docs State, Msg, init, update


# Length and characters

@docs Kind, digits, alphanumeric, setKind, setLength


# The code

@docs value, isComplete, setValue, clear


# Label, hint and error

@docs label, labelHidden, hint, error, errorMaybe, required, optionalText


# Display and browser hints

@docs masked, size, disabled, readOnly, name


# Language

@docs settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode exposing (Decoder)
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.PinInput.Code as Code exposing (Code)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Size(..))



-- KIND


{-| Which characters the boxes take: `digits` or `alphanumeric`.
-}
type Kind
    = Kind Code.Kind


{-| The digits 0 to 9, the default. The field asks for the numeric keyboard on a
phone.
-}
digits : Kind
digits =
    Kind Code.Digits


{-| The digits and the letters A to Z, in either case, kept as typed. For codes such
as `K7Q2XM`; read the `value` with `String.toUpper` if your codes do not care about
case.
-}
alphanumeric : Kind
alphanumeric =
    Kind Code.Alphanumeric



-- STATE


{-| The state of the field: the character in each box, and whether the user is in the
field. Make one with `init`, keep it in your model and give it to `view` and `update`.
-}
type State
    = State
        { id : String
        , kind : Code.Kind
        , code : Code

        -- the user has changed a box since they came into the field and has not
        -- left it yet: `setValue` leaves their code alone
        , typing : Bool

        -- the box that focus is on its way to: `Browser.Dom.focus` lands a frame
        -- later, so keys typed faster than that (a scanner, a password manager,
        -- a fast typist) still come from the box before and are put here
        , pendingFocus : Maybe Int
        }


{-| Six empty boxes for digits. The `String` is the DOM id of the first box; it must
be unique on the page, because the label, hint and error point at it. Change the
length with `setLength` and the characters with `setKind`.

    PinInput.init "sign-in-code"

    PinInput.init "card-pin" |> PinInput.setLength 4

-}
init : String -> State
init id =
    State { id = id, kind = Code.Digits, code = Code.empty 6, typing = False, pendingFocus = Nothing }


{-| The number of boxes, from 1 to 12 (a number outside is taken as the nearest of
the two). Default 6. Set it in `init`: boxes past the new length are taken away with
what they hold.
-}
setLength : Int -> State -> State
setLength n (State state) =
    State { state | code = Code.resize (clamp 1 12 n) state.code }


{-| Which characters the boxes take. Default `digits`. Set it in `init`: a character
already in a box that the new kind does not take stays where it is, and `value` is
`Nothing` until the user replaces it.
-}
setKind : Kind -> State -> State
setKind (Kind kind) (State state) =
    State { state | kind = kind }


{-| The code, when every box holds a character, or `Nothing`: `Just "123456"`. Compare
it before and after `update` to know when the user has just finished the code.
-}
value : State -> Maybe String
value (State state) =
    Code.value state.kind state.code


{-| `True` when every box holds a character, the same as `value` being `Just`. For a
"Verify" button that waits for the whole code.
-}
isComplete : State -> Bool
isComplete (State state) =
    Code.isComplete state.kind state.code


{-| Puts a code in the boxes, from the first one; spaces and hyphens are dropped, and
a shorter code leaves the last boxes empty (`""` empties them all). A code with a
character the boxes do not take, or with more characters than there are boxes,
changes nothing. While the user is in the field and has changed a box, it changes
nothing either: what they type wins. To replace their code on purpose, `clear` first.
Do that also after a check that started while the user was in the field: boxes that
were disabled or removed before they left them never heard that they left, and still
count as being typed in.

    PinInput.clear model.code
        |> PinInput.setValue saved.code

-}
setValue : String -> State -> State
setValue text (State state) =
    if state.typing then
        State state

    else
        case Code.fill state.kind text state.code of
            Just code ->
                State { state | code = code }

            Nothing ->
                State state


{-| Empties every box, for a new attempt after a wrong code. Follow it with
`Klar.focus` and the id of the field to put the user back in the first box.
-}
clear : State -> State
clear (State state) =
    State { state | code = Code.empty (List.length state.code), typing = False, pendingFocus = Nothing }



-- UPDATE


{-| The messages of the field: keys, typed text, focus moving between the boxes and
leaving them. `view` wraps them with the function you give it; hand them to `update`
when they come back.
-}
type Msg
    = Typed Int Char
    | Changed Int String Int
    | Composed Int String Int
    | Erased Int
    | Deleted Int
    | Moved Int
    | Left
    | FocusMoved Int


{-| Moves the field on after one of its messages. The `Cmd` moves focus to the next
box (or the one before, after Backspace); map it with `Cmd.map`.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    let
        -- where an edit from box `index` goes: the box focus is on its way to, if any
        target index =
            Maybe.withDefault index state.pendingFocus

        apply change =
            case change of
                Just { code, focus } ->
                    case focus of
                        Just index ->
                            ( State { state | code = code, typing = True, pendingFocus = Just index }
                            , Internal.focus (boxId state.id index) (FocusMoved index)
                            )

                        Nothing ->
                            ( State { state | code = code, typing = True }, Cmd.none )

                Nothing ->
                    -- refused: the boxes stay as they were, and the next view puts
                    -- the box's own character back in the input
                    ( State state, Cmd.none )
    in
    case msg of
        Typed index char ->
            apply (Code.enter state.kind (target index) (String.fromChar char) state.code)

        Changed index text caret ->
            apply (Code.fromInput state.kind { box = index, at = target index } { text = text, caret = caret } state.code)

        Composed index text caret ->
            apply (Code.fromComposition state.kind { box = index, at = target index } { text = text, caret = caret } state.code)

        Erased index ->
            apply (Just (Code.backspace (target index) state.code))

        Deleted index ->
            apply (Just (Code.delete (target index) state.code))

        Moved index ->
            ( State { state | pendingFocus = Just index }, Internal.focus (boxId state.id index) (FocusMoved index) )

        Left ->
            ( State { state | typing = False, pendingFocus = Nothing }, Cmd.none )

        FocusMoved index ->
            -- only the focus that is still awaited: an older one landing does not
            -- end the wait for a newer one
            if state.pendingFocus == Just index then
                ( State { state | pendingFocus = Nothing }, Cmd.none )

            else
                ( State state, Cmd.none )



-- ATTRIBUTES


{-| A setting of the field. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config -> Config)


type alias Config =
    { field : Field.Config
    , masked : Bool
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
        , masked = False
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


{-| The label shown above the boxes. It names the group of boxes for screen readers,
and clicking it puts the user in the first box. Give every field a label, or hide it
with `labelHidden`.
-}
label : String -> Attribute msg
label textOfLabel =
    updateField (Field.setLabel textOfLabel)


{-| Hides the `label` visually but keeps it for screen readers. Use it when the
surroundings already say what the code is, such as the heading of a sign-in step.
-}
labelHidden : Attribute msg
labelHidden =
    updateField Field.setLabelHidden


{-| Help text shown under the boxes, such as where the code was sent. Screen readers
read it with every box (`aria-describedby`).
-}
hint : String -> Attribute msg
hint textOfHint =
    updateField (Field.setHint textOfHint)


{-| Shows an error message under the boxes and marks them invalid (red borders,
`aria-invalid`), such as "The code is wrong or has expired" from the server. The
message is read with every box; it is not announced on its own. To show an error
only sometimes, use `errorMaybe`.
-}
error : String -> Attribute msg
error textOfError =
    updateField (Field.setError (Just textOfError))


{-| Like `error`, but takes a `Maybe`: `Just message` shows the message and `Nothing`
shows no error.
-}
errorMaybe : Maybe String -> Attribute msg
errorMaybe maybe =
    updateField (Field.setError maybe)


{-| Marks the field as required: an asterisk after the label and `aria-required` on
the boxes. This does not validate anything; check `value` yourself.
-}
required : Attribute msg
required =
    updateField (Field.setRequired True)


{-| Text such as `"(optional)"` shown after the label of a field that is not
`required`. By default nothing is shown.
-}
optionalText : String -> Attribute msg
optionalText textOfOptional =
    updateField (Field.setOptionalText textOfOptional)


{-| Shows each character as a dot, for a PIN that people nearby should not read. The
boxes are then password inputs, and the first box no longer offers codes from text
messages (`autocomplete="off"`), which is right for a PIN the user knows by heart.
Default: the characters are shown.
-}
masked : Attribute msg
masked =
    Attribute (\config -> { config | masked = True })


{-| The size of the boxes: `Small`, `Medium` or `Large`, from
[Klar.Theme](Klar-Theme). Default `Medium`, which is as tall as a large text field,
so the characters are easy to check.
-}
size : Size -> Attribute msg
size value_ =
    Attribute (\config -> { config | size = value_ })


{-| While `True` the boxes are dimmed and cannot be focused or changed, for example
while the code is being checked. Default `False`.
-}
disabled : Bool -> Attribute msg
disabled value_ =
    Attribute (\config -> { config | disabled = value_ })


{-| While `True` the user can move through the boxes but not change them. Default
`False`.
-}
readOnly : Bool -> Attribute msg
readOnly value_ =
    Attribute (\config -> { config | readOnly = value_ })


{-| The HTML `name` under which a native form sends the code: a hidden input holds
the complete code, or nothing while a box is empty. Default: none.
-}
name : String -> Attribute msg
name value_ =
    Attribute (\config -> { config | name = Just value_ })


{-| The settings of the application (`Klar.Settings`), which give the language of the
built-in texts: the names of the boxes ("Digit 3 of 6"). Default `Locale.default`,
which is English.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- VIEW


{-| The row of boxes with its label, hint and error message. The first argument wraps
the field's own messages in one of yours, and the state comes last.

    PinInput.view CodeMsg
        [ PinInput.label "Verification code", PinInput.required ]
        model.code

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes (State state) =
    let
        config =
            configure attributes

        field =
            config.field |> Field.setId state.id

        count =
            List.length state.code

        -- a blank error counts as none, as in `Klar.Field`
        invalid =
            case FieldConfig.error field of
                Just message ->
                    String.trim message /= ""

                Nothing ->
                    False

        editable =
            not (config.disabled || config.readOnly)

        -- Tab enters the row at the box to fill next, and the next Tab leaves it.
        entry =
            Code.firstEmpty state.code |> Maybe.withDefault (count - 1)

        box index char =
            Html.input
                ((if index == 0 then
                    Field.controlAttributes field

                  else
                    -- every box is described: Tab may enter the row at any of them
                    Attr.id (boxId state.id index)
                        :: Field.describedByAttributes field
                        ++ [ Internal.attrIf invalid (Attr.attribute "aria-invalid" "true")
                           , Internal.attrIf (FieldConfig.isRequired field) (Attr.attribute "aria-required" "true")
                           ]
                 )
                    ++ [ Internal.cls
                            [ "klar-pin__box"
                            , if char /= Nothing then
                                "klar-pin__box--filled"

                              else
                                ""
                            ]
                       , Attr.type_
                            (if config.masked then
                                "password"

                             else
                                "text"
                            )
                       , Attr.attribute "inputmode"
                            (case state.kind of
                                Code.Digits ->
                                    "numeric"

                                Code.Alphanumeric ->
                                    "text"
                            )
                       , Attr.attribute "autocomplete"
                            (if index == 0 && not config.masked then
                                "one-time-code"

                             else
                                "off"
                            )
                       , Attr.attribute "autocapitalize" "off"
                       , Attr.attribute "autocorrect" "off"
                       , Attr.attribute "spellcheck" "false"
                       , Attr.attribute "aria-label" (boxName config.locale state.kind (index + 1) count)
                       , Attr.tabindex
                            (if index == entry then
                                0

                             else
                                -1
                            )
                       , Attr.value (Maybe.map String.fromChar char |> Maybe.withDefault "")
                       , Attr.disabled config.disabled
                       , Attr.readonly config.readOnly
                       , Internal.attrIf editable (Event.on "input" (inputDecoder toMsg index))
                       , Internal.attrIf editable (Event.on "compositionend" (typedDecoder toMsg index))
                       , Internal.attrIf (not config.disabled)
                            (Event.preventDefaultOn "keydown" (keyDecoder toMsg { index = index, count = count, editable = editable }))
                       ]
                )
                []
    in
    Field.view field
        (Html.div
            [ Internal.cls
                [ "klar-pin"
                , "klar-pin--" ++ Internal.sizeSuffix config.size
                , if invalid then
                    "klar-pin--invalid"

                  else
                    ""
                , if config.disabled then
                    "klar-pin--disabled"

                  else
                    ""
                , if config.readOnly then
                    "klar-pin--readonly"

                  else
                    ""
                ]
            , Attr.attribute "role" "group"
            , Internal.attrIf (FieldConfig.label field /= Nothing) (Attr.attribute "aria-labelledby" (Field.labelId field))
            , Attr.attribute "dir" "ltr"
            , Event.onFocusOut (leaveDecoder toMsg state.id)
            ]
            (List.indexedMap box state.code
                ++ [ case config.name of
                        Just nameOfField ->
                            Html.input
                                [ Attr.type_ "hidden"
                                , Attr.name nameOfField
                                , Attr.value (Code.value state.kind state.code |> Maybe.withDefault "")
                                ]
                                []

                        Nothing ->
                            Html.text ""
                   , Internal.viewIf state.typing (Focus.watch (isBox state.id) (toMsg Left))
                   ]
            )
        )


boxId : String -> Int -> String
boxId id index =
    if index == 0 then
        id

    else
        id ++ "-pin-" ++ String.fromInt (index + 1)


{-| Whether an element id is one of the boxes.
-}
isBox : String -> String -> Bool
isBox id other =
    other == id || String.startsWith (id ++ "-pin-") other


boxName : Locale -> Code.Kind -> Int -> Int -> String
boxName locale kind place count =
    let
        n =
            String.fromInt place

        of_ =
            String.fromInt count
    in
    case kind of
        Code.Digits ->
            Locale.pick locale { en = "Digit " ++ n ++ " of " ++ of_, nb = "Siffer " ++ n ++ " av " ++ of_ }

        Code.Alphanumeric ->
            Locale.pick locale { en = "Character " ++ n ++ " of " ++ of_, nb = "Tegn " ++ n ++ " av " ++ of_ }


{-| What the browser put in a box (a phone keyboard, a paste, a code from a text
message). While an input method composes characters, the text is not final: one
character the box takes is put in at once (Android keyboards compose every key in a
box for letters), anything else waits for the end of the composition
(`compositionend`), which sends it. A commit reported twice (`compositionend` and
then `input`) changes nothing the second time.
-}
inputDecoder : (Msg -> msg) -> Int -> Decoder msg
inputDecoder toMsg index =
    Decode.oneOf [ Decode.field "isComposing" Decode.bool, Decode.succeed False ]
        |> Decode.andThen
            (\composing ->
                if composing then
                    Decode.map2 (\text caret -> toMsg (Composed index text caret))
                        (Decode.at [ "target", "value" ] Decode.string)
                        caretDecoder

                else
                    typedDecoder toMsg index
            )


typedDecoder : (Msg -> msg) -> Int -> Decoder msg
typedDecoder toMsg index =
    Decode.map2 (\text caret -> toMsg (Changed index text caret))
        (Decode.at [ "target", "value" ] Decode.string)
        caretDecoder


caretDecoder : Decoder Int
caretDecoder =
    Decode.oneOf [ Decode.at [ "target", "selectionStart" ] Decode.int, Decode.succeed -1 ]


{-| The keys of a box. A printable character is handled here and its default
cancelled, so it replaces the character of a filled box instead of being added to it;
a keyboard that sends no key (`Unidentified`, as phone keyboards do) goes through
the `input` event. Keys with Ctrl, Cmd or Alt (copy, paste, shortcuts) are left to the
browser, and so are Tab and Enter.
-}
keyDecoder : (Msg -> msg) -> { index : Int, count : Int, editable : Bool } -> Decoder ( msg, Bool )
keyDecoder toMsg box =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                let
                    handled msg =
                        Decode.succeed ( toMsg msg, True )

                    moveTo target =
                        if target /= box.index && target >= 0 && target < box.count then
                            handled (Moved target)

                        else
                            Decode.fail "already there"
                in
                if event.ctrl || event.meta || event.alt then
                    Decode.fail "a shortcut"

                else
                    case event.key of
                        "ArrowLeft" ->
                            moveTo (box.index - 1)

                        "ArrowRight" ->
                            moveTo (box.index + 1)

                        "Home" ->
                            moveTo 0

                        "End" ->
                            moveTo (box.count - 1)

                        "Backspace" ->
                            if box.editable then
                                handled (Erased box.index)

                            else
                                Decode.fail "read only"

                        "Delete" ->
                            if box.editable then
                                handled (Deleted box.index)

                            else
                                Decode.fail "read only"

                        key ->
                            case String.uncons key of
                                Just ( char, "" ) ->
                                    if box.editable then
                                        handled (Typed box.index char)

                                    else
                                        Decode.fail "read only"

                                _ ->
                                    Decode.fail "not a key of the field"
            )


{-| Focus left the row: the next box to get focus (`relatedTarget`) is not one of
the boxes, or there is none.
-}
leaveDecoder : (Msg -> msg) -> String -> Decoder msg
leaveDecoder toMsg id =
    Decode.oneOf [ Decode.at [ "relatedTarget", "id" ] Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\next ->
                if isBox id next then
                    Decode.fail "still in the row"

                else
                    Decode.succeed (toMsg Left)
            )
