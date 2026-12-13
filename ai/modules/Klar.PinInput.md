# Klar.PinInput

A one-time code or PIN typed into a row of boxes, one character in each: the six digits of a sign-in code, the code in a verification email, a four-digit PIN.

Import: `import Klar.PinInput as PinInput` | Group: Inputs

Types: `Msg`, `Kind`, `State`, `Attribute`

## Signatures

```elm
-- View
type Attribute msg  -- opaque: no constructors are exposed
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )

-- Length and characters
type Kind  -- opaque: no constructors are exposed
digits : Kind
alphanumeric : Kind
setKind : Kind -> State -> State
setLength : Int -> State -> State

-- The code
value : State -> Maybe String
isComplete : State -> Bool
setValue : String -> State -> State
clear : State -> State

-- Label, hint and error
label : String -> Attribute msg
labelHidden : Attribute msg
hint : String -> Attribute msg
error : String -> Attribute msg
errorMaybe : Maybe String -> Attribute msg
required : Attribute msg
optionalText : String -> Attribute msg

-- Display and browser hints
masked : Attribute msg
size : Theme.Size -> Attribute msg
disabled : Bool -> Attribute msg
readOnly : Bool -> Attribute msg
name : String -> Attribute msg

-- Language
settings : Settings.Settings -> Attribute msg
```

## Documentation

A one-time code or PIN typed into a row of boxes, one character in each: the six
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

## View

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of the field. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.

### `view`

```elm
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
```

The row of boxes with its label, hint and error message. The first argument wraps
the field's own messages in one of yours, and the state comes last.

    PinInput.view CodeMsg
        [ PinInput.label "Verification code", PinInput.required ]
        model.code

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

The state of the field: the character in each box, and whether the user is in the
field. Make one with `init`, keep it in your model and give it to `view` and `update`.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

The messages of the field: keys, typed text, focus moving between the boxes and
leaving them. `view` wraps them with the function you give it; hand them to `update`
when they come back.

### `init`

```elm
init : String -> State
```

Six empty boxes for digits. The `String` is the DOM id of the first box; it must
be unique on the page, because the label, hint and error point at it. Change the
length with `setLength` and the characters with `setKind`.

    PinInput.init "sign-in-code"

    PinInput.init "card-pin" |> PinInput.setLength 4

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Moves the field on after one of its messages. The `Cmd` moves focus to the next
box (or the one before, after Backspace); map it with `Cmd.map`.

## Length and characters

### `Kind`

```elm
type Kind  -- opaque: no constructors are exposed
```

Which characters the boxes take: `digits` or `alphanumeric`.

### `digits`

```elm
digits : Kind
```

The digits 0 to 9, the default. The field asks for the numeric keyboard on a
phone.

### `alphanumeric`

```elm
alphanumeric : Kind
```

The digits and the letters A to Z, in either case, kept as typed. For codes such
as `K7Q2XM`; read the `value` with `String.toUpper` if your codes do not care about
case.

### `setKind`

```elm
setKind : Kind -> State -> State
```

Which characters the boxes take. Default `digits`. Set it in `init`: a character
already in a box that the new kind does not take stays where it is, and `value` is
`Nothing` until the user replaces it.

### `setLength`

```elm
setLength : Int -> State -> State
```

The number of boxes, from 1 to 12 (a number outside is taken as the nearest of
the two). Default 6. Set it in `init`: boxes past the new length are taken away with
what they hold.

## The code

### `value`

```elm
value : State -> Maybe String
```

The code, when every box holds a character, or `Nothing`: `Just "123456"`. Compare
it before and after `update` to know when the user has just finished the code.

### `isComplete`

```elm
isComplete : State -> Bool
```

`True` when every box holds a character, the same as `value` being `Just`. For a
"Verify" button that waits for the whole code.

### `setValue`

```elm
setValue : String -> State -> State
```

Puts a code in the boxes, from the first one; spaces and hyphens are dropped, and
a shorter code leaves the last boxes empty (`""` empties them all). A code with a
character the boxes do not take, or with more characters than there are boxes,
changes nothing. While the user is in the field and has changed a box, it changes
nothing either: what they type wins. To replace their code on purpose, `clear` first.
Do that also after a check that started while the user was in the field: boxes that
were disabled or removed before they left them never heard that they left, and still
count as being typed in.

    PinInput.clear model.code
        |> PinInput.setValue saved.code

### `clear`

```elm
clear : State -> State
```

Empties every box, for a new attempt after a wrong code. Follow it with
`Klar.focus` and the id of the field to put the user back in the first box.

## Label, hint and error

### `label`

```elm
label : String -> Attribute msg
```

The label shown above the boxes. It names the group of boxes for screen readers,
and clicking it puts the user in the first box. Give every field a label, or hide it
with `labelHidden`.

### `labelHidden`

```elm
labelHidden : Attribute msg
```

Hides the `label` visually but keeps it for screen readers. Use it when the
surroundings already say what the code is, such as the heading of a sign-in step.

### `hint`

```elm
hint : String -> Attribute msg
```

Help text shown under the boxes, such as where the code was sent. Screen readers
read it with every box (`aria-describedby`).

### `error`

```elm
error : String -> Attribute msg
```

Shows an error message under the boxes and marks them invalid (red borders,
`aria-invalid`), such as "The code is wrong or has expired" from the server. The
message is read with every box; it is not announced on its own. To show an error
only sometimes, use `errorMaybe`.

### `errorMaybe`

```elm
errorMaybe : Maybe String -> Attribute msg
```

Like `error`, but takes a `Maybe`: `Just message` shows the message and `Nothing`
shows no error.

### `required`

```elm
required : Attribute msg
```

Marks the field as required: an asterisk after the label and `aria-required` on
the boxes. This does not validate anything; check `value` yourself.

### `optionalText`

```elm
optionalText : String -> Attribute msg
```

Text such as `"(optional)"` shown after the label of a field that is not
`required`. By default nothing is shown.

## Display and browser hints

### `masked`

```elm
masked : Attribute msg
```

Shows each character as a dot, for a PIN that people nearby should not read. The
boxes are then password inputs, and the first box no longer offers codes from text
messages (`autocomplete="off"`), which is right for a PIN the user knows by heart.
Default: the characters are shown.

### `size`

```elm
size : Theme.Size -> Attribute msg
```

The size of the boxes: `Small`, `Medium` or `Large`, from
[Klar.Theme](Klar.Theme.md). Default `Medium`, which is as tall as a large text field,
so the characters are easy to check.

### `disabled`

```elm
disabled : Bool -> Attribute msg
```

While `True` the boxes are dimmed and cannot be focused or changed, for example
while the code is being checked. Default `False`.

### `readOnly`

```elm
readOnly : Bool -> Attribute msg
```

While `True` the user can move through the boxes but not change them. Default
`False`.

### `name`

```elm
name : String -> Attribute msg
```

The HTML `name` under which a native form sends the code: a hidden input holds
the complete code, or nothing while a box is empty. Default: none.

## Language

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`), which give the language of the
built-in texts: the names of the boxes ("Digit 3 of 6"). Default `Locale.default`,
which is English.
