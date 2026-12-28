module Klar.Rule exposing
    ( Field, bareField, textField, numberField, dateField, boolField, choiceField, choiceFieldOf, inGroup, withOperators, fieldById
    , fieldId, fieldLabel, fieldKind, fieldChoices, fieldGroup, fieldOperators
    , FieldKind, textKind, numberKind, dateKind, booleanKind, choiceKind, Choice
    , Operator(..), Operands(..), operatorsFor, operandsOf, operatorLabel
    , Rule(..), Group, Combinator(..), Condition, emptyGroup
    , is, isAnyOf, when, allOf, anyOf
    , matches, isComplete, parseNumber
    , validate, Problem, describe, quote
    , addCondition, addGroup, remove, duplicate, move, setCombinator, toggleNegated, setField, setOperator, setValue, addValue, removeValue
    , setConditionOn
    , idOf, nextId, depth, conditionCount, isEmpty
    , settled, valuesOf, conditionsOn, encode, decoder
    )

{-| Rules as plain data: a tree of conditions and groups that you can edit,
check, run against your rows, describe in words and store as JSON.

Use when: filter conditions are data that the application stores, runs against its rows or describes in words.
Do not use when: the user must edit the conditions (use `Klar.RuleBuilder` or `Klar.FilterBar`).
Quick path: `textField`, `choiceField`, `numberField`, `matches`, `describe`, `encode`, `decoder`

A rule is what a filter builder lets the user say, for example "Status is Paid
and Total is greater than 100". This module has no HTML.
[Klar.RuleBuilder](Klar-RuleBuilder) and [Klar.FilterBar](Klar-FilterBar) draw
and edit a `Rule`, and the module is just as useful on its own, for example to
filter rows with a rule that your backend has stored.

    import Json.Encode as Encode
    import Klar.Date exposing (Date)
    import Klar.Locale as Locale
    import Klar.Rule as Rule exposing (Combinator(..), Operator(..), Rule(..))

    type alias Order =
        { number : String
        , status : String
        , total : Float
        , created : Date
        , country : String
        }

    -- 1. The fields: what rules can talk about, and how to read it from a row
    fields : List (Rule.Field Order)
    fields =
        [ Rule.textField "country" "Country" .country
        , Rule.choiceField "status" "Status" statuses .status
        , Rule.numberField "total" "Total" (.total >> Just)
        , Rule.dateField "created" "Created" (.created >> Just)
        ]

    statuses : List Rule.Choice
    statuses =
        [ { value = "open", label = "Open" }
        , { value = "paid", label = "Paid" }
        ]

    -- 2. A rule: all of these conditions must hold
    paidAndLarge : Rule
    paidAndLarge =
        GroupRule
            { id = 0
            , combinator = All
            , negated = False
            , children =
                [ ConditionRule { id = 1, field = "status", operator = Is, values = [ "paid" ] }
                , ConditionRule { id = 2, field = "total", operator = GreaterThan, values = [ "100" ] }
                ]
            }

    -- 3. Use it (today : Date)
    List.filter (Rule.matches today fields paidAndLarge) orders

    Rule.describe Locale.en fields paidAndLarge
    -- "Status is Paid and Total > 100"

    -- 4. Send it to a server: only what matches uses, operands in one form
    Encode.encode 0 (Rule.encode (Rule.settled fields paidAndLarge))

    Encode.encode 0 (Rule.encode paidAndLarge)
    -- {"type":"group","combinator":"all","not":false,"children":[ ... ]}

The pieces, from the bottom up:

  - A **field** says what rules can talk about and how to read it from a row:
    `Status`, `Total`.
  - A **condition** compares one field with some **operands** using an
    **operator**: `Total` `GreaterThan` `100`.
  - A **group** combines conditions and other groups, either "all of" or "any
    of" them, and can be negated.
  - A **rule** is such a tree. Its root is a group.

The text this module produces (operator words, issues, sentences) follows a
[Klar.Locale](Klar-Locale); the labels of fields and choices are yours.


# Fields

A field has an id (what saved rules refer to, so keep it stable), a label (what
people read), a `FieldKind` and a function that reads the value from one row.
Make fields with the functions below, one for each kind of value. The getter of
a number or date field returns a `Maybe`: `Nothing` means that the row has no
value.

**Labels in several languages.** When the application has more than one language, make the
fields a function of the `Locale` and call it in `view`, where they are shown:

    fields : Locale -> List (Rule.Field Order)
    fields locale =
        [ Rule.textField "country" (Locale.pick locale { en = "Country", nb = "Land" }) .country
        , Rule.choiceField "status" "Status" (statuses locale) .status
        ]

    statuses : Locale -> List Rule.Choice
    statuses locale =
        [ { value = "open", label = Locale.pick locale { en = "Open", nb = "Åpen" } }
        , { value = "paid", label = Locale.pick locale { en = "Paid", nb = "Betalt" } }
        ]

    -- in view
    FilterBar.view FilterMsg
        [ FilterBar.fields (fields (Settings.locale model.settings))
        , FilterBar.settings model.settings
        ]
        model.filters

A stored rule and the server know only the ids (`"status"`) and the values of the choices
(`"open"`), never a label: keep them the same in every language. What shows no text
(`matches`, `settled`, `valuesOf`, `conditionsOn`) therefore gives the same answer with the
fields of any language, such as `fields Locale.en`; `describe` and `validate` write text, so
give them the fields and the `Locale` of the user.

@docs Field, bareField, textField, numberField, dateField, boolField, choiceField, choiceFieldOf, inGroup, withOperators, fieldById

@docs fieldId, fieldLabel, fieldKind, fieldChoices, fieldGroup, fieldOperators

@docs FieldKind, textKind, numberKind, dateKind, booleanKind, choiceKind, Choice


# Operators and operands

An `Operator` says how a condition compares the field with its operands. Which
operators make sense depends on the `FieldKind`, see `operatorsFor`: a text
field offers `Contains`, a number field `GreaterThan`, a date field `InLastDays`
and so on. Equality is `Is` and `IsNot` for every kind, numbers included.

Operands are kept as text, exactly what the user typed or picked, and are read
when the rule runs: numbers with a decimal comma or point (`parseNumber`), dates
as ISO `YYYY-MM-DD`, choices as the `value` of a `Choice`, a whole number of days
for the relative date operators and the key of a period ("thisMonth") for
`InPeriod`. That is why a rule that is not finished yet can still be stored and
shown.

@docs Operator, Operands, operatorsFor, operandsOf, operatorLabel


# Rules

A rule is built by hand as in the example above, with the editing functions
further down (starting from `emptyGroup`), or read with `decoder`. Every node of
the tree has an `Int` id that is unique within the tree. The root group made by
`emptyGroup` has the id 0, and `decoder` numbers the nodes of a rule it reads 0,
1, 2 ... from the top down.

@docs Rule, Group, Combinator, Condition, emptyGroup

A rule written by hand, for a saved view or a preset, is shorter with these (they
number the nodes themselves; the records above stay as they are):

    Rule.allOf [ Rule.is "status" "open", Rule.when "total" Rule.GreaterOrEqual [ "1000" ] ]

@docs is, isAnyOf, when, allOf, anyOf


# Running a rule

A rule is forgiving while it is being built. A condition that is not complete
(no operand yet, an operand that cannot be read, an operator that does not
belong to the field) and a condition on a field that does not exist are ignored,
and a group without any complete condition lets every row through. The result
therefore makes sense after every step the user takes. `validate` is where the
user hears about what is missing.

`matches` prepares the rule once (it looks up the fields and reads the operands)
when it is given the rule, so `List.filter (Rule.matches today fields rule) rows`
does that work once and not once for every row.

@docs matches, isComplete, parseNumber


# Checking and describing

@docs validate, Problem, describe, quote


# Editing

These functions take the id of the node to change and leave the rule as it is
when no node has that id. A new node gets the id `nextId`. They are plain
functions from rule to rule, so a rule in your model is edited with ordinary
`update` code.

@docs addCondition, addGroup, remove, duplicate, move, setCombinator, toggleNegated, setField, setOperator, setValue, addValue, removeValue

A control outside a rule builder (a status Select above a table, an "Only mine"
checkbox) owns the condition on one field, not a node: it changes it by the field's id
and keeps everything else in the rule.

@docs setConditionOn


# Looking at a rule

@docs idOf, nextId, depth, conditionCount, isEmpty


# JSON and servers

A server that filters the rows itself should get the `settled` rule: it keeps only
what `matches` uses and writes the operands in one form, so the server needs none
of the forgiveness of `matches`. What the server must do with it:

  - Text compares without regard to case, diacritics and surrounding spaces.
  - Numbers are written as `String.fromFloat` writes them: "1234.5", with
    exponent notation ("1e+21", "1e-7") from 10^21 up and below 10^-6. Dates
    are ISO `YYYY-MM-DD`, day counts whole numbers, periods one of the keys
    listed under `InPeriod`.
  - `Between` and `NotBetween` include both ends, low first.
  - A row without a value satisfies only `IsEmpty` and the negative operators
    (`IsNot`, `NotContains`, `NotBetween`, `IsNoneOf`).
  - A group with no children matches every row.

A server that takes one parameter per field (`?status=open,pending`) instead of the
rule reads the values of a choice field with `valuesOf`; one that takes parameters per
field and operator (`?status_ne=closed&due_empty=1`), or the text typed in a text field
(`?ip=10.0.`), reads the conditions on a field with `conditionsOn`.

@docs settled, valuesOf, conditionsOn, encode, decoder

-}

