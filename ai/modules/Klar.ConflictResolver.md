# Klar.ConflictResolver

A three-way field merge that makes concurrent edits explicit and requires a decision for every conflicting value before the result can be applied.

Import: `import Klar.ConflictResolver as ConflictResolver` | Group: Text and change

Types: `Msg`, `Field`, `State`, `Attribute`

## Signatures

```elm
-- Repeating rows
view :
    (Msg -> msg)
    -> List (Attribute id msg)
    -> { label : String, ids : Ids.Ids id, fields : Remote.Remote (List (Field id)) }
    -> State
    -> Html msg

-- Fields
type Field id  -- opaque: no constructors are exposed
field :
    id
    -> String
    -> { base : Maybe String, yours : Maybe String, theirs : Maybe String }
    -> Field id
fieldWith :
    (value -> String)
    -> id
    -> String
    -> { base : Maybe value, yours : Maybe value, theirs : Maybe value }
    -> Field id

-- State
type State  -- opaque: no constructors are exposed
type Msg  -- opaque: no constructors are exposed
init : String -> State
update : Msg -> State -> ( State, Cmd Msg )
resolved : Ids.Ids id -> List (Field id) -> State -> Result (List id) (List ( id, Maybe String ))
resolvedValue :
    Ids.Ids id
    -> (value -> String)
    -> id
    -> { base : Maybe value, yours : Maybe value, theirs : Maybe value }
    -> State
    -> Maybe (Maybe value)
reset : State -> State

-- Attributes
type Attribute id msg  -- opaque: no constructors are exposed
onApply : (List ( id, Maybe String ) -> msg) -> Attribute id msg
saving : Bool -> Attribute id msg
onRetry : msg -> Attribute id msg
showUnchangedFields : Attribute id msg
settings : Settings.Settings -> Attribute id msg
```

## Documentation

A three-way field merge that makes concurrent edits explicit and requires
a decision for every conflicting value before the result can be applied.

Use when: saving a record failed because someone else edited the same version.
Do not use when: a person only needs to inspect changes; use `Klar.Diff` or `Klar.Compare`.
Quick path: `field` (or `fieldWith`), `init`, `update`, `view`, `resolved`

    import Klar.ConflictResolver as ConflictResolver
    import Klar.Locale exposing (Locale)
    import Klar.Money as Money exposing (Money)

    -- model: { conflict : ConflictResolver.State } -- ConflictResolver.init "order-conflict"
    -- update:
    ConflictMsg inner ->
        let
            ( conflict, cmd ) =
                ConflictResolver.update inner model.conflict
        in
        ( { model | conflict = conflict }, Cmd.map ConflictMsg cmd )

    -- view:
    ConflictResolver.view ConflictMsg [ ConflictResolver.onApply ApplyMergedFields ]
        { label = "Resolve order changes", ids = fieldIds, fields = model.conflictingFields }
        model.conflict

`field` receives the common base, your edit and their latest edit. Equal edits
agree automatically. If only one side changed from the base, that change is kept.
When both changed differently, neither wins until the person chooses. Values are
compared exactly, including spaces; `Nothing` and `Just ""` are distinct.

