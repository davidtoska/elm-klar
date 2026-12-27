# Klar.Form

A form as one value: the text and choices of every field, which fields the user has left, what the server refused, the rows of a repeating group, the step the user is on, and whether anything has ...

Import: `import Klar.Form as Form` | Group: Forms

Types: `Msg`, `Form`, `Rows`, `View`, `Field`, `State`, `Problem`

## Signatures

```elm
-- Types
type alias Form step fields values = Form.Core.Form step fields values
type alias State step = Form.Core.State step
type alias Msg = Form.Core.Msg
type alias Field control = Form.Core.Field control
type alias Rows rowFields = Form.Core.Rows rowFields
type alias Problem step = { field : String, label : String, message : String, step : Maybe step }
type alias View msg = Form.Core.View msg

-- The handles
fields : Form step fields values -> fields

-- Values and state
init : Form step fields values -> State step
set : Field c -> c -> State step -> State step
setOption : Field (Maybe id) -> Select.Option id -> State step -> State step
setOptions : Field (List id) -> List (Select.Option id) -> State step -> State step
setCurrency : Field (Maybe Money.Money) -> Money.Currency -> State step -> State step
chosenOption : Field (Maybe id) -> State step -> Maybe (Select.Option id)
get : Field c -> State step -> c
query : Field c -> State step -> String
rawFiles : Field (List FileDrop.FileInfo) -> State step -> List File.File
rowFields : Field (Rows rowFields) -> State step -> List rowFields
fillRows :
    Field (Rows rowFields)
    -> (a -> rowFields -> State step -> State step)
    -> List a
    -> State step
    -> State step
toValues :
    Locale.Locale
    -> Form step fields values
    -> State step
    -> Result (List (Problem step)) values
isDirty : State step -> Bool
markClean : State step -> State step
revert : Form step fields values -> State step -> State step
update : Form step fields values -> Msg -> State step -> ( State step, Cmd Msg )
submit :
    Locale.Locale
    -> Form step fields values
    -> State step
    -> { state : State step, cmd : Cmd Msg, request : Maybe { ticket : Form.Submission.Ticket, values : values } }
finish :
    Form.Submission.Ticket
    -> Result Form.Submission.Error String
    -> Form step fields values
    -> State step
    -> ( State step, Cmd Msg )
submission : State step -> Form.Submission.State

-- Problems and focus
problems : Locale.Locale -> Form step fields values -> State step -> List (Problem step)
hasProblems : Form step fields values -> State step -> Bool
outside : Form step fields values -> List (Problem step) -> State step -> State step
problem : Field c -> String -> Problem step
problemInRow :
    Field (Rows rowFields)
    -> Int
    -> (rowFields -> Field c)
    -> String
    -> State step
    -> Maybe (Problem step)
rejected : List (Problem step) -> Form step fields values -> State step -> ( State step, Cmd Msg )
reveal : Form step fields values -> State step -> ( State step, Cmd Msg )
focus : Field c -> Cmd Msg
domId : Field c -> String
goToProblem : Form step fields values -> Problem step -> State step -> ( State step, Cmd Msg )

-- Asking the server while the user types
awaiting : Field c -> State step -> State step
answered : Field c -> c -> Result String () -> State step -> State step

-- Steps
currentStep : Form step fields values -> State step -> Maybe step
attempted : Form step fields values -> step -> State step -> Bool
advance :
    Form step fields values
    -> State step
    -> { state : State step, cmd : Cmd Msg, submit : Maybe values }
back : Form step fields values -> State step -> ( State step, Cmd Msg )
goTo : Form step fields values -> step -> State step -> ( State step, Cmd Msg )

-- Your own control
edit : Field c -> c -> Msg
left : Field c -> Msg
problemText : View msg -> Field c -> Maybe String

-- Drawing the form
bind : Locale.Locale -> (Msg -> msg) -> Form step fields values -> State step -> View msg
textInput : View msg -> Field String -> List (TextInput.Attribute msg) -> Html msg
textArea : View msg -> Field String -> List (TextArea.Attribute msg) -> Html msg
markdownEditor : View msg -> Field String -> List (MarkdownEditor.Attribute msg) -> Html msg
passwordInput : View msg -> Field String -> List (PasswordInput.Attribute msg) -> Html msg
numberInput : View msg -> Field (Maybe Float) -> List (NumberInput.Attribute msg) -> Html msg
select :
    View msg
    -> Field (Maybe id)
    -> Remote.Remote (List (Select.Option id))
    -> List (Select.Attribute String msg)
    -> Html msg
multiSelect :
    View msg
    -> Field (List id)
    -> Remote.Remote (List (Select.Option id))
    -> List (MultiSelect.Attribute String msg)
    -> Html msg
autocomplete :
    View msg
    -> Field (Maybe id)
    -> Remote.Remote (List (Select.Option id))
    -> List (Autocomplete.Attribute String msg)
    -> Html msg
treeSelect :
    View msg
    -> Field (Maybe id)
    -> Remote.Remote (List (Picking.Node id))
    -> List (TreeSelect.Attribute String msg)
    -> Html msg
multiTreeSelect :
    View msg
    -> Field (List id)
    -> Remote.Remote (List (Picking.Node id))
    -> List (TreeSelect.Attribute String msg)
    -> Html msg
transfer :
    View msg
    -> Field (List id)
    -> Remote.Remote (List (Select.Option id))
    -> List (Transfer.Attribute String msg)
    -> Html msg
radio :
    View msg
    -> Field (Maybe id)
    -> List (Select.Option id)
    -> List (Radio.Attribute String msg)
    -> Html msg
segmented :
    View msg
    -> Field (Maybe id)
    -> List (Select.Option id)
    -> List (SegmentedControl.Attribute String msg)
    -> Html msg
slider : View msg -> Field (Maybe Float) -> List (Slider.Attribute msg) -> Html msg
switch : View msg -> Field Bool -> List (Switch.Attribute msg) -> Html msg
checkbox : View msg -> Field Bool -> List (Checkbox.Attribute msg) -> Html msg
datePicker : View msg -> Field (Maybe Date.Date) -> List (DatePicker.Attribute msg) -> Html msg
timePicker :
    View msg
    -> Field (Maybe TimePicker.Time)
    -> List (TimePicker.Attribute msg)
    -> Html msg
dateTimePicker :
    View msg
    -> Field (Maybe DateTimePicker.DateTime)
    -> List (DateTimePicker.Attribute msg)
    -> Html msg
dateRangePicker :
    View msg
    -> Field (Maybe ( Date.Date, Date.Date ))
    -> List (DateRangePicker.Attribute msg)
    -> Html msg
recurrencePicker :
    View msg
    -> Field (Maybe Recurrence.Rule)
    -> Date.Date
    -> List (RecurrencePicker.Attribute msg)
    -> Html msg
moneyInput : View msg -> Field (Maybe Money.Money) -> List (MoneyInput.Attribute msg) -> Html msg
maskedInput : View msg -> Field (Maybe String) -> List (MaskedInput.Attribute msg) -> Html msg
quantityInput :
    View msg
    -> Field (Maybe { amount : Float, unit : id })
    -> List (QuantityInput.Unit id)
    -> List (QuantityInput.Attribute msg)
    -> Html msg
tagInput : View msg -> Field (List String) -> List (TagInput.Attribute msg) -> Html msg
fileDrop : View msg -> Field (List FileDrop.FileInfo) -> List (FileDrop.Attribute msg) -> Html msg
ruleBuilder :
    View msg
    -> Field Rule.Rule
    -> List (Rule.Field ())
    -> List (RuleBuilder.Attribute () msg)
    -> Html msg
addRow : View msg -> Field (Rows rowFields) -> List (Button.Attribute msg) -> String -> Html msg
removeRow : View msg -> Field (Rows rowFields) -> Int -> List (Button.Attribute msg) -> Html msg
moveRowUp : View msg -> Field (Rows rowFields) -> Int -> List (Button.Attribute msg) -> Html msg
moveRowDown : View msg -> Field (Rows rowFields) -> Int -> List (Button.Attribute msg) -> Html msg
stepper : View msg -> List (Stepper.Attribute msg) -> Html msg
stepBody : View msg -> List (Html msg) -> Html msg
summary : View msg -> Html msg
```

## Documentation

A form as one value: the text and choices of every field, which fields the
user has left, what the server refused, the rows of a repeating group, the step
the user is on, and whether anything has changed. You declare the form once with
[`Klar.Form.Spec`](Klar.Form.Spec.md), keep one [`State`](#state) in your model and
one [`Msg`](#msg) in your messages, and draw each control with one call. The
application never writes a DOM id, a component state per field, a dirty test, a
"validate before Next" or a second copy of the server's problems.

Use when: you edit a record in a form and want the values, rules, steps and server problems kept in one state.
Do not use when: the form is hand-wired or only needs a frame (use `Klar.Form.Layout`), or one value saves by itself (use `Klar.InlineEdit`).
Quick path: `init`, `bind`, `update`, `submit`, `finish`, `summary`

Use it for an edit form, a sign-up, a wizard with a review step, a form with a
repeating group (the contacts of a supplier). For one value that saves by itself
use [`Klar.InlineEdit`](Klar.InlineEdit.md); for the frame around a form (sections,
the button row, the status of the save) use
[`Klar.Form.Layout`](Klar.Form.Layout.md), which this module is built on and which
a hand-written form can use alone.

| Module | Is for |
|---|---|
| `Klar.Form.Spec` | declaring the form: the fields, their rules, the steps (read once, at the top of a file) |
| `Klar.Form` | using it: state, update, problems, steps, the controls |
| `Klar.Form.Layout` | the frame: sections, grid, button row, status, unsaved mark |
| `Klar.Form.Check` | tests: the round trip of a record, the keys of an id type |
| `Klar.Ids` | how your id types are written as text, once |

## Quick path

`init`, `bind` and `update` wire the controls. `submit` validates and returns one
optional request, `finish` settles its matching reply, and `summary` lists problems.
`submission` exposes the shared status for [`Klar.Form.Submission`](Klar.Form.Submission.md)
to draw; there is no separate save status in the model. `toValues`, `reveal` and
`rejected` remain available for applications that manage submission themselves. A form with steps adds
`advance` and `stepper`; one with repeating groups adds `rowFields`, `addRow` and
`removeRow`.

A customer form with a text, a country, a long note and a switch, a save that
the server can refuse, and the mark for unsaved changes. The model keeps one
`Form.State`, the message has one `Form.Msg`, and the view is one call for each
control:

    import Klar.Form.Layout as FormLayout
    import Klar.Form.Submission as Submission
    import Klar.Settings as Settings

    -- THE DECLARATION
    type CountryId
        = CountryId String

    countryIds : Ids CountryId
    countryIds =
        Ids.make { toKey = \(CountryId code) -> code, fromKey = Just << CountryId }

    type alias Fields =
        { name : Form.Field String
        , country : Form.Field (Maybe CountryId)
        , note : Form.Field String
        , preferred : Form.Field Bool
        }

    type alias Values =
        { name : String
        , country : CountryId
        , note : Maybe String
        , preferred : Bool
        }

    form : Form.Form () Fields Values
    form =
        Spec.define "customer" Fields Values
            |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ])
            |> Spec.with (Spec.choice countryIds "Country" |> Spec.required)
            |> Spec.with (Spec.text "Note" |> Spec.rules [ Validate.maxLength 500 ])
            |> Spec.with (Spec.toggle "Preferred customer")
            |> Spec.build

    fields : Fields
    fields =
        Form.fields form

    -- THE MODEL AND THE UPDATE
    type alias Model =
        { form : Form.State ()
        , settings : Settings.Settings
        }

    type Msg
        = FormMsg Form.Msg
        | Save
        | Replied Submission.Ticket (Result Submission.Error String)

    init : Model
    init =
        { form = Form.init form, settings = Settings.default }

    update : Msg -> Model -> ( Model, Cmd Msg )
    update msg model =
        case msg of
            FormMsg inner ->
                Form.update form inner model.form
                    |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

            Save ->
                let
                    attempt =
                        Form.submit (Settings.locale model.settings) form model.form
                in
                ( { model | form = attempt.state }
                , Cmd.batch
                    [ Cmd.map FormMsg attempt.cmd
                    , Maybe.map (\request -> send request.ticket request.values) attempt.request |> Maybe.withDefault Cmd.none
                    ]
                )

            Replied ticket result ->
                Form.finish ticket result form model.form
                    |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

    -- your request to the server; this package has no HTTP
    send : Submission.Ticket -> Values -> Cmd Msg
    send _ _ =
        Cmd.none

    -- THE VIEW
    view : Model -> Html Msg
    view model =
        let
            v =
                Form.bind (Settings.locale model.settings) FormMsg form model.form

            saving =
                Submission.status (Form.submission model.form) == FormLayout.Submitting
        in
        FormLayout.view [ FormLayout.id "customer", FormLayout.onSubmit Save, FormLayout.saving saving ]
            [ Form.summary v
            , FormLayout.section "Customer"
                "Who the invoice is for."
                [ FormLayout.grid 2
                    [ Form.textInput v fields.name []
                    , Form.select v fields.country (Remote.Loaded countries) []
                    , FormLayout.fullRow (Form.textArea v fields.note [ TextArea.rows 3 ])
                    , Form.switch v fields.preferred []
                    ]
                ]
            , FormLayout.unsavedFlag [ FormLayout.settings model.settings ] (Form.isDirty model.form)
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings model.settings ] (Form.submission model.form)
                , Layout.spacer
                , Button.view [ Button.primary, Button.submit, Button.loading saving ] "Save"
                ]
            ]

    countries : List (Select.Option CountryId)
    countries =
        [ Select.option (CountryId "no") "Norway"
        , Select.option (CountryId "se") "Sweden"
        ]