import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal.Number as Number
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule.Match as Match exposing (Value(..))
import Klar.Rule.Op as Op
import Klar.Rule.Vocabulary as Vocabulary exposing (FieldKind(..))
import Klar.Select exposing (Option)
import Klar.Select.Option as Option
import Set exposing (Set)



-- FIELDS


{-| The kind of value a field holds: text, a number, a date, yes or no, or one
of a set of choices.

It decides which operators are on offer (see `operatorsFor`) and which editor
a rule builder shows for the operands. The field functions (`textField` ...)
set it; for a `bareField` make it with `textKind`, `numberKind`, `dateKind`,
`booleanKind` or `choiceKind`. The type is opaque, so that new kinds (date and
time, several values, lookups) can come without a breaking change.

-}
type alias FieldKind =
    Vocabulary.FieldKind


{-| The kind of a text field.
-}
textKind : FieldKind
textKind =
    TextKind


{-| The kind of a number field.
-}
numberKind : FieldKind
numberKind =
    NumberKind


{-| The kind of a date field.
-}
dateKind : FieldKind
dateKind =
    DateKind


{-| The kind of a yes or no field.
-}
booleanKind : FieldKind
booleanKind =
    BooleanKind


{-| The kind of a field with a fixed set of values, which the user picks from.

    Rule.bareField "status" "Status" (Rule.choiceKind statuses)

-}
choiceKind : List Choice -> FieldKind
choiceKind choices =
    ChoiceKind choices


{-| One of the values of a choice field. The `value` is what a rule stores and
what the getter of `choiceField` returns for a row; the `label` is what the user
reads.

    { value = "paid", label = "Paid" }

-}
type alias Choice =
    { value : String
    , label : String
    }


{-| Something rules can talk about, and how to read it from a row of type
`row`. Make fields with `textField`, `numberField`, `dateField`, `boolField` or
`choiceField` (or `bareField`, when there are no rows to read), adjust them with
`inGroup` and `withOperators`, and read them with `fieldId`, `fieldLabel`,
`fieldKind`, `fieldGroup` and `fieldOperators`. The type is opaque, so that a
field can get more settings in a later version.
-}
type Field row
    = Field
        { id : String
        , label : String
        , kind : FieldKind
        , group : Maybe String
        , operators : Maybe (List Operator)
        , get : row -> Value
        }


make : String -> String -> FieldKind -> (row -> Value) -> Field row
make id label kind get =
    Field { id = id, label = label, kind = kind, group = Nothing, operators = Nothing, get = get }


{-| A field that only describes: an id, a label and a kind, with nothing to read
from a row. It is what you need when the rows are not in the browser (a server
filters them) and the fields only decide what a rule builder or filter bar
offers. `matches` finds no value in a row for such a field.

    Rule.bareField "status" "Status" (Rule.choiceKind statuses)

-}
bareField : String -> String -> FieldKind -> Field row
bareField id label kind =
    make id label kind (\_ -> VMissing)


{-| A field with text values. The first argument is the id, the second the label,
the third reads the text from a row.

    Rule.textField "country" "Country" .country

The operators are `Contains`, `StartsWith`, `Is` and the other text operators.
Comparisons ignore case and diacritics, and surrounding spaces.

-}
textField : String -> String -> (row -> String) -> Field row
textField id label get =
    make id label TextKind (\row -> VText (get row))


{-| A field with number values. `Nothing` means that the row has no number; such
a row only satisfies `IsEmpty`, `IsNot` and `NotBetween`.

    Rule.numberField "total" "Total" (.total >> Just)

Operands are read with `parseNumber`, so a decimal comma and separators between
the thousands work, and a number that is ten in one language and ten thousand in
another (`10.000`) is refused rather than guessed.

-}
numberField : String -> String -> (row -> Maybe Float) -> Field row
numberField id label get =
    make id label NumberKind (\row -> get row |> Maybe.map VNumber |> Maybe.withDefault VMissing)


{-| A field with calendar dates ([Klar.Date](Klar-Date)). `Nothing` means that
the row has no date; such a row only satisfies `IsEmpty`, `IsNot` and
`NotBetween`.

    Rule.dateField "created" "Created" (.created >> Just)

Operands are ISO dates (`2026-10-20`), a whole number of days for `InLastDays`,
`InNextDays`, `MoreThanDaysAgo` and `MoreThanDaysAhead`, or the key of a period
for `InPeriod`. Rules with relative dates stay right as time passes, so a saved
view says "in the last 30 days" rather than a fixed date.

-}
dateField : String -> String -> (row -> Maybe Date) -> Field row
dateField id label get =
    make id label DateKind (\row -> get row |> Maybe.map VDate |> Maybe.withDefault VMissing)


{-| A field with yes or no values. The only operators are `IsTrue` and
`IsFalse`, and they take no operand.

    Rule.boolField "gift" "Gift wrapped" .giftWrapped

-}
boolField : String -> String -> (row -> Bool) -> Field row
boolField id label get =
    make id label BooleanKind (\row -> VBool (get row))


{-| A field with a fixed set of values. The getter returns the `value` of the
choice a row has, and the empty text for a row without one (it then satisfies
`IsEmpty`, `IsNot` and `IsNoneOf`). Values are compared exactly.

    Rule.choiceField "status" "Status" statuses .status

-}
choiceField : String -> String -> List Choice -> (row -> String) -> Field row
choiceField id label choices get =
    make id
        label
        (ChoiceKind choices)
        (\row ->
            case get row of
                "" ->
                    VMissing

                value ->
                    VChoice value
        )


{-| A choice field over the application's own id type. The choices are the same
`Select.Option` list the form's select is drawn from, and the `Ids` are the same
that the form model uses, so the key functions are written once. A saved rule
still holds the key as text; `Ids.fromKey` reads it back as your type.

    Rule.choiceFieldOf categoryIds "category" "Category" categoryOptions .category

For a field that only describes (the rows are on a server), give a getter that
returns `Nothing`: `Rule.choiceFieldOf categoryIds "category" "Category" options (always Nothing)`.

-}
choiceFieldOf : Ids id -> String -> String -> List (Option id) -> (row -> Maybe id) -> Field row
choiceFieldOf ids id label options get =
    choiceField id
        label
        (List.map (\option -> { value = Ids.toKey ids (Option.value option), label = Option.label option }) options)
        (get >> Maybe.map (Ids.toKey ids) >> Maybe.withDefault "")


{-| Lists the field under a heading in the field picker of the rule builder and
the filter bar. Fields with the same heading are listed together.

    Rule.textField "country" "Country" .country
        |> Rule.inGroup "Delivery"

-}
inGroup : String -> Field row -> Field row
inGroup group (Field data) =
    Field { data | group = Just group }


{-| Limits the operators the field offers to these, in this order, taken from the
ones that fit its kind (the others are ignored). A condition on the field starts
with the first one. Use it to leave out what makes no sense for a field: an
entity needs `Is` and `IsAnyOf`, not `Contains`. A saved rule that uses an
operator the field no longer offers is reported by `validate`.

    Rule.choiceField "owner" "Owner" owners .ownerId
        |> Rule.withOperators [ Is, IsNot, IsAnyOf ]

If none of the operators fit the kind, the field keeps all of them.

-}
withOperators : List Operator -> Field row -> Field row
withOperators operators (Field data) =
    Field { data | operators = Just operators }


readField : Field row -> row -> Value
readField (Field data) row =
    data.get row


{-| The id of a field: what conditions store to refer to it.
-}
fieldId : Field row -> String
fieldId (Field data) =
    data.id


{-| The label of a field: what the user reads.
-}
fieldLabel : Field row -> String
fieldLabel (Field data) =
    data.label


{-| The kind of a field.
-}
fieldKind : Field row -> FieldKind
fieldKind (Field data) =
    data.kind


{-| The choices of a choice field, in the order a picker lists them, and an
empty list for every other kind. `FieldKind` is opaque: this is how you read the
choices back, for a legend or a filter of your own.

    Rule.fieldChoices (Rule.choiceField "status" "Status" statuses .status)
    -- statuses

-}
fieldChoices : Field row -> List Choice
fieldChoices (Field data) =
    case data.kind of
        ChoiceKind choices ->
            choices

        _ ->
            []


{-| The heading a field is listed under in a field picker, set with `inGroup`.
-}
fieldGroup : Field row -> Maybe String
fieldGroup (Field data) =
    data.group


{-| The operators a field offers, in the order a picker lists them: the ones set
with `withOperators` that fit the kind of the field, or all those that fit it
(see `operatorsFor`).
-}
fieldOperators : Field row -> List Operator
fieldOperators (Field data) =
    let
        fitting =
            operatorsFor data.kind

        chosen =
            data.operators
                |> Maybe.map (List.filter (\operator -> List.member operator fitting))
                |> Maybe.withDefault []
    in
    if List.isEmpty chosen then
        fitting

    else
        unique chosen


unique : List a -> List a
unique list =
    List.foldl
        (\item kept ->
            if List.member item kept then
                kept

            else
                kept ++ [ item ]
        )
        []
        list


{-| Finds the field with this id.

    Rule.fieldById fields "total" -- Just the field

-}
fieldById : List (Field row) -> String -> Maybe (Field row)
fieldById fields id =
    fields |> List.filter (\candidate -> fieldId candidate == id) |> List.head



-- OPERATORS