`field` compares text (`Maybe String`). A field of any other type (a `Select`
choice, a time, a `Money`, a switch's `Bool`, a number, a `Date`) is built with
`fieldWith`, which compares the values with `==` and shows them through your own
function. Its value is read back with `resolvedValue` from the same versions, so
nothing is parsed from text. For a `fieldWith` field the `Maybe String` that
`resolved` and `onApply` give is only the shown text: never parse it. Build each
field's versions in one function of the model, used both for the field list and
when reading back, and read every typed field on apply:

    priceVersions : Model -> { base : Maybe Money, yours : Maybe Money, theirs : Maybe Money }
    priceVersions page =
        { base = page.loaded.price, yours = Form.get formFields.price page.form, theirs = page.latest.price }

    cooledVersions : Model -> { base : Maybe Bool, yours : Maybe Bool, theirs : Maybe Bool }
    cooledVersions page =
        { base = Just page.loaded.cooled, yours = Just (Form.get formFields.cooled page.form), theirs = Just page.latest.cooled }

    conflictFields : Locale -> Model -> List (ConflictResolver.Field OrderField)
    conflictFields locale page =
        [ ConflictResolver.field Note "Dispatch note" (noteVersions page)
        , ConflictResolver.fieldWith (Money.toString locale) Price "Price" (priceVersions page)
        , ConflictResolver.fieldWith yesNo Cooled "Cooled" (cooledVersions page)
        ]

    -- update, after the apply click (the payload's text is not used). The merge starts from
    -- their record: `loadInto` puts a record into every field of the form and ends in
    -- `Form.markClean`, so only what differs from the server counts as unsaved
    ApplyMergedFields _ ->
        let
            locale =
                Settings.locale model.settings

            take toText id versions set form =
                case ConflictResolver.resolvedValue fieldIds toText id versions model.conflict of
                    Just winner ->
                        -- Just (Just value), or Just Nothing: the winning version is absent
                        set winner form

                    Nothing ->
                        -- unresolved, or the versions changed since the choice
                        form
        in
        ( { model
            | loaded = model.latest -- the next save sends their version
            , conflict = ConflictResolver.reset model.conflict
            , form =
                loadInto model.form model.latest
                    |> take identity Note (noteVersions model) (Maybe.withDefault "" >> Form.set formFields.note)
                    |> take (Money.toString locale) Price (priceVersions model) (Form.set formFields.price)
                    -- absent (Nothing) cannot happen here: every version is Just
                    |> take yesNo Cooled (cooledVersions model) (Maybe.withDefault False >> Form.set formFields.cooled)
          }
          -- the resolver goes away with the button that was pressed
        , Cmd.map FormMsg (Form.focus formFields.note)
        )

For a whole edit form with a 409, see recipe 2 in `website/RECIPES.md` (the 409
path alone, without the full form, is recipe 14).

Decisions remember all three versions they were made against. If refreshed data
changes any version, the decision no longer resolves that field. Reset the state
when beginning a different record, even when it has the same field ids. Applying
is disabled during refresh, with stale data, while saving, and until every field
is resolved. The application saves the result with its server revision token;
the component performs no writes. A failed save belongs beside this component
as an `Alert` or a form error. Unique field ids are required.

Only the fields that differ are shown: a field whose base, yours and theirs are
all equal is left out of the view. Hidden fields are not counted among the fields
shown; the status says how many were left out, and says when no field differs.
Hidden fields still belong to the merge: `resolved` and `onApply` return every
field in input order, the unchanged ones with their common value. Hidden fields
hold no controls. A field that becomes unchanged on a refresh leaves the view; the
root (the `init` id) is the focus target to return to. `showUnchangedFields` lists
every field.

### Repeating rows

A `Field` is one exact value; the resolver does not merge lists of rows
(contacts, order lines, addresses). It never matches, reorders or merges rows
itself. Two sound ways to resolve them with this API:

  - **The group as one field.** Give the rows one field whose value is a stable,
    canonical summary (the same rows give the same text, for example one line per
    row in a fixed order). On apply, compare the resolved summary with each side's
    summary and take that side's rows (yours: the draft's rows, theirs: the latest
    rows); never parse the summary.
    Use this when rows have no stable ids or their order matters.
  - **One field per row**, when rows have stable ids: an id such as
    `"contact-" ++ rowId`, the row's summary as the value and `Nothing` where the
    row does not exist in that version. When one side adds or removes a row, the
    addition or the removal is kept automatically; only rows both sides changed
    need a choice. The
    application rebuilds the list from the resolved values in its own order.

**A `Klar.Form` with rows after a 409.** Use one `fieldWith` per stored row, its
value the row's own record (compared with `==`, so nothing is parsed back) and
its id built from the row's stored id (not its position, which differs between
the versions). The stored id is a field of the row the view does not draw (see
`Spec.rows` in `Klar.Form.Spec`); rows the draft added have no id yet and are
kept as they are. The other fields of the form are `field` or `fieldWith` as
above. The draft is read with `Form.get`, so a draft with problems still compares.
Here a `Site` is `{ id : Maybe String, street : String, postalCode : String }`, and
`model.loaded.sites` and `model.latest.sites` are the stored rows (all with an id):

    draftSites : Model -> List Site
    draftSites model =
        Form.rowFields fields.addresses model.form
            |> List.map
                (\row ->
                    { id = storedId (Form.get row.id model.form)
                    , street = Form.get row.street model.form
                    , postalCode = Form.get row.postalCode model.form
                    }
                )

    storedId : String -> Maybe String
    storedId text =
        if text == "" then
            Nothing

        else
            Just text

    storedIds : Model -> List String
    storedIds model =
        (model.latest.sites ++ draftSites model ++ model.loaded.sites)
            |> List.filterMap .id
            |> List.foldl
                (\id seen ->
                    if List.member id seen then
                        seen

                    else
                        seen ++ [ id ]
                )
                []

    siteVersions : Model -> String -> { base : Maybe Site, yours : Maybe Site, theirs : Maybe Site }
    siteVersions model id =
        let
            find =
                List.filter (\s -> s.id == Just id) >> List.head
        in
        { base = find model.loaded.sites, yours = find (draftSites model), theirs = find model.latest.sites }

    siteText : Site -> String
    siteText s =
        s.street ++ ", " ++ s.postalCode

    siteFields : Model -> List (ConflictResolver.Field String)
    siteFields model =
        storedIds model
            |> List.map (\id -> ConflictResolver.fieldWith siteText ("addresses." ++ id) "Address" (siteVersions model id))

    -- on apply, from `loadInto model.form model.latest` too (ids = Ids.string; apply is enabled only when every row is resolved):
    -- the winning row, or none where the winning side removed it
    mergedSites : Model -> List Site
    mergedSites model =
        List.filterMap
            (\id ->
                ConflictResolver.resolvedValue Ids.string siteText ("addresses." ++ id) (siteVersions model id) model.conflict
                    |> Maybe.withDefault Nothing
            )
            (storedIds model)
            ++ List.filter (\s -> s.id == Nothing) (draftSites model)

    -- then: Form.fillRows fields.addresses fillSite (mergedSites model) model.form