Server field keys default to the label's local key (`Email` becomes `email`).
Use `Spec.serverKey` for a different backend name. `finish` keeps unknown keys in
the summary as plain text, and carries known keys to their fields. Success marks
the submitted snapshot clean; newer programmatic changes remain dirty. Bound
inputs become read-only during submission, and `update` ignores control changes.
Keep the state across attempts; the application must still correlate replies
when switching records or replacing the editor with a new `init`.

**The reply does not carry the values.** `finish` takes only the ticket and the
result, and the form holds no copy of what was sent. When the reply branch needs
the saved values (to update a list, say), carry them in your own message: the
request has them as `request.values`, so make the message `Replied
Submission.Ticket Values (Result Submission.Error String)` and have `send` build
it from the ticket and the values it was given. Pass only the ticket and the
result on to `Form.finish`. Do not call `toValues` after `finish`: the fields may
have changed since the request was sent.

**A form in a drawer or dialog.** The footer of a [Klar.Drawer](Klar.Drawer.md) or
[Klar.Modal](Klar.Modal.md) is outside the form's `<form>` element, so a Save there cannot be
`Button.submit`: use `Button.onClick Save` with the message that calls `Form.submit`, and
give the form `FormLayout.onSubmit Save` so that Enter in a field does the same.
A `FormLayout.actions` row inside the body can use `Button.submit` as above.

**Edit an existing record.** There is no `init` from values: start from `init`,
put each value in with `set` (a number as `Just` the number, a choice as `Just`
the id; a choice whose options come from a server search with `setOption`, the saved values of a `choices` field with `setOptions`, the
rows of a group with `fillRows`), and end with `markClean`, so the loaded record
is the baseline and `isDirty` is `False`. Keep the record's id in your model next
to the form state (the form holds only its fields). Save with `submit` and
`finish` as above: a successful `finish` makes the saved values the new baseline.
`revert` brings back the loaded record. When the record arrives again while the
user edits (a refresh), load it only if `isDirty` is `False`, so the user's
changes are not thrown away.

    type alias Product =
        { id : Int, name : String, price : Float, note : Maybe String }

    type alias Fields =
        { name : Form.Field String
        , price : Form.Field (Maybe Float)
        , note : Form.Field String
        }

    type alias Values =
        { name : String, price : Float, note : Maybe String }

    form : Form.Form () Fields Values
    form =
        Spec.define "product" Fields Values
            |> Spec.with (Spec.text "Name" |> Spec.required)
            |> Spec.with (Spec.number "Price" |> Spec.required |> Spec.range 0 100000)
            |> Spec.with (Spec.text "Note")
            |> Spec.build

    fields : Fields
    fields =
        Form.fields form

    -- the record from the server becomes the values and the baseline
    load : Product -> Form.State ()
    load product =
        Form.init form
            |> Form.set fields.name product.name
            |> Form.set fields.price (Just product.price)
            |> Form.set fields.note (Maybe.withDefault "" product.note)
            |> Form.markClean

    -- a refresh of the record while the form is open
    reload : Product -> Form.State () -> Form.State ()
    reload product state =
        if Form.isDirty state then
            state

        else
            load product

    -- "Discard changes"
    discard : Form.State () -> Form.State ()
    discard state =
        Form.revert form state

**Bind carries only the language.** `Form.bind` takes a `Locale`, not `Settings`,
so a date control inside a form does not know today or the time zone. Give each
`datePicker`, `dateRangePicker`, `dateTimePicker` and `timePicker` the picker's
own `settings` attribute (`DatePicker.settings model.settings`); without it the
picker has no "Today" button and no marked day. Other controls with built-in
text take their language from the `Locale` given to `bind`.

The state has no function in it, so the model can be compared, stored and
tested. A `Msg` is not for comparing: the message of a `date` or `dateRange`
field carries the rules of its picker (and that of a `quantity` the language),
and `==` on it fails at run time.
`Form.isDirty model.form` is the flag for `FormLayout.unsavedFlag` and for a
leave guard.

**When a problem shows.** A field that is typed into (a text, a number, an
amount, an identifier) shows its problem once the user has left it, and from
then on follows every keystroke: "a" is not an email address yet, and the user is
not interrupted while typing it. A field that is answered at once (a choice, a
switch, a checkbox, a picked date, a tag, a file) shows its problem when it is
given. After `reveal`, `rejected` or `advance` every field shows its own; a
problem the server gave shows at once and goes away when its field is edited,
or, for a field in a row, when any field of that row is edited (see `rejected`).
Rows and fields added later start quiet again.

**Kinds and controls.** Every value has its own kind, and the values are Klar's own
types, so nothing is parsed twice:

| Kind (`Klar.Form.Spec`) | Value | Drawn with |
|---|---|---|
| `text` | `String` | `textInput`, `textArea`, `markdownEditor` |
| `password` | `String`, as typed | `passwordInput` |
| `number` | `Float` | `numberInput` |
| `choice` | your id type | `select`, `autocomplete`, `treeSelect`, `radio`, `segmented` |
| `choices` | a list of your ids | `multiSelect`, `multiTreeSelect`, `transfer` |
| `toggle` | `Bool` | `switch`, `checkbox` |
| `date` | [`Date`](Klar.Date.md) | `datePicker` |
| `dateRange` | a pair of `Date` | `dateRangePicker` |
| `recurrence` | a [`Recurrence.Rule`](Klar.Recurrence.md#rule) | `recurrencePicker` |
| `money` | [`Money`](Klar.Money.md) | `moneyInput` |
| `masked` | an identifier without separators | `maskedInput` |
| `quantity` | `{ amount : Float, unit : id }` with your unit ids | `quantityInput` |
| `tags` | a list of `String` | `tagInput` |
| `files` | a list of `FileDrop.FileInfo` | `fileDrop` |
| `conditions` | a [`Rule`](Klar.Rule.md) | `ruleBuilder` |
| `rows` | a list of a sub-form's values | `rowFields`, `addRow`, `removeRow` |

The options of `select`, `multiSelect`, `autocomplete`, `treeSelect`, `transfer`, `radio`
and `segmented` keep your id type (`Select.Option CountryId`); only the type variable of
their attributes is `String` (`Select.Attribute String msg`), whatever your id type is, so
attributes such as `Select.serverSearch` and `Select.onRetry` fit every such field. Write
helpers over `Select.Attribute String msg`.

**Labels in each language.** A form is a constant, so it cannot ask for the language: give
a field `Spec.label (\locale -> Locale.pick locale { en = "Name", nb = "Navn" })`, which
`Form.bind` resolves with the locale it is given. It keeps the type of the spec, so it can
sit anywhere in the pipeline (`Spec.text "Name" |> Spec.label ... |> Spec.required`).
`Spec.hint`, the text of `Spec.step` and the `item` of `Spec.rows` are functions of the
locale in the same way. The text of the kind (`Spec.text "Name"`) is the field's key and
stays in one language.
This is the one way to set a label: the control functions (`Form.textInput` and the others)
show the label of the declaration, and a label attribute such as `TextInput.label` passed
to them is ignored.

**Fields that depend on others.** `Spec.shownWhen` keeps a field out of the form
(not drawn, no problems, its empty value in the values and in the conditions of
other fields) while a condition on the other fields does not hold, and
`Spec.requiredWhen` requires it while one does: a VAT number for a company.
Declare such a field without `required`, and test it with
`Check.failingWhenHidden`. `Spec.checkFields` is a rule over several fields that
runs at once ("the end date is after the start date"), on the step of its field;
`Spec.check` waits for the whole record.

**A choice among thousands.** Give `select` the attribute `Select.serverSearch`
(or `autocomplete` the attribute `Autocomplete.serverSearch`, or `transfer` the
attribute `Transfer.serverSearch`), fetch the options when `query` changes, and
load a saved value with `setOption` (the saved values of a `multiSelect` or a
`transfer` with `setOptions`), so its label shows before the first search. The option the user picked
stays readable with `chosenOption` after the next search replaced the hits. In
the rows of a group every row has its own search; keep the hits by the search
text: see `query`.

**Several controls for one field.** A `choice` or `choices` field can be drawn by
any of its controls, also by two at once or by a different one on a narrow screen:
each control reads the field's value, and the one the user works in keeps its own
state in the form (the typed text, the open branches, the marks). A text typed in
an autocomplete that is no suggestion is not a value, so another control shows the
field empty.

**Steps.** Declare them with `Spec.step`; the form then owns which step the user
is on. Draw the fields of the current step inside `stepBody`: without it Elm reuses the
focused input of one step for the field at the same place in the next, and the
focus move that `advance` makes blurs it and shows "Required" on a field nobody
touched. `advance` is the whole of the Next and Save buttons, `back` of Back and
`goTo` of "Edit" on a review page, and `stepper` draws the steps with a red mark
on the ones that have problems showing. A step that is reached by clicking
forward must pass every step on the way. The last step, when it has no fields, is
the review step: its `summary` lists every problem of every step, each with a
button that goes there.

**One declaration.** The handles, the form given to `bind` and the state belong to
one declaration, a constant. A form made anew with other names (a `Locale -> Form`
whose texts follow the language) does not know the old state: a field then draws an
error with its name in its place, `addRow` draws one for its group, and `summary`
lists the fields the state does not have.

**Rows.** `Spec.rows` declares a repeating group once. Every row has a number
that stays with it while it lives, so the DOM ids, the focus and the state of a
select follow the row when another row is removed; "Contact 2" in the words is
the position. The label over a field shows "Email" alone (its accessible name and
the summary say "Contact 2, Email"), so give each row a heading, as in
[`rowFields`](#rowfields). A new row's fields start with the values declared with
`Spec.initial` in the row's form, the same values as in `init`. DOM ids count rows
from 1 by that number (`customer-addresses-1-postal-code`), server paths from 0 by
position now (`addresses.0.postalCode` is the row on top, whatever its number): see
`Spec.rows`. A stored row's id is a field of the row the view does not draw.

**A rule builder in a row.** `Spec.conditions` is the kind for the conditions of a
rule, drawn with `ruleBuilder`. In a row of a group it sits next to the outcome of
the rule, so "if the category is X and the quantity is above Y, give Z % off" is one
sub-form (`conditions` and a `number`) and a list of them is `Spec.rows`: the state
of each builder follows its row, and dirty, problems, the summary and the focus are
the form's. A refused discount in the third rule is
`Form.problemInRow f.priceRules 2 .discount message`.

**A question to the server while the user types.** "Is this user name free?" is
asked while the user types: the application sends the request and tells the form
with `awaiting` (the field's hint says "Checking ...") and `answered` (the
answer, kept only while the field holds the value it was about). See
[`awaiting`](#awaiting).

**Things outside the form.** Something the model does not hold, such as a rule
builder on a page of its own, gives its problems to `outside` (point their `field`
at `RuleBuilder.focusId`), and they are then in the summary, the stepper marks and
`toValues` like any other.

## Types

### `Form`

```elm
type alias Form step fields values = Form.Core.Form step fields values
```

A form declaration: the fields in order with their rules. It is a constant
(`form`), never part of the model or of a message. The three parameters are the
application's own step type (`()` for a form without steps), the record of
field handles (`Fields`) and the record the form produces (`Values`).

### `State`

```elm
type alias State step = Form.Core.State step
```

Everything the form keeps while it is being edited: the value of every field
(and the open list of a select), the rows of every repeating group, the baseline
for `isDirty`, which fields were left, the problems the server gave and the
current step. It is data only: there is no function in it. Make it with `init`
and keep it in the model.

### `Msg`

```elm
type alias Msg = Form.Core.Msg
```

What the controls of the form send. Wrap it in one constructor of the
application's message type and pass what comes back to `update`.

### `Field`

```elm
type alias Field control = Form.Core.Field control
```

A handle to one field. The type says what the value looks like while it is
edited: `String` for a text, `Maybe id` for a choice, `List id` for several,
`Maybe Float` for a number, `Bool` for a switch or a checkbox, `Maybe Date` for a date,
`Maybe ( Date, Date )` for a period, `Maybe Money` for an amount, `Maybe String` for an
identifier, `List String` for tags, a list of files for files and a `Rule` for conditions. Get the handles from `fields form`; there is no other
way to make one.

### `Rows`

```elm
type alias Rows rowFields = Form.Core.Rows rowFields
```

The control of a repeating group (`rows`): the handles of the rows it has
now. It has no constructor, so a rows field cannot be given a value with `set`;
read the handles of the rows with `rowFields` and load them with `fillRows`.

### `Problem`

```elm
type alias Problem step = { field : String, label : String, message : String, step : Maybe step }
```

A message tied to a field: the DOM id of the control (`field`), the label
the user knows the field by (`label`), what to tell the user (`message`) and,
in a form with steps, the step the field is on. `problems` lists them all.

Write one by hand for something the form model does not hold, such as the
rule builder of a price rule, and hand it to `outside`:

    { field = "price-rule-1"
    , label = "Price rule 1"
    , message = "Add at least one condition."
    , step = Just Pricing
    }

### `View`

```elm
type alias View msg = Form.Core.View msg
```

A form, a state and a message wrapper, bound once per view with `bind`.
Every control of the form is drawn from it.

## The handles

### `fields`

```elm
fields : Form step fields values -> fields
```

The handles of the form's fields, as the `Fields` record. A constant: bind
it once at the top level of the module.

## Values and state

### `init`

```elm
init : Form step fields values -> State step
```

A form with every field empty (or at its `Spec.initial` value), nothing
touched, the first step, a group of rows with its minimum number of new rows,
and that state as the baseline. Each field's component gets its DOM id here.
A constant default is declared with `Spec.initial`; a default known only at run
time (today's date) is `set` after `init`, then `markClean`. A new row gets only
the declared ones.

### `set`

```elm
set : Field c -> c -> State step -> State step
```

Puts a value in a field, for every kind of field. The type of the handle
decides what is accepted: a select takes a `Maybe CountryId`, a switch a `Bool`.
Use it to load a record. A select shows its label as soon as its options have
arrived; `get` returns the value at once. The rows of a group are loaded with
`fillRows`. The form counts the value as an edit, so `isDirty` is `True` and a guard asks
before the page is left: end the loading of a record with `markClean`.

    Form.init form
        |> Form.set f.name "Acme Supplies"
        |> Form.set f.country (Just (CountryId "no"))
        |> Form.markClean

### `setOption`

```elm
setOption : Field (Maybe id) -> Select.Option id -> State step -> State step
```

Puts a value in a `choice` field together with its option, so that the field
shows the option's label also when the options it is drawn with do not have it:
a saved customer in a select that searches the server, whose options are only
the latest hits. The same holds for an `autocomplete`. It also chooses the
option, so do not call `set` as well. For a select that has all its options,
`set` is enough. It does nothing for a `treeSelect`: that field
names its value from its nodes, so a saved id inside a branch that is not loaded
(`Tree.unloaded`) reads "Unknown value" until the node is loaded, unless you pass
`TreeSelect.valueText` to `treeSelect` to write it.

    Form.setOption fields.customer (Select.option order.customerId order.customerName) state

### `setOptions`

```elm
setOptions : Field (List id) -> List (Select.Option id) -> State step -> State step
```

Puts the values of a `choices` field together with their options, the
counterpart of `setOption` for several values: the chosen values become the
options' values, in their order (duplicates dropped, the first option of a value
wins; a `transfer` keeps its own order, see `Transfer.order`), and a
`multiSelect` shows them as chips and a `transfer` as rows of "Chosen" by their
labels, also when the options it is drawn with are only the latest hits of a
server search (`MultiSelect.serverSearch`, `Transfer.serverSearch`). A
`multiTreeSelect` takes only the values and names them from its nodes (a saved
value in a branch that is not loaded reads "Unknown value" until it is loaded,
or use `TreeSelect.valueText`). Like
`set`, it does not change the baseline; call `markClean` after a load. For a
field whose options are all there, `set` is enough.

The form keeps these labels, so a control drawn for the field later (a transfer
on a wide screen, a multi select on a narrow one) shows them too. It does not
learn the labels of values the user picks: a `transfer` drawn after another
control held the field names its rows by these labels only while the form knows
the label of every chosen value, and otherwise by the items it is given ("Unknown
value" for a saved value that is not among them). A `multiSelect` drawn later
always keeps these labels.

    Form.init form
        |> Form.setOptions fields.dependsOn
            (List.map (\service -> Select.option service.id service.name) saved.dependsOn)
        |> Form.markClean

### `setCurrency`

```elm
setCurrency : Field (Maybe Money.Money) -> Money.Currency -> State step -> State step
```

Gives a `Spec.money` field another currency than its declaration's, for a
field whose currency is known only at run time: one row per currency in a
`Spec.rows` group (a price list in NOK, EUR and USD), or a currency chosen in
another field. What the user types is read in that currency, and an empty field
keeps it, so a row with no price yet still shows its own currency. An amount
already in the field keeps its number and is read again in the new currency
(as `MoneyInput.setCurrency`); an amount put in with `set` brings its own
currency. It does nothing to a field of another kind.

The currency is not part of the value: changing it on an empty field does not
make the form dirty. `markClean` (and `init`, and a successful save) records
each field's currency with the baseline, and `revert` gives it back, also to a
row that `revert` brings back, so a currency chosen in another field and the
amount's currency go back together. Every row `fillRows` fills and every row
`addRow` adds starts in the currency of the declaration: give it its currency
in the `fill` of `fillRows`, or in the update that added the row (as a run-time
default under `Spec.initial`). A `Spec.minMoney` or `Spec.maxMoney` in another
currency does not apply to the field, neither in the form's check nor in the
control. An amount it moves is a change, like `set`; call `markClean` after a
load.

The row carries its currency code in a field the view never draws, so the
values say which currency each row is:

    type alias Price =
        { currency : Money.Currency, monthly : Maybe Money.Money }

    type alias PriceRow =
        { code : Form.Field String, monthly : Form.Field (Maybe Money.Money) }

    loaded : Form.Form () fields values -> Form.Field (Form.Rows PriceRow) -> List Price -> Form.State ()
    loaded form rows prices =
        Form.init form
            |> Form.fillRows rows
                (\price row ->
                    Form.set row.code (Money.currencyCode price.currency)
                        >> Form.setCurrency row.monthly price.currency
                        >> Form.set row.monthly price.monthly
                )
                prices
            |> Form.markClean

### `chosenOption`

```elm
chosenOption : Field (Maybe id) -> State step -> Maybe (Select.Option id)
```

The option of the value of a `choice` field: the one the user picked in a
`select` or an `autocomplete`, or the one given with `setOption`, whichever
control draws the field. With `Select.serverSearch` the options are only the
latest hits, so the chosen one leaves them at the next search; the form keeps
it, and this is the way to read its label (and its description, meta and the
rest) without a list of your own. After `revert` or a switch to another control
the form gives the value with the label it recorded (no description). It
recorded that only for a pick in a `select` and for `setOption`, so a value
picked in an `autocomplete` and restored by `revert` has no option here: call
`setOption` again if you need its label. It is
`Nothing` when the field is empty and when the form never saw an option for
the value: a value from `set` (load a saved value with `setOption`), or one
picked in a `radio` or `segmented`, which draw all their options, so look the
value up in them. For an `autocomplete` it carries the value and the text the
user picked.

    -- the name of the chosen customer, also after a new search replaced the hits
    Form.chosenOption fields.customer model.form
        |> Maybe.map Select.optionLabel
        |> Maybe.withDefault ""

The "Create" row gives the typed text as the label of its option, so the text
to start a new record with is read here too. A form's select makes a key, not
your value: draw it with `Select.creatable (\_ -> "new")`, and let the field's
`Ids` read the key `"new"` as a value of your own (`newCustomer` here). Compare
`get` before and after `update` to see that the row was just chosen:

    if Form.get fields.customer state == Just newCustomer then
        Form.chosenOption fields.customer state
            |> Maybe.map Select.optionLabel
            |> Maybe.withDefault ""

    else
        ""

It follows the value: once the field is emptied (the clear button, `set
Nothing`, `revert` to an empty field) it is `Nothing`, and a new search does
not change it. To fetch the hits when the user types, compare `query` before
and after `update` (see `query`).

### `get`

```elm
get : Field c -> State step -> c
```

The value of a field as it is edited: `Nothing` for an empty select, `[]` for
an empty multi select, the text as typed.

### `query`

```elm
query : Field c -> State step -> String
```

The search text of a `select` or `multiSelect` field while its list is open,
and `""` otherwise; for an `autocomplete` field the text to search for (it follows
the typing after a pause, and is the label after `setOption`); for a `transfer`
field the text of its "Available" box after the same pause (draw it with
`Transfer.serverSearch`); `""` for every other kind. For a choice among thousands of
records, give the select `Select.serverSearch` and fetch the options when the
text changes: compare it before and after `update`. It follows the box after a
pause of 300 ms in the typing, so write no debounce of your own, and send the
text with the request so that a late answer to an old text can be dropped. There
is no "query changed" message and no stored previous text: the comparison above
is the pattern. For a `select` or `multiSelect`, `query` is `""` as soon as the
list closes, also after the user chose an option, so an option that needs the
typed text (a "Create bolt" row) must read it while the list is open and keep it
in your model.

    FormMsg inner ->
        let
            ( state, cmd ) =
                Form.update form inner model.form
        in
        if Form.query fields.customer state /= Form.query fields.customer model.form then
            ( { model | form = state, customers = Remote.Loading }
            , Cmd.batch [ Cmd.map FormMsg cmd, searchCustomers (Form.query fields.customer state) ]
            )

        else
            ( { model | form = state }, Cmd.map FormMsg cmd )

    -- in the view
    Form.select v fields.customer model.customers [ Select.serverSearch ]

**In the rows of a group** (`Spec.rows`) every row's field has its own search
text, list and chosen value; the options are an argument of the view, so the
form keeps none of them. Keep the hits by the search text instead of by row:
hits for "bolt" are the same in every row, so no before-and-after comparison,
no row ids and no check for a late answer are needed. After each `update`,
search every text that some row asks for and that has no entry yet; the view
of a row shows the entry for its own `query`, so an answer to an old text is
never drawn. A failed search is asked again only by its row's Try again
(`Select.onRetry` with the row's text), never by an ordinary form message, so
typing in another field, or leaving one, does not ask a failed text again; a new
search text is still searched. A problem that is not worth retrying (no access)
has no Try again: that text stays failed until you empty `products`. One list for
all rows instead would show one row's hits in every row. When the hits depend on
another field of the row (a warehouse), key them by both, with your id written
as text so that the key is comparable:
`( Form.get row.warehouse state |> Maybe.map (Ids.toKey warehouseIds) |> Maybe.withDefault "", text )`.
See recipe 13 in `website/RECIPES.md` for the whole wiring.

    -- the model: products : Dict String (Remote (List (Select.Option ProductId)))
    -- for a row field `product : Form.Field (Maybe ProductId)`
    FormMsg inner ->
        let
            ( state, cmd ) =
                Form.update form inner model.form

            wanted =
                Form.rowFields fields.lines state
                    |> List.map (\line -> Form.query line.product state)
                    -- not asked yet; a failed text waits for its Try again
                    |> List.filter (\text -> not (Dict.member text model.products))
                    |> Set.fromList
                    |> Set.toList
        in
        ( { model | form = state, products = List.foldl (\text -> Dict.insert text Remote.Loading) model.products wanted }
        , Cmd.batch (Cmd.map FormMsg cmd :: List.map (\text -> searchProducts text (GotProducts text)) wanted)
        )

    RetryProducts text ->
        ( { model | products = Dict.insert text Remote.Loading model.products }
        , searchProducts text (GotProducts text)
        )

    GotProducts text result ->
        ( { model | products = Dict.insert text (Remote.fromResult result) model.products }, Cmd.none )

    -- in the view of a row
    let
        text =
            Form.query row.product model.form
    in
    Form.select v row.product
        (Dict.get text model.products |> Maybe.withDefault Remote.Loading)
        [ Select.serverSearch, Select.onRetry (RetryProducts text) ]

### `rawFiles`

```elm
rawFiles : Field (List FileDrop.FileInfo) -> State step -> List File.File
```

The browser's `File` values of the files the user chose in a `files` field
(the accepted ones, in order), for the request you make: the form holds the
`FileInfo` (name, size, type) and the library never sends anything. A file
loaded with `set` has none, so this is the list to upload.

    Form.rawFiles f.contract model.form
        |> List.map (Http.filePart "contract")
        |> Http.multipartBody

### `rowFields`

```elm
rowFields : Field (Rows rowFields) -> State step -> List rowFields
```

The handles of the rows a group has now, in order. Draw one card of fields
for each; the position is for the words ("Contact 2"). A handle is the row's
own: it stays right when other rows are added or removed, and stops working when
its row is removed.

The label over a control is the field's own ("Email"). Only screen readers, the
summary and `Form.problems` say "Contact 2, Email", so the heading of the row is what
tells the rows apart on the screen:

    contacts : Form.View Msg -> Form.State () -> Html Msg
    contacts v form =
        Form.rowFields f.contacts form
            |> List.indexedMap
                (\i row ->
                    Card.view [ Card.title ("Contact " ++ String.fromInt (i + 1)) ]
                        [ Form.textInput v row.name []
                        , Form.textInput v row.email []
                        ]
                )
            |> Layout.stack []

### `fillRows`

```elm
fillRows :
    Field (Rows rowFields)
    -> (a -> rowFields -> State step -> State step)
    -> List a
    -> State step
    -> State step
```

Loads a list of records into the rows of a group: one row for each item, and
`fill` puts the item in the row's fields, which start empty (or at their initial
values) first. The rows that are there are reused in order and keep their ids, so
the DOM ids of the first rows stay the same (`domId`, `focus` and ARIA references
still name them); rows beyond them are added, and rows past the end of the list
are removed. A handle follows the position, not the record: a handle of a reused
row from before reads the new values. A group of rows inside a reused row starts
again from its declaration with ids it never had, so the form can be dirty after
refilling such rows with the values of the baseline; a group without groups in
its rows refilled with the values of the baseline is clean. Like `set`, it does not change the baseline; call `markClean` after a load.

    Form.fillRows f.contacts
        (\contact row ->
            Form.set row.name contact.name
                >> Form.set row.email contact.email
        )
        supplier.contacts

### `toValues`

```elm
toValues :
    Locale.Locale
    -> Form step fields values
    -> State step
    -> Result (List (Problem step)) values
```

The record the form produces, or all the problems, in the order of the
declaration, in the given language. An invalid form cannot produce a record.
Rules and `required` run on every field, whether or not the user has been
there. A problem the server gave that still stands (its field has not been
edited), a question to the server that is open or refused (`awaiting`, `answered`) and every
problem given to `outside` count too: the form is not valid
while they are there, so a record is never produced behind them.

    case Form.toValues (Settings.locale model.settings) form model.form of
        Ok values ->
            save values

        Err found ->
            ...

### `isDirty`

```elm
isDirty : State step -> Bool
```

`True` when the values differ from the baseline, rows added and removed
included. Typing a letter and deleting it again is clean again. Only values
count: an open list, a search text or a server problem do not. It covers every
field of every step and every row, so one flag is enough for the leave guard.

### `markClean`

```elm
markClean : State step -> State step
```

The values now become the baseline, after a load or a successful save. It
changes nothing else: the steps already tried stay tried (an autosave in the
middle of a wizard keeps the summary and the problems of `outside`), so a form
that settles its own save and wants to start over calls `revert` after it, or
uses `finish`, whose success does both.

### `revert`

```elm
revert : Form step fields values -> State step -> State step
```

Every field goes back to the baseline, removed rows come back and added rows
go. Problems and what was touched are forgotten, and so is the status of the last
save: a "Saved." or a failure in `Submission.view` goes. To empty a form after a
save and keep its success text, use `set` and `markClean` (see `finish`).

### `update`

```elm
update : Form step fields values -> Msg -> State step -> ( State step, Cmd Msg )
```

Handles a message of the form's controls. A change in a field clears the
server problem of that field and, in a row, the server problems of the other
fields of that row (see `rejected`). It also answers the buttons that add and remove
rows, the stepper and the lines of the summary, which is why it needs the form.

    FormMsg inner ->
        let
            ( state, cmd ) =
                Form.update form inner model.form
        in
        ( { model | form = state }, Cmd.map FormMsg cmd )

A message does not say which field changed. To react to one field (load the
regions of a country, price a line), compare `get` on that field before and
after `update`; for the search text of a select with `Select.serverSearch`,
compare `query` the same way (see `query`). For a field in a row, compare each
row's handle from `rowFields`; a row added with a value (`Spec.initial`) counts
as a change too.

    FormMsg inner ->
        let
            ( state, cmd ) =
                Form.update form inner model.form

            country =
                Form.get fields.country state
        in
        ( { model | form = state }
        , if country /= Form.get fields.country model.form then
            Cmd.batch [ Cmd.map FormMsg cmd, loadRegions country ]

          else
            Cmd.map FormMsg cmd
        )

### `submit`

```elm
submit :
    Locale.Locale
    -> Form step fields values
    -> State step
    -> { state : State step, cmd : Cmd Msg, request : Maybe { ticket : Form.Submission.Ticket, values : values } }
```

Begins a validated save. Keep `state`, map `cmd` through your FormMsg wrapper,
and send only the optional `request`, carrying its ticket into the response.
Duplicate submissions produce no request. Invalid input reveals and focuses the
summary; retrying a request failure focuses the stable submission status region.
Previous server problems do not prevent a new validated request.

### `finish`

```elm
finish :
    Form.Submission.Ticket
    -> Result Form.Submission.Error String
    -> Form step fields values
    -> State step
    -> ( State step, Cmd Msg )
```

Settles the matching save. `Ok` carries the success text; a
`Submission.Rejected` carries server field keys and messages, and
`Submission.Failed` a transport problem. The success text is shown as given, so
pick the language yourself: `Ok (Locale.pick lang { nb = "Lagret.", en = "Saved." })`.
Field keys use `Spec.serverKey` (by
default the label's local key); a handle's `domId` also addresses that field,
and `group.position.field` (`lines.2.debit`, from 0) a field in a row.
Unrecognized keys stay visible in the summary without a broken focus link.
A field's problem goes when that field, or another field of its row, is edited
(as for `rejected`). Success marks only the submitted values clean and starts the form over as
untried: no step is `attempted`, and the summary waits for the next try (a
field left with a problem afterwards shows it at the field only). Older or duplicate replies are
ignored within this state; the application still correlates record/editor sessions.

**A form that is empty after the save** (a new password). The fields that hold what
was saved count as not visited after `Ok`, so they can be emptied in the same update
with no "Required" on them, and the success text stays. Use `set` and `markClean`,
not `revert`, which takes the success text away. A field the user leaves empty after
that shows its problem again.

    Replied ticket result ->
        let
            ( state, cmd ) =
                Form.finish ticket result form model.form

            next =
                case result of
                    Ok _ ->
                        state
                            |> Form.set fields.current ""
                            |> Form.set fields.new ""
                            |> Form.markClean

                    Err _ ->
                        state
        in
        ( { model | form = next }, Cmd.map FormMsg cmd )

**A conflict** (409) is `Err (Submission.Failed (Remote.problem Remote.conflict))`: the
message "This conflicts with the current data", with no Try again, and the draft is
kept. Fetch the latest record, let the user merge
([`Klar.ConflictResolver`](Klar.ConflictResolver.md)) and put the result in. The first
`set`, `setOption`, `setOptions`, `fillRows` or `markClean` after it ends the conflict and
takes the message away; what the user types does not. So do not put anything in the
form before the user has merged. Any other failure stays until the next save.

    -- the merged record: the server's values are the baseline, the merged ones the draft
    Merged latest merged ->
        ( { model
            | form =
                model.form
                    |> Form.set fields.name latest.name
                    |> Form.markClean
                    |> Form.set fields.name merged.name
          }
        , Cmd.none
        )

### `submission`

```elm
submission : State step -> Form.Submission.State
```

The save lifecycle kept inside the form, initially idle. Use
`Submission.status` for button loading and form busy state, and
`Submission.view` with `Form.Layout.onRetry` for its stable status region.
No second status or copy of the problems belongs in the application model.

## Problems and focus

### `problems`

```elm
problems : Locale.Locale -> Form step fields values -> State step -> List (Problem step)
```

Everything that is wrong now, in the order of the declaration: the rules of
every field (whether or not the user has been there), the problems the server
gave that still stand, and the problems given to `outside`. A field has at most
one problem from the form, its own rule first and then the server's. This is the
list `toValues` gives when it fails, and the list for a review page or a count;
`summary` and the field's own message show the part of it that has come to
light.

    Form.problems (Settings.locale model.settings) form model.form
        |> List.map (\p -> p.label ++ ": " ++ p.message)

### `hasProblems`

```elm
hasProblems : Form step fields values -> State step -> Bool
```

`True` when `problems` is not empty. Use it to mark a step or report problems;
the language does not matter for the answer. Keep Save available except while
submitting: a server problem may need another request to be resolved.

### `outside`

```elm
outside : Form step fields values -> List (Problem step) -> State step -> State step
```

Gives the form the problems of something it does not hold itself, such as
the rule builder of a price rule. They count like the form's own: they are in
`problems`, `toValues` fails while they stand, the stepper marks their step, and
`summary` lists them as it lists the form's own: after a try (`submit`,
`advance`, `reveal`, `rejected`) until their step has no problems left, then
not again before the next try. A step whose last problem goes with this call
leaves the summary at once, so a field the user leaves later with a problem
shows it under the field only. Each is a `Problem` you write by hand; its `field` is the DOM id of
the element the summary moves the focus to, and its `step` the step it belongs
to.

The list replaces the one given before, so compute it from your model and call
it at the end of your `update`, for example in the same place that handles the
messages of the rule builder:

    ( { model | form = Form.outside form (ruleProblems model) model.form }, cmd )

### `problem`

```elm
problem : Field c -> String -> Problem step
```

A message from the server tied to a field. Map the backend's own field type
to a handle once, in the application:

    type BackendField
        = Name
        | Country

    type alias BackendProblem =
        { field : BackendField, message : String }

    fromBackend : { f | name : Form.Field String, country : Form.Field String } -> BackendProblem -> Form.Problem step
    fromBackend f p =
        case p.field of
            Name ->
                Form.problem f.name p.message

            Country ->
                Form.problem f.country p.message

The label and the step are filled in from the declaration. A field in a row has
a handle for each row: `Form.rowFields f.contacts state`, then the row at the
position the server named.

### `problemInRow`

```elm
problemInRow :
    Field (Rows rowFields)
    -> Int
    -> (rowFields -> Field c)
    -> String
    -> State step
    -> Maybe (Problem step)
```

A message from the server for a field in a row of a repeating group, at the
position the server counted (from 0, in the list it was sent). The handle of the
row is found for you, so the mapping needs no `List.drop`. `Nothing` when the
group has no row at that position, for example because the user has removed it
since.

    type BackendField
        = ContactEmail Int
        | Name

    type alias BackendProblem =
        { field : BackendField, message : String }

    fromBackend :
        { f | name : Form.Field String, contacts : Form.Field (Form.Rows { row | email : Form.Field String }) }
        -> BackendProblem
        -> Form.State step
        -> Maybe (Form.Problem step)
    fromBackend f p state =
        case p.field of
            ContactEmail position ->
                Form.problemInRow f.contacts position .email p.message state

            Name ->
                Just (Form.problem f.name p.message)

Hand the list to `rejected` (`List.filterMap` drops the `Nothing`s).

When the server already names the field by its key, with the row in a path
(`lines.2.debit`), there is nothing to map: give that key as the problem's
`field` to `rejected` (or in `Submission.Rejected` to `finish`), which finds the
field in that row. A server that counts rows from 1 (`contacts.1.phone` for the
first row) needs no mapping either: declare the group with
`Spec.serverRowsFromOne`. Use `problemInRow` when the server's names are a type
of your own; its position is from 0 in any case.

### `rejected`

```elm
rejected : List (Problem step) -> Form step fields values -> State step -> ( State step, Cmd Msg )
```

Gives the form the problems of a failed save. Each is shown at its field
and in the summary until that field is edited, and counts as a problem
(`problems`, `toValues`) for as long. A problem of a field in a row also goes
when any other field of the same row is edited: the server judged the row as a
whole, so when the person changes a row's kind, the server's word about that
row's value goes with it, and you need no second `rejected` to clear it. Only a
change of a value counts; opening a list or leaving a field does not. A row
inside a row clears only its own inner row. A problem of a field at the form's
own level goes only with an edit of that field (the form cannot know which
other fields the server read). The same holds for the problems `finish` gives.
Every problem of the form shows from now
on, the form moves to the step of the first problem (so that its field and its
summary are the ones on screen), and the focus goes to the summary. This holds
also when the save was made from a review step (the last step, when it has no
fields): a 422 about step 1's email brings the person back to step 1, to the
email with its message under it; you do not need `goToProblem` for it. Back on
the review step, its summary lists every problem of every step, each with a
button that goes there. A problem only of the whole form (below) moves nothing.
A problem the form cannot place
on a field (a row the user has since removed, or a form-level key such as `"_"`
that no field has) is never dropped: the summary lists it for the whole form,
on every step, with its own `label` and `message`. It is a message, not a
problem the user can fix in a field, so it holds nothing back: it is not in
`problems`, does not mark a step, and Next (`advance`, `goTo`) and Save work as
before. It goes with the next save (`advance` on the last step, or `submit`), the
next `rejected`, `markClean` or `revert`.

A problem's `field` is a handle's `domId` (what `problem` and `problemInRow`
give) or the server's key for the field, as `finish` reads it: a
`Spec.serverKey` (by default the label's local key, `Email` is `email`) that
only one field of the form's own level has, or a path into a group of rows,
`group.position.field`, counted from 0 (from 1 for a group declared with
`Spec.serverRowsFromOne`; the order in which they are tried is
under `Spec.serverKey`). So a 422 that says `lines.2.debit` goes to the debit of
the third row, as the rows are now:

    Form.rejected
        [ { field = "lines.2.debit", label = "", message = "Must be positive", step = Nothing } ]
        form
        model.form

The label and the step are taken from the declaration.

The problems are stored whether or not the form is on screen. The `Cmd` focuses
the summary of this form; when the summary is not on screen (the form is on
another page, or not drawn yet) it finds nothing and does nothing, so it is safe
to batch or to drop. Two forms rejected in one reply each focus their own
summary, and the last one wins: keep the `Cmd` of the one the user is looking at.

For the reply to Save use `rejected` (or `finish`); for a question asked while
the user types, `answered`, which moves nothing.

### `reveal`

```elm
reveal : Form step fields values -> State step -> ( State step, Cmd Msg )
```

Shows every problem now, also for fields the user has not been in, and moves
the focus to the summary. Call it when the user presses Save and `toValues`
returned problems (`advance` does it for you in a form with steps). Fields and
rows added later start quiet again.

### `focus`

```elm
focus : Field c -> Cmd Msg
```

Moves the focus to a field, so the application never writes a DOM id. Map
the `Cmd` with your message constructor. Nothing happens when the field is not
on screen.

    Form.focus f.name |> Cmd.map FormMsg

### `domId`

```elm
domId : Field c -> String
```

The DOM id of the element that takes the focus for a field: its control, the
from date of a period, the add button of a group of rows, or the button of a
rule builder that adds a condition to its root. It is for the places that take
DOM ids, such as `Modal.setInitialFocus` and `Drawer.setInitialFocus` (the first
field of a form in a drawer); to move the focus in an update, use `focus`.

    Drawer.setInitialFocus [ Form.domId fields.name ] model.drawer
        |> Drawer.open "edit-customer"

### `goToProblem`

```elm
goToProblem : Form step fields values -> Problem step -> State step -> ( State step, Cmd Msg )
```

Goes to the element a problem is about, for a review list you draw yourself
(the summary does this by itself): the form changes to the step of the problem,
and the focus moves to its element once that step is on screen. The problem is
one of `problems`, or one you gave to `outside`.

## Asking the server while the user types

### `awaiting`

```elm
awaiting : Field c -> State step -> State step
```

Says that the application is asking the server about the value the field
holds now: a user name that must be free, a VAT number that must exist. The
library sends nothing; your request does. The value is the one the form will
save: a text is trimmed (`String.trim`), so "alice " is asked about as "alice"
and a trailing space does not start a new question. While no answer has come,
and the field holds that value, the field's hint is "Checking ..." and the form
is not valid: `submit` and `advance` give no record and the summary lists "Still
being checked. Try again in a moment." for the field. Save is refused rather
than held; the example under `answered` saves when the answer comes. Changing
the value ends the question. It counts only while its field is shown
(`shownWhen`), and a removed row takes its questions with it. Text that is no
value yet (a number that does not parse) is not asked about.

Call it at once in the branch where the value changed, and send the trimmed
value with the request, so that the answer can say which value it was about:

    type Msg
        = FormMsg Form.Msg
        | NameAnswered String (Result Http.Error Bool)

    FormMsg inner ->
        let
            ( state, cmd ) =
                Form.update form inner model.form

            name =
                String.trim (Form.get fields.userName state)
        in
        if name /= String.trim (Form.get fields.userName model.form) && String.length name >= 3 then
            ( { model | form = Form.awaiting fields.userName state }
            , Cmd.batch [ Cmd.map FormMsg cmd, askName name ]
            )

        else
            ( { model | form = state }, Cmd.map FormMsg cmd )

    -- your request: GET /users/available?name=... answering true or false
    askName : String -> Cmd Msg
    askName name =
        Http.get
            { url = Url.Builder.absolute [ "users", "available" ] [ Url.Builder.string "name" name ]
            , expect = Http.expectJson (NameAnswered name) Decode.bool
            }

Every keystroke may ask; the answers about older text are dropped by `answered`,
so no ticket and no debounce are needed. To spare the server, keep calling
`awaiting` at once and send the request after a pause of your own
(`Process.sleep` carrying the name): an answer to a pause the user typed past is
dropped like any other old answer. In an edit form, skip the question when the
name is the one the record already has; the server would call it taken.

### `answered`

```elm
answered : Field c -> c -> Result String () -> State step -> State step
```

Gives the form the answer about one value. When the field no longer holds
that value (the user typed on, `set` replaced it), the answer is kept for that
value and shows only if it comes back; an answer about a value never asked
about and not in the field changes nothing. `Ok ()` leaves the field without a
problem; `Err message` is the field's problem at once and stops `submit`, as a
problem from `rejected` does, but without revealing the other problems or moving
the focus. It is at the field at once and joins the summary once the step has
been tried. It stands until the value changes. Write the message in the user's
language. While typing use `answered`; for the reply to Save, `finish` or
`rejected`.

    NameAnswered name (Ok True) ->
        saveIfWanted { model | form = Form.answered fields.userName name (Ok ()) model.form }

    NameAnswered name (Ok False) ->
        ( { model | form = Form.answered fields.userName name (Err "This user name is taken.") model.form, saveWanted = False }, Cmd.none )

    -- the question could not be asked: that is no refusal, and the save asks the server again
    NameAnswered name (Err _) ->
        saveIfWanted { model | form = Form.answered fields.userName name (Ok ()) model.form }

A failed request is not an answer that the name is taken, so it lets the field
go and leaves the last word to the save, which the server checks again (its
refusal comes back through `finish`). To save when the answer comes instead of
asking the user to press Save again, keep `saveWanted : Bool` in the model: set
it in `Save` when `submit` gave no request, clear it in `FormMsg`, and run `Save`
again when an answer arrives:

    saveIfWanted : Model -> ( Model, Cmd Msg )
    saveIfWanted model =
        if model.saveWanted then
            update Save { model | saveWanted = False }

        else
            ( model, Cmd.none )

## Steps

### `currentStep`

```elm
currentStep : Form step fields values -> State step -> Maybe step
```

The step the form is on, or `Nothing` in a form that was declared without
steps.

    type Step
        = Company
        | Contacts

    case Form.currentStep form model.form of
        Just Company ->
            viewCompany model

        Just Contacts ->
            viewContacts model

        _ ->
            Html.text ""

### `attempted`

```elm
attempted : Form step fields values -> step -> State step -> Bool
```

`True` when the user has tried to leave this step (with `advance`) or the
problems were revealed (`reveal`, `rejected`, a `submit` with problems), until a
successful `finish` or `revert`. Something you draw yourself that
shows problems only after a try, such as the rule builder, asks it.

### `advance`

```elm
advance :
    Form step fields values
    -> State step
    -> { state : State step, cmd : Cmd Msg, submit : Maybe values }
```

What the Next and Save buttons do. On a step before the last it checks that
step: with problems, they are shown, the step is marked as failed in the stepper
and the focus goes to the summary; without, the form moves on and the focus goes
to the first field of the next step. On the last step it checks the whole form:
with problems, they are all shown and the form goes to the review step (or, when
the last step has fields, to the first step with a problem); without,
`submit` is `Just` the record: the whole form is valid.

A stepped form saves as a form without steps does: when `advance` gives `Just`,
hand its `state` to `Form.submit`, send the `request` it gives with its ticket,
and settle the reply with `finish`. The form then keeps the busy status
(`Submission.status (Form.submission state)`, `Submitting` while the request
runs, so a second press sends nothing), and a 422 given to `finish` moves the
form to the step of the first problem with its message at the field. That problem
holds its step until the field is edited; one that no field shown owns (another key,
or `""`) is listed in the summary until the next save and holds nothing back. Keep
no busy flag or second copy of the problems in the model.

    Next ->
        let
            next =
                Form.advance form model.form
        in
        case next.submit of
            Nothing ->
                ( { model | form = next.state }, Cmd.map FormMsg next.cmd )

            Just _ ->
                let
                    attempt =
                        Form.submit locale form next.state
                in
                ( { model | form = attempt.state }
                , Cmd.batch
                    [ Cmd.map FormMsg attempt.cmd
                    , attempt.request
                        |> Maybe.map (\request -> send request.ticket request.values)
                        |> Maybe.withDefault Cmd.none
                    ]
                )

    Saved ticket result ->
        Form.finish ticket result form model.form
            |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

Here `send : Submission.Ticket -> values -> Cmd Msg` is your request, whose
reply comes back as `Saved ticket result` (see [Klar.Form.Submission](Klar.Form.Submission.md)
for building the `Result Submission.Error String`).

### `back`

```elm
back : Form step fields values -> State step -> ( State step, Cmd Msg )
```

The Back button: one step back, without checking anything, and the focus goes
to the first field of that step. On the first step it does nothing.

### `goTo`

```elm
goTo : Form step fields values -> step -> State step -> ( State step, Cmd Msg )
```

Goes to a step, for the "Edit" buttons of a review page. Going back is free.
Going forward checks every step on the way, as the stepper does: it stops at the
first one with problems, shows them and puts the focus on the summary. A date, a time or a tag
that is being typed when your code changes the step is read first, as if the user had left the field.

## Your own control

### `edit`

```elm
edit : Field c -> c -> Msg
```

A message that puts a value in a field as the user's edit, for a control the
form has no binding for and that you draw yourself. It does what the form's own
controls do: the field becomes dirty, a problem the server gave for it goes, and
its problems show as they would for the form's control of that kind (at once for
a choice, after `left` for a text). `set` is for loading a record and does none
of this.

Draw the control with the field's `domId` as its id, so that `focus` and the
lines of the summary find it, and its problem from `problemText`:

    ToggleGroup.multiple
        [ ToggleGroup.label "Delivery days"
        , ToggleGroup.id (Form.domId f.days)
        , ToggleGroup.errorMaybe (Form.problemText v f.days)
        ]
        { selected = Form.get f.days model.form
        , onChange = \days -> FormMsg (Form.edit f.days days)
        }
        [ ToggleGroup.option Mon "Mon"
        , ToggleGroup.option Tue "Tue"
        , ToggleGroup.option Wed "Wed"
        ]

### `left`

```elm
left : Field c -> Msg
```

A message that marks a field as left by the user, so its problems show from
now on, as the form's own text controls do on blur. Send it from your control's
blur event; it changes no value.

    TextInput.onBlur (FormMsg (Form.left f.code))

### `problemText`

```elm
problemText : View msg -> Field c -> Maybe String
```

The problem shown at a field in this view, or `Nothing`: the same text the
form's own control and the summary show, and `Nothing` while the problem is not
shown yet (the field was not left and the form not submitted). Give it to your
control's `errorMaybe`.

## Drawing the form

### `bind`

```elm
bind : Locale.Locale -> (Msg -> msg) -> Form step fields values -> State step -> View msg
```

Binds the form, the state, the language and the message wrapper for one
view. The result carries everything the controls need, so each control is one
call.

### `textInput`

```elm
textInput : View msg -> Field String -> List (TextInput.Attribute msg) -> Html msg
```

A text input for a `text` field. The id, label, hint, required mark, value,
error and messages are set by the form and win over the application's
attributes; the others (a placeholder, `TextInput.url`, a suffix) are the
application's.

`TextInput.label` therefore does nothing here: the label shown is always the one the
field was declared with. To translate it, give the
declaration `Spec.label (\locale -> Locale.pick locale { en = "Name (English)", nb = "Navn (engelsk)" })`
(see "Labels in each language" in the module doc).

### `textArea`

```elm
textArea : View msg -> Field String -> List (TextArea.Attribute msg) -> Html msg
```

A multi-line text area for a `text` field: the same field as `textInput`,
drawn for a long note. Give the number of rows and the maximum length as
attributes (`TextArea.rows`, `TextArea.maxLength`).

### `markdownEditor`

```elm
markdownEditor : View msg -> Field String -> List (MarkdownEditor.Attribute msg) -> Html msg
```

A [Klar.MarkdownEditor](Klar.MarkdownEditor.md) for a `text` field: the body of an
article, a description with headings and lists. The form keeps the editor's state
(its undo history, the preview tab), so there is no second state to keep in step:
the value, the dirty test, the required rule, server problems, `revert` and the
lock while saving are the field's, as for `textArea`. The id, label, hint, required
mark, error, language and blur are set by the form; the others (`MarkdownEditor.rows`,
`maxLength`, `sideBySide`, `preview`) are the application's.

    Form.markdownEditor view fields.body [ MarkdownEditor.rows 12, MarkdownEditor.maxLength 20000 ]

### `passwordInput`

```elm
passwordInput : View msg -> Field String -> List (PasswordInput.Attribute msg) -> Html msg
```

A [Klar.PasswordInput](Klar.PasswordInput.md) for a `Spec.password` field: a
password an administrator gives a new account, or a user's new password. The
value is never trimmed (see `Spec.password`); `Spec.required`, `Spec.rules`
(`Validate.minLength 12`), `Spec.checkFields` ("the two passwords match"), server
problems, `revert` and the lock while saving work as for `textInput`. Given a
field of another kind it draws an error naming the field.

The input is `type="password"`, with a show/hide button whose name says what it
does ("Show password", "Hide password", in the language of `Form.bind`) and a
Caps Lock warning. The form keeps whether the password is shown, and `submit`
(and the save of `advance`) hides it again when the values go out, so it is not
left on screen.

**New or current.** The field is `autocomplete="new-password"` by default, so a
password manager offers to generate and save one; that is what a form that
creates or changes an account wants. A form that asks for the password the user
already has (to confirm a change of e-mail address) passes
`PasswordInput.currentPassword`, which wins. The application's other attributes
(`PasswordInput.strengthMeter`, `placeholder`, `size`) are its own; the id,
label, hint, required mark, error, language and blur are set by the form.

**The value is never shown as text.** The form puts no value into text it draws:
the summary, the field's error, `problems`, `problemText` and the status line
carry the label and the rule's message ("Password: Must be at least 12
characters"), never what was typed, and the built-in rules of
[Klar.Validate](Klar.Validate.md) never quote the value. Only `get` and `toValues`
give it, to the application. So a review step or a list of changes you draw
yourself must mask it (show "Set" or dots), and a `Validate.customWith` message
must not quote it.

    type alias Fields =
        { email : Form.Field String
        , password : Form.Field String
        }

    type alias Values =
        { email : String
        , password : String
        }

    form : Form.Form () Fields Values
    form =
        Spec.define "account" Fields Values
            |> Spec.with (Spec.text "E-mail" |> Spec.required |> Spec.rules [ Validate.email ])
            |> Spec.with (Spec.password "Password" |> Spec.required |> Spec.rules [ Validate.minLength 12 ])
            |> Spec.build

    -- view
    Form.passwordInput v fields.password [ PasswordInput.strengthMeter ]

### `numberInput`

```elm
numberInput : View msg -> Field (Maybe Float) -> List (NumberInput.Attribute msg) -> Html msg
```

A number input for a `number` field. The limits of `range` and the decimals
of `whole` are applied for you. Your attributes come first, so a limit declared
with `range` wins over `NumberInput.min` and `NumberInput.max`. For a limit on one
side, which `range` cannot express, `NumberInput.min 0` here makes the stepper stop
at the limit and shows the control's built-in error; the form's own validation still
needs `Spec.rule` (it is what blocks the save).

### `select`

```elm
select :
    View msg
    -> Field (Maybe id)
    -> Remote.Remote (List (Select.Option id))
    -> List (Select.Attribute String msg)
    -> Html msg
```

A select for a `choice` field. The options are an argument, not an
attribute, so a select without options cannot be drawn.

**A new record from the list** ("Create “Newco AS”", which opens a dialog). Draw the
field with `Select.creatable (\_ -> "new")` and let its `Ids` read the key `"new"` as a
value of your own. The typed text is there in the same update as the choice, as
the label of `chosenOption`. Do not read it from `query`, which is `""` as soon as the
list closes and with `Select.serverSearch` follows the typing 300 ms late. Empty the
field in the same update, so a cancelled dialog leaves no half-made choice and the
next Create is a change again; put the record in with `setOption` when it is saved.

    FormMsg inner ->
        let
            ( state, cmd ) =
                Form.update form inner model.form
        in
        case ( Form.get fields.customer state == Just newCustomer, Form.chosenOption fields.customer state ) of
            ( True, Just typed ) ->
                ( { model
                    | form = Form.set fields.customer Nothing state
                    , newCustomerName = Just (Select.optionLabel typed)
                  }
                , Cmd.map FormMsg cmd
                )

            _ ->
                ( { model | form = state }, Cmd.map FormMsg cmd )

    CustomerCreated customer ->
        ( { model
            | form = Form.setOption fields.customer (Select.option customer.id customer.name) model.form
            , newCustomerName = Nothing
          }
        , Cmd.none
        )

### `multiSelect`

```elm
multiSelect :
    View msg
    -> Field (List id)
    -> Remote.Remote (List (Select.Option id))
    -> List (MultiSelect.Attribute String msg)
    -> Html msg
```

A multi select for a `choices` field. The attributes are `MultiSelect.Attribute String msg`
whatever your id type is (see "Kinds and controls").

### `autocomplete`

```elm
autocomplete :
    View msg
    -> Field (Maybe id)
    -> Remote.Remote (List (Select.Option id))
    -> List (Autocomplete.Attribute String msg)
    -> Html msg
```

A type-ahead field for a `choice` field: the user types and picks one of the
suggestions, which are the same `Select.Option` values `select` takes. Use it
where people know what they look for and type it (a customer, a product); use
`select` when they browse the list. The value is the picked suggestion. Text
that is no suggestion stays in the field and is no value: once the list closes
or the user leaves the field it says "Choose one of the suggestions", and the form will not save it.
A text that is exactly a suggestion's label (ignoring case and diacritics) is
that suggestion once the list closes. A value whose label is in neither the
options nor a `setOption` shows "Unknown value".

    Form.autocomplete v fields.customer (Remote.Loaded customerOptions) []

For thousands of records it is the same wiring as a `select` that searches the
server: add `Autocomplete.serverSearch`, fetch when `query` changes, and load a
saved value with `setOption` so its label shows before the first search.

**Free text with suggestions** (an event location, a city: any text is a value
and the suggestions only help) is not this control, whose value is a picked
suggestion. Declare the field as `Spec.text` and draw
[Klar.Autocomplete](Klar.Autocomplete.md) yourself, as under "Your own control":
its `State` in your model, made with the field's `domId`; each change of its
text goes to the form with `edit`; leaving it for another element sends `left`
(a bare `focusout` is also fired when the page is replaced, and the next page
cannot read the message); its message comes from `problemText`. The form then
checks, saves and reverts it as any text field.

    -- init: Autocomplete.init (Form.domId fields.location)
    --       |> Autocomplete.setText (Form.get fields.location model.form)
    LocationMsg inner ->
        let
            ( location, cmd ) =
                Autocomplete.update inner model.location

            ( formState, formCmd ) =
                if Autocomplete.text location == Autocomplete.text model.location then
                    ( model.form, Cmd.none )

                else
                    Form.update form (Form.edit fields.location (Autocomplete.text location)) model.form
        in
        ( { model | location = location, form = formState }
        , Cmd.batch [ Cmd.map LocationMsg cmd, Cmd.map FormMsg formCmd ]
        )

    -- view
    Html.div
        [ Html.Events.on "focusout"
            (Decode.at [ "relatedTarget", "id" ] Decode.string
                |> Decode.map (\_ -> FormMsg (Form.left fields.location))
            )
        ]
        [ Autocomplete.view LocationMsg
            [ Autocomplete.label "Location"
            , Autocomplete.options places
            , Autocomplete.errorMaybe (Form.problemText v fields.location)
            ]
            model.location
        ]

### `treeSelect`

```elm
treeSelect :
    View msg
    -> Field (Maybe id)
    -> Remote.Remote (List (Picking.Node id))
    -> List (TreeSelect.Attribute String msg)
    -> Html msg
```

A tree select for a `choice` field: the user picks one node of a hierarchy
(a warehouse in a region, a category). The nodes are
[`Klar.Picking`](Klar.Picking.md) nodes with your own ids, the same ids as the
field's; build them whole with `Picking.branch` and `Picking.leaf`. The form
cannot ask you to load a lazy node, so a `Picking.lazy` node whose children are
`NotAsked` is drawn as a leaf.

    Form.treeSelect v fields.warehouse (Remote.Loaded sites) [ TreeSelect.clearable ]

### `multiTreeSelect`

```elm
multiTreeSelect :
    View msg
    -> Field (List id)
    -> Remote.Remote (List (Picking.Node id))
    -> List (TreeSelect.Attribute String msg)
    -> Html msg
```

A tree select with check boxes for a `choices` field. A checked branch is one
id in the value (checking "Europe" gives `[ europe ]`), as in
[`Klar.TreeSelect`](Klar.TreeSelect.md); the nodes are given as for `treeSelect`.
So `Spec.atLeast` and `Spec.atMost` count a checked branch as one, however many
nodes it holds.

    Form.multiTreeSelect v fields.regions (Remote.Loaded regions) []

### `transfer`

```elm
transfer :
    View msg
    -> Field (List id)
    -> Remote.Remote (List (Select.Option id))
    -> List (Transfer.Attribute String msg)
    -> Html msg
```

Two lists, "Available" and "Chosen", for a `choices` field where the user
assigns many items at once (products to a promotion). The items are the same
`Select.Option` values `multiSelect` takes; the titles of the lists and the order
are the application's attributes (`Transfer.titles`, `Transfer.order`). The focus
of `focus` and of the summary goes to the filter box of "Available".

    Form.transfer v fields.products (Remote.Loaded productOptions) []

### `radio`

```elm
radio :
    View msg
    -> Field (Maybe id)
    -> List (Select.Option id)
    -> List (Radio.Attribute String msg)
    -> Html msg
```

Radio buttons for a `choice` field, for two to five options that people
should see all at once. The options are the same `Select.Option` values that
`select` takes (`Select.option`, `Select.withDescription`, `Select.disabledOption`),
so a choice moves between the two controls without a change to its options. The
label of the field is the legend of the group; `Radio.horizontal` lays the
options out in a row.

    Form.radio v
        fields.customerKind
        [ Select.option Company "Company"
        , Select.option Person "Private person"
        ]
        [ Radio.horizontal ]

### `segmented`

```elm
segmented :
    View msg
    -> Field (Maybe id)
    -> List (Select.Option id)
    -> List (SegmentedControl.Attribute String msg)
    -> Html msg
```

A segmented control for a `choice` field: two to five short options in a
joined row, such as "Normal / Urgent". The options are the same `Select.Option`
values `select` and `radio` take (an option's description is not shown). Nothing
is chosen until the user picks a segment, so a required choice shows "Required"
on submit; `Form.set` gives it a starting value.

    Form.segmented v
        fields.priority
        [ Select.option Normal "Normal"
        , Select.option Urgent "Urgent"
        ]
        []

### `slider`

```elm
slider : View msg -> Field (Maybe Float) -> List (Slider.Attribute msg) -> Html msg
```

A slider for a `number` field, for a value in a known range that is dragged
rather than typed (a discount, a priority from 1 to 5). The limits of
`Spec.range` are the slider's ends and `Spec.whole` makes its step 1;
without a range give `Slider.min` and `Slider.max` yourself. A moved slider is a
whole answer, so its problems show at once. An empty field draws the thumb at
the lowest end and stays empty (and "Required" when it is required) until the
user moves it: give it a value with `Form.set` when there is a sensible one.

    Form.slider v fields.discount [ Slider.unit "%" ]

### `switch`

```elm
switch : View msg -> Field Bool -> List (Switch.Attribute msg) -> Html msg
```

A switch for a `toggle` field. The hint of the declaration is its
description.

### `checkbox`

```elm
checkbox : View msg -> Field Bool -> List (Checkbox.Attribute msg) -> Html msg
```

A checkbox for a `toggle` field, for a yes or no that is saved with the form
("I accept the terms of delivery"). The label, the hint, the problem and the
value are the form's. `Spec.rule identity` makes ticking it a must. A checkbox
has no `*` mark (`Klar.Checkbox` draws none), so `Spec.requiredWhen` on one only
adds the problem "Required" while the box is not ticked: say in the label or the
hint that it must be ticked.

    Form.checkbox v fields.acceptsTerms []

### `datePicker`

```elm
datePicker : View msg -> Field (Maybe Date.Date) -> List (DatePicker.Attribute msg) -> Html msg
```

A date picker for a `date` field. The limits of `Spec.minDate` and
`Spec.maxDate` are given to the calendar for you. The `settings` of the
application (`DatePicker.settings`: the marker, the "Today" button and short forms
such as `+3`) and a limit that depends on today are the application's attributes.

    Form.datePicker v fields.deliveryDate [ DatePicker.settings model.settings ]

### `timePicker`

```elm
timePicker :
    View msg
    -> Field (Maybe TimePicker.Time)
    -> List (TimePicker.Attribute msg)
    -> Html msg
```

A time field for a `time` field: typed (`14:30`) or picked from a list. The
earliest and latest time and the step of the list are the application's
attributes (`TimePicker.min`, `TimePicker.max`, `TimePicker.step`); a time
outside them, or text that is no time, is the field's problem.

    Form.timePicker v fields.pickupTime [ TimePicker.step 15 ]

### `dateTimePicker`

```elm
dateTimePicker :
    View msg
    -> Field (Maybe DateTimePicker.DateTime)
    -> List (DateTimePicker.Attribute msg)
    -> Html msg
```

A date and time field for a `dateTime` field: a date and a time of day side
by side, one value. Its limits and the `settings` of the application are its own
attributes (`DateTimePicker.settings`, `DateTimePicker.min`, `DateTimePicker.minTime`).
The focus of `Form.focus` and of the summary goes to the date.

    Form.dateTimePicker v fields.deliverAt [ DateTimePicker.settings model.settings ]

### `dateRangePicker`

```elm
dateRangePicker :
    View msg
    -> Field (Maybe ( Date.Date, Date.Date ))
    -> List (DateRangePicker.Attribute msg)
    -> Html msg
```

A date range picker for a `dateRange` field. The earliest and latest day,
the longest period and the presets are the application's attributes
(`DateRangePicker.min`, `DateRangePicker.maxRangeDays`, `DateRangePicker.settings`);
a period the picker refuses is a problem of the form until it is fixed.

### `recurrencePicker`

```elm
recurrencePicker :
    View msg
    -> Field (Maybe Recurrence.Rule)
    -> Date.Date
    -> List (RecurrencePicker.Attribute msg)
    -> Html msg
```

A [`Klar.RecurrencePicker`](Klar.RecurrencePicker.md) for a `recurrence` field:
the frequency, the interval, the weekdays, the day of the month and the end, with
the sentence that says what the rule means and its next dates. The `Date` is the
start of the series (the first delivery, the date of the event), which the
choices of a monthly or yearly rule follow; it is often the value of another
field of the same form. The picker's state (the half-typed interval, the ticked
days) is kept in the form, its value is the field's value, and its problems are
the form's: `Form.rejected`, `Spec.required` and the summary put them on the
field, and `Form.focus` goes to the choice of frequency. The `settings` of the
application (today, the first day of the week) are the application's attribute
(`RecurrencePicker.settings model.settings`).

    Form.recurrencePicker v
        fields.repeat
        (Form.get fields.firstDelivery model.form |> Maybe.withDefault today)
        [ RecurrencePicker.settings model.settings ]

**The start date.** A change the user makes in the field (a frequency, a day,
a number) builds the rule on the date given here; a focus or a blur does not.
When the date changes elsewhere, the rule in the field stays as it is (nothing
changes behind the user's back) and follows the new date at the user's next
change. A rule from `Form.set` has all its days in it, so it means the same
whatever the date. The sentence and the next dates count from the date given
here whenever the rule is the same on it; while a rule built on an earlier
date would change on the new one (a weekday or a day of the month that followed
the start), they count from the date it was built on, so the field never shows
another rule than the form holds.

**An end before the start** is not checked by the form, which does not know
where the series starts: the picker counts from the end date then, and the
application says so with `Spec.checkFields` (see `Spec.recurrence`).

A choice of frequency, or a finished rule, is a whole answer, so the field's
problems show from then on. Before that (a loaded rule whose interval the user
empties), the picker says what is missing under itself once the user has left
that part; after `reveal`, `rejected` or `advance` the field shows it in any case.

### `moneyInput`

```elm
moneyInput : View msg -> Field (Maybe Money.Money) -> List (MoneyInput.Attribute msg) -> Html msg
```

An amount field for a `money` field, in the currency of the declaration.
The limits of `Spec.minMoney` and `Spec.maxMoney` (and with them whether a
negative amount is allowed) are given to the field for you, so the field and
the form say the same.

    Form.moneyInput v fields.creditLimit [ MoneyInput.alignRight ]

### `maskedInput`

```elm
maskedInput : View msg -> Field (Maybe String) -> List (MaskedInput.Attribute msg) -> Html msg
```

A masked field for a `masked` field: the identifier is written in its groups
as it is typed (`974 760 673`), and its check digit is checked. The field says
what is wrong ("Too short: 7 of 9 digits") once the user leaves it.

    Form.maskedInput v fields.organisationNumber []

### `quantityInput`

```elm
quantityInput :
    View msg
    -> Field (Maybe { amount : Float, unit : id })
    -> List (QuantityInput.Unit id)
    -> List (QuantityInput.Attribute msg)
    -> Html msg
```

A number and a unit for a `quantity` field. Give it the units to choose
from, made with `QuantityInput.unit` with the same id type as the declaration's
`Ids`. The list must offer every unit the `Ids` read: the declaration cannot see
it, so a value with a unit that is not in the list (loaded with `Form.set`) is
still valid for the form and its select shows "Unavailable unit" until the user
picks another. The number is shown and read in the language given to `bind`,
and what the user typed is kept as it was typed, also when the language changes;
a value put in with `Form.set` is shown with the language's decimal separator.
The field shows the form's problem (the same words as the summary), once the
number or the unit has been left. The focus of `Form.focus` goes to the number;
the summary leads to the unit select for "Choose a unit" and "The selected unit
is unavailable".

    Form.quantityInput v fields.weight [ QuantityInput.unit Kilograms "Kilograms" "kg", QuantityInput.unit Tonnes "Tonnes" "t" ] []

### `tagInput`

```elm
tagInput : View msg -> Field (List String) -> List (TagInput.Attribute msg) -> Html msg
```

A tag field for a `tags` field. The label, hint, required mark, error and
messages are set by the form; the delimiters, the limit, the placeholder and
a rule for a single tag are the application's attributes.

### `fileDrop`

```elm
fileDrop : View msg -> Field (List FileDrop.FileInfo) -> List (FileDrop.Attribute msg) -> Html msg
```

A drop zone for a `files` field. The type and size limits and the number of
files are the application's attributes (`FileDrop.accept`, `FileDrop.maxSize`,
`FileDrop.maxFiles`); `one` does not limit the zone by itself.

### `ruleBuilder`

```elm
ruleBuilder :
    View msg
    -> Field Rule.Rule
    -> List (Rule.Field ())
    -> List (RuleBuilder.Attribute () msg)
    -> Html msg
```

A rule builder for a `conditions` field. The label, hint, required mark,
language and DOM ids are set by the form; the fields (what a rule can talk about,
now with the options the user chooses among) are an argument, so a rule builder
without fields cannot be drawn. The other settings (`RuleBuilder.maxDepth`,
`RuleBuilder.json`) are the application's attributes.

    Form.ruleBuilder v row.conditions (priceFields options) []

Issues of the rule show on the node that has them once the step has been tried
(`advance`, `reveal`, `rejected`); a problem with the rule as a whole (a required
rule without conditions) shows under the builder. The summary leads to the
control that needs attention.

### `addRow`

```elm
addRow : View msg -> Field (Rows rowFields) -> List (Button.Attribute msg) -> String -> Html msg
```

The button that adds a row to a group, with the group's problem under it
("Add at least 1") when that is showing. The new row is added at the end and its
first field gets the focus. Its fields start empty, or with the value declared
with [`Spec.initial`](Klar.Form.Spec.md#initial) in the row's form (a minimum mark
of 4, a quantity of 1), so a field the user need not change is not "Required" on
the first save. The button's DOM id is always the group's, `Form.domId f.contacts`:
it is where the summary, `focus` and the focus after removing the last row lead,
so the form sets it last and a `Button.id` among the attributes is ignored (as
are `Button.onClick` and `Button.disabled`, which the form also sets). To point
at the button from elsewhere (`Modal.setInitialFocus`, a link of your own), use
`Form.domId` on the group. At the limit of
`Spec.atMost` the button is unavailable (it keeps its place and focus).

It also carries the group's status line, out of sight: after each change a
screen reader hears what happened ("Contact 3 added. Rows: 3."), so draw
`addRow` for every group that changes, also when it is unavailable.

    Form.addRow v f.contacts [] "Add contact"

### `removeRow`

```elm
removeRow : View msg -> Field (Rows rowFields) -> Int -> List (Button.Attribute msg) -> Html msg
```

The button that removes the row at this position (counted from 0, as in
`List.indexedMap` over `rowFields`): an icon button named "Remove contact 2"
from the group's `item`. The focus goes to the next row's first field, or the
previous one, or the add button when no row is left.

### `moveRowUp`

```elm
moveRowUp : View msg -> Field (Rows rowFields) -> Int -> List (Button.Attribute msg) -> Html msg
```

The button that moves the row at this position (counted from 0) one place up:
an icon button named "Move contact 2 up". The row keeps its values and problems,
the form is dirty, and the focus stays on the button, now at the row's new place.
On the first row it is unavailable but keeps its place.

    List.indexedMap
        (\position row ->
            Html.div []
                [ Form.textInput v row.name []
                , Form.moveRowUp v f.contacts position []
                , Form.moveRowDown v f.contacts position []
                , Form.removeRow v f.contacts position []
                ]
        )
        (Form.rowFields f.contacts model.form)

### `moveRowDown`

```elm
moveRowDown : View msg -> Field (Rows rowFields) -> Int -> List (Button.Attribute msg) -> Html msg
```

The button that moves the row at this position one place down, as
`moveRowUp`; unavailable on the last row.

### `stepper`

```elm
stepper : View msg -> List (Stepper.Attribute msg) -> Html msg
```

The steps of the form as a stepper, with the step the form is on and a red
mark on every step that has problems showing. A click on a step goes there; going
forward checks the steps on the way and stops at the first one with problems.
Nothing is drawn for a form without steps. The attributes are the stepper's own
(`Stepper.ariaLabel`, `Stepper.small`).

### `stepBody`

```elm
stepBody : View msg -> List (Html msg) -> Html msg
```

The fields of the current step, drawn by the application, in one element. Use it
for the part of the form that changes with `currentStep`: Elm then makes new inputs for
the next step instead of reusing the focused input of the old one for the field at
the same place, which `advance` would blur (and show "Required" on a field nobody has
touched). Fields that stay on every step go outside it. The children stand below each
other with the same space between them as the children of `FormLayout.view`, so they
need no `Layout.stack`.

    FormLayout.view attributes
        [ Form.summary v
        , Form.stepBody v
            (case Form.currentStep form model.order of
                Just Customer ->
                    [ Form.textInput v f.name [], Form.textInput v f.email [] ]

                _ ->
                    [ Form.textInput v f.address [] ]
            )
        , FormLayout.actions [ ... ]
        ]

### `summary`

```elm
summary : View msg -> Html msg
```

The list of problems that are showing, with the labels of the declaration,
as `FormLayout.errorSummary`: the form's own and those given to `outside`. It
lists the problems of a step only after a try (`submit`, `advance`, `reveal`,
`rejected`, a refused `finish`), until the step has no problems left; then it
waits for the next try again, and a successful `finish` and `revert` start over. In between, a field the user leaves with a problem shows it
under the field only, so leaving a field never inserts the summary above the
fields and moves what the user is about to click. While the summary is showing,
a problem the user makes on a field of that step joins it. Each line
moves the focus to its element, on another step if need be. On a step it lists
the problems of that step; on the review step (a step with no fields) it lists
every problem of every step, shown or not, with the step in brackets. Nothing
is drawn while there is nothing to list, except on a step with no fields of the
form (a review step, or a step whose fields you draw yourself): there an empty
region named by the step is drawn, because the focus lands there when the form
moves to the step. Put `summary` at the top of every step.