{-| How a condition compares a field with its operands. Which operators fit
which kind of field is listed by `operatorsFor`; `operatorLabel` gives the
words the user reads and `operandsOf` how many operands an operator takes.

  - Text: `Is`, `IsNot`, `Contains`, `NotContains`, `StartsWith`, `EndsWith`
  - Numbers: `Is`, `IsNot`, `LessThan`, `LessOrEqual`, `GreaterThan`,
    `GreaterOrEqual`, `Between` and `NotBetween` (both ends included)
  - Dates: `Is`, `IsNot`, `Before`, `After`, `OnOrBefore`, `OnOrAfter`,
    `Between` and `NotBetween` (both ends included), and the relative ones,
    which stay right as time passes:
      - `InLastDays` and `InNextDays`: today and the N days before or after it
        (the operand is a whole number of days);
      - `MoreThanDaysAgo` and `MoreThanDaysAhead`: earlier than N days before
        today, later than N days after it;
      - `InPeriod`: within a calendar period around today. The operand is the
        key of the period: "today", "yesterday", "tomorrow", "thisWeek",
        "lastWeek", "nextWeek", "thisMonth", "lastMonth", "nextMonth",
        "thisQuarter", "lastQuarter", "nextQuarter", "thisYear", "lastYear" or
        "nextYear". Weeks start on Monday.
  - Choices: `Is`, `IsNot`, `IsAnyOf`, `IsNoneOf`
  - Yes or no: `IsTrue`, `IsFalse`
  - Every kind except yes or no: `IsEmpty`, `IsNotEmpty`

-}
type Operator
    = Is
    | IsNot
    | Contains
    | NotContains
    | StartsWith
    | EndsWith
    | LessThan
    | LessOrEqual
    | GreaterThan
    | GreaterOrEqual
    | Between
    | NotBetween
    | Before
    | After
    | OnOrBefore
    | OnOrAfter
    | InLastDays
    | InNextDays
    | MoreThanDaysAgo
    | MoreThanDaysAhead
    | InPeriod
    | IsAnyOf
    | IsNoneOf
    | IsEmpty
    | IsNotEmpty
    | IsTrue
    | IsFalse


{-| How many operands an operator takes, and so how many entries of the
`values` of a condition it uses.

  - `NoOperand`: `IsEmpty`, `IsNotEmpty`, `IsTrue` and `IsFalse`.
  - `OneOperand`: most operators, such as `Contains` or `GreaterThan`.
  - `TwoOperands`: `Between` and `NotBetween`, with the two ends.
  - `ManyOperands`: `IsAnyOf` and `IsNoneOf`, with any number of choices.

-}
type Operands
    = NoOperand
    | OneOperand
    | TwoOperands
    | ManyOperands


{-| The operators that fit a kind of field, in the order a picker should list
them. A new condition on a field starts with the first one.

    Rule.operatorsFor Rule.booleanKind -- [ IsTrue, IsFalse ]

-}
operatorsFor : FieldKind -> List Operator
operatorsFor kind =
    case kind of
        TextKind ->
            [ Contains, NotContains, Is, IsNot, StartsWith, EndsWith, IsEmpty, IsNotEmpty ]

        NumberKind ->
            [ Is, IsNot, GreaterThan, GreaterOrEqual, LessThan, LessOrEqual, Between, NotBetween, IsEmpty, IsNotEmpty ]

        DateKind ->
            [ Is, IsNot, Before, After, OnOrBefore, OnOrAfter, Between, NotBetween, InPeriod, InLastDays, InNextDays, MoreThanDaysAgo, MoreThanDaysAhead, IsEmpty, IsNotEmpty ]

        BooleanKind ->
            [ IsTrue, IsFalse ]

        ChoiceKind _ ->
            [ Is, IsNot, IsAnyOf, IsNoneOf, IsEmpty, IsNotEmpty ]


{-| How many operands an operator takes.

    Rule.operandsOf Rule.Between -- TwoOperands

-}
operandsOf : Operator -> Operands
operandsOf operator =
    case operator of
        IsEmpty ->
            NoOperand

        IsNotEmpty ->
            NoOperand

        IsTrue ->
            NoOperand

        IsFalse ->
            NoOperand

        Between ->
            TwoOperands

        NotBetween ->
            TwoOperands

        IsAnyOf ->
            ManyOperands

        IsNoneOf ->
            ManyOperands

        _ ->
            OneOperand


{-| The words (or the symbol) for an operator on a kind of field, in the
language of the locale, for showing it to the user.

    Rule.operatorLabel Locale.en Rule.textKind Rule.NotContains -- "does not contain"

    Rule.operatorLabel Locale.en Rule.numberKind Rule.GreaterOrEqual -- "≥"

    Rule.operatorLabel Locale.en Rule.numberKind Rule.Is -- "="

Give the kind of the field the operator is used on: equality reads "is" on
text, dates and choices and `=` on numbers. The comparison symbols for numbers
are the same in every language.

-}
operatorLabel : Locale -> FieldKind -> Operator -> String
operatorLabel locale kind operator =
    Op.label locale kind (toOp operator)


toOp : Operator -> Op.Op
toOp operator =
    case operator of
        Is ->
            Op.Is

        IsNot ->
            Op.IsNot

        Contains ->
            Op.Contains

        NotContains ->
            Op.NotContains

        StartsWith ->
            Op.StartsWith

        EndsWith ->
            Op.EndsWith

        LessThan ->
            Op.LessThan

        LessOrEqual ->
            Op.LessOrEqual

        GreaterThan ->
            Op.GreaterThan

        GreaterOrEqual ->
            Op.GreaterOrEqual

        Between ->
            Op.Between

        NotBetween ->
            Op.NotBetween

        Before ->
            Op.Before

        After ->
            Op.After

        OnOrBefore ->
            Op.OnOrBefore

        OnOrAfter ->
            Op.OnOrAfter

        InLastDays ->
            Op.InLastDays

        InNextDays ->
            Op.InNextDays

        MoreThanDaysAgo ->
            Op.MoreThanDaysAgo

        MoreThanDaysAhead ->
            Op.MoreThanDaysAhead

        InPeriod ->
            Op.InPeriod

        IsAnyOf ->
            Op.IsAnyOf

        IsNoneOf ->
            Op.IsNoneOf

        IsEmpty ->
            Op.IsEmpty

        IsNotEmpty ->
            Op.IsNotEmpty

        IsTrue ->
            Op.IsTrue

        IsFalse ->
            Op.IsFalse


allOperators : List Operator
allOperators =
    [ Is, IsNot, Contains, NotContains, StartsWith, EndsWith, LessThan, LessOrEqual, GreaterThan, GreaterOrEqual, Between, NotBetween, Before, After, OnOrBefore, OnOrAfter, InLastDays, InNextDays, MoreThanDaysAgo, MoreThanDaysAhead, InPeriod, IsAnyOf, IsNoneOf, IsEmpty, IsNotEmpty, IsTrue, IsFalse ]


operatorKey : Operator -> String
operatorKey operator =
    Op.key (toOp operator)


{-| The operator of a key that `encode` writes. "eq" and "neq", the keys of the
number equality of earlier versions, are read as `Is` and `IsNot`.
-}
operatorFromKey : String -> Maybe Operator
operatorFromKey key =
    case key of
        "eq" ->
            Just Is

        "neq" ->
            Just IsNot

        _ ->
            allOperators
                |> List.filter (\operator -> operatorKey operator == key)
                |> List.head



-- THE RULE TREE


{-| How a group combines its children: with `All`, every child must match; with
`Any`, at least one must.
-}
type Combinator
    = All
    | Any


{-| One node of the tree: a `GroupRule` that combines other nodes, or a
`ConditionRule` that tests one field. A whole rule is the node at its root. In
everything the rule builder and the filter bar make, the root is a group.

`Rule`, `Group` and `Condition` are a closed vocabulary that the application reads
and matches on, for example to build a backend query or to persist the rule. Adding a
constructor or a field is a major release.

-}
type Rule
    = GroupRule Group
    | ConditionRule Condition


{-| A node that combines its `children` (conditions and other groups).

  - `id` identifies the node within the tree.
  - `combinator` says whether `All` or `Any` of the children must match.
  - `negated` turns the outcome around: "not all of" or "none of".
  - `children` are the nodes inside the group, in the order they are shown.

A group without any complete condition inside it matches every row, negated or
not. Like `Rule`, it is a closed vocabulary: adding a field is a major release.

-}
type alias Group =
    { id : Int
    , combinator : Combinator
    , negated : Bool
    , children : List Rule
    }


{-| A test of one field.

  - `id` identifies the node within the tree.
  - `field` is the `id` of a `Field`. A condition on a field that is not in the
    list is ignored by `matches` and reported by `validate`.
  - `operator` says how the field is compared with the operands.
  - `values` are the operands as text. How many of them are used depends on the
    operator, see `operandsOf`.

For example "Total is greater than 100":

    { id = 2, field = "total", operator = GreaterThan, values = [ "100" ] }

Like `Rule`, it is a closed vocabulary: adding a field is a major release.

-}
type alias Condition =
    { id : Int
    , field : String
    , operator : Operator
    , values : List String
    }


{-| A group with nothing in it, with the id 0: the usual starting point of a
rule. It matches every row.
-}
emptyGroup : Rule
emptyGroup =
    GroupRule { id = 0, combinator = All, negated = False, children = [] }


{-| A test of one field with any operator and its operands, as a rule whose id is 0.
It is a condition only: put it in `allOf` or `anyOf` to get the group that
`FilterBar` and `SavedViews` expect.

    Rule.when "total" Rule.GreaterOrEqual [ "1000" ]

-}
when : String -> Operator -> List String -> Rule
when field operator values =
    ConditionRule { id = 0, field = field, operator = operator, values = values }