A change to one part of a row is still the whole row here (both sides edited the
same address: one choice). For a choice per part, give each part its own
`fieldWith` (`"addresses." ++ id ++ ".street"`) and rebuild the row from the
parts, deciding yourself what a row removed on one side and edited on the other
becomes. Anything finer (reordering) is resolved in the application before the
remaining fields reach the resolver.

### `view`

```elm
view :
    (Msg -> msg)
    -> List (Attribute id msg)
    -> { label : String, ids : Ids.Ids id, fields : Remote.Remote (List (Field id)) }
    -> State
    -> Html msg
```

The three versions and per-field choices, for the fields that differ (all
fields with `showUnchangedFields`). Radio groups are named by the
resolver id and field id; two resolvers on a page must have distinct `init` ids.

`label` is the accessible name of the region and is not shown: give the panel a heading,
such as a `Card.title`. The root (the `init` id) can take focus, for a retry handler and
for the moment the resolver appears: after a 409 focus is still on Save, which may be far
from it, so send `Klar.focus "order-conflict" NoOp` in the branch that shows it.

"Use all yours" and "Use all theirs" answer the fields that need a choice, the ones both
sides changed. A field only one side changed keeps that change whichever is pressed, so
after "Use all theirs" an edit of yours that nobody else touched is still in the result.

## Fields

### `Field`

```elm
type Field id  -- opaque: no constructors are exposed
```

One field with an application id, a label, the three versions as the text
people see, and how the versions compare. Build it with `field` (text values) or
`fieldWith` (values of any type, shown as text).

### `field`

```elm
field :
    id
    -> String
    -> { base : Maybe String, yours : Maybe String, theirs : Maybe String }
    -> Field id
```

Creates a three-way comparison of text. `Nothing` means absent, `Just ""` means empty.

### `fieldWith`

```elm
fieldWith :
    (value -> String)
    -> id
    -> String
    -> { base : Maybe value, yours : Maybe value, theirs : Maybe value }
    -> Field id
```