{-| "The field is this value": `when field Is [ value ]`.

    Rule.is "status" "open"

-}
is : String -> String -> Rule
is field value =
    when field Is [ value ]


{-| "The field is one of these values": `when field IsAnyOf values`.

    Rule.isAnyOf "status" [ "received", "packed" ]

-}
isAnyOf : String -> List String -> Rule
isAnyOf field values =
    when field IsAnyOf values


{-| A group where all of the rules must match. The nodes of the whole tree are
numbered 0, 1, 2 ... from the top down, so the ids are unique.
-}
allOf : List Rule -> Rule
allOf children =
    groupOf All children


{-| A group where any of the rules may match. Numbered as `allOf` is.
-}
anyOf : List Rule -> Rule
anyOf children =
    groupOf Any children


groupOf : Combinator -> List Rule -> Rule
groupOf combinator children =
    GroupRule { id = 0, combinator = combinator, negated = False, children = children }
        |> numbered


{-| Numbers the nodes 0, 1, 2 ... from the top down.
-}
numbered : Rule -> Rule
numbered root =
    Tuple.second (numberFrom 0 root)


numberFrom : Int -> Rule -> ( Int, Rule )
numberFrom next rule =
    case rule of
        ConditionRule c ->
            ( next + 1, ConditionRule { c | id = next } )

        GroupRule g ->
            let
                ( after, children ) =
                    List.foldl
                        (\child ( at, done ) ->
                            let
                                ( following, numberedChild ) =
                                    numberFrom at child
                            in
                            ( following, done ++ [ numberedChild ] )
                        )
                        ( next + 1, [] )
                        g.children
            in
            ( after, GroupRule { g | id = next, children = children } )


{-| The id of a node.
-}
idOf : Rule -> Int
idOf rule =
    case rule of
        GroupRule group ->
            group.id

        ConditionRule condition ->
            condition.id


{-| An id that no node in the tree uses: one more than the highest. The editing
functions use it for the nodes they add.
-}
nextId : Rule -> Int
nextId rule =
    maxId rule + 1


maxId : Rule -> Int
maxId rule =
    case rule of
        ConditionRule condition ->
            condition.id

        GroupRule group ->
            List.foldl (\child highest -> max highest (maxId child)) group.id group.children


{-| Does the rule have no conditions at all? Empty groups do not count as
conditions.
-}
isEmpty : Rule -> Bool
isEmpty rule =
    conditionCount rule == 0


{-| How many levels of groups the rule has, counting the outermost one: a
condition is 0, a group of conditions 1, a group with a group in it 2.

    Rule.depth Rule.emptyGroup -- 1

-}
depth : Rule -> Int
depth rule =
    case rule of
        ConditionRule _ ->
            0

        GroupRule group ->
            1 + (group.children |> List.map depth |> List.maximum |> Maybe.withDefault 0)


{-| How many conditions the rule has, in all its groups.
-}
conditionCount : Rule -> Int
conditionCount rule =
    case rule of
        ConditionRule _ ->
            1

        GroupRule group ->
            List.sum (List.map conditionCount group.children)



-- EDITING (all by node id; ids that do not exist change nothing)


{-| Apply a change to the node with this id, wherever it is.
-}
updateNode : Int -> (Rule -> Rule) -> Rule -> Rule
updateNode id change rule =
    if idOf rule == id then
        change rule

    else
        case rule of
            GroupRule group ->
                GroupRule { group | children = List.map (updateNode id change) group.children }

            ConditionRule _ ->
                rule


updateGroup : Int -> (Group -> Group) -> Rule -> Rule
updateGroup id change =
    updateNode id
        (\rule ->
            case rule of
                GroupRule group ->
                    GroupRule (change group)

                other ->
                    other
        )


updateCondition : Int -> (Condition -> Condition) -> Rule -> Rule
updateCondition id change =
    updateNode id
        (\rule ->
            case rule of
                ConditionRule condition ->
                    ConditionRule (change condition)

                other ->
                    other
        )


{-| Adds a new condition at the end of the group with this id. The arguments
are the fields, the id of the group and the rule. The condition starts on the
first of the fields, with the first operator that fits it and no operands yet
(without any fields it starts without a field).

    Rule.addCondition fields 0 Rule.emptyGroup

-}
addCondition : List (Field row) -> Int -> Rule -> Rule
addCondition fields groupId root =
    let
        id =
            nextId root

        condition =
            case fields of
                first :: _ ->
                    ConditionRule { id = id, field = fieldId first, operator = defaultOperatorOf first, values = [] }

                [] ->
                    ConditionRule { id = id, field = "", operator = Is, values = [] }
    in
    updateGroup groupId (\group -> { group | children = group.children ++ [ condition ] }) root


{-| Adds a new empty group at the end of the group with this id. It starts as
the opposite of its parent: "any of" inside "all of" and the other way round.
-}
addGroup : Int -> Rule -> Rule
addGroup groupId root =
    let
        id =
            nextId root
    in
    updateGroup groupId
        (\group ->
            let
                opposite =
                    case group.combinator of
                        All ->
                            Any

                        Any ->
                            All
            in
            { group | children = group.children ++ [ GroupRule { id = id, combinator = opposite, negated = False, children = [] } ] }
        )
        root


{-| Removes the node with this id, and everything inside it if it is a group.
The root of the rule cannot be removed.
-}
remove : Int -> Rule -> Rule
remove id rule =
    case rule of
        GroupRule group ->
            GroupRule
                { group
                    | children =
                        group.children
                            |> List.filter (\child -> idOf child /= id)
                            |> List.map (remove id)
                }

        other ->
            other


{-| Sets the condition on one field at the top of the rule, keeping the rest. The
arguments are the field's id, the new condition (`Nothing` takes it away) and the rule.

The control owns the field: every node directly in the top group that is on this field
is its condition, whatever the operator, a chip the user added on that field too. A node
is on the field when it is a condition on it, or a group whose conditions are all on it
(`anyOf [ is "status" "open", is "status" "paid" ]`).

  - Those nodes are taken away, and `Just condition` goes where the first of them was,
    or at the end when there was none.
  - The new condition must be on this field (`is`, `isAnyOf`, `when`, or a group of
    them): a condition on another field is not found again by the next call, so the
    conditions would pile up.
  - The control's condition always narrows the rule. A top group that is a plain "all
    of" (not negated) is changed in place, and a rule that is a single condition is
    first put in one. Any other rule ("any of", a negated group) is kept whole,
    untouched, as one part of a new "all of" with the condition beside it; given
    `Nothing` it is given back as it is. The next call then finds the plain "all of".
  - Conditions inside nested groups are left as they are, on this field too.
  - The nodes that stay keep their ids; new nodes (a new top group, the new condition)
    get ids from `nextId`. A condition the same as the one that is there (ids aside)
    keeps the one that is there, so setting the same value twice gives the same rule.

For example:

    -- the status Select changed: one status condition, or none, beside the others
    Rule.setConditionOn "status" (Maybe.map (Rule.is "status") selected) rule

    Rule.setConditionOn "status" Nothing (Rule.allOf [ Rule.is "status" "open", Rule.is "owner" "ada" ])
    -- "owner is ada" alone, in its "all of" group

-}
setConditionOn : String -> Maybe Rule -> Rule -> Rule
setConditionOn field replacement rule =
    let
        plain =
            case rule of
                GroupRule group ->
                    if not group.negated && (group.combinator == All || List.length group.children <= 1) then
                        Just { group | combinator = All }

                    else
                        Nothing

                ConditionRule _ ->
                    Just { id = nextId rule, combinator = All, negated = False, children = [ rule ] }

        freshFrom next =
            case replacement of
                Just new ->
                    [ Tuple.second (numberFrom next new) ]

                Nothing ->
                    []
    in
    case ( plain, replacement ) of
        ( Just group, _ ) ->
            let
                fresh =
                    freshFrom (nextId (GroupRule group))

                place placed children =
                    case children of
                        [] ->
                            if placed then
                                []

                            else
                                fresh

                        child :: rest ->
                            if not (isOnField field child) then
                                child :: place placed rest

                            else if placed then
                                place True rest

                            else if List.map withoutIds fresh == [ withoutIds child ] then
                                child :: place True rest

                            else
                                fresh ++ place True rest
            in
            GroupRule { group | children = place False group.children }

        ( Nothing, Nothing ) ->
            rule

        ( Nothing, Just _ ) ->
            GroupRule
                { id = nextId rule
                , combinator = All
                , negated = False
                , children = rule :: freshFrom (nextId rule + 1)
                }


{-| A condition on the field, or a group with conditions, all on the field.
-}
isOnField : String -> Rule -> Bool
isOnField field node =
    case node of
        ConditionRule condition ->
            condition.field == field

        GroupRule group ->
            not (List.isEmpty group.children) && List.all (isOnField field) group.children


withoutIds : Rule -> Rule
withoutIds rule =
    case rule of
        ConditionRule condition ->
            ConditionRule { condition | id = 0 }

        GroupRule group ->
            GroupRule { group | id = 0, children = List.map withoutIds group.children }


{-| Makes the group with this id combine its children with `All` or `Any`.
-}
setCombinator : Int -> Combinator -> Rule -> Rule
setCombinator id combinator =
    updateGroup id (\group -> { group | combinator = combinator })


{-| Negates the group with this id, or takes the negation away again.
-}
toggleNegated : Int -> Rule -> Rule
toggleNegated id =
    updateGroup id (\group -> { group | negated = not group.negated })


{-| Lets the condition with this id talk about another field. The arguments are
the fields, the id of the condition, the id of the new field and the rule.

The operator is kept if it also fits the new kind of field, otherwise the
condition gets the first operator of that kind. The operands are cleared. If the
id is not one of the fields, only the field of the condition changes.

-}
setField : List (Field row) -> Int -> String -> Rule -> Rule
setField fields id newId =
    updateCondition id
        (\condition ->
            case fieldById fields newId of
                Nothing ->
                    { condition | field = newId }

                Just field ->
                    { condition
                        | field = newId
                        , operator =
                            if List.member condition.operator (fieldOperators field) then
                                condition.operator

                            else
                                defaultOperatorOf field
                        , values = []
                    }
        )


defaultOperatorOf : Field row -> Operator
defaultOperatorOf field =
    fieldOperators field |> List.head |> Maybe.withDefault Is


{-| Changes the operator of the condition with this id, and trims or pads its
operands to fit: none for an operator without operands, only the first for one
operand, exactly two for `Between` (padded with empty texts), all of them for
`IsAnyOf` and `IsNoneOf`.
-}
setOperator : Int -> Operator -> Rule -> Rule
setOperator id operator =
    updateCondition id
        (\condition ->
            { condition
                | operator = operator
                , values =
                    case operandsOf operator of
                        NoOperand ->
                            []

                        OneOperand ->
                            List.take 1 condition.values

                        TwoOperands ->
                            padTo 2 (List.take 2 condition.values)

                        ManyOperands ->
                            condition.values
            }
        )


padTo : Int -> List String -> List String
padTo count values =
    values ++ List.repeat (count - List.length values) ""


{-| Sets the operand at an index of the condition with this id. The arguments
are the id of the condition, the index (0 is the first operand), the text and
the rule. The list of operands grows with empty texts if it is too short.

    Rule.setValue 2 0 "100" rule

-}
setValue : Int -> Int -> String -> Rule -> Rule
setValue id index text =
    updateCondition id
        (\condition ->
            { condition
                | values =
                    padTo (index + 1) condition.values
                        |> List.indexedMap
                            (\i current ->
                                if i == index then
                                    text

                                else
                                    current
                            )
            }
        )


{-| Adds an operand at the end of the condition with this id, for the operators
that take many (`IsAnyOf`, `IsNoneOf`). Empty text and an operand that is
already there are ignored.
-}
addValue : Int -> String -> Rule -> Rule
addValue id text =
    updateCondition id
        (\condition ->
            if List.member text condition.values || text == "" then
                condition

            else
                { condition | values = condition.values ++ [ text ] }
        )


{-| Removes the operands of the condition with this id that are equal to the
text.
-}
removeValue : Int -> String -> Rule -> Rule
removeValue id text =
    updateCondition id (\condition -> { condition | values = List.filter (\value -> value /= text) condition.values })


{-| Moves the node with this id by `delta` places within its group: `-1` one step
up, `1` one step down, `2` two steps down. The nodes it passes shift by one place,
so every node is kept exactly once. Nothing happens when `delta` is `0` or when
the move would take the node past an end of the group.

    Rule.move 2 -1 rule -- node 2 changes places with the node before it

-}
move : Int -> Int -> Rule -> Rule
move id delta rule =
    case rule of
        GroupRule group ->
            let
                children =
                    case indexOfChild id group.children of
                        Just index ->
                            moveWithin index delta group.children

                        Nothing ->
                            group.children
            in
            GroupRule { group | children = List.map (move id delta) children }

        other ->
            other


indexOfChild : Int -> List Rule -> Maybe Int
indexOfChild id children =
    children
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, child ) -> idOf child == id)
        |> List.head
        |> Maybe.map Tuple.first


moveWithin : Int -> Int -> List a -> List a
moveWithin index delta items =
    let
        target =
            index + delta
    in
    if delta == 0 || target < 0 || target >= List.length items then
        items

    else
        let
            rest =
                List.take index items ++ List.drop (index + 1) items
        in
        List.take target rest ++ List.take 1 (List.drop index items) ++ List.drop target rest


{-| Adds a copy of the node with this id (and of everything inside it) right
after it, with new ids. The root of the rule cannot be duplicated.
-}
duplicate : Int -> Rule -> Rule
duplicate id root =
    let
        start =
            nextId root

        copyOf found =
            renumber start found |> Tuple.first

        insertAfter group =
            case indexOfChild id group.children of
                Just index ->
                    case List.drop index group.children |> List.head of
                        Just original ->
                            { group
                                | children =
                                    List.take (index + 1) group.children
                                        ++ [ copyOf original ]
                                        ++ List.drop (index + 1) group.children
                            }

                        Nothing ->
                            group

                Nothing ->
                    { group | children = List.map (duplicateIn insertAfter) group.children }

        duplicateIn insert child =
            case child of
                GroupRule inner ->
                    GroupRule (insert inner)

                other ->
                    other
    in
    case root of
        GroupRule group ->
            GroupRule (insertAfter group)

        other ->
            other


{-| Gives every node in the subtree a new id, counting up from `start`.
Returns the new tree and the next unused id.
-}
renumber : Int -> Rule -> ( Rule, Int )
renumber start rule =
    case rule of
        ConditionRule condition ->
            ( ConditionRule { condition | id = start }, start + 1 )

        GroupRule group ->
            let
                ( children, next ) =
                    List.foldl
                        (\child ( done, cursor ) ->
                            let
                                ( renumbered, after ) =
                                    renumber cursor child
                            in
                            ( done ++ [ renumbered ], after )
                        )
                        ( [], start + 1 )
                        group.children
            in
            ( GroupRule { group | id = start, children = children }, next )



-- RUNNING A RULE


{-| Reads a number the way people type it, with a decimal point or comma and
with separators between the thousands. Empty or unreadable text is `Nothing`, and
so is text that is a number in one language and another number in another.

    Rule.parseNumber "12.5" -- Just 12.5

    Rule.parseNumber "12,5" -- Just 12.5

    Rule.parseNumber "1 234,5" -- Just 1234.5

    Rule.parseNumber "1,234.5" -- Just 1234.5

    Rule.parseNumber "1.234,5" -- Just 1234.5

    Rule.parseNumber "-3" -- Just -3

    Rule.parseNumber "10.000" -- Nothing (ten, or ten thousand?)

    Rule.parseNumber "ten" -- Nothing

A rule is kept and read again later, by people who may write numbers another way,
so its operands are read without a language, and a rule means the same to all of
them:

  - Spaces, also non-breaking ones, separate thousands and are ignored. A
    leading `-` or `+` is the sign, and so is the minus sign `−` (U+2212) that
    `Klar.Format` writes.
  - If a number has both a point and a comma, the last one is the decimal
    separator and the other kind separates thousands, in groups of three digits:
    "1,234,567.89" and "1.234.567,89".
  - A separator that occurs more than once separates thousands, again in groups
    of three digits: "1,234,567" and "1.234.567" are 1234567, "1.2.3" is not a
    number.
  - A single separator is a decimal separator: "12.5", "12,5", "1234.567",
    "0.125". The exception is a point or a comma with one to three digits before
    it and exactly three after it, such as "1.234", "1,234" or "12.500": that is a
    thousand times more in English than in Norwegian (or the other way round), so
    it is not read. `validate` says how to write it instead.
  - An exponent such as "1e3" is read too. Other text ("12kg", "0x10"),
    "Infinity" and numbers too large for a `Float` are `Nothing`.

-}
parseNumber : String -> Maybe Float
parseNumber text =
    Match.parseNumber text


{-| Does the condition have everything it needs to filter? The arguments are the
field the condition is on and the condition. Its operator has to fit the field
(see `operatorsFor`), and every operand it needs has to be usable: a number that
`parseNumber` can read, an ISO date, a whole number of days that is not
negative, the key of a period, or text that is not blank (one choice is enough
for `IsAnyOf` and `IsNoneOf`).

`matches` ignores conditions that are not complete, as it ignores conditions on
unknown fields. Otherwise an operator that does not fit the field (from old or
hand-written JSON) or a negative number of days would silently filter out every
row.

-}
isComplete : Field row -> Condition -> Bool
isComplete field condition =
    let
        usable =
            usableOperand (fieldKind field) condition.operator
    in
    fitsField field condition
        && (case operandsOf condition.operator of
                NoOperand ->
                    True

                OneOperand ->
                    List.head condition.values |> Maybe.map usable |> Maybe.withDefault False

                TwoOperands ->
                    List.length condition.values >= 2 && List.all usable (List.take 2 condition.values)

                ManyOperands ->
                    List.any usable condition.values
           )


usableOperand : FieldKind -> Operator -> String -> Bool
usableOperand kind operator text =
    Match.usableOperand kind (toOp operator) text


isDayCount : Operator -> Bool
isDayCount operator =
    Op.isDayCount (toOp operator)


{-| Is the condition's operator one of the field's operators?
-}
fitsField : Field row -> Condition -> Bool
fitsField field condition =
    List.member condition.operator (fieldOperators field)