Creates a three-way comparison of values of the application's own type (a
`Select` choice, a time, a `Money`, a `Bool`, a `Date`), so nothing is turned
into text and parsed back. The function shows a value to people (format it in
the language of your `Settings`; `Nothing` is shown as "Not provided"). The
versions are compared with `==`, never by their text, so values must not hold
functions or JSON values (`Json.Encode.Value`, which `==` cannot compare either).

The text must not lose detail (round an amount, drop the time of a date): a
choice is tied to the shown text of the three versions, so two values with the
same text look alike to the person, and a choice survives a refresh that changes
a value but not its text. For the same reason a choice is asked again after a
language switch changes the text.

The `Maybe String` of this field in `resolved` and `onApply` is the shown text,
never to be parsed; read the typed value with `resolvedValue` (the module
documentation shows the wiring for several typed fields):

    ConflictResolver.fieldWith (Money.toString locale) Price "Price" (priceVersions model)

## State

### `State`

```elm
type State  -- opaque: no constructors are exposed
```

Decisions tied to the exact versions reviewed; contains no functions.

### `Msg`

```elm
type Msg  -- opaque: no constructors are exposed
```

Internal choice messages, handled by `update`.

### `init`

```elm
init : String -> State
```

Creates an empty resolver. The string is a DOM id unique on the page.

### `update`

```elm
update : Msg -> State -> ( State, Cmd Msg )
```

Records an individual or explicit bulk choice. No commands are needed.

### `resolved`

```elm
resolved : Ids.Ids id -> List (Field id) -> State -> Result (List id) (List ( id, Maybe String ))
```

Returns all field ids and resolved values in input order, or every unresolved
id. Choices against old versions are rejected. This pure function does not inspect
remote freshness; save only from current, authoritative server data. For a
`fieldWith` field the value is only its shown text, never to be parsed: read the
typed value with `resolvedValue`.

### `resolvedValue`

```elm
resolvedValue :
    Ids.Ids id
    -> (value -> String)
    -> id
    -> { base : Maybe value, yours : Maybe value, theirs : Maybe value }
    -> State
    -> Maybe (Maybe value)
```

The resolved value of one field, in its own type. Takes what `fieldWith`
took (the display function, the field id and the three versions; for a `field`
of text, `identity`) and merges those versions again: `Just` the winning version
(`Just Nothing` when the winner is absent), `Nothing` while the field is
unresolved. A choice counts only for the same id and the same shown text it was
made against, so a wrong id, other versions or another display function give
`Nothing` rather than a wrong value. Like `resolved`, it does not look at remote
freshness.

    ConflictResolver.resolvedValue fieldIds yesNo Cooled (cooledVersions model) model.conflict
    -- Just (Just True): the field resolves to "cooled"

### `reset`

```elm
reset : State -> State
```

Clears all choices, keeping the DOM id. Use when starting a different record.

## Attributes

### `Attribute`

```elm
type Attribute id msg  -- opaque: no constructors are exposed
```

Optional resolver behaviour. By default there is no apply action.

### `onApply`

```elm
onApply : (List ( id, Maybe String ) -> msg) -> Attribute id msg
```

Adds an apply button. Receives the complete resolved field list only after
an explicit click. Disabled for stale, refreshing, empty or unresolved data. For a
`fieldWith` field the value is only its shown text, never to be parsed: on this
message read each typed value with `resolvedValue` (see the module documentation).

### `saving`

```elm
saving : Bool -> Attribute id msg
```

Disables choices and shows the apply button busy while a save is pending.
Defaults to `False`.

### `onRetry`

```elm
onRetry : msg -> Attribute id msg
```

Retry for initial failures and failed refreshes. Absent by default.

### `showUnchangedFields`

```elm
showUnchangedFields : Attribute id msg
```

Lists every field, also those equal in all three versions. By default only the
fields that differ are shown; unchanged fields are merged with their common value
either way.

### `settings`

```elm
settings : Settings.Settings -> Attribute id msg
```

The language of the built-in text (`Settings.withLocale`; English without it) and the
formatting of retained-data timestamps. Defaults to `Settings.default`.