{-| Does this row satisfy the rule? The arguments are today's date, the fields,
the rule and the row. `today` is what the relative date operators (`InLastDays`,
`InPeriod` ...) count from; get it with `Date.fromPosix` ([Klar.Date](Klar-Date)).

    List.filter (Rule.matches today fields rule) orders

Given the first three arguments, `matches` prepares the rule once: it looks up
each field, leaves out what does not take part and reads the operands (numbers,
dates, day counts, text without case and diacritics). The function it returns
only reads the rows, so filtering 100 000 rows does that work once. Give it the
row outside a lambda, or name the function first: in
`List.filter (\row -> Rule.matches today fields rule row) rows` the rule is
prepared again for every row, which made a page with 3 000 rows take seconds.

    let
        keeps =
            Rule.matches today fields rule
    in
    List.length (List.filter keeps orders)

Conditions that are not complete (see `isComplete`) and conditions on fields
that are not in the list do not take part (`describe` marks the ones that are filled
in). A group is decided by the nodes that
do: with `All` they must all match, with `Any` one of them must, and a negated
group turns that around. A group in which nothing takes part lets every row
through, so an empty rule matches all rows.

Operands are compared in the way that fits the kind of the field:

  - Text ignores case, diacritics and surrounding spaces.
  - Numbers and dates compare by value, and `Between` and `NotBetween` include
    both ends (it does not matter which end is the lower one).
  - `InLastDays` with the operand 30 includes today and the 30 days before it;
    `InNextDays` goes forward from today in the same way. `MoreThanDaysAgo` with
    30 takes the days before those, `MoreThanDaysAhead` the days after the next 30.
  - A row without a value satisfies only `IsEmpty` and the negative operators:
    `IsNot`, `NotContains`, `NotBetween` and `IsNoneOf`.

-}
matches : Date -> List (Field row) -> Rule -> row -> Bool
matches today fields rule =
    case compile today fields rule of
        Just check ->
            check

        Nothing ->
            always True


{-| The rule as one test of a row: the fields are looked up and the operands are
read here, once. `Nothing` when nothing in the rule takes part.
-}
compile : Date -> List (Field row) -> Rule -> Maybe (row -> Bool)
compile today fields rule =
    case rule of
        ConditionRule condition ->
            fieldById fields condition.field
                |> Maybe.andThen
                    (\((Field data) as field) ->
                        if isComplete field condition then
                            let
                                prepared =
                                    Match.prepare today (fieldKind field) (toOp condition.operator) condition.values
                            in
                            Just (\row -> Match.test prepared (data.get row))

                        else
                            Nothing
                    )

        GroupRule group ->
            case List.filterMap (compile today fields) group.children of
                [] ->
                    Nothing

                checks ->
                    let
                        outcome =
                            case ( checks, group.combinator ) of
                                ( [ only ], _ ) ->
                                    only

                                ( _, All ) ->
                                    \row -> List.all (\check -> check row) checks

                                ( _, Any ) ->
                                    \row -> List.any (\check -> check row) checks
                    in
                    if group.negated then
                        Just (\row -> not (outcome row))

                    else
                        Just outcome



-- CHECKING A RULE


{-| A problem with one node of the rule, for showing next to it: the `nodeId`
of the group or condition, and a `message` in the language of the locale given
to `validate`.
-}
type alias Problem =
    { nodeId : Int
    , message : String
    }


{-| What is wrong with the rule, for showing next to the nodes that have a
problem, in the order of the tree. An empty list means that the rule is fine.

  - A condition on a field that is not in the list ("Choose a field").
  - An operator that does not fit the field.
  - An operand that is missing or cannot be read: not a number, not a date, not
    a whole number of days, not a period.
  - A choice that is no longer among the choices of the field (a saved rule
    can outlive a choice). A choice field with no choices yet, whose options
    are still loading, is not checked.
  - A `Between` or `NotBetween` whose ends are the wrong way round.
  - A group with nothing in it. The root group may be empty.

A node has at most one problem. The messages follow the locale.

    Rule.validate Locale.en fields rule
    -- [ { nodeId = 2, message = "Enter a valid number" } ]

-}
validate : Locale -> List (Field row) -> Rule -> List Problem
validate locale fields rule =
    validateNode locale fields True rule


validateNode : Locale -> List (Field row) -> Bool -> Rule -> List Problem
validateNode locale fields isRoot rule =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case rule of
        GroupRule group ->
            (if List.isEmpty group.children && not isRoot then
                [ { nodeId = group.id, message = pick "Gruppen er tom" "The group is empty" } ]

             else
                []
            )
                ++ List.concatMap (validateNode locale fields False) group.children

        ConditionRule condition ->
            case fieldById fields condition.field of
                Nothing ->
                    [ { nodeId = condition.id, message = pick "Velg et felt" "Choose a field" } ]

                Just field ->
                    case conditionProblem locale field condition of
                        Just message ->
                            [ { nodeId = condition.id, message = message } ]

                        Nothing ->
                            []


conditionProblem : Locale -> Field row -> Condition -> Maybe String
conditionProblem locale field condition =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }

        isRange =
            condition.operator == Between || condition.operator == NotBetween
    in
    if not (fitsField field condition) then
        Just (pick "Betingelsen passer ikke til feltet" "The operator does not fit the field")

    else if isComplete field condition then
        case fieldKind field of
            NumberKind ->
                case List.map parseNumber (List.take 2 condition.values) of
                    [ Just low, Just high ] ->
                        if isRange && low > high then
                            Just (pick "Fra-verdien kan ikke være større enn til-verdien" "The first value must not be larger than the second")

                        else
                            Nothing

                    _ ->
                        Nothing

            DateKind ->
                case List.map Date.fromIso (List.take 2 condition.values) of
                    [ Just low, Just high ] ->
                        if isRange && Date.compare low high == GT then
                            Just (pick "Fra-datoen kan ikke være etter til-datoen" "The start date must not be after the end date")

                        else
                            Nothing

                    _ ->
                        Nothing

            -- no choices yet (options that are still loading): nothing to check against
            ChoiceKind choices ->
                if List.isEmpty choices || List.all (\value -> List.any (\choice -> choice.value == value) choices) (usedOperands condition) then
                    Nothing

                else
                    Just (pick "Verdien finnes ikke lenger, velg en annen" "The value is no longer available, choose another")

            _ ->
                Nothing

    else
        Just
            (case fieldKind field of
                NumberKind ->
                    -- "10.000": say how to write it, which "a valid number" does not
                    condition.values
                        |> List.filterMap
                            (\value ->
                                case Number.readAnyLanguage value of
                                    Err Number.UnclearGrouping ->
                                        Number.failureText locale Number.UnclearGrouping

                                    _ ->
                                        Nothing
                            )
                        |> List.head
                        |> Maybe.withDefault (pick "Skriv inn et gyldig tall" "Enter a valid number")

                DateKind ->
                    if isDayCount condition.operator then
                        pick "Skriv inn et helt antall dager" "Enter a whole number of days"

                    else if condition.operator == InPeriod then
                        pick "Velg en periode" "Choose a period"

                    else
                        pick "Velg en gyldig dato" "Choose a valid date"

                ChoiceKind _ ->
                    pick "Velg en verdi" "Choose a value"

                _ ->
                    pick "Mangler verdi" "A value is missing"
            )


{-| The operands the operator of a condition reads: none, the first, the first
two, or every one that is not blank.
-}
usedOperands : Condition -> List String
usedOperands condition =
    case operandsOf condition.operator of
        NoOperand ->
            []

        OneOperand ->
            List.take 1 condition.values

        TwoOperands ->
            List.take 2 condition.values

        ManyOperands ->
            List.filter (\value -> String.trim value /= "") condition.values



-- IN WORDS


{-| The rule as a sentence, for a summary or a tooltip:

    Rule.describe Locale.en fields rule
    -- "Status is Paid and (Total > 100 or Country is “Norway”)"

A condition the user is still filling in (no operand yet, or one that cannot be
read) is left out, and so is a group with nothing to say. A rule with nothing left
reads "All rows". Groups inside the rule are put in
parentheses when they have more than one part, and a negated group reads
"not (...)". Text operands are put in quotation marks (see `quote`), choices
are written with their label and dates in the format of the locale.

The sentence says what `matches` does with the rule. A condition that is filled in
but that the fields do not know (a field that is not in the list, or an operator that
is not among the field's operators, see `withOperators`) does not take part in
`matches`, so it is written with what is known, the field's label or id, the operator
and the operands, and marked:

    Rule.describe Locale.en [] (Rule.allOf [ Rule.is "service" "web" ])
    -- "service is “web” (unknown condition, not applied)"

`matches` keeps every row for that rule. A saved rule that reads so was written with
other fields than the ones it is run with: `validate` says which node it is, and the
fields given to `describe` should be those the rule was made with (a silence or a
permission must not be saved while `validate` lists something).

A rule with no condition reads "All rows". Where the rows have a name of their own, ask first
and write the text you gave to `RuleBuilder.emptyText`.

-}
describe : Locale -> List (Field row) -> Rule -> String
describe locale fields rule =
    describeNode locale fields True rule |> Maybe.withDefault (Locale.pick locale { nb = "Alle rader", en = "All rows" })


describeNode : Locale -> List (Field row) -> Bool -> Rule -> Maybe String
describeNode locale fields isRoot rule =
    let
        pick nb en =
            Locale.pick locale { nb = nb, en = en }
    in
    case rule of
        ConditionRule condition ->
            case fieldById fields condition.field of
                Just field ->
                    if isComplete field condition then
                        Just (describeCondition locale field condition)

                    else if fitsField field condition then
                        Nothing

                    else
                        describeUnknown locale field condition

                Nothing ->
                    describeUnknown locale (assumedField condition) condition

        GroupRule group ->
            let
                parts =
                    List.filterMap (describeNode locale fields False) group.children

                joiner =
                    case group.combinator of
                        All ->
                            pick " og " " and "

                        Any ->
                            pick " eller " " or "

                body =
                    String.join joiner parts

                wrapped =
                    if List.length parts > 1 && not isRoot then
                        "(" ++ body ++ ")"

                    else
                        body
            in
            if List.isEmpty parts then
                Nothing

            else if group.negated then
                Just (pick "ikke (" "not (" ++ body ++ ")")

            else
                Just wrapped


{-| A condition `matches` leaves out because the fields do not know it: in words
when it is filled in, marked as not applied. Whether the operands could be read
does not matter, since nothing reads them.
-}
describeUnknown : Locale -> Field row -> Condition -> Maybe String
describeUnknown locale field condition =
    let
        written =
            List.filter (\value -> String.trim value /= "") condition.values

        filledIn =
            case operandsOf condition.operator of
                NoOperand ->
                    True

                TwoOperands ->
                    List.length written >= 2

                _ ->
                    not (List.isEmpty written)
    in
    if filledIn && String.trim condition.field /= "" then
        Just
            (describeCondition locale field { condition | values = written }
                ++ Locale.pick locale { nb = " (ukjent betingelse, brukes ikke)", en = " (unknown condition, not applied)" }
            )

    else
        Nothing


{-| A field that is not in the list, for its words: the id is its label, and its
kind is one whose operators have the condition's, so that a day count, a period or
a date is written as one.
-}
assumedField : Condition -> Field row
assumedField condition =
    let
        kind =
            [ TextKind, DateKind, NumberKind ]
                |> List.filter (\candidate -> List.member condition.operator (operatorsFor candidate))
                |> List.head
                |> Maybe.withDefault TextKind
    in
    bareField condition.field condition.field kind


{-| One condition as words: "Status is Paid", "Created in the last 30 days".
-}
describeCondition : Locale -> Field row -> Condition -> String
describeCondition locale field condition =
    let
        first =
            condition.values |> List.head |> Maybe.withDefault ""

        pick nb en =
            Locale.pick locale { nb = nb, en = en }

        -- "1 day", "30 days"
        days =
            case Match.dayCount first of
                Just 1 ->
                    pick "1 dag" "1 day"

                Just n ->
                    Format.int locale n ++ pick " dager" " days"

                Nothing ->
                    first

        label =
            fieldLabel field
    in
    case condition.operator of
        InLastDays ->
            label ++ pick " siste " " in the last " ++ days

        InNextDays ->
            label ++ pick " neste " " in the next " ++ days

        MoreThanDaysAgo ->
            label ++ pick " for mer enn " " more than " ++ days ++ pick " siden" " ago"

        MoreThanDaysAhead ->
            label ++ pick " om mer enn " " in more than " ++ days

        _ ->
            label ++ " " ++ operatorLabel locale (fieldKind field) condition.operator ++ operandText locale field condition


{-| Puts a text in the quotation marks of the locale: “Ada” for `Locale.en`, «Ada»
for `Locale.nb`. `describe` uses it for the operands of text fields.
-}
quote : Locale -> String -> String
quote locale text =
    Locale.pick locale { nb = "«" ++ text ++ "»", en = "“" ++ text ++ "”" }


operandText : Locale -> Field row -> Condition -> String
operandText locale field condition =
    let
        label value =
            case fieldKind field of
                ChoiceKind choices ->
                    choices
                        |> List.filter (\choice -> choice.value == value)
                        |> List.head
                        |> Maybe.map .label
                        |> Maybe.withDefault value

                DateKind ->
                    if condition.operator == InPeriod then
                        Vocabulary.periodLabel locale value

                    else
                        Date.fromIso value
                            |> Maybe.map (Format.date locale)
                            |> Maybe.withDefault value

                NumberKind ->
                    Match.numberWords locale value

                _ ->
                    value

        quoted value =
            case fieldKind field of
                TextKind ->
                    " " ++ quote locale value

                _ ->
                    " " ++ label value
    in
    case operandsOf condition.operator of
        NoOperand ->
            ""

        OneOperand ->
            condition.values |> List.head |> Maybe.map quoted |> Maybe.withDefault ""

        TwoOperands ->
            case condition.values of
                low :: high :: _ ->
                    " " ++ label low ++ " – " ++ label high

                _ ->
                    ""

        ManyOperands ->
            " " ++ String.join ", " (List.map label (List.filter (\value -> value /= "") condition.values))



-- JSON


{-| The rule as a server should get it: only what `matches` uses, with every
operand in one form. Conditions that are not complete or are on unknown fields
are left out, and so are groups with nothing left; numbers are written as
`String.fromFloat` writes them ("1 234,5" becomes "1234.5"), the ends of `Between` and `NotBetween` low first,
text trimmed, choices exactly as they are but sorted and without repeats, and only the operands the
operator reads are kept. The root is a group, numbered 0, 1, 2 ... from the top
down. `matches` gives the same rows for the settled rule as for the rule itself.

    Rule.settled fields rule |> Rule.encode

Send it with the rule that the user sees kept as it is: `settled` is for the
server, not for the editor (rule 7 of the library: what the user typed stays).

-}
settled : List (Field row) -> Rule -> Rule
settled fields rule =
    let
        children =
            case rule of
                GroupRule group ->
                    if group.negated then
                        settleNode fields rule |> Maybe.map List.singleton |> Maybe.withDefault []

                    else
                        List.filterMap (settleNode fields) group.children

                ConditionRule _ ->
                    settleNode fields rule |> Maybe.map List.singleton |> Maybe.withDefault []

        combinator =
            case rule of
                GroupRule group ->
                    if group.negated then
                        All

                    else
                        group.combinator

                ConditionRule _ ->
                    All
    in
    numbered (GroupRule { id = 0, combinator = combinator, negated = False, children = children })


settleNode : List (Field row) -> Rule -> Maybe Rule
settleNode fields rule =
    case rule of
        ConditionRule condition ->
            fieldById fields condition.field
                |> Maybe.andThen
                    (\field ->
                        if isComplete field condition then
                            Just (ConditionRule { condition | values = settledValues (fieldKind field) condition })

                        else
                            Nothing
                    )

        GroupRule group ->
            case List.filterMap (settleNode fields) group.children of
                [] ->
                    Nothing

                children ->
                    Just (GroupRule { group | children = children })


settledValues : FieldKind -> Condition -> List String
settledValues kind condition =
    let
        one text =
            case kind of
                NumberKind ->
                    parseNumber text |> Maybe.map String.fromFloat |> Maybe.withDefault text

                DateKind ->
                    if isDayCount condition.operator then
                        Match.dayCount text |> Maybe.map String.fromInt |> Maybe.withDefault text

                    else
                        Date.fromIso text |> Maybe.map Date.toIso |> Maybe.withDefault text

                -- a choice is a value of the field, exactly as `matches` compares it
                ChoiceKind _ ->
                    text

                _ ->
                    String.trim text

        lowFirst values =
            case ( kind, values ) of
                ( NumberKind, [ a, b ] ) ->
                    case ( parseNumber a, parseNumber b ) of
                        ( Just x, Just y ) ->
                            if x > y then
                                [ b, a ]

                            else
                                values

                        _ ->
                            values

                ( DateKind, [ a, b ] ) ->
                    if a > b then
                        [ b, a ]

                    else
                        values

                _ ->
                    values
    in
    case operandsOf condition.operator of
        NoOperand ->
            []

        OneOperand ->
            List.take 1 condition.values |> List.map one

        TwoOperands ->
            List.take 2 condition.values |> List.map one |> lowFirst

        ManyOperands ->
            condition.values
                |> List.filter (\value -> String.trim value /= "")
                |> List.map one
                |> Set.fromList
                |> Set.toList


{-| The values that a choice field must have for a row to match, read from the `Is`
and `IsAnyOf` conditions on it: for a server that takes one parameter per field
(`?status=open,pending`) instead of the whole rule. Give it the fields (as to
`matches`) and the id of the field.

    Rule.valuesOf fields "status"
        (Rule.allOf [ Rule.isAnyOf "status" [ "open", "pending" ], Rule.is "queue" "billing" ])
    -- Just [ "open", "pending" ]

    Rule.valuesOf fields "assignee" (Rule.allOf [ Rule.is "status" "open" ])
    -- Nothing

`Just values`: every row that `matches today fields rule` keeps has one of these
`Choice` values in the field. `Nothing`: the rule does not limit the field to a list
of values (send no filter for it); always `Nothing` for a field that is not a choice
field. The rule is read as `matches` reads it: what `matches` leaves out (a field not in
the list, an operator that is not among the field's operators, a condition that is not
complete) is left out here too. Several conditions on the field in "all of" keep the
values they share (`Just []` when they share none: no row matches); an "any of" group
limits the field only when each of its parts does (to all their values); a negated
group and the other operators limit nothing.

A server that filters with `valuesOf` alone gets every row the rule matches, and more
when the rule says something else (another operator, a negated group, "any of" across
two fields). Keep such a list to these conditions (`withOperators [ Is, IsAnyOf ]` on its
choice fields, and presets and saved views made of `allOf`, `is` and `isAnyOf`), or
send the whole rule: `encode (settled fields rule)`.

A text, number or date field has no list of values to send (a text `Is` compares without
case): read what the user typed in it with `conditionsOn`, which gives the conditions on
any field with their operators, as an "IP address contains" filter below.

-}
valuesOf : List (Field row) -> String -> Rule -> Maybe (List String)
valuesOf fields field rule =
    case limitOf fields field rule of
        Only values ->
            Just values

        _ ->
            Nothing


{-| The conditions on one field that every matching row satisfies, with any operator,
as the `settled` rule has them: for a server that takes parameters per field and
operator (`?status_ne=closed&due_empty=1&total_gte=100`) instead of the whole rule. Give
it the fields (as to `matches`) and the id of the field.

    Rule.conditionsOn fields "status"
        (Rule.allOf [ Rule.when "status" IsNoneOf [ "closed" ], Rule.when "due" IsEmpty [] ])
    -- [ { id = 1, field = "status", operator = IsNoneOf, values = [ "closed" ] } ]

    -- one parameter per condition: the operator's key, then its operands
    statusParams : List (Rule.Field row) -> Rule.Rule -> List ( String, String )
    statusParams available rule =
        Rule.conditionsOn available "status" rule
            |> List.map
                (\condition ->
                    case condition.operator of
                        IsNot ->
                            ( "status_ne", String.join "," condition.values )

                        IsNoneOf ->
                            ( "status_ne", String.join "," condition.values )

                        IsEmpty ->
                            ( "status_empty", "1" )

                        IsNotEmpty ->
                            ( "status_empty", "0" )

                        _ ->
                            ( "status", String.join "," condition.values )
                )

A text field works the same way: the operand is what the user typed, trimmed. For a
filter bar field that only offers "contains", the parameter is its operand:

    -- Rule.textField "ip" "IP address" .ip |> Rule.withOperators [ Contains ]
    -- ?ip=10.0.  for the chip "IP address contains 10.0."
    ipParameter : List (Rule.Field row) -> Rule.Rule -> List ( String, String )
    ipParameter available rule =
        Rule.conditionsOn available "ip" rule
            |> List.concatMap (\condition -> List.map (Tuple.pair "ip") condition.values)

The conditions are those of `settled fields rule` (complete, on a known field, with an
operator of the field, operands in one form: `IsEmpty` with none, `Between` low first),
in the order of the rule, ids of the settled rule. A condition counts when every group
above it is "all of" and not negated (a group with one part counts as that part); a
condition inside an "any of" group of several parts, or under a negated group, is left
out, since a row can match without it. So a server that filters with these alone gets
every row the rule matches, and more when the rule says something else: keep such a
list to "all of" (the filter bar's own rule is one), or send the whole rule,
`encode (settled fields rule)`. For a choice field limited to values across "any of",
`valuesOf` reads that too.

-}
conditionsOn : List (Field row) -> String -> Rule -> List Condition
conditionsOn fields field rule =
    requiredOn field (settled fields rule)


{-| The conditions on `field` that a row must satisfy for the (settled) node to match.
-}
requiredOn : String -> Rule -> List Condition
requiredOn field node =
    case node of
        ConditionRule condition ->
            if condition.field == field then
                [ condition ]

            else
                []

        GroupRule group ->
            if group.negated then
                []

            else
                case ( group.combinator, group.children ) of
                    ( _, [ only ] ) ->
                        requiredOn field only

                    ( All, children ) ->
                        List.concatMap (requiredOn field) children

                    ( Any, _ ) ->
                        []


{-| What one node says of one field: nothing (`Ignored`, a node that `matches`
leaves out), no limit (`Free`) or the values a matching row has (`Only`).
-}
type Limit
    = Ignored
    | Free
    | Only (List String)


{-| A condition takes part exactly when `compile` uses it (`fieldById` and
`isComplete`). A choice compares as `Match.test` compares it: `Is` with the first
operand as it is, `IsAnyOf` with every operand as it is (a row's choice is never "",
which is a missing value, so only "" is left out).
-}
limitOf : List (Field row) -> String -> Rule -> Limit
limitOf fields field rule =
    case rule of
        ConditionRule condition ->
            case fieldById fields condition.field of
                Nothing ->
                    Ignored

                Just found ->
                    if not (isComplete found condition) then
                        Ignored

                    else if condition.field /= field then
                        Free

                    else
                        case ( fieldKind found, condition.operator ) of
                            ( ChoiceKind _, Is ) ->
                                Only (List.take 1 condition.values)

                            ( ChoiceKind _, IsAnyOf ) ->
                                Only (unique (List.filter ((/=) "") condition.values))

                            _ ->
                                Free

        GroupRule group ->
            case List.filter ((/=) Ignored) (List.map (limitOf fields field) group.children) of
                [] ->
                    Ignored

                [ only ] ->
                    if group.negated then
                        Free

                    else
                        only

                limits ->
                    if group.negated then
                        Free

                    else
                        case group.combinator of
                            All ->
                                List.foldl bothLimits Free limits

                            Any ->
                                List.foldl eitherLimit (Only []) limits


{-| Two limits that must both hold.
-}
bothLimits : Limit -> Limit -> Limit
bothLimits next acc =
    case ( acc, next ) of
        ( Only have, Only more ) ->
            Only (List.filter (\value -> List.member value more) have)

        ( Only _, _ ) ->
            acc

        _ ->
            next


{-| Two limits of which one must hold.
-}
eitherLimit : Limit -> Limit -> Limit
eitherLimit next acc =
    case ( acc, next ) of
        ( Only have, Only more ) ->
            Only (unique (have ++ more))

        _ ->
            Free


{-| The rule as JSON, for storing it or sending it to a backend. The ids of the
nodes are not written; `decoder` gives the nodes new ones. For a server that
filters, encode the `settled` rule.

    Encode.encode 0 (Rule.encode rule)
    -- {"type":"group","combinator":"all","not":false,"children":[
    --     {"type":"condition","field":"total","operator":"gt","values":["100"]}
    -- ]}

A group has a `type` ("group"), a `combinator` ("all" or "any"), `not` (a
boolean) and `children`. A condition has a `type` ("condition"), a `field`, an
`operator` and `values` (a list of texts).

The operator is written as a short key. For most operators it is the name of the
constructor with a lowercase first letter: "is", "isNot", "startsWith",
"notBetween", "onOrBefore", "inLastDays", "moreThanDaysAgo", "inPeriod". The
others are "lt", "lte", "gt" and "gte" (the number comparisons), "anyOf" and
"noneOf", "empty" and "notEmpty", "true" and "false". Equality is "is" and
"isNot" for numbers too.

-}
encode : Rule -> Encode.Value
encode rule =
    case rule of
        GroupRule group ->
            Encode.object
                [ ( "type", Encode.string "group" )
                , ( "combinator"
                  , Encode.string
                        (case group.combinator of
                            All ->
                                "all"

                            Any ->
                                "any"
                        )
                  )
                , ( "not", Encode.bool group.negated )
                , ( "children", Encode.list encode group.children )
                ]

        ConditionRule condition ->
            Encode.object
                [ ( "type", Encode.string "condition" )
                , ( "field", Encode.string condition.field )
                , ( "operator", Encode.string (operatorKey condition.operator) )
                , ( "values", Encode.list Encode.string condition.values )
                ]


{-| Reads a rule from the JSON that `encode` writes, and gives every node a
fresh id: 0 for the root, then counting up from the top down.

    Decode.decodeString Rule.decoder text

`not` may be left out of a group (meaning false), `values` may be left out of a
condition (meaning none), and a `combinator` other than "any" is read as "all".
The keys "eq" and "neq" of earlier versions are read as `Is` and `IsNot`. An
unknown `type` or operator makes the decoder fail.

Groups nested more than 32 deep are refused (nobody writes that, and it keeps a
hostile text from running the decoder out of stack). Check a limit of your own
with `depth`.

-}
decoder : Decoder Rule
decoder =
    Decode.map (\rule -> renumber 0 rule |> Tuple.first) (ruleDecoder 32)


ruleDecoder : Int -> Decoder Rule
ruleDecoder levels =
    Decode.field "type" Decode.string
        |> Decode.andThen
            (\kind ->
                case kind of
                    "group" ->
                        if levels <= 0 then
                            Decode.fail "The groups are nested too deeply"

                        else
                            Decode.map3
                                (\combinator negated children ->
                                    GroupRule { id = 0, combinator = combinator, negated = negated, children = children }
                                )
                                (Decode.field "combinator" Decode.string
                                    |> Decode.map
                                        (\text ->
                                            if text == "any" then
                                                Any

                                            else
                                                All
                                        )
                                )
                                (Decode.oneOf [ Decode.field "not" Decode.bool, Decode.succeed False ])
                                (Decode.field "children" (Decode.list (Decode.lazy (\_ -> ruleDecoder (levels - 1)))))

                    "condition" ->
                        Decode.map3
                            (\field operator values ->
                                ConditionRule { id = 0, field = field, operator = operator, values = values }
                            )
                            (Decode.field "field" Decode.string)
                            (Decode.field "operator" Decode.string
                                |> Decode.andThen
                                    (\key ->
                                        case operatorFromKey key of
                                            Just operator ->
                                                Decode.succeed operator

                                            Nothing ->
                                                Decode.fail ("Unknown operator: " ++ key)
                                    )
                            )
                            valuesDecoder

                    other ->
                        Decode.fail ("Unknown rule type: " ++ other)
            )


{-| The operands of a condition. They may be left out (an operator without
operands, JSON written by hand), but when they are there they must be texts.
-}
valuesDecoder : Decoder (List String)
valuesDecoder =
    Decode.maybe (Decode.field "values" Decode.value)
        |> Decode.andThen
            (\present ->
                case present of
                    Just _ ->
                        Decode.field "values" (Decode.oneOf [ Decode.null [], Decode.list Decode.string ])

                    Nothing ->
                        Decode.succeed []
            )
