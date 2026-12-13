module Klar.Form.Core exposing (..)

{-| The implementation of the form model. It is not exposed: `Klar.Form`,
`Klar.Form.Spec` and `Klar.Form.Check` are its public faces, and their types are
aliases of the types defined here. Everything is in one module because the
declaration, the state and the views share the same private types (`Raw`,
`Slot`, `Def`); the three public modules only carry the documentation and decide
what an application sees.
-}

import Dict exposing (Dict)
import File exposing (File)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.FileDrop as FileDrop
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Quantity as Quantity
import Klar.Locale as Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money exposing (Currency, Money)
import Klar.MoneyInput as MoneyInput
import Klar.MultiSelect as MultiSelect
import Klar.NumberInput as NumberInput
import Klar.QuantityInput as QuantityInput
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.RuleBuilder as RuleBuilder
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Select.Option as Option
import Klar.Settings as Settings
import Klar.Slider as Slider
import Klar.Stepper as Stepper
import Klar.Switch as Switch
import Klar.TagInput as TagInput
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.TimePicker as TimePicker
import Klar.Validate as Validate
import Set exposing (Set)



-- TYPES


type Form step fields values
    = Form
        { prefix : String
        , steps : List (StepInfo step)
        , defsAt : String -> List Def
        , fieldsAt : String -> fields
        , readAt : String -> Locale -> Data -> Result (List Found) values
        , conditionsAt : String -> List Condition
        , liveAt : String -> Locale -> Data -> List Found
        }


{-| A condition on a field, declared with `shownWhen` or `requiredWhen`: the
field it is about and whether it holds for the data now.
-}
type alias Condition =
    { key : String
    , kind : ConditionKind
    , holds : Data -> Bool
    }


type ConditionKind
    = ShownWhen
    | RequiredWhen


type alias StepInfo step =
    { step : step
    , label : String
    }


type State step
    = State Data


type alias Data =
    { slots : Dict String Slot
    , baseline : Dict String Raw
    , touched : Set String
    , server : Dict String String
    , outside : List Outside
    , current : Int
    , attempted : Set Int
    , submission : Submission.State
    , submitted : Maybe (Dict String Raw)
    , rowNotes : Dict String RowNote
    }


{-| The last change to the rows of a group, for its status line: the position (from

1.  of the row that was added, removed or moved to.

-}
type RowNote
    = RowAdded Int
    | RowRemoved Int
    | RowMoved Int


type alias Outside =
    { field : String
    , label : String
    , message : String
    , step : Maybe Int
    }


type Msg
    = Typed String String
    | Left String
    | Edited String Raw
    | SelectMsg String (Select.Msg String)
    | MultiMsg String (MultiSelect.Msg String)
    | NumberMsg String NumberInput.Msg
    | TagsMsg String TagInput.Msg
    | FilesMsg String FileDrop.Msg
    | RuleMsg String RuleBuilder.Msg
    | DateMsg String DatePicker.Msg
    | TimeMsg String TimePicker.Msg
    | DateTimeMsg String DateTimePicker.Msg
    | PeriodMsg String DateRangePicker.Msg
    | MoneyMsg String MoneyInput.Msg
    | MaskedMsg String MaskedInput.Msg
    | QuantityMsg String Locale QuantityInput.Msg
    | MarkdownMsg String MarkdownEditor.Msg
    | Picked String String
    | Slid String Float
    | Toggled String Bool
    | AddRow String
    | RemoveRow String Int
    | MoveRow String Int Int
    | GoStep Int
    | FocusField Int String
    | NoOp
    | SubmissionMsg Submission.Msg


{-| A handle to one field. The type says what the value looks like while it is
edited: `String` for a text, `Maybe id` for a choice, `List id` for several,
`Maybe Float` for a number, `Bool` for a switch, `List String` for tags and a
list of files for files. Get the handles from `fields form`; there is no other
way to make one.
-}
type Field control
    = Field
        { key : String
        , label : String
        , empty : control
        , toRaw : control -> Raw
        , fromData : Data -> control
        , plan : Maybe RowsPlan
        }


type Rows rowFields
    = Rows (List rowFields)


type alias Problem step =
    { field : String
    , label : String
    , message : String
    , step : Maybe step
    }


type alias Found =
    { field : String
    , target : String
    , label : String
    , message : String
    }


type Spec control output
    = Spec (SpecData control output)


type alias SpecData control output =
    { label : String
    , serverKey : Maybe String
    , hint : Maybe String
    , required : Bool
    , empty : control
    , toRaw : control -> Raw
    , fromData : String -> Data -> control
    , limits : Limits
    , rows : Maybe RowsPlan
    , few : Locale -> Int -> String
    , read : String -> Locale -> Data -> Result (List Found) output
    , reword : Maybe ((Locale -> String) -> Spec control output)
    }


{-| What the control of a field needs from the declaration: the limits and decimals
of a number, the earliest and latest date, the lowest and highest amount, the
currency of an amount and the mask of an identifier. The limits of dates and
amounts are checked by `limitProblems`, from these values.
-}
type alias Limits =
    { min : Maybe Float
    , max : Maybe Float
    , decimals : Maybe Int
    , earliest : Maybe Date
    , latest : Maybe Date
    , lowest : Maybe Money
    , highest : Maybe Money
    , currency : Maybe Currency
    , mask : Maybe MaskedInput.Mask
    }


type Builder step fields values
    = Builder
        { prefix : String
        , used : Set String
        , steps : List (StepInfo step)
        , current : Int
        , makers : List (String -> Def)
        , fieldsAt : String -> fields
        , readAt : String -> Locale -> Data -> Result (List Found) values
        , conditionsAt : String -> List Condition
        , liveAt : String -> Locale -> Data -> List Found
        }


type View msg
    = View
        { toMsg : Msg -> msg
        , locale : Locale
        , prefix : String
        , defs : Dict String Def
        , slots : Dict String Slot
        , byField : Dict String String
        , rowNotes : Dict String RowNote
        , listed : List Listed
        , stepInfo : List { label : String, failed : Bool }
        , current : Int
        , anchor : Maybe String
        , hidden : Set String
        , submitting : Bool
        }


type alias Listed =
    { field : String
    , label : String
    , message : String
    , step : Int
    }


{-| The value of a field as the form compares and stores it.
-}
type Raw
    = RText String
    | RKey (Maybe String)
    | RKeys (List String)
    | RNumber (Maybe Float)
    | RUnreadable
    | RBool Bool
    | RTags (List String)
    | RFiles (List FileDrop.FileInfo) Bool
    | RRule Rule.Rule
    | RRows (List Int)
    | RDate (Maybe Date)
    | RPeriod (Maybe ( Date, Date ))
    | RTime (Maybe Int)
    | RDateTime (Maybe ( Date, Int ))
    | RMoney (Maybe Money)
    | RMasked (Maybe String)
    | RQuantity (Maybe Float) (Maybe String)


type Slot
    = SText String
    | SSelect (Select.State String)
    | SMulti (MultiSelect.State String)
    | SNumber NumberInput.State
    | STags TagInput.State
    | SFiles FileDrop.State
    | SRule RuleBuilder.State
    | SToggle Bool
    | SRows { order : List Int, next : Int }
    | SDate DatePicker.State
    | SPeriod DateRangePicker.State
    | STime TimePicker.State
    | SDateTime DateTimePicker.State
    | SMoney MoneyInput.State
    | SMasked MaskedInput.State
    | SMarkdown MarkdownEditor.State
    | SQuantity QuantitySlot


{-| A quantity and the language its text was last typed in. `Nothing`: the text
was written by the form from a number (`set`, `revert`), as `writtenAmount`
writes it, and is shown in the language of the view until the user types.
-}
type alias QuantitySlot =
    { state : Quantity.State, locale : Maybe Locale }


{-| What the form knows about one field without knowing its types.
-}
type alias Def =
    { key : String
    , serverKey : String
    , label : String
    , hint : Maybe String
    , required : Bool
    , initial : Raw
    , limits : Limits
    , step : Int
    , rows : Maybe RowsPlan
    }


{-| A repeating group: what one row is, as a function of the prefix of the
row's DOM ids.
-}
type RowsPlan
    = RowsPlan
        { item : String
        , minimum : Int
        , maximum : Maybe Int
        , defsAt : String -> List Def
        , conditionsAt : String -> List Condition
        , liveAt : String -> Locale -> Data -> List Found
        }


type Origin
    = FromRule
    | FromServer
    | FromOutside


type alias Diagnosis =
    { field : String
    , target : String
    , label : String
    , message : String
    , step : Int
    , origin : Origin
    }



-- DECLARING


{-| Starts a declaration. The text is the prefix of the DOM ids of the fields
(`"supplier"` gives `supplier-name`, `supplier-legal-name` ...) and of the
summary; it must be different for every form on the page. The other two
arguments are the record constructors `Fields` and `Values`. (A form that is
only used as the rows of another form gets its prefix from the group: the text
is not used.)

    Fm.define "supplier" Fields Values
        |> Fm.with (Fm.text "Name")
        |> Fm.build

-}
define : String -> fields -> values -> Builder step fields values
define prefix fieldsConstructor valuesConstructor =
    Builder
        { prefix = prefix
        , used = Set.empty
        , steps = []
        , current = 0
        , makers = []
        , fieldsAt = \_ -> fieldsConstructor
        , readAt = \_ _ _ -> Ok valuesConstructor
        , conditionsAt = \_ -> []
        , liveAt = \_ _ _ -> []
        }


with : Spec control output -> Builder step (Field control -> f) (output -> v) -> Builder step f v
with (Spec spec) (Builder b) =
    let
        local =
            uniqueLocal spec.label b.used

        keyAt prefix =
            prefix ++ "-" ++ local

        maker prefix =
            { key = keyAt prefix
            , serverKey = Maybe.withDefault local spec.serverKey
            , label = spec.label
            , hint = spec.hint
            , required = spec.required
            , initial = spec.toRaw spec.empty
            , limits = spec.limits
            , step = b.current
            , rows = spec.rows
            }

        handleAt prefix =
            Field
                { key = keyAt prefix
                , label = spec.label
                , empty = spec.empty
                , toRaw = spec.toRaw
                , fromData = spec.fromData (keyAt prefix)
                , plan = spec.rows
                }

        readAt prefix locale data =
            case ( b.readAt prefix locale data, spec.read (keyAt prefix) locale data ) of
                ( Ok constructor, Ok output ) ->
                    Ok (constructor output)

                ( Err found, Ok _ ) ->
                    Err found

                ( Ok _, Err found ) ->
                    Err found

                ( Err before, Err found ) ->
                    Err (before ++ found)
    in
    Builder
        { prefix = b.prefix
        , used = Set.insert local b.used
        , steps = b.steps
        , current = b.current
        , makers = maker :: b.makers
        , fieldsAt = \prefix -> b.fieldsAt prefix (handleAt prefix)
        , readAt = readAt
        , conditionsAt = b.conditionsAt
        , liveAt = b.liveAt
        }


{-| The fields that follow are on this step. The step is a value of the
application's own type, and the text is its label in the stepper and in the
review list. Declare the steps in order, before their fields. A step with no
fields of its own is the review step: its summary lists every problem of every
step.

    Fm.define "supplier" Fields Values
        |> Fm.step Company "Company"
        |> Fm.with (Fm.text "Name" |> Fm.required)
        |> Fm.step Review "Review"
        |> Fm.build

-}
step : step -> String -> Builder step fields values -> Builder step fields values
step value label (Builder b) =
    Builder
        { b
            | steps = b.steps ++ [ { step = value, label = label } ]
            , current = List.length b.steps
        }


{-| A rule over several fields, run when every field of the form is valid on its
own. On a form with steps that means it shows up when the last step is reached;
a rule that belongs to one step goes on the field (`rule`, for a list of rows) or
on the sub-form of a group, which is checked row by row. It
gets the handles, the state (to find the rows of a group with `rowFields`) and
the values, and returns the problems it finds, each tied to a field with
`problem`. Put it last, after the `with` calls: it is a compile error before.

    Fm.define "supplier" Fields Values
        |> Fm.with (Fm.rows { label = "Contacts", item = "Contact" } contact)
        |> Fm.check
            (\f state _ ->
                Fm.rowFields f.contacts state
                    |> List.filter (\row -> Fm.get row.primary state)
                    |> List.drop 1
                    |> List.map (\row -> Fm.problem row.primary "Only one contact can be the primary.")
            )
        |> Fm.build

-}
check : (fields -> State step -> values -> List (Problem step)) -> Builder step fields values -> Builder step fields values
check verdict (Builder b) =
    Builder
        { b
            | readAt =
                \prefix locale data ->
                    case b.readAt prefix locale data of
                        Ok values ->
                            case verdict (b.fieldsAt prefix) (State data) values of
                                [] ->
                                    Ok values

                                found ->
                                    Err (List.map (\p -> { field = p.field, target = p.field, label = p.label, message = p.message }) found)

                        Err found ->
                            Err found
        }


{-| The field is part of the form only while the condition holds: a VAT number
for a company, a delivery address when "ship elsewhere" is on. While it does not,
the field is not drawn (its view is empty), its problems are left out, and the
values get its empty value (`Nothing`, `[]`, `False`), whatever was typed in it.
What was typed is kept, so it comes back when the condition holds again.
Declare such a field without `required`, so that its output can be empty, and
add `requiredWhen` with the same condition to require it while it is shown. Put
it after the `with` calls, like `check`.

    Fm.define "customer" Fields Values
        |> Fm.with (Fm.choice kindIds "Customer kind" |> Fm.required)
        |> Fm.with (Fm.masked MaskedInput.norwegianOrganisationNumber "Organisation number")
        |> Fm.shownWhen isCompany .organisationNumber
        |> Fm.requiredWhen isCompany .organisationNumber
        |> Fm.build

    isCompany : Fields -> Fm.State () -> Bool
    isCompany handles state =
        Fm.get handles.kind state == Just Company

-}
shownWhen : (fields -> State step -> Bool) -> (fields -> Field c) -> Builder step fields values -> Builder step fields values
shownWhen holds pick =
    addCondition ShownWhen holds pick


{-| The field is required while the condition holds: it gets the `*` of a
required field, and an empty value is the problem "Required". Its output keeps
its type (declare it without `required`, so it can be empty when the condition
does not hold). Put it after the `with` calls; see `shownWhen`.
-}
requiredWhen : (fields -> State step -> Bool) -> (fields -> Field c) -> Builder step fields values -> Builder step fields values
requiredWhen holds pick =
    addCondition RequiredWhen holds pick


addCondition : ConditionKind -> (fields -> State step -> Bool) -> (fields -> Field c) -> Builder step fields values -> Builder step fields values
addCondition kind holds pick (Builder b) =
    let
        conditionAt prefix =
            let
                handles =
                    b.fieldsAt prefix

                (Field field) =
                    pick handles
            in
            { key = field.key, kind = kind, holds = \data -> holds handles (State data) }
    in
    Builder { b | conditionsAt = \prefix -> b.conditionsAt prefix ++ [ conditionAt prefix ] }


{-| A rule over several fields that runs at once, without waiting for the rest of
the form: "the end date is after the start date", "the confirmation matches the
email". It gets the locale, the handles and the state, reads the fields with
`get` (so it sees `Nothing` for an empty field and says nothing then), and
returns the problems it finds, each tied to a field with `problem`. A problem
belongs to the step of its field: it shows there once the field was left or
edited, and it keeps the user on that step. Use `check` instead for a rule that
needs the whole record of values. Put it after the `with` calls.

    Fm.define "booking" Fields Values
        |> Fm.with (Fm.date "From" |> Fm.required)
        |> Fm.with (Fm.date "To" |> Fm.required)
        |> Fm.checkFields
            (\locale f state ->
                case ( Fm.get f.from state, Fm.get f.to state ) of
                    ( Just from, Just to ) ->
                        if Date.compare to from == LT then
                            [ Fm.problem f.to (Locale.pick locale { nb = "Til kan ikke være før fra", en = "To cannot be before from" }) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Fm.build

-}
checkFields : (Locale -> fields -> State step -> List (Problem step)) -> Builder step fields values -> Builder step fields values
checkFields verdict (Builder b) =
    Builder
        { b
            | liveAt =
                \prefix locale data ->
                    b.liveAt prefix locale data
                        ++ (verdict locale (b.fieldsAt prefix) (State data)
                                |> List.map (\p -> { field = p.field, target = p.field, label = p.label, message = p.message })
                           )
        }


build : Builder step fields values -> Form step fields values
build (Builder b) =
    Form
        { prefix = b.prefix
        , steps = b.steps
        , defsAt = \prefix -> List.map (\make_ -> make_ prefix) (List.reverse b.makers)
        , fieldsAt = b.fieldsAt
        , readAt = b.readAt
        , conditionsAt = b.conditionsAt
        , liveAt = b.liveAt
        }


fields : Form step fields values -> fields
fields (Form form) =
    form.fieldsAt form.prefix


uniqueLocal : String -> Set String -> String
uniqueLocal label used =
    let
        base =
            slug label

        free n =
            let
                candidate =
                    base ++ "-" ++ String.fromInt n
            in
            if Set.member candidate used then
                free (n + 1)

            else
                candidate
    in
    if Set.member base used then
        free 2

    else
        base


{-| The label as the last part of a DOM id: lowercase words joined with `-`
(`Legal name` gives `legal-name`), other characters encoded by `Internal.sanitizeId`.
Two labels may give the same slug; `uniqueLocal` tells their ids apart.
-}
slug : String -> String
slug label =
    let
        parts =
            label
                |> String.toLower
                |> String.words
                |> String.join "-"
                |> Internal.sanitizeId
                |> String.split "-"
                |> List.filter (\part -> part /= "")
    in
    if List.isEmpty parts then
        "field"

    else
        String.join "-" parts


rowPrefix : String -> Int -> String
rowPrefix key id =
    key ++ "-" ++ String.fromInt id



-- KINDS


text : String -> Spec String (Maybe String)
text label =
    make label
        ""
        RText
        (\raw ->
            case raw of
                RText value ->
                    Just value

                _ ->
                    Nothing
        )
        (\_ value ->
            if String.trim value == "" then
                Ok Nothing

            else
                Ok (Just (String.trim value))
        )


{-| A number. Empty is `Nothing`. Add `required`, `range` or `whole`.
-}
number : String -> Spec (Maybe Float) (Maybe Float)
number label =
    make label
        Nothing
        RNumber
        (\raw ->
            case raw of
                RNumber value ->
                    Just value

                RUnreadable ->
                    Just Nothing

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| One of the application's values, chosen in a `select`. Empty is `Nothing`.
Add `required` to get the id itself.
-}
choice : Ids id -> String -> Spec (Maybe id) (Maybe id)
choice codec label =
    make label
        Nothing
        (\value -> RKey (Maybe.map (Ids.toKey codec) value))
        (\raw ->
            case raw of
                RKey Nothing ->
                    Just Nothing

                RKey (Just key) ->
                    Maybe.map Just (Ids.fromKey codec key)

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| Several of the application's values, chosen in a `multiSelect`, in the order
they were chosen. Empty is `[]`. Add `atLeast 1` to make it required.
-}
choices : Ids id -> String -> Spec (List id) (List id)
choices codec label =
    make label
        []
        (\values -> RKeys (List.map (Ids.toKey codec) values))
        (\raw ->
            case raw of
                RKeys keys ->
                    Just (List.filterMap (Ids.fromKey codec) keys)

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| An on/off choice, drawn by `switch`. Off is the empty value.
-}
toggle : String -> Spec Bool Bool
toggle label =
    make label
        False
        RBool
        (\raw ->
            case raw of
                RBool value ->
                    Just value

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| Free-form tags, drawn by `tagInput`: type a word, press Enter, get a chip. The
order is the order they were added. Empty is `[]`. Add `atLeast 1` to make it
required, and give the delimiters, the limit and a rule for a single tag to the
view (`TagInput.delimiters`, `TagInput.maxTags`, `TagInput.validate`).

    Fm.tags "Certifications" |> Fm.atLeast 1

-}
tags : String -> Spec (List String) (List String)
tags label =
    let
        (Spec spec) =
            make label
                []
                RTags
                (\raw ->
                    case raw of
                        RTags value ->
                            Just value

                        _ ->
                            Nothing
                )
                (\_ value -> Ok value)
    in
    Spec { spec | few = \locale n -> Locale.pick locale { nb = "Legg til minst " ++ String.fromInt n, en = "Add at least " ++ String.fromInt n } }


{-| Files the user chose or dropped, drawn by `fileDrop`. Empty is `[]`. Files the
drop zone refused (wrong type, too large) are not in the value; while one of
them is still listed the field has the problem "Remove the refused file". Add
`atLeast 1` to require a file, or `one` for a single file (`one |> required`
for a file that must be there). The size and type limits belong to the view
(`FileDrop.accept`, `FileDrop.maxSize`).

    Fm.files "Signed contract" |> Fm.one |> Fm.required

-}
files : String -> Spec (List FileDrop.FileInfo) (List FileDrop.FileInfo)
files label =
    let
        (Spec spec) =
            make label
                []
                (\value -> RFiles value False)
                (\raw ->
                    case raw of
                        RFiles value _ ->
                            Just value

                        _ ->
                            Nothing
                )
                (\_ value -> Ok value)
    in
    Spec { spec | few = \locale n -> Locale.pick locale { nb = "Legg ved minst " ++ String.fromInt n, en = "Attach at least " ++ String.fromInt n } }


{-| A date, typed or picked in a calendar, drawn by `datePicker`. Empty is
`Nothing`. Add `required`, `minDate` or `maxDate`. Text that is not a date is
the problem "Invalid date" until it is fixed.
-}
date : String -> Spec (Maybe Date) (Maybe Date)
date label =
    makeRefusing (\locale -> Locale.pick locale { nb = "Ugyldig dato", en = "Invalid date" })
        label
        Nothing
        RDate
        (\raw ->
            case raw of
                RDate value ->
                    Just value

                RUnreadable ->
                    Just Nothing

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| A time of day, typed or picked from a list, drawn by `timePicker`. Empty is
`Nothing`. Text that is not a time is the problem "Invalid time" until it is fixed.
-}
time : String -> Spec (Maybe TimePicker.Time) (Maybe TimePicker.Time)
time label =
    makeRefusing (\locale -> Locale.pick locale { nb = "Ugyldig klokkeslett", en = "Invalid time" })
        label
        Nothing
        (\value -> RTime (Maybe.map TimePicker.toMinutes value))
        (\raw ->
            case raw of
                RTime value ->
                    Just (Maybe.map TimePicker.fromMinutes value)

                RUnreadable ->
                    Just Nothing

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| A date with a time of day, drawn by `dateTimePicker`. Empty is `Nothing`.
Text that is not a date and a time is the problem "Invalid date or time" until it
is fixed.
-}
dateTime : String -> Spec (Maybe DateTimePicker.DateTime) (Maybe DateTimePicker.DateTime)
dateTime label =
    makeRefusing (\locale -> Locale.pick locale { nb = "Ugyldig dato eller klokkeslett", en = "Invalid date or time" })
        label
        Nothing
        (\value -> RDateTime (Maybe.map (\moment -> ( moment.date, TimePicker.toMinutes moment.time )) value))
        (\raw ->
            case raw of
                RDateTime value ->
                    Just (Maybe.map (\( day, minutes ) -> { date = day, time = TimePicker.fromMinutes minutes }) value)

                RUnreadable ->
                    Just Nothing

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| A period from one date to another, both included, drawn by
`dateRangePicker`. Empty is `Nothing`. Add `required`. Text that is not a date,
or an end before the start, is the problem "Invalid period" until it is fixed.
-}
dateRange : String -> Spec (Maybe ( Date, Date )) (Maybe ( Date, Date ))
dateRange label =
    makeRefusing (\locale -> Locale.pick locale { nb = "Ugyldig periode", en = "Invalid period" })
        label
        Nothing
        RPeriod
        (\raw ->
            case raw of
                RPeriod value ->
                    Just value

                RUnreadable ->
                    Just Nothing

                _ ->
                    Nothing
        )
        (\_ value -> Ok value)


{-| An amount of money in one currency, drawn by `moneyInput`. Empty is
`Nothing`. A negative amount is refused unless `minMoney` is below zero. Add
`required`, `minMoney` or `maxMoney`.
-}
money : Currency -> String -> Spec (Maybe Money) (Maybe Money)
money currency label =
    let
        (Spec spec) =
            makeRefusing (\locale -> Locale.pick locale { nb = "Må være et gyldig beløp", en = "Must be an amount" })
                label
                Nothing
                RMoney
                (\raw ->
                    case raw of
                        RMoney value ->
                            Just value

                        RUnreadable ->
                            Just Nothing

                        _ ->
                            Nothing
                )
                (\_ value -> Ok value)

        limits =
            spec.limits
    in
    Spec { spec | limits = { limits | currency = Just currency } }


{-| An identifier with a fixed shape (an organisation number, an IBAN, a postal
code), drawn by `maskedInput`. The value is the identifier without separators
(`MaskedInput.value`); empty is `Nothing`. An identifier that is not complete
or has a wrong check digit is the problem "Incomplete or invalid" until it is
fixed. Add `required`.
-}
masked : MaskedInput.Mask -> String -> Spec (Maybe String) (Maybe String)
masked mask label =
    let
        (Spec spec) =
            makeRefusing (\locale -> Locale.pick locale { nb = "Ufullstendig eller ugyldig", en = "Incomplete or invalid" })
                label
                Nothing
                RMasked
                (\raw ->
                    case raw of
                        RMasked value ->
                            Just value

                        RUnreadable ->
                            Just Nothing

                        _ ->
                            Nothing
                )
                (\_ value -> Ok value)

        limits =
            spec.limits
    in
    Spec { spec | limits = { limits | mask = Just mask } }


{-| An amount with a unit of the application's own type, drawn by
`quantityInput`. Empty is `Nothing`. The number is read in the language it was
typed in; text that is no number, a number without a unit and a unit that `ids`
does not read are the field's problems, in the control's own words.
-}
quantity : Ids id -> String -> Spec (Maybe { amount : Float, unit : id }) (Maybe { amount : Float, unit : id })
quantity ids label =
    let
        (Spec spec) =
            makeRefusing (\locale -> Locale.pick locale { nb = "Må være et tall", en = "Must be a number" })
                label
                Nothing
                (\value -> RQuantity (Maybe.map .amount value) (Maybe.map (.unit >> Ids.toKey ids) value))
                (\raw ->
                    case raw of
                        RQuantity (Just amount) (Just key) ->
                            Just (Ids.fromKey ids key |> Maybe.map (\unit -> { amount = amount, unit = unit }))

                        RQuantity _ _ ->
                            Just Nothing

                        RUnreadable ->
                            Just Nothing

                        _ ->
                            Nothing
                )
                (\_ value -> Ok value)

        unitProblem locale raw =
            case raw of
                RQuantity (Just _) Nothing ->
                    Just (Quantity.chooseUnitText locale)

                RQuantity (Just _) (Just key) ->
                    case Ids.fromKey ids key of
                        Nothing ->
                            Just (Quantity.unavailableUnitText locale)

                        Just _ ->
                            Nothing

                _ ->
                    Nothing
    in
    Spec
        { spec
            | read =
                \key locale data ->
                    case lookup key data |> Maybe.andThen (unitProblem locale) of
                        Just message ->
                            -- the summary and the focus lead to the unit select
                            Err [ { field = key, target = key ++ "-unit", label = label, message = message } ]

                        Nothing ->
                            spec.read key locale data
        }


{-| The conditions of a rule, edited in a rule builder.

    Fm.conditions "Conditions" priceFields |> Fm.required

-}
conditions : String -> List (Rule.Field ()) -> Spec Rule.Rule (Maybe Rule.Rule)
conditions label ruleFields =
    Spec
        { label = label
        , serverKey = Nothing
        , hint = Nothing
        , required = False
        , empty = Rule.emptyGroup
        , toRaw = RRule
        , fromData = \key data -> ruleIn key data
        , limits = noLimits
        , rows = Nothing
        , few = \locale _ -> Locale.pick locale { nb = "Legg til en betingelse", en = "Add a condition" }
        , read =
            \key locale data ->
                case Dict.get key data.slots of
                    Just (SRule state) ->
                        case RuleBuilder.issues locale ruleFields state of
                            issue :: _ ->
                                Err [ { field = key, target = RuleBuilder.focusId ruleFields state issue.nodeId, label = label, message = issue.message } ]

                            [] ->
                                if Rule.isEmpty (RuleBuilder.rule state) then
                                    Ok Nothing

                                else
                                    Ok (Just (RuleBuilder.rule state))

                    _ ->
                        Ok Nothing
        , reword = Nothing
        }


ruleIn : String -> Data -> Rule.Rule
ruleIn key data =
    case lookup key data of
        Just (RRule rule_) ->
            rule_

        _ ->
            Rule.emptyGroup


{-| A repeating group, such as the contacts of a supplier: every row has the
fields of the form you give, declared once. The `label` names the group (in the
summary, "Add at least 1" and the like), the `item` names one row ("Contact":
the summary says "Contact 2, Email: Required" and the remove button "Remove
contact 2"). The output is the list of the rows' values, in the order of the
rows. `atLeast n` requires n rows and starts the form with n empty rows. Draw
the rows with `rowFields`, the buttons with `addRow` and `removeRow`.

    contact : Fm.Form () ContactFields Contact
    contact =
        Fm.define "contact" ContactFields Contact
            |> Fm.with (Fm.text "Name" |> Fm.required)
            |> Fm.with (Fm.text "Email" |> Fm.required |> Fm.rules [ Validate.email ])
            |> Fm.build

    Fm.rows { label = "Contacts", item = "Contact" } contact |> Fm.atLeast 1

**Keys of the rows.** Every row gets a number when it is added, and the number
stays with the row for as long as it lives: `supplier-contacts-3-email` is the
same row's field after rows 1 and 2 are removed, and a number is never used
twice. Positions ("Contact 2") are only for the words and for problems from the
server. This keeps the state of a select or tag field with its row, makes a
removed row's problems go with it, and lets an application keep a handle.

-}
rows : { label : String, item : String } -> Form () rowFields rowValues -> Spec (Rows rowFields) (List rowValues)
rows names (Form sub) =
    Spec
        { label = names.label
        , serverKey = Nothing
        , hint = Nothing
        , required = False
        , empty = Rows []
        , toRaw = \_ -> RRows []
        , fromData = \key data -> Rows (List.map (\id -> sub.fieldsAt (rowPrefix key id)) (rowIds key data))
        , limits = noLimits
        , rows = Just (RowsPlan { item = names.item, minimum = 0, maximum = Nothing, defsAt = sub.defsAt, conditionsAt = sub.conditionsAt, liveAt = sub.liveAt })
        , few = \locale n -> Locale.pick locale { nb = "Legg til minst " ++ String.fromInt n, en = "Add at least " ++ String.fromInt n }
        , read =
            \key locale data ->
                rowIds key data
                    |> List.indexedMap
                        (\position id ->
                            sub.readAt (rowPrefix key id) locale data
                                |> Result.mapError (List.map (inRow names.item position))
                        )
                    |> collect
        , reword = Nothing
        }


inRow : String -> Int -> Found -> Found
inRow item position found =
    { found | label = rowLabel item position found.label }


rowLabel : String -> Int -> String -> String
rowLabel item position label =
    item ++ " " ++ String.fromInt (position + 1) ++ ", " ++ label


collect : List (Result (List Found) a) -> Result (List Found) (List a)
collect results =
    List.foldr
        (\result acc ->
            case ( result, acc ) of
                ( Ok value, Ok values ) ->
                    Ok (value :: values)

                ( Err found, Ok _ ) ->
                    Err found

                ( Ok _, Err found ) ->
                    Err found

                ( Err first, Err rest ) ->
                    Err (first ++ rest)
        )
        (Ok [])
        results


noLimits : Limits
noLimits =
    { min = Nothing
    , max = Nothing
    , decimals = Nothing
    , earliest = Nothing
    , latest = Nothing
    , lowest = Nothing
    , highest = Nothing
    , currency = Nothing
    , mask = Nothing
    }


make : String -> control -> (control -> Raw) -> (Raw -> Maybe control) -> (Locale -> control -> Result String output) -> Spec control output
make =
    makeRefusing (\locale -> Locale.pick locale { nb = "Må være et tall", en = "Must be a number" })


{-| A kind whose control can hold text that is no value: `refusal` is the
problem while it does (`RUnreadable`).
-}
makeRefusing : (Locale -> String) -> String -> control -> (control -> Raw) -> (Raw -> Maybe control) -> (Locale -> control -> Result String output) -> Spec control output
makeRefusing refusal label empty toRaw fromRaw finish =
    Spec
        { label = label
        , serverKey = Nothing
        , hint = Nothing
        , required = False
        , empty = empty
        , toRaw = toRaw
        , fromData = \key data -> lookup key data |> Maybe.andThen fromRaw |> Maybe.withDefault empty
        , limits = noLimits
        , rows = Nothing
        , few = \locale n -> Locale.pick locale { nb = "Velg minst " ++ String.fromInt n, en = "Choose at least " ++ String.fromInt n }
        , read =
            \key locale data ->
                let
                    raw =
                        lookup key data |> Maybe.withDefault (toRaw empty)

                    refuse message =
                        Err [ { field = key, target = key, label = label, message = message } ]
                in
                case raw of
                    RUnreadable ->
                        -- the control's own words ("The date cannot be before ..."), so the
                        -- summary says what the field says; the kind's text while it has none
                        refuse (Dict.get key data.slots |> Maybe.andThen (controlProblem locale) |> Maybe.withDefault (refusal locale))

                    RFiles _ True ->
                        refuse (Locale.pick locale { nb = "Fjern filen som ble avvist", en = "Remove the refused file" })

                    _ ->
                        finish locale (fromRaw raw |> Maybe.withDefault empty)
                            |> Result.mapError (\message -> [ { field = key, target = key, label = label, message = message } ])
        , reword = Nothing
        }


{-| What a control that holds text that is no value says about it, in its own words.
-}
controlProblem : Locale -> Slot -> Maybe String
controlProblem locale slot =
    case slot of
        SNumber state ->
            NumberInput.problem [ NumberInput.settings (Settings.default |> Settings.withLocale locale) ] state

        SDate state ->
            DatePicker.problem [ DatePicker.settings (Settings.withLocale locale Settings.default) ] state

        SPeriod state ->
            DateRangePicker.problem [ DateRangePicker.settings (Settings.withLocale locale Settings.default) ] state

        SMoney state ->
            MoneyInput.problem [ MoneyInput.settings (Settings.default |> Settings.withLocale locale), MoneyInput.allowNegative ] state

        SMasked state ->
            MaskedInput.problem [ MaskedInput.settings (Settings.default |> Settings.withLocale locale) ] (MaskedInput.touch state)

        SQuantity held ->
            case Quantity.amountIn { reading = Maybe.withDefault Locale.en held.locale, words = locale } held.state of
                Err message ->
                    Just message

                Ok _ ->
                    Nothing

        _ ->
            Nothing


lookup : String -> Data -> Maybe Raw
lookup key data =
    Dict.get key data.slots |> Maybe.map rawOf


rowIds : String -> Data -> List Int
rowIds key data =
    case Dict.get key data.slots of
        Just (SRows group) ->
            group.order

        _ ->
            []



-- RULES


{-| The field must have a value: the output loses its `Maybe`. A text must not
be blank, a choice must be made. The label gets the `*` of a required field.

    Fm.text "Name" |> Fm.required -- Spec String String

-}
required : Spec c (Maybe a) -> Spec c a
required =
    requiredWith (\locale -> Locale.pick locale { nb = "Må fylles ut", en = "Required" })


requiredWith : (Locale -> String) -> Spec c (Maybe a) -> Spec c a
requiredWith message (Spec spec) =
    Spec
        { label = spec.label
        , serverKey = spec.serverKey
        , hint = spec.hint
        , required = True
        , empty = spec.empty
        , toRaw = spec.toRaw
        , fromData = spec.fromData
        , limits = spec.limits
        , rows = spec.rows
        , few = spec.few
        , read =
            \key locale data ->
                case spec.read key locale data of
                    Ok (Just output) ->
                        Ok output

                    Ok Nothing ->
                        Err [ { field = key, target = key, label = spec.label, message = message locale } ]

                    Err found ->
                        Err found
        , reword = Just (\replacement -> requiredWith replacement (Spec spec))
        }


{-| A list with at least this many items. It is required, and the message says
how many. On a `rows` group it also starts the form with that many empty rows.

    Fm.choices categoryIds "Categories" |> Fm.atLeast 1

-}
atLeast : Int -> Spec c (List a) -> Spec c (List a)
atLeast n (Spec first) =
    atLeastWith n (\locale -> first.few locale n) (Spec first)


atLeastWith : Int -> (Locale -> String) -> Spec c (List a) -> Spec c (List a)
atLeastWith n message (Spec spec) =
    Spec
        { spec
            | required = n > 0
            , rows = Maybe.map (\(RowsPlan plan) -> RowsPlan { plan | minimum = n }) spec.rows
            , read =
                \key locale data ->
                    case spec.read key locale data of
                        Ok list ->
                            if List.length list < n then
                                Err [ { field = key, target = key, label = spec.label, message = message locale } ]

                            else
                                Ok list

                        Err found ->
                            Err found
            , reword = Just (\replacement -> atLeastWith n replacement (Spec spec))
        }


{-| A list with at most this many items. More is a problem that says how many,
and on a `rows` group the add button is unavailable at the limit.
-}
atMost : Int -> Spec c (List a) -> Spec c (List a)
atMost n =
    atMostWith n
        (\locale ->
            Locale.pick locale
                { nb = "Ikke flere enn " ++ String.fromInt n
                , en = "No more than " ++ String.fromInt n
                }
        )


atMostWith : Int -> (Locale -> String) -> Spec c (List a) -> Spec c (List a)
atMostWith n message (Spec spec) =
    Spec
        { spec
            | rows = Maybe.map (\(RowsPlan plan) -> RowsPlan { plan | maximum = Just n }) spec.rows
            , read =
                \key locale data ->
                    case spec.read key locale data of
                        Ok list ->
                            if List.length list > n then
                                Err [ { field = key, target = key, label = spec.label, message = message locale } ]

                            else
                                Ok list

                        Err found ->
                            Err found
            , reword = Just (\replacement -> atMostWith n replacement (Spec spec))
        }


{-| At most one item: the output is `Maybe a` instead of a list.
-}
one : Spec c (List a) -> Spec c (Maybe a)
one =
    oneWith (\locale -> Locale.pick locale { nb = "Bare én er tillatt", en = "Only one is allowed" })


oneWith : (Locale -> String) -> Spec c (List a) -> Spec c (Maybe a)
oneWith message (Spec spec) =
    Spec
        { label = spec.label
        , serverKey = spec.serverKey
        , hint = spec.hint
        , required = spec.required
        , empty = spec.empty
        , toRaw = spec.toRaw
        , fromData = spec.fromData
        , limits = spec.limits
        , rows = spec.rows
        , few = spec.few
        , read =
            \key locale data ->
                case spec.read key locale data of
                    Ok [] ->
                        Ok Nothing

                    Ok [ single ] ->
                        Ok (Just single)

                    Ok _ ->
                        Err [ { field = key, target = key, label = spec.label, message = message locale } ]

                    Err found ->
                        Err found
        , reword = Just (\replacement -> oneWith replacement (Spec spec))
        }


{-| A rule on the value the field produces, for what the kind and the other rules
cannot say: a quantity in whole boxes of 6, a box that must be ticked, at most one
contact that is the primary. It runs when the field's own read succeeded (so after
`required`, a refused text and the limits), and a problem is the field's own: it
shows at the field and counts on its step like any other rule. On a group of rows
it sees the list of the rows' values and its problem shows by the add button. The
message is a function of the locale, like `withMessage`.

    Spec.toggle "I accept the terms of delivery"
        |> Spec.rule identity
            (\lang -> Locale.pick lang { nb = "Du må godta vilkårene", en = "Accept the terms to go on" })

    Spec.rows { label = "Contacts", item = "Contact" } contact
        |> Spec.rule
            (\contacts -> List.length (List.filter .primary contacts) <= 1)
            (\lang -> Locale.pick lang { nb = "Bare én kan være hovedkontakt", en = "Only one contact can be the primary" })

-}
rule : (o -> Bool) -> (Locale -> String) -> Spec c o -> Spec c o
rule holds message (Spec spec) =
    Spec
        { spec
            | read =
                \key locale data ->
                    case spec.read key locale data of
                        Ok output ->
                            if holds output then
                                Ok output

                            else
                                Err [ { field = key, target = key, label = spec.label, message = message locale } ]

                        Err found ->
                            Err found
            , reword = Just (\replacement -> rule holds replacement (Spec spec))
        }


{-| The existing validators of [Klar.Validate](Klar-Validate) on a text, run on
the text as typed. The first problem wins. A blank text passes every rule, also
`Validate.custom` and `Validate.required`: an optional field that is left empty
is fine, and a field that must be filled in says so with `required`, not with
a rule.

    Fm.text "Name" |> Fm.required |> Fm.rules [ Validate.maxLength 80 ]

-}
rules : List Validate.Validator -> Spec String o -> Spec String o
rules validators =
    addCheck
        (\locale value ->
            if String.trim value == "" then
                Nothing

            else
                Validate.firstError locale validators value
        )


addCheck : (Locale -> c -> Maybe String) -> Spec c o -> Spec c o
addCheck verdict (Spec spec) =
    Spec
        { spec
            | read =
                \key locale data ->
                    case spec.read key locale data of
                        Err found ->
                            Err found

                        Ok output ->
                            case verdict locale (spec.fromData key data) of
                                Just message ->
                                    Err [ { field = key, target = key, label = spec.label, message = message } ]

                                Nothing ->
                                    Ok output
            , reword =
                Just
                    (\replacement ->
                        addCheck (\locale value -> verdict locale value |> Maybe.map (\_ -> replacement locale))
                            (Spec spec)
                    )
        }


{-| A number from `low` to `high`, both included. The control shows the limits
and keeps a number outside them as typed (it shows the problem, it does not move
the number). The message writes the numbers as the locale does (`1,5` in
Norwegian).
-}
range : Float -> Float -> Spec (Maybe Float) o -> Spec (Maybe Float) o
range low high spec =
    addCheck
        (\locale value ->
            case value of
                Just n ->
                    if n < low || n > high then
                        Just
                            (Locale.pick locale
                                { nb = "Må være mellom " ++ formatNumber locale low ++ " og " ++ formatNumber locale high
                                , en = "Must be between " ++ formatNumber locale low ++ " and " ++ formatNumber locale high
                                }
                            )

                    else
                        Nothing

                Nothing ->
                    Nothing
        )
        spec
        |> keeping (\data -> { data | limits = setNumberLimits low high data.limits })


setNumberLimits : Float -> Float -> Limits -> Limits
setNumberLimits low high limits =
    { limits | min = Just low, max = Just high }


{-| A number as people write it in the locale, with the decimals it has.
-}
formatNumber : Locale -> Float -> String
formatNumber locale value =
    let
        places =
            case String.split "." (String.fromFloat value) of
                [ _, fraction ] ->
                    Basics.min 6 (String.length fraction)

                _ ->
                    0
    in
    Format.decimal locale places value


{-| A whole number: no decimals, shown and checked.
-}
whole : Spec (Maybe Float) o -> Spec (Maybe Float) o
whole spec =
    addCheck
        (\locale value ->
            case value of
                Just n ->
                    if n /= toFloat (round n) then
                        Just (Locale.pick locale { nb = "Må være et helt tall", en = "Must be a whole number" })

                    else
                        Nothing

                Nothing ->
                    Nothing
        )
        spec
        |> keeping (\data -> { data | limits = setDecimals data.limits })


setDecimals : Limits -> Limits
setDecimals limits =
    { limits | decimals = Just 0 }


{-| The earliest date the field takes, included. The calendar does not offer
the days before it, a typed date before it is refused at once, and a date put
in with `set` (a loaded record) is the problem "The date cannot be before ..."
until it is changed. A limit that depends on today belongs to the view:
`DatePicker.min` with the day from `Settings.today` (the declaration is a constant).

    Spec.date "Delivery date" |> Spec.required |> Spec.minDate firstDeliveryDay

-}
minDate : Date -> Spec (Maybe Date) o -> Spec (Maybe Date) o
minDate earliest =
    keeping (\data -> { data | limits = setEarliest earliest data.limits })


setEarliest : Date -> Limits -> Limits
setEarliest earliest limits =
    { limits | earliest = Just earliest }


{-| The latest date the field takes, included, in the same way as `minDate`.
-}
maxDate : Date -> Spec (Maybe Date) o -> Spec (Maybe Date) o
maxDate latest =
    keeping (\data -> { data | limits = setLatest latest data.limits })


setLatest : Date -> Limits -> Limits
setLatest latest limits =
    { limits | latest = Just latest }


{-| The lowest amount the field takes, included, in the currency of the field. An
amount below it is kept as typed and is the problem "Must be at least ...". A
lowest amount below zero allows negative amounts down to it; without one, an
amount must not be negative.

    Spec.money Money.nok "Credit limit" |> Spec.minMoney (Money.zero Money.nok)

-}
minMoney : Money -> Spec (Maybe Money) o -> Spec (Maybe Money) o
minMoney lowest =
    keeping (\data -> { data | limits = setLowest lowest data.limits })


setLowest : Money -> Limits -> Limits
setLowest lowest limits =
    { limits | lowest = Just lowest }


{-| The highest amount the field takes, included, in the same way as `minMoney`.
-}
maxMoney : Money -> Spec (Maybe Money) o -> Spec (Maybe Money) o
maxMoney highest =
    keeping (\data -> { data | limits = setHighest highest data.limits })


setHighest : Money -> Limits -> Limits
setHighest highest limits =
    { limits | highest = Just highest }


{-| A short help text under the field.
-}
hint : String -> Spec c o -> Spec c o
hint help =
    keeping (\data -> { data | hint = Just help })


serverKey : String -> Spec c o -> Spec c o
serverKey key =
    keeping (\data -> { data | serverKey = Just key })


{-| Changes what the declaration says about the field, in a way that a later
`withMessage` keeps: the rule before is reworded and the change made again on
the result (without this, `hint` or `range` followed by `withMessage` would be
undone by it).
-}
keeping : (SpecData c o -> SpecData c o) -> Spec c o -> Spec c o
keeping change (Spec spec) =
    let
        changed =
            change spec
    in
    Spec { changed | reword = Maybe.map (\reword message -> keeping change (reword message)) spec.reword }


{-| The problem of a date or an amount outside the limits of its field, or of a
negative amount where none is allowed. The limits are data in the declaration,
so one check serves every kind that has them.
-}
limitProblem : Locale -> Limits -> Raw -> Maybe String
limitProblem locale limits raw =
    case raw of
        RDate (Just day) ->
            case ( limits.earliest, limits.latest ) of
                ( Just earliest, _ ) ->
                    if Date.compare day earliest == LT then
                        Just
                            (Locale.pick locale
                                { nb = "Datoen kan ikke være før " ++ Format.date locale earliest
                                , en = "The date cannot be before " ++ Format.date locale earliest
                                }
                            )

                    else
                        latestProblem locale limits.latest day

                ( Nothing, latest ) ->
                    latestProblem locale latest day

        RMoney (Just amount) ->
            moneyProblem locale limits amount

        _ ->
            Nothing


latestProblem : Locale -> Maybe Date -> Date -> Maybe String
latestProblem locale latest day =
    case latest of
        Just bound ->
            if Date.compare day bound == GT then
                Just
                    (Locale.pick locale
                        { nb = "Datoen kan ikke være etter " ++ Format.date locale bound
                        , en = "The date cannot be after " ++ Format.date locale bound
                        }
                    )

            else
                Nothing

        Nothing ->
            Nothing


moneyProblem : Locale -> Limits -> Money -> Maybe String
moneyProblem locale limits amount =
    let
        sameCurrency bound =
            if Money.currencyOf bound == Money.currencyOf amount then
                Just bound

            else
                Nothing

        low =
            Maybe.andThen sameCurrency limits.lowest

        high =
            Maybe.andThen sameCurrency limits.highest

        negativeAllowed =
            Maybe.map Money.isNegative limits.lowest |> Maybe.withDefault False

        below =
            Maybe.map (\bound -> Money.compare amount bound == LT) low |> Maybe.withDefault False

        above =
            Maybe.map (\bound -> Money.compare amount bound == GT) high |> Maybe.withDefault False

        shown bound =
            Money.toAmountString locale bound ++ "\u{00A0}" ++ Money.currencyCode (Money.currencyOf bound)
    in
    if Money.isNegative amount && not negativeAllowed then
        Just (Locale.pick locale { nb = "Beløpet kan ikke være negativt", en = "Must not be negative" })

    else if below || above then
        case ( low, high ) of
            ( Just lowBound, Just highBound ) ->
                Just
                    (Locale.pick locale
                        { nb = "Må være mellom " ++ Money.toAmountString locale lowBound ++ " og " ++ shown highBound
                        , en = "Must be between " ++ Money.toAmountString locale lowBound ++ " and " ++ shown highBound
                        }
                    )

            ( Just lowBound, Nothing ) ->
                Just (Locale.pick locale { nb = "Må være minst " ++ shown lowBound, en = "Must be at least " ++ shown lowBound })

            ( Nothing, Just highBound ) ->
                Just (Locale.pick locale { nb = "Må være maksimalt " ++ shown highBound, en = "Must be at most " ++ shown highBound })

            ( Nothing, Nothing ) ->
                Nothing

    else
        Nothing


{-| Replaces the message of the rule that was added last, in every language: a
function from the locale to the text, so the declaration (a constant) does not
fix the set of languages.

    Fm.text "Name"
        |> Fm.required
        |> Fm.withMessage (\locale -> Locale.pick locale { nb = "Oppgi navn", en = "Enter a name" })

-}
withMessage : (Locale -> String) -> Spec c o -> Spec c o
withMessage message ((Spec spec) as original) =
    case spec.reword of
        Just reword ->
            reword message

        Nothing ->
            original



-- SLOTS


newSlot : Def -> Slot
newSlot def =
    case def.initial of
        RText value ->
            SText value

        RKey _ ->
            SSelect (Select.init def.key)

        RKeys _ ->
            SMulti (MultiSelect.init def.key)

        RNumber _ ->
            SNumber (NumberInput.init def.key |> NumberInput.setLimits (numberLimits def.limits))

        RUnreadable ->
            SNumber (NumberInput.init def.key)

        RBool value ->
            SToggle value

        RTags _ ->
            STags (TagInput.init def.key)

        RFiles _ _ ->
            SFiles (FileDrop.init def.key)

        RRule _ ->
            SRule (RuleBuilder.init def.key)

        RRows _ ->
            SRows { order = [], next = 1 }

        RDate _ ->
            SDate (DatePicker.init def.key)

        RPeriod _ ->
            SPeriod (DateRangePicker.init def.key)

        RTime _ ->
            STime (TimePicker.init def.key)

        RDateTime _ ->
            SDateTime (DateTimePicker.init def.key)

        RMoney _ ->
            SMoney
                (MoneyInput.init def.key (Maybe.withDefault Money.nok def.limits.currency)
                    |> MoneyInput.setLimits (moneyLimits def.limits)
                )

        RMasked _ ->
            SMasked (MaskedInput.init def.key (Maybe.withDefault MaskedInput.phone def.limits.mask))

        RQuantity _ _ ->
            SQuantity { state = Quantity.init def.key, locale = Nothing }


{-| The slots of a list of fields, with the empty rows a group starts with.
-}
seed : List Def -> Dict String Slot
seed defs =
    List.foldl (\def all -> Dict.union (seedOne def) all) Dict.empty defs


seedOne : Def -> Dict String Slot
seedOne def =
    case def.rows of
        Nothing ->
            Dict.singleton def.key (newSlot def)

        Just (RowsPlan plan) ->
            let
                ids =
                    List.range 1 plan.minimum
            in
            seed (List.concatMap (\id -> plan.defsAt (rowPrefix def.key id)) ids)
                |> Dict.insert def.key (SRows { order = ids, next = plan.minimum + 1 })


numberLimits : Limits -> List (NumberInput.Attribute msg)
numberLimits limits =
    List.filterMap identity
        [ Maybe.map NumberInput.min limits.min
        , Maybe.map NumberInput.max limits.max
        ]


dateLimits : Limits -> List (DatePicker.Attribute msg)
dateLimits limits =
    List.filterMap identity
        [ Maybe.map DatePicker.min limits.earliest
        , Maybe.map DatePicker.max limits.latest
        ]


{-| The limits of an amount as the field's own attributes, so that the field
says what the form says: a negative amount is allowed when the lowest amount is
below zero.
-}
moneyLimits : Limits -> List (MoneyInput.Attribute msg)
moneyLimits limits =
    List.filterMap identity
        [ Maybe.map MoneyInput.min limits.lowest
        , Maybe.map MoneyInput.max limits.highest
        , if Maybe.map Money.isNegative limits.lowest |> Maybe.withDefault False then
            Just MoneyInput.allowNegative

          else
            Nothing
        ]


{-| The value without what is only on the screen: a refused file is listed but
is not part of the value, so adding one does not make the form dirty.
-}
stable : Raw -> Raw
stable raw =
    case raw of
        RFiles value _ ->
            RFiles value False

        _ ->
            raw


rawOf : Slot -> Raw
rawOf slot =
    case slot of
        SText value ->
            RText value

        SMarkdown state ->
            RText (MarkdownEditor.value state)

        SSelect state ->
            RKey (Select.value state)

        SMulti state ->
            RKeys (MultiSelect.values state)

        SNumber state ->
            -- limits off: `isValid` then only asks whether the text is a number
            if NumberInput.isValid (NumberInput.setLimits [] state) then
                RNumber (NumberInput.value state)

            else
                RUnreadable

        STags state ->
            RTags (TagInput.values state)

        SFiles state ->
            RFiles (FileDrop.values state) (FileDrop.hasProblems state)

        SRule state ->
            RRule (RuleBuilder.rule state)

        SToggle value ->
            RBool value

        SRows group ->
            RRows group.order

        SDate state ->
            if not (DatePicker.isValid state) then
                RUnreadable

            else
                RDate (DatePicker.value state)

        STime state ->
            if not (TimePicker.isValid state) then
                RUnreadable

            else
                RTime (Maybe.map TimePicker.toMinutes (TimePicker.value state))

        SDateTime state ->
            if not (DateTimePicker.isValid state) then
                RUnreadable

            else
                RDateTime (Maybe.map (\moment -> ( moment.date, TimePicker.toMinutes moment.time )) (DateTimePicker.value state))

        SPeriod state ->
            if not (DateRangePicker.isValid state) then
                RUnreadable

            else
                RPeriod (DateRangePicker.value state)

        SMoney state ->
            -- every sign allowed and no limits: `isValid` then only asks whether the text is an amount
            if MoneyInput.isValid (MoneyInput.setLimits [ MoneyInput.allowNegative ] state) then
                RMoney (MoneyInput.value state)

            else
                RUnreadable

        SMasked state ->
            if MaskedInput.isValid state then
                RMasked (MaskedInput.value state)

            else
                RUnreadable

        SQuantity held ->
            -- read in the language it was typed in; text the form wrote is `String.fromFloat`'s
            case Quantity.amount (Maybe.withDefault Locale.en held.locale) held.state of
                Ok amount ->
                    RQuantity amount (Quantity.unitKey held.state)

                Err _ ->
                    RUnreadable


putRaw : Raw -> Slot -> Slot
putRaw raw slot =
    case ( raw, slot ) of
        ( RText value, SText _ ) ->
            SText value

        ( RText value, SMarkdown state ) ->
            SMarkdown (MarkdownEditor.setValue value state)

        ( RKey key, SSelect state ) ->
            SSelect (Select.setValue key state)

        ( RKeys keys, SMulti state ) ->
            SMulti (MultiSelect.setValues keys state)

        ( RNumber value, SNumber state ) ->
            SNumber (NumberInput.setValue value state)

        ( RTags value, STags state ) ->
            STags (TagInput.setValues value state)

        ( RFiles value _, SFiles state ) ->
            SFiles (FileDrop.setValues value state)

        ( RRule value, SRule state ) ->
            SRule (RuleBuilder.setRule value state)

        ( RBool value, SToggle _ ) ->
            SToggle value

        ( RDate value, SDate state ) ->
            SDate (DatePicker.setValue value state)

        ( RPeriod value, SPeriod state ) ->
            SPeriod (DateRangePicker.setValue value state)

        ( RTime value, STime state ) ->
            STime (TimePicker.setValue (Maybe.map TimePicker.fromMinutes value) state)

        ( RDateTime value, SDateTime state ) ->
            SDateTime (DateTimePicker.setValue (Maybe.map (\( day, minutes ) -> { date = day, time = TimePicker.fromMinutes minutes }) value) state)

        ( RMoney value, SMoney state ) ->
            SMoney (MoneyInput.setValue value state)

        ( RMasked value, SMasked state ) ->
            SMasked (MaskedInput.setValue value state)

        ( RQuantity amount key, SQuantity held ) ->
            SQuantity
                { state = held.state |> Quantity.setText (Maybe.map writtenAmount amount |> Maybe.withDefault "") |> Quantity.setUnitKey key
                , locale = Nothing
                }

        _ ->
            slot


{-| An amount as the form writes it into a quantity's text: English separators,
no grouping and no exponent (`1e21` is written out), shown in the view's
language by `shownQuantity`.
-}
writtenAmount : Float -> String
writtenAmount amount =
    Format.decimalUpTo Locale.en 20 amount
        |> String.replace (Locale.thousandSeparator Locale.en) ""
        |> String.replace "−" "-"


{-| The state a quantity is shown and edited with in a language: text the form
wrote from a number gets the language's decimal separator; typed text is kept
exactly as it was typed.
-}
shownQuantity : Locale -> QuantitySlot -> Quantity.State
shownQuantity locale slot =
    case slot.locale of
        Nothing ->
            Quantity.setText (String.replace "." (Locale.decimalSeparator locale) (Quantity.rawText slot.state)) slot.state

        Just _ ->
            slot.state



-- VALUES


init : Form step fields values -> State step
init (Form form) =
    let
        slots =
            seed (form.defsAt form.prefix)
    in
    State
        { slots = slots
        , baseline = Dict.map (\_ slot -> stable (rawOf slot)) slots
        , touched = Set.empty
        , server = Dict.empty
        , outside = []
        , current = 0
        , attempted = Set.empty
        , submission = Submission.init form.prefix
        , submitted = Nothing
        , rowNotes = Dict.empty
        }


{-| Puts a value in a field, for every kind of field. The type of the handle
decides what is accepted: a select takes a `Maybe CountryId`, a switch a `Bool`.
Use it to load a record. A select shows its label as soon as its options have
arrived; `get` returns the value at once. The rows of a group are loaded with
`fillRows`.

    Fm.init form
        |> Fm.set f.name "Acme Supplies"
        |> Fm.set f.country (Just (CountryId "no"))
        |> Fm.markClean

-}
set : Field c -> c -> State step -> State step
set (Field field) value (State data) =
    State { data | slots = Dict.update field.key (Maybe.map (putRaw (field.toRaw value))) data.slots }


get : Field c -> State step -> c
get (Field field) (State data) =
    field.fromData data


{-| The browser's `File` values of the accepted files of a `files` field, for the
request the application makes. A file loaded with `set` has none.
-}
rawFiles : Field (List FileDrop.FileInfo) -> State step -> List File
rawFiles (Field field) (State data) =
    case Dict.get field.key data.slots of
        Just (SFiles state) ->
            FileDrop.rawFiles state

        _ ->
            []


{-| The search text of a `select` or `multiSelect` field while its list is open,
and `""` otherwise or for any other kind. With `Select.serverSearch` among the
attributes, fetch the options when it changes: compare it before and after
`update`. It follows the box after a pause of 300 ms in the typing, so write no
debounce of your own.

    FormMsg inner ->
        let
            ( state, cmd ) =
                Fm.update form inner model.form
        in
        if Fm.query fields.customer state /= Fm.query fields.customer model.form then
            ( { model | form = state, customers = Remote.Loading }
            , Cmd.batch [ Cmd.map FormMsg cmd, searchCustomers (Fm.query fields.customer state) ]
            )

        else
            ( { model | form = state }, Cmd.map FormMsg cmd )

-}
query : Field c -> State step -> String
query (Field field) (State data) =
    case Dict.get field.key data.slots of
        Just (SSelect state) ->
            Select.query state

        Just (SMulti state) ->
            MultiSelect.query state

        _ ->
            ""


{-| Puts a value in a `choice` field together with its option, so that the field
shows the option's label also when the options it is drawn with do not have it:
a saved customer in a select that searches the server, whose options are only
the latest hits. For a select with all its options, `set` is enough.

    Fm.setOption fields.customer (Select.option order.customerId order.customerName) state

-}
setOption : Field (Maybe id) -> Select.Option id -> State step -> State step
setOption (Field field) choice_ (State data) =
    State
        { data
            | slots =
                Dict.update field.key
                    (Maybe.map
                        (\slot ->
                            case slot of
                                SSelect state ->
                                    SSelect (Select.setOption (Select.mapOption (keyOf field.toRaw << Just) choice_) state)

                                other ->
                                    other
                        )
                    )
                    data.slots
        }


{-| The DOM id of the element that takes the focus for a field: its control, the
from date of a period, the add button of a group of rows, or the button of a
rule builder that adds a condition to its root. For `Modal.setInitialFocus` and
`Drawer.setInitialFocus`, which take the DOM ids to focus when they open; to move
the focus in an update, `focus` does it for you.

    Drawer.setInitialFocus [ Fm.domId fields.name ] model.drawer
        |> Drawer.open "edit-customer"

-}
domId : Field c -> String
domId (Field field) =
    entryFor field.key (field.toRaw field.empty)


{-| The handles of the rows a group has now, in order. Draw one card of fields
for each; the position is for the words ("Contact 2"). A handle is the row's
own: it stays right when other rows are added or removed, and stops working when
its row is removed.

    Fm.rowFields f.contacts model.form
        |> List.indexedMap (\i row -> contactCard v i row)

-}
rowFields : Field (Rows rowFields) -> State step -> List rowFields
rowFields field state =
    case get field state of
        Rows handles ->
            handles


{-| Loads a list of records into the rows of a group: the rows that are there are
replaced by one new row for each item, and `fill` puts the item in the row's
fields. Like `set`, it does not change the baseline; call `markClean` after a
load.

    Fm.fillRows f.contacts
        (\contact row ->
            Fm.set row.name contact.name
                >> Fm.set row.email contact.email
        )
        supplier.contacts

-}
fillRows : Field (Rows rowFields) -> (a -> rowFields -> State step -> State step) -> List a -> State step -> State step
fillRows ((Field field) as handle) fill items (State data) =
    case field.plan of
        Nothing ->
            State data

        Just (RowsPlan plan) ->
            let
                next =
                    case Dict.get field.key data.slots of
                        Just (SRows group) ->
                            group.next

                        _ ->
                            1

                ids =
                    List.range next (next + List.length items - 1)

                -- the slots of the group's own rows, not of a field whose label starts like the group's
                under key =
                    List.any (\id -> String.startsWith (rowPrefix field.key id ++ "-") key) (rowIds field.key data)

                emptied =
                    State
                        { data
                            | slots =
                                data.slots
                                    |> Dict.filter (\key _ -> not (under key))
                                    |> Dict.union (seed (List.concatMap (\id -> plan.defsAt (rowPrefix field.key id)) ids))
                                    |> Dict.insert field.key (SRows { order = ids, next = next + List.length items })
                            , touched = Set.filter (not << under) data.touched
                            , server = Dict.filter (\key _ -> not (under key)) data.server
                        }
            in
            List.map2 fill items (rowFields handle emptied)
                |> List.foldl (\apply state -> apply state) emptied


{-| The record the form produces, or all the problems, in the order of the
declaration, in the given language. An invalid form cannot produce a record.
Rules and `required` run on every field, whether or not the user has been
there. A problem the server gave that still stands (its field has not been
edited) and every problem given to `outside` count too: the form is not valid
while they are there, so a record is never produced behind them.

    case Fm.toValues Locale.default form model.form of
        Ok values ->
            save values

        Err found ->
            ...

-}
toValues : Locale -> Form step fields values -> State step -> Result (List (Problem step)) values
toValues locale ((Form form) as declared) (State data) =
    let
        defs =
            expandedDefs declared data

        standing_ =
            standing (diagnose locale declared data defs) defs
    in
    if List.isEmpty standing_ then
        case form.readAt form.prefix locale (readable declared data defs) of
            Ok values ->
                Ok values

            Err found ->
                -- only fields that are not shown fail, on their empty value: a mistake of the
                -- declaration (see `shownWhen`, `Check.failingWhenHidden`), named here so it can
                -- be found, though no field on the screen shows it
                let
                    stepOf key =
                        findDef key defs |> Maybe.andThen (\def -> stepAt declared def.step)
                in
                Err (List.map (\f -> { field = f.target, label = f.label, message = f.message, step = stepOf f.field }) found)

    else
        Err (List.map (asProblem declared) standing_)


isDirty : State step -> Bool
isDirty (State data) =
    Dict.map (\_ slot -> stable (rawOf slot)) data.slots /= data.baseline


{-| The values now become the baseline, after a load or a successful save.
-}
markClean : State step -> State step
markClean (State data) =
    State { data | baseline = Dict.map (\_ slot -> stable (rawOf slot)) data.slots }


revert : Form step fields values -> State step -> State step
revert (Form form) (State data) =
    State
        { data
            | slots = rebuild data.baseline data.slots (form.defsAt form.prefix)
            , touched = Set.empty
            , server = Dict.empty
            , attempted = Set.empty
            , submission = Submission.reset data.submission
            , submitted = Nothing
            , rowNotes = Dict.empty
        }


rebuild : Dict String Raw -> Dict String Slot -> List Def -> Dict String Slot
rebuild baseline old defs =
    List.foldl (\def all -> Dict.union (rebuildOne baseline old def) all) Dict.empty defs


rebuildOne : Dict String Raw -> Dict String Slot -> Def -> Dict String Slot
rebuildOne baseline old def =
    case def.rows of
        Nothing ->
            Dict.singleton def.key (putRaw (Dict.get def.key baseline |> Maybe.withDefault def.initial) (newSlot def))

        Just (RowsPlan plan) ->
            let
                order =
                    case Dict.get def.key baseline of
                        Just (RRows ids) ->
                            ids

                        _ ->
                            []

                used =
                    case Dict.get def.key old of
                        Just (SRows group) ->
                            group.next

                        _ ->
                            1
            in
            rebuild baseline old (List.concatMap (\id -> plan.defsAt (rowPrefix def.key id)) order)
                |> Dict.insert def.key (SRows { order = order, next = max used (nextAfter order) })


nextAfter : List Int -> Int
nextAfter ids =
    List.maximum ids |> Maybe.map ((+) 1) |> Maybe.withDefault 1



-- UPDATE


{-| Handles a message of the form's controls. A change in a field clears the
server problem of that field. It also answers the buttons that add and remove
rows, the stepper and the lines of the summary, which is why it needs the form.

    FormMsg inner ->
        let
            ( state, cmd ) =
                Fm.update form inner model.form
        in
        ( { model | form = state }, Cmd.map FormMsg cmd )

-}
update : Form step fields values -> Msg -> State step -> ( State step, Cmd Msg )
update declared msg ((State data) as current) =
    if Submission.status data.submission == FormLayout.Submitting then
        ( current, Cmd.none )

    else
        updateReady declared msg current


updateReady : Form step fields values -> Msg -> State step -> ( State step, Cmd Msg )
updateReady declared msg ((State data) as current) =
    case msg of
        SubmissionMsg _ ->
            ( current, Cmd.none )

        Typed key value ->
            case Dict.get key data.slots of
                Just ((SText _) as old) ->
                    ( moved key old (SText value) current, Cmd.none )

                Just ((SMarkdown editor) as old) ->
                    ( moved key old (SMarkdown (MarkdownEditor.setValue value editor)) current, Cmd.none )

                _ ->
                    ( current, Cmd.none )

        MarkdownMsg key inner ->
            -- A text field is drawn by a Markdown editor once it sends a message: from
            -- then on the slot keeps the editor (its undo history, tab and selection).
            let
                edit old before =
                    let
                        ( after, cmd ) =
                            MarkdownEditor.update inner before
                    in
                    ( moved key old (SMarkdown after) current, Cmd.map (MarkdownMsg key) cmd )
            in
            case Dict.get key data.slots of
                Just ((SText value) as old) ->
                    edit old (markdownFrom key value)

                Just ((SMarkdown before) as old) ->
                    edit old before

                _ ->
                    ( current, Cmd.none )

        Left key ->
            ( touch key current, Cmd.none )

        Edited key raw ->
            case Dict.get key data.slots of
                Just old ->
                    ( moved key old (putRaw raw old) current, Cmd.none )

                Nothing ->
                    ( current, Cmd.none )

        Toggled key value ->
            case Dict.get key data.slots of
                Just ((SToggle _) as old) ->
                    ( moved key old (SToggle value) current, Cmd.none )

                _ ->
                    ( current, Cmd.none )

        SelectMsg key inner ->
            case Dict.get key data.slots of
                Just ((SSelect before) as old) ->
                    let
                        ( after, cmd ) =
                            Select.update inner before

                        left =
                            Select.isOpen before && not (Select.isOpen after)
                    in
                    ( moved key old (SSelect after) current |> touchIf left key
                    , Cmd.map (SelectMsg key) cmd
                    )

                _ ->
                    ( current, Cmd.none )

        MultiMsg key inner ->
            case Dict.get key data.slots of
                Just ((SMulti before) as old) ->
                    let
                        ( after, cmd ) =
                            MultiSelect.update inner before

                        left =
                            MultiSelect.isOpen before && not (MultiSelect.isOpen after)
                    in
                    ( moved key old (SMulti after) current |> touchIf left key
                    , Cmd.map (MultiMsg key) cmd
                    )

                _ ->
                    ( current, Cmd.none )

        NumberMsg key inner ->
            case Dict.get key data.slots of
                Just ((SNumber before) as old) ->
                    let
                        ( after, cmd ) =
                            NumberInput.update inner before
                    in
                    ( moved key old (SNumber after) current |> touchIf (NumberInput.isTouched after) key
                    , Cmd.map (NumberMsg key) cmd
                    )

                _ ->
                    ( current, Cmd.none )

        TagsMsg key inner ->
            case Dict.get key data.slots of
                Just ((STags before) as old) ->
                    let
                        ( after, cmd ) =
                            TagInput.update inner before
                    in
                    ( moved key old (STags after) current |> touchIf (TagInput.isTouched after) key
                    , Cmd.map (TagsMsg key) cmd
                    )

                _ ->
                    ( current, Cmd.none )

        FilesMsg key inner ->
            case Dict.get key data.slots of
                Just ((SFiles before) as old) ->
                    let
                        ( after, cmd ) =
                            FileDrop.update inner before
                    in
                    ( moved key old (SFiles after) current |> touchIf (FileDrop.isTouched after) key
                    , Cmd.map (FilesMsg key) cmd
                    )

                _ ->
                    ( current, Cmd.none )

        RuleMsg key inner ->
            case Dict.get key data.slots of
                Just ((SRule before) as old) ->
                    let
                        ( after, cmd ) =
                            RuleBuilder.update inner before
                    in
                    ( moved key old (SRule after) current, Cmd.map (RuleMsg key) cmd )

                _ ->
                    ( current, Cmd.none )

        DateMsg key inner ->
            case Dict.get key data.slots of
                Just ((SDate before) as old) ->
                    let
                        ( after, cmd ) =
                            DatePicker.update inner before
                    in
                    ( moved key old (SDate after) current, Cmd.map (DateMsg key) cmd )

                _ ->
                    ( current, Cmd.none )

        TimeMsg key inner ->
            case Dict.get key data.slots of
                Just ((STime before) as old) ->
                    let
                        ( after, cmd ) =
                            TimePicker.update inner before
                    in
                    ( moved key old (STime after) current, Cmd.map (TimeMsg key) cmd )

                _ ->
                    ( current, Cmd.none )

        DateTimeMsg key inner ->
            case Dict.get key data.slots of
                Just ((SDateTime before) as old) ->
                    let
                        ( after, cmd ) =
                            DateTimePicker.update inner before
                    in
                    ( moved key old (SDateTime after) current, Cmd.map (DateTimeMsg key) cmd )

                _ ->
                    ( current, Cmd.none )

        PeriodMsg key inner ->
            case Dict.get key data.slots of
                Just ((SPeriod before) as old) ->
                    let
                        ( after, cmd ) =
                            DateRangePicker.update inner before
                    in
                    ( moved key old (SPeriod after) current, Cmd.map (PeriodMsg key) cmd )

                _ ->
                    ( current, Cmd.none )

        MoneyMsg key inner ->
            case Dict.get key data.slots of
                Just ((SMoney before) as old) ->
                    let
                        ( after, cmd ) =
                            MoneyInput.update inner before
                    in
                    ( moved key old (SMoney after) current |> touchIf (MoneyInput.isTouched after) key
                    , Cmd.map (MoneyMsg key) cmd
                    )

                _ ->
                    ( current, Cmd.none )

        MaskedMsg key inner ->
            case Dict.get key data.slots of
                Just ((SMasked before) as old) ->
                    let
                        ( after, cmd ) =
                            MaskedInput.update inner before
                    in
                    ( moved key old (SMasked after) current |> touchIf (MaskedInput.isTouched after) key
                    , Cmd.map (MaskedMsg key) cmd
                    )

                _ ->
                    ( current, Cmd.none )

        QuantityMsg key locale inner ->
            case Dict.get key data.slots of
                Just ((SQuantity before) as old) ->
                    let
                        shown =
                            shownQuantity locale before

                        ( after, _ ) =
                            QuantityInput.update inner shown

                        -- The text is read in the language it was typed in: a unit
                        -- pick or a blur after a language switch leaves it as it was.
                        typedIn =
                            if before.locale == Nothing || Quantity.rawText after /= Quantity.rawText shown then
                                Just locale

                            else
                                before.locale
                    in
                    ( moved key old (SQuantity { state = after, locale = typedIn }) current |> touchIf (Quantity.isTouched after) key
                    , Cmd.none
                    )

                _ ->
                    ( current, Cmd.none )

        Picked key value ->
            case Dict.get key data.slots of
                Just ((SSelect before) as old) ->
                    ( moved key old (SSelect (Select.setValue (Just value) before)) current, Cmd.none )

                _ ->
                    ( current, Cmd.none )

        Slid key value ->
            case Dict.get key data.slots of
                Just ((SNumber before) as old) ->
                    -- A slider is a whole answer: its problem shows at once.
                    ( moved key old (SNumber (NumberInput.setValue (Just value) before)) current |> touch key, Cmd.none )

                _ ->
                    ( current, Cmd.none )

        AddRow key ->
            addRowTo declared key current

        RemoveRow key id ->
            removeRowFrom declared key id current

        MoveRow key id delta ->
            moveRowIn key id delta current

        GoStep index ->
            goToIndex declared index current

        FocusField index key ->
            goToKey declared index key current

        NoOp ->
            ( current, Cmd.none )


{-| Puts the new slot in place. When the value changed, the field is touched
and its server problem is dropped (also when the old value is typed again: the
server said no to a value the user has since changed).
-}
moved : String -> Slot -> Slot -> State step -> State step
moved key before after (State data) =
    let
        next =
            { data | slots = Dict.insert key after data.slots }
    in
    if stable (rawOf before) /= stable (rawOf after) then
        State { next | touched = touchedBy after key next.touched, server = Dict.remove key next.server, submission = Submission.edited key next.submission }

    else
        State next


{-| Which edits show the field's problems at once. A choice, a switch, a picked
date, a tag or a file is a whole answer, so its problem shows when it is given.
A text, a number, an amount and an identifier are typed a character at a time:
"a" is not an email address yet, so their problems wait until the user leaves
the field (`Left`, or the control's own `isTouched`), and from then on they
follow every keystroke. A rule builder is never "left": half a condition is how
a rule is made, so its problems show once the step has been tried, as the
problems of something the form does not draw itself do.
-}
touchedBy : Slot -> String -> Set String -> Set String
touchedBy slot key touched =
    case slot of
        SRule _ ->
            touched

        SText _ ->
            touched

        SMarkdown _ ->
            touched

        SNumber _ ->
            touched

        SMoney _ ->
            touched

        SMasked _ ->
            touched

        SQuantity _ ->
            touched

        _ ->
            Set.insert key touched


touch : String -> State step -> State step
touch key (State data) =
    State { data | touched = Set.insert key data.touched }


touchIf : Bool -> String -> State step -> State step
touchIf condition key state =
    if condition then
        touch key state

    else
        state


addRowTo : Form step fields values -> String -> State step -> ( State step, Cmd Msg )
addRowTo declared key (State data) =
    case ( Dict.get key data.slots, findDef key (expandedDefs declared data) |> Maybe.andThen .rows ) of
        ( Just (SRows group), Just (RowsPlan plan) ) ->
            let
                id =
                    group.next

                prefix =
                    rowPrefix key id

                order =
                    group.order ++ [ id ]

                slots =
                    seed (plan.defsAt prefix)
                        |> Dict.union data.slots
                        |> Dict.insert key (SRows { order = order, next = id + 1 })
            in
            if atLimit (RowsPlan plan) group.order then
                ( State data, Cmd.none )

            else
                ( State { data | slots = slots, rowNotes = Dict.insert key (RowAdded (List.length order)) data.rowNotes }
                , focusOn (rowFirstKey (RowsPlan plan) prefix key)
                )

        _ ->
            ( State data, Cmd.none )


removeRowFrom : Form step fields values -> String -> Int -> State step -> ( State step, Cmd Msg )
removeRowFrom declared key id (State data) =
    case ( Dict.get key data.slots, findDef key (expandedDefs declared data) |> Maybe.andThen .rows ) of
        ( Just (SRows group), Just (RowsPlan plan) ) ->
            let
                under k =
                    String.startsWith (rowPrefix key id ++ "-") k

                remaining =
                    List.filter (\other -> other /= id) group.order

                position =
                    indexOf id group.order |> Maybe.withDefault 0

                neighbour =
                    case List.drop position remaining of
                        next :: _ ->
                            Just next

                        [] ->
                            List.reverse remaining |> List.head

                target =
                    neighbour
                        |> Maybe.map (\other -> rowFirstKey (RowsPlan plan) (rowPrefix key other) key)
                        |> Maybe.withDefault key
            in
            ( State
                { data
                    | slots =
                        data.slots
                            |> Dict.filter (\k _ -> not (under k))
                            |> Dict.insert key (SRows { group | order = remaining })
                    , touched = Set.filter (not << under) data.touched
                    , server = Dict.filter (\k _ -> not (under k)) data.server
                    , rowNotes = Dict.insert key (RowRemoved (position + 1)) data.rowNotes
                }
            , focusOn target
            )

        _ ->
            ( State data, Cmd.none )


{-| Moves a row one place up (`-1`) or down (`1`) in its group. Only the order
changes: the row's values, problems and touched marks are keyed by its id and go
with it. The focus goes back to the button that was pressed, which is drawn again
at the row's new place.
-}
moveRowIn : String -> Int -> Int -> State step -> ( State step, Cmd Msg )
moveRowIn key id delta (State data) =
    case ( Dict.get key data.slots, indexOf id (rowIds key data) ) of
        ( Just (SRows group), Just from ) ->
            let
                to =
                    from + delta

                without =
                    List.filter (\other -> other /= id) group.order

                order =
                    List.take to without ++ id :: List.drop to without
            in
            if to < 0 || to >= List.length group.order then
                ( State data, Cmd.none )

            else
                ( State
                    { data
                        | slots = Dict.insert key (SRows { group | order = order }) data.slots
                        , rowNotes = Dict.insert key (RowMoved (to + 1)) data.rowNotes
                        , submission = Submission.edited key data.submission
                    }
                , focusOn (moveButtonId key id delta)
                )

        _ ->
            ( State data, Cmd.none )


moveButtonId : String -> Int -> Int -> String
moveButtonId key id delta =
    rowPrefix key id
        ++ (if delta < 0 then
                "-up"

            else
                "-down"
           )


atLimit : RowsPlan -> List Int -> Bool
atLimit (RowsPlan plan) order =
    case plan.maximum of
        Just most ->
            List.length order >= most

        Nothing ->
            False


indexOf : a -> List a -> Maybe Int
indexOf wanted list =
    list
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, item ) -> item == wanted)
        |> List.head
        |> Maybe.map Tuple.first


{-| The DOM id of the first field of a row, or the group's own id (the add
button) when the row has none.
-}
rowFirstKey : RowsPlan -> String -> String -> String
rowFirstKey (RowsPlan plan) prefix groupKey =
    plan.defsAt prefix |> List.head |> Maybe.map entryOf |> Maybe.withDefault groupKey


{-| The DOM id the focus goes to when it goes to this field: see `entryFor`.
-}
entryOf : Def -> String
entryOf def =
    entryFor def.key def.initial


{-| The DOM id the focus goes to for a field of this kind with this key: the
control itself; for a period the from date (`DateRangePicker` gives its two
inputs `<id>-from` and `<id>-to`, and no element has the id itself); for a rule
builder (a group that is no control) the button that adds a condition to its
root.
-}
entryFor : String -> Raw -> String
entryFor key raw =
    case raw of
        RRule _ ->
            RuleBuilder.focusId [] (RuleBuilder.init key) 0

        RPeriod _ ->
            key ++ "-from"

        RDateTime _ ->
            key ++ "-date"

        _ ->
            key


findDef : String -> List Def -> Maybe Def
findDef key defs =
    defs |> List.filter (\def -> def.key == key) |> List.head


focusOn : String -> Cmd Msg
focusOn key =
    Internal.focus key NoOp



-- DEFS AND PROBLEMS


{-| The fields of the form with the rows of every group in place, each row's
fields labelled with the row's position and put on the step of the group.
-}
expandedDefs : Form step fields values -> Data -> List Def
expandedDefs (Form form) data =
    expand data (form.defsAt form.prefix)


expand : Data -> List Def -> List Def
expand data defs =
    List.concatMap (expandOne data) defs


expandOne : Data -> Def -> List Def
expandOne data def =
    case def.rows of
        Nothing ->
            [ def ]

        Just (RowsPlan plan) ->
            def
                :: (rowIds def.key data
                        |> List.indexedMap
                            (\position id ->
                                plan.defsAt (rowPrefix def.key id)
                                    |> List.map (\sub -> { sub | step = def.step, label = rowLabel plan.item position sub.label })
                                    |> expand data
                            )
                        |> List.concat
                   )


diagnose : Locale -> Form step fields values -> Data -> List Def -> List Diagnosis
diagnose locale ((Form form) as declared) data defs =
    let
        byKey =
            Dict.fromList (List.map (\def -> ( def.key, def )) defs)

        now =
            settled declared data defs

        hidden =
            now.hidden

        visible def =
            not (Set.member def.key hidden)

        reading =
            now.reading

        fromFound f =
            case Dict.get f.field byKey of
                Just def ->
                    { field = f.field, target = reachable def f.target, label = def.label, message = f.message, step = def.step, origin = FromRule }

                Nothing ->
                    { field = f.field, target = f.target, label = f.label, message = f.message, step = 0, origin = FromRule }

        -- a field that is not shown has no problems, also none from its own rules on its empty value
        client =
            case form.readAt form.prefix locale reading of
                Ok _ ->
                    []

                Err found ->
                    found
                        |> List.filter (\f -> not (Set.member f.field hidden))
                        |> List.map fromFound

        wanted =
            now.wanted

        conditional =
            defs
                |> List.filter (\def -> visible def && Set.member def.key wanted && isBlankIn data def)
                |> List.map (\def -> { field = def.key, target = entryOf def, label = def.label, message = requiredText locale, step = def.step, origin = FromRule })

        bounded =
            defs
                |> List.filter visible
                |> List.filterMap
                    (\def ->
                        lookup def.key data
                            |> Maybe.andThen (limitProblem locale def.limits)
                            |> Maybe.map (\message -> { field = def.key, target = entryOf def, label = def.label, message = message, step = def.step, origin = FromRule })
                    )

        live =
            liveIn declared locale reading
                |> List.filter (\f -> not (Set.member f.field hidden))
                |> List.map fromFound

        server =
            defs
                |> List.filter visible
                |> List.filterMap
                    (\def ->
                        Dict.get def.key data.server
                            |> Maybe.map (\message -> { field = def.key, target = entryOf def, label = def.label, message = message, step = def.step, origin = FromServer })
                    )

        fromOutside =
            data.outside
                |> List.map
                    (\o ->
                        { field = o.field, target = o.field, label = o.label, message = o.message, step = Maybe.withDefault 0 o.step, origin = FromOutside }
                    )
    in
    client
        ++ conditional
        ++ bounded
        ++ live
        ++ server
        ++ (submissionProblems data defs
                |> List.map
                    (\d ->
                        if Set.member d.field hidden then
                            { d | field = "", target = "" }

                        else
                            d
                    )
           )
        ++ fromOutside


submissionProblems : Data -> List Def -> List Diagnosis
submissionProblems data defs =
    Submission.problems data.submission
        |> List.map
            (\p ->
                case findDef p.field defs of
                    Just def ->
                        { field = def.key, target = entryOf def, label = def.label, message = p.message, step = def.step, origin = FromServer }

                    Nothing ->
                        { field = "", target = "", label = "", message = p.message, step = data.current, origin = FromServer }
            )


requiredText : Locale -> String
requiredText locale =
    Locale.pick locale { nb = "Må fylles ut", en = "Required" }


{-| Every condition of the form and of the rows of its groups.
-}
conditionsIn : Form step fields values -> Data -> List Condition
conditionsIn (Form form) data =
    form.conditionsAt form.prefix ++ inRows (\(RowsPlan plan) prefix -> plan.conditionsAt prefix) data (form.defsAt form.prefix)


{-| The problems of every `checkFields` of the form and of the rows of its groups.
-}
liveIn : Form step fields values -> Locale -> Data -> List Found
liveIn (Form form) locale data =
    form.liveAt form.prefix locale data ++ inRows (\(RowsPlan plan) prefix -> plan.liveAt prefix locale data) data (form.defsAt form.prefix)


inRows : (RowsPlan -> String -> List a) -> Data -> List Def -> List a
inRows pick data defs =
    List.concatMap
        (\def ->
            case def.rows of
                Just ((RowsPlan plan) as group) ->
                    rowIds def.key data
                        |> List.concatMap
                            (\id ->
                                let
                                    prefix =
                                        rowPrefix def.key id
                                in
                                pick group prefix ++ inRows pick data (plan.defsAt prefix)
                            )

                Nothing ->
                    []
        )
        defs


{-| What every reader of the form sees now: the keys of the fields that are not
shown, the data with those fields read as empty (`reading`, for the values, the
rules and `checkFields`), and the keys of the fields a `requiredWhen` requires.
A field that is not shown is empty also for the conditions of other fields: the
conditions are judged on the data with the hidden fields emptied, again until
the answer stays the same (at most once more per condition, so that conditions
that contradict each other in a loop still come to an end).
-}
settled : Form step fields values -> Data -> List Def -> { hidden : Set String, reading : Data, wanted : Set String }
settled ((Form form) as declared) data defs =
    let
        rulesNow =
            conditionsIn declared data

        top =
            form.defsAt form.prefix

        settle budget hidden =
            let
                next =
                    hiddenAmong rulesNow (withoutHidden hidden defs data) data top
            in
            if next == hidden || budget <= 0 then
                next

            else
                settle (budget - 1) next

        hiddenNow =
            if List.any (\c -> c.kind == ShownWhen) rulesNow then
                settle (List.length rulesNow) (hiddenAmong rulesNow data data top)

            else
                Set.empty

        reading =
            withoutHidden hiddenNow defs data
    in
    { hidden = hiddenNow
    , reading = reading
    , wanted = requiredAmong rulesNow reading
    }


{-| The keys of the fields that are not shown when the conditions are judged on
`judged`: those whose `shownWhen` does not hold, and every field in the rows (of
`data`) of a group that is not shown.
-}
hiddenAmong : List Condition -> Data -> Data -> List Def -> Set String
hiddenAmong rulesNow judged data defs =
    let
        off =
            rulesNow
                |> List.filter (\c -> c.kind == ShownWhen && not (c.holds judged))
                |> List.map .key
                |> Set.fromList
    in
    if Set.isEmpty off then
        Set.empty

    else
        hideUnder off False data defs


hideUnder : Set String -> Bool -> Data -> List Def -> Set String
hideUnder off inside data defs =
    List.foldl
        (\def acc ->
            let
                hiddenNow =
                    inside || Set.member def.key off

                withSelf =
                    if hiddenNow then
                        Set.insert def.key acc

                    else
                        acc
            in
            case def.rows of
                Just (RowsPlan plan) ->
                    rowIds def.key data
                        |> List.foldl (\id all -> Set.union (hideUnder off hiddenNow data (plan.defsAt (rowPrefix def.key id))) all) withSelf

                Nothing ->
                    withSelf
        )
        Set.empty
        defs


requiredAmong : List Condition -> Data -> Set String
requiredAmong rulesNow data =
    rulesNow
        |> List.filter (\c -> c.kind == RequiredWhen && c.holds data)
        |> List.map .key
        |> Set.fromList


{-| The data as the values are read from it: a field that is not shown is read
as empty, and a group that is not shown has no rows.
-}
withoutHidden : Set String -> List Def -> Data -> Data
withoutHidden hidden defs data =
    if Set.isEmpty hidden then
        data

    else
        { data
            | slots =
                List.foldl
                    (\def slots ->
                        if Set.member def.key hidden then
                            case Dict.get def.key slots of
                                Just (SRows group) ->
                                    Dict.insert def.key (SRows { group | order = [] }) slots

                                Just _ ->
                                    Dict.insert def.key (newSlot def) slots

                                Nothing ->
                                    slots

                        else
                            slots
                    )
                    data.slots
                    defs
        }


{-| The data with the hidden fields read as empty, for `toValues`.
-}
readable : Form step fields values -> Data -> List Def -> Data
readable declared data defs =
    (settled declared data defs).reading


{-| For `Check.failingWhenHidden`: the labels of the fields with a `shownWhen`
whose empty value breaks their own rules (a `required`, an `atLeast`, a `rule`
that wants a ticked box), so that they would block `toValues` while they are
hidden. Every such field is hidden at once, on a new form.
-}
failingWhenHidden : Form step fields values -> List String
failingWhenHidden ((Form form) as declared) =
    let
        (State data) =
            init declared

        conditional =
            conditionsIn declared data
                |> List.filter (\c -> c.kind == ShownWhen)
                |> List.map .key
                |> Set.fromList

        hidden =
            hideUnder conditional False data (form.defsAt form.prefix)
    in
    case form.readAt form.prefix Locale.default (withoutHidden hidden (expandedDefs declared data) data) of
        Ok _ ->
            []

        Err found ->
            found
                |> List.filter (\f -> Set.member f.field hidden)
                |> List.map .label
                |> List.foldl
                    (\label all ->
                        if List.member label all then
                            all

                        else
                            all ++ [ label ]
                    )
                    []


isBlankIn : Data -> Def -> Bool
isBlankIn data def =
    case lookup def.key data of
        Just raw ->
            isBlank raw

        Nothing ->
            True


isBlank : Raw -> Bool
isBlank raw =
    case raw of
        RText value ->
            String.trim value == ""

        RKey value ->
            value == Nothing

        RKeys values ->
            List.isEmpty values

        RNumber value ->
            value == Nothing

        RUnreadable ->
            False

        RBool value ->
            not value

        RTags values ->
            List.isEmpty values

        RFiles values _ ->
            List.isEmpty values

        RRule value ->
            Rule.isEmpty value

        RRows ids ->
            List.isEmpty ids

        RDate value ->
            value == Nothing

        RPeriod value ->
            value == Nothing

        RTime value ->
            value == Nothing

        RDateTime value ->
            value == Nothing

        RMoney value ->
            value == Nothing

        RMasked value ->
            value == Nothing

        RQuantity amount _ ->
            amount == Nothing


{-| Where the focus goes for a problem: the target the rule named, or the way
into the field when it named the field itself (a rule builder is a group, not a
control).
-}
reachable : Def -> String -> String
reachable def target =
    if target == def.key then
        entryOf def

    else
        target


{-| Every problem once, in the order of the declaration: a field has its own
rule's problem first and the server's after it, and the problems given from
outside come last.
-}
standing : List Diagnosis -> List Def -> List Diagnosis
standing found defs =
    let
        known =
            Set.fromList (List.map .key defs)

        ofFields =
            defs
                |> List.filterMap
                    (\def ->
                        found
                            |> List.filter (\d -> d.field == def.key && d.origin /= FromOutside)
                            |> List.head
                    )

        strays =
            List.filter (\d -> (d.origin == FromRule || d.origin == FromServer) && not (Set.member d.field known)) found

        fromOutside =
            List.filter (\d -> d.origin == FromOutside) found
    in
    ofFields ++ strays ++ fromOutside


{-| A rule's problem shows once the field was left or edited, a server problem
always (until its field is edited), and a problem from outside once its step was
tried.
-}
isShown : Data -> Diagnosis -> Bool
isShown data d =
    case d.origin of
        FromRule ->
            Set.member d.field data.touched

        FromServer ->
            True

        FromOutside ->
            Set.member d.step data.attempted


asProblem : Form step fields values -> Diagnosis -> Problem step
asProblem declared d =
    { field = d.target
    , label = d.label
    , message = d.message
    , step = stepAt declared d.step
    }


stepAt : Form step fields values -> Int -> Maybe step
stepAt (Form form) index =
    form.steps |> List.drop index |> List.head |> Maybe.map .step


stepIndex : Form step fields values -> step -> Maybe Int
stepIndex (Form form) value =
    form.steps
        |> List.indexedMap Tuple.pair
        |> List.filter (\( _, info ) -> info.step == value)
        |> List.head
        |> Maybe.map Tuple.first



-- PROBLEMS AND FOCUS


{-| Everything that is wrong now, in the order of the declaration: the rules of
every field (whether or not the user has been there), the problems the server
gave that still stand, and the problems given to `outside`. A field has at most
one problem from the form, its own rule first and then the server's. This is the
list `toValues` gives when it fails, and the list for a review page or a count;
`summary` and the field's own message show the part of it that has come to
light.

    Fm.problems Locale.default form model.form
        |> List.map (\p -> p.label ++ ": " ++ p.message)

-}
problems : Locale -> Form step fields values -> State step -> List (Problem step)
problems locale declared current =
    case toValues locale declared current of
        Ok _ ->
            []

        Err found ->
            found


hasProblems : Form step fields values -> State step -> Bool
hasProblems declared current =
    not (List.isEmpty (problems Locale.default declared current))


{-| Gives the form the problems of something it does not hold itself, such as
the rule builder of a price rule. They count like the form's own: they are in
`problems`, `toValues` fails while they stand, the stepper marks their step, and
`summary` lists them once their step has been tried (`advance`, `reveal`,
`rejected`). Each is a `Problem` you write by hand; its `field` is the DOM id of
the element the summary moves the focus to, and its `step` the step it belongs
to.

The list replaces the one given before, so compute it from your model and call
it at the end of your `update`, for example in the same place that handles the
messages of the rule builder:

    ( { model | form = Fm.outside declaration (ruleProblems model) model.form }, cmd )

-}
outside : Form step fields values -> List (Problem step) -> State step -> State step
outside declared found (State data) =
    State
        { data
            | outside =
                List.map
                    (\p ->
                        { field = p.field
                        , label = p.label
                        , message = p.message
                        , step = p.step |> Maybe.andThen (stepIndex declared)
                        }
                    )
                    found
        }


{-| A message from the server tied to a field. Map the backend's own field type
to a handle once, in the application:

    fromBackend : Backend.Problem -> Fm.Problem step
    fromBackend p =
        case p.field of
            Backend.Name ->
                Fm.problem f.name p.message

            Backend.Country ->
                Fm.problem f.country p.message

The label and the step are filled in from the declaration. A field in a row has
a handle for each row: `Fm.rowFields f.contacts state`, then the row at the
position the server named.

-}
problem : Field c -> String -> Problem step
problem (Field field) message =
    { field = field.key, label = field.label, message = message, step = Nothing }


{-| The same for a field in a row of a group, counted from 0 as the server
counts. `Nothing` when the group has no such row.
-}
problemInRow : Field (Rows rowFields) -> Int -> (rowFields -> Field c) -> String -> State step -> Maybe (Problem step)
problemInRow group position pick message state =
    if position < 0 then
        Nothing

    else
        rowFields group state
            |> List.drop position
            |> List.head
            |> Maybe.map (\row -> problem (pick row) message)


rejected : List (Problem step) -> Form step fields values -> State step -> ( State step, Cmd Msg )
rejected found ((Form form) as declared) (State data) =
    let
        defs =
            expandedDefs declared data

        known =
            List.map .key defs

        server =
            found
                |> List.filter (\p -> List.member p.field known)
                |> List.foldl (\p all -> Dict.update p.field (\old -> Just (Maybe.withDefault p.message old)) all) Dict.empty

        withServer =
            { data | server = server }

        first =
            standing (diagnose Locale.default declared withServer defs) defs |> List.head

        last =
            max 0 (List.length form.steps - 1)

        onReview =
            data.current == last && isEmptyStep last defs

        landed =
            case ( first, form.steps ) of
                ( Just d, _ :: _ ) ->
                    -- the review step lists every problem of every step: stay there
                    if onReview then
                        withServer

                    else
                        { withServer | current = d.step }

                _ ->
                    withServer
    in
    ( State (revealSteps (allSteps declared) defs landed)
    , FormLayout.focusSummary form.prefix NoOp
    )


reveal : Form step fields values -> State step -> ( State step, Cmd Msg )
reveal ((Form form) as declared) (State data) =
    ( State (revealSteps (allSteps declared) (expandedDefs declared data) data)
    , FormLayout.focusSummary form.prefix NoOp
    )


allSteps : Form step fields values -> List Int
allSteps (Form form) =
    List.range 0 (max 0 (List.length form.steps - 1))


{-| Touches every field of these steps and marks the steps as tried.
-}
revealSteps : List Int -> List Def -> Data -> Data
revealSteps indexes defs data =
    let
        onSteps =
            List.filter (\def -> List.member def.step indexes) defs
    in
    { data
        | touched = List.foldl (\def all -> Set.insert def.key all) data.touched onSteps
        , slots = List.foldl (\def all -> Dict.update def.key (Maybe.map showIssues) all) data.slots onSteps
        , attempted = List.foldl Set.insert data.attempted indexes
    }


showIssues : Slot -> Slot
showIssues slot =
    case slot of
        SRule state ->
            SRule (RuleBuilder.showIssues state)

        _ ->
            slot


{-| Moves the focus to a field, so the application never writes a DOM id. Map
the `Cmd` with your message constructor. Nothing happens when the field is not
on screen.

    Fm.focus f.name |> Cmd.map FormMsg

-}
focus : Field c -> Cmd Msg
focus handle =
    focusOn (domId handle)


{-| A message that puts a value in a field as the user's edit: the field is dirty,
the server's problem for it goes, and its problems show as for the form's own
control of that kind. For a control the application draws itself.
-}
editField : Field c -> c -> Msg
editField (Field field) value =
    Edited field.key (field.toRaw value)


{-| A message that marks a field as left, so that its problems show from now on.
-}
leftField : Field c -> Msg
leftField (Field field) =
    Left field.key


{-| The problem shown at a field in this view, for a control the application
draws itself.
-}
problemText : View msg -> Field c -> Maybe String
problemText (View view) (Field field) =
    Dict.get field.key view.byField


goToProblem : Form step fields values -> Problem step -> State step -> ( State step, Cmd Msg )
goToProblem declared p (State data) =
    case p.step |> Maybe.andThen (stepIndex declared) of
        Just index ->
            ( State { data | current = index }, focusOn p.field )

        Nothing ->
            ( State data, focusOn p.field )


{-| A line of the summary: the step it is listed under and the DOM id of the
element it leads to.
-}
goToKey : Form step fields values -> Int -> String -> State step -> ( State step, Cmd Msg )
goToKey (Form form) index key (State data) =
    if List.isEmpty form.steps then
        ( State data, focusOn key )

    else
        ( State { data | current = clamp 0 (List.length form.steps - 1) index }, focusOn key )



-- STEPS


{-| The step the form is on, or `Nothing` in a form that was declared without
steps.

    case Fm.currentStep declaration model.form of
        Just Company ->
            viewCompany model

        Just Contacts ->
            viewContacts model

        _ ->
            Html.text ""

-}
currentStep : Form step fields values -> State step -> Maybe step
currentStep declared (State data) =
    stepAt declared data.current


attempted : Form step fields values -> step -> State step -> Bool
attempted declared value (State data) =
    case stepIndex declared value of
        Just index ->
            Set.member index data.attempted

        Nothing ->
            False


{-| What the Next and Save buttons do. On a step before the last it checks that
step: with problems, they are shown, the step is marked as failed in the stepper
and the focus goes to the summary; without, the form moves on and the focus goes
to the first field of the next step. On the last step it checks the whole form:
with problems, they are all shown and the form goes to the review step (or, when
the last step has fields, to the first step with a problem); without,
`submit` is the record, ready to send. Sending it and keeping the
`FormLayout.Status` stays with the application.

    Submit ->
        let
            next =
                Fm.advance declaration model.form
        in
        ( { model | form = next.state }
        , Cmd.batch [ Cmd.map FormMsg next.cmd, Maybe.map send next.submit |> Maybe.withDefault Cmd.none ]
        )

-}
advance : Form step fields values -> State step -> { state : State step, cmd : Cmd Msg, submit : Maybe values }
advance ((Form form) as declared) ((State data) as current) =
    let
        defs =
            expandedDefs declared data

        found =
            standing (diagnose Locale.default declared data defs) defs

        last =
            max 0 (List.length form.steps - 1)
    in
    if data.current < last then
        case List.filter (\d -> d.step == data.current) found of
            [] ->
                let
                    ( entered, cmd ) =
                        enter declared (data.current + 1) data
                in
                { state = State entered, cmd = cmd, submit = Nothing }

            _ ->
                { state = State (revealSteps [ data.current ] defs data)
                , cmd = FormLayout.focusSummary form.prefix NoOp
                , submit = Nothing
                }

    else
        case ( found, toValues Locale.default declared current ) of
            ( [], Ok values ) ->
                { state = current, cmd = Cmd.none, submit = Just values }

            _ ->
                let
                    target =
                        if not (List.isEmpty form.steps) && isEmptyStep last defs then
                            last

                        else
                            found |> List.head |> Maybe.map .step |> Maybe.withDefault data.current

                    moved_ =
                        { data | current = target }
                in
                { state = State (revealSteps (allSteps declared) defs moved_)
                , cmd = FormLayout.focusSummary form.prefix NoOp
                , submit = Nothing
                }


back : Form step fields values -> State step -> ( State step, Cmd Msg )
back declared (State data) =
    if data.current <= 0 then
        ( State data, Cmd.none )

    else
        enter declared (data.current - 1) data |> Tuple.mapFirst State


goTo : Form step fields values -> step -> State step -> ( State step, Cmd Msg )
goTo declared value ((State _) as current) =
    case stepIndex declared value of
        Just index ->
            goToIndex declared index current

        Nothing ->
            ( current, Cmd.none )


goToIndex : Form step fields values -> Int -> State step -> ( State step, Cmd Msg )
goToIndex ((Form form) as declared) target (State data) =
    let
        last =
            max 0 (List.length form.steps - 1)

        index =
            clamp 0 last target
    in
    if index <= data.current then
        enter declared index data |> Tuple.mapFirst State

    else
        let
            defs =
                expandedDefs declared data

            found =
                standing (diagnose Locale.default declared data defs) defs

            blocking =
                List.range data.current (index - 1)
                    |> List.filter (\s -> List.any (\d -> d.step == s) found)
                    |> List.head
        in
        case blocking of
            Nothing ->
                enter declared index data |> Tuple.mapFirst State

            Just bad ->
                ( State (revealSteps [ bad ] defs { data | current = bad })
                , FormLayout.focusSummary form.prefix NoOp
                )


{-| Moves to a step and puts the focus on its first field.
-}
enter : Form step fields values -> Int -> Data -> ( Data, Cmd Msg )
enter ((Form form) as declared) index data =
    let
        defs =
            expandedDefs declared data

        hidden =
            (settled declared data defs).hidden

        onStep =
            List.filter (\def -> def.step == index && not (Set.member def.key hidden)) defs

        firstField =
            case List.filter (\def -> not (isGroup def)) onStep |> List.head of
                Just def ->
                    Just (entryOf def)

                Nothing ->
                    List.head onStep |> Maybe.map entryOf
    in
    ( { data | current = index }
    , case firstField of
        Just key ->
            focusOn key

        Nothing ->
            -- a step with no fields of the form: focus its anchor (see `summary`)
            FormLayout.focusSummary form.prefix NoOp
    )


isGroup : Def -> Bool
isGroup def =
    case def.rows of
        Just _ ->
            True

        Nothing ->
            False


{-| A step with no fields of its own: the review step.
-}
isEmptyStep : Int -> List Def -> Bool
isEmptyStep index defs =
    not (List.any (\def -> def.step == index) defs)



-- VIEWS


bind : Locale -> (Msg -> msg) -> Form step fields values -> State step -> View msg
bind locale toMsg ((Form form) as declared) (State data) =
    let
        defs =
            expandedDefs declared data

        now =
            settled declared data defs

        hidden =
            now.hidden

        wanted =
            now.wanted

        drawn =
            defs
                |> List.filter (\def -> not (Set.member def.key hidden))
                |> List.map (\def -> { def | required = def.required || Set.member def.key wanted })

        found =
            diagnose locale declared data defs

        visible =
            List.filter (isShown data) found

        winners =
            visible
                |> List.filter (\d -> d.origin /= FromOutside)
                |> List.foldr (\d all -> Dict.insert d.field d all) Dict.empty

        byField =
            Dict.map (\_ d -> d.message) winners

        ofFields =
            defs
                |> List.filterMap
                    (\def ->
                        Dict.get def.key winners
                            |> Maybe.map (\d -> { field = d.target, label = def.label, message = d.message, step = def.step })
                    )

        ofOutside =
            visible
                |> List.filter (\d -> d.origin == FromOutside || (d.origin == FromServer && d.field == ""))
                |> List.map (\d -> { field = d.target, label = d.label, message = d.message, step = d.step })

        shown =
            ofFields ++ ofOutside

        stepLabel index =
            form.steps |> List.drop index |> List.head |> Maybe.map .label |> Maybe.withDefault ""

        listed =
            if List.isEmpty form.steps then
                shown

            else if data.current == List.length form.steps - 1 && isEmptyStep data.current defs then
                standing found defs
                    |> List.map
                        (\d ->
                            { field = d.target
                            , label = d.label ++ " (" ++ stepLabel d.step ++ ")"
                            , message = d.message
                            , step = d.step
                            }
                        )

            else
                List.filter (\p -> p.step == data.current) shown
    in
    View
        { toMsg = toMsg
        , locale = locale
        , prefix = form.prefix
        , defs = Dict.fromList (List.map (\def -> ( def.key, def )) drawn)
        , slots = data.slots
        , byField = byField
        , rowNotes = data.rowNotes
        , listed = listed
        , stepInfo =
            form.steps
                |> List.indexedMap (\index info -> { label = info.label, failed = List.any (\p -> p.step == index) shown })
        , current = data.current
        , anchor =
            if not (List.isEmpty form.steps) && isEmptyStep data.current defs then
                Just (stepLabel data.current)

            else
                Nothing
        , hidden = hidden
        , submitting = Submission.status data.submission == FormLayout.Submitting
        }


stepOfListed : List Listed -> String -> Int
stepOfListed listed key =
    listed
        |> List.filter (\p -> p.field == key)
        |> List.head
        |> Maybe.map .step
        |> Maybe.withDefault 0


{-| Everything the declaration says about a field and the view needs: the
attributes that win over the application's own.
-}
fieldDef : View msg -> Field c -> Maybe ( Def, Slot )
fieldDef (View view) (Field field) =
    case ( Dict.get field.key view.defs, Dict.get field.key view.slots ) of
        ( Just def, Just slot ) ->
            Just ( def, slot )

        _ ->
            Nothing


problemOf : View msg -> Def -> Maybe String
problemOf (View view) def =
    Dict.get def.key view.byField


mismatch : View msg -> Field c -> String -> Html msg
mismatch (View view) (Field field) wanted =
    if Set.member field.key view.hidden then
        Html.text ""

    else
        -- klar-live: one-shot a field declared as the wrong kind is a programming error: the alert is inserted once and stays
        mismatchText (View view) (Field field) wanted


mismatchText : View msg -> Field c -> String -> Html msg
mismatchText (View view) (Field field) wanted =
    Html.p
        [ Attr.id field.key
        , Attr.attribute "role" "alert"
        , Internal.cls [ "klar-field__error" ]
        ]
        [ Html.text
            (Locale.pick view.locale
                { nb = "Feltet «" ++ field.label ++ "» er ikke deklarert som " ++ wanted ++ "."
                , en = "The field \"" ++ field.label ++ "\" is not declared as " ++ wanted ++ "."
                }
            )
        ]


textInput : View msg -> Field String -> List (TextInput.Attribute msg) -> Html msg
textInput ((View view) as bound) field attributes =
    case textDef bound field of
        Just ( def, value ) ->
            TextInput.view
                (attributes
                    ++ declaredAttributes def TextInput.hint TextInput.required
                    ++ locking bound TextInput.readOnly
                    ++ [ TextInput.settings (Settings.withLocale view.locale Settings.default)
                       , TextInput.id def.key
                       , TextInput.label def.label
                       , TextInput.errorMaybe (problemOf bound def)
                       , TextInput.value value
                       , TextInput.onInput (\typed -> view.toMsg (Typed def.key typed))
                       , TextInput.onBlur (view.toMsg (Left def.key))
                       ]
                )

        _ ->
            mismatch bound field "text"


textArea : View msg -> Field String -> List (TextArea.Attribute msg) -> Html msg
textArea ((View view) as bound) field attributes =
    case textDef bound field of
        Just ( def, value ) ->
            TextArea.view
                (attributes
                    ++ declaredAttributes def TextArea.hint TextArea.required
                    ++ locking bound TextArea.readOnly
                    ++ [ TextArea.settings (Settings.withLocale view.locale Settings.default)
                       , TextArea.id def.key
                       , TextArea.label def.label
                       , TextArea.errorMaybe (problemOf bound def)
                       , TextArea.value value
                       , TextArea.onInput (\typed -> view.toMsg (Typed def.key typed))
                       , TextArea.onBlur (view.toMsg (Left def.key))
                       ]
                )

        _ ->
            mismatch bound field "text"


numberInput : View msg -> Field (Maybe Float) -> List (NumberInput.Attribute msg) -> Html msg
numberInput ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SNumber state ) ->
            NumberInput.view (\inner -> view.toMsg (NumberMsg def.key inner))
                (attributes
                    ++ declaredAttributes def NumberInput.hint NumberInput.required
                    ++ locking bound NumberInput.readOnly
                    ++ [ NumberInput.settings (Settings.default |> Settings.withLocale view.locale)
                       , NumberInput.label def.label
                       , NumberInput.errorMaybe (problemOf bound def)
                       ]
                    ++ numberLimits def.limits
                    ++ (Maybe.map (\places -> [ NumberInput.decimals places ]) def.limits.decimals |> Maybe.withDefault [])
                )
                state

        _ ->
            mismatch bound field "a number"


select : View msg -> Field (Maybe id) -> Remote (List (Select.Option id)) -> List (Select.Attribute String msg) -> Html msg
select ((View view) as bound) ((Field field) as handle) options attributes =
    case fieldDef bound handle of
        Just ( def, SSelect state ) ->
            Select.view (\inner -> view.toMsg (SelectMsg def.key inner))
                (Select.settings (Settings.withLocale view.locale Settings.default)
                    :: attributes
                    ++ declaredAttributes def Select.hint Select.required
                    ++ locking bound Select.readOnly
                    ++ [ Select.label def.label
                       , Select.errorMaybe (problemOf bound def)
                       , Select.remote (Remote.map (List.map (Select.mapOption (keyOf field.toRaw << Just))) options)
                       ]
                )
                state

        _ ->
            mismatch bound handle "a choice"


{-| A multi select for a `choices` field.
-}
multiSelect : View msg -> Field (List id) -> Remote (List (Select.Option id)) -> List (MultiSelect.Attribute String msg) -> Html msg
multiSelect ((View view) as bound) ((Field field) as handle) options attributes =
    case fieldDef bound handle of
        Just ( def, SMulti state ) ->
            MultiSelect.view (\inner -> view.toMsg (MultiMsg def.key inner))
                (MultiSelect.settings (Settings.withLocale view.locale Settings.default)
                    :: attributes
                    ++ declaredAttributes def MultiSelect.hint MultiSelect.required
                    ++ locking bound MultiSelect.readOnly
                    ++ [ MultiSelect.label def.label
                       , MultiSelect.errorMaybe (problemOf bound def)
                       , MultiSelect.remote (Remote.map (List.map (Select.mapOption (keyOf field.toRaw << List.singleton))) options)
                       ]
                )
                state

        _ ->
            mismatch bound handle "several choices"


declaredAttributes : Def -> (String -> a) -> a -> List a
declaredAttributes def hintAttribute requiredAttribute =
    List.filterMap identity
        [ Maybe.map hintAttribute def.hint
        , if def.required then
            Just requiredAttribute

          else
            Nothing
        ]


keyOf : (a -> Raw) -> a -> String
keyOf toRaw value =
    case toRaw value of
        RKey (Just key) ->
            key

        RKeys [ key ] ->
            key

        _ ->
            ""


{-| The definition and the text of a text field, whichever control drew it last.
-}
textDef : View msg -> Field String -> Maybe ( Def, String )
textDef bound field =
    case fieldDef bound field of
        Just ( def, SText value ) ->
            Just ( def, value )

        Just ( def, SMarkdown editor ) ->
            Just ( def, MarkdownEditor.value editor )

        _ ->
            Nothing


markdownFrom : String -> String -> MarkdownEditor.State
markdownFrom key value =
    MarkdownEditor.setValue value (MarkdownEditor.init key)


markdownEditor : View msg -> Field String -> List (MarkdownEditor.Attribute msg) -> Html msg
markdownEditor ((View view) as bound) field attributes =
    let
        draw def editor =
            MarkdownEditor.view (\inner -> view.toMsg (MarkdownMsg def.key inner))
                (attributes
                    ++ declaredAttributes def MarkdownEditor.hint MarkdownEditor.required
                    ++ locking bound MarkdownEditor.readOnly
                    ++ [ MarkdownEditor.settings (Settings.default |> Settings.withLocale view.locale)
                       , MarkdownEditor.label def.label
                       , MarkdownEditor.errorMaybe (problemOf bound def)
                       , MarkdownEditor.onBlur (view.toMsg (Left def.key))
                       ]
                )
                editor
    in
    case fieldDef bound field of
        Just ( def, SText value ) ->
            draw def (markdownFrom def.key value)

        Just ( def, SMarkdown editor ) ->
            draw def editor

        _ ->
            mismatch bound field "text"


tagInput : View msg -> Field (List String) -> List (TagInput.Attribute msg) -> Html msg
tagInput ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, STags state ) ->
            TagInput.view (\inner -> view.toMsg (TagsMsg def.key inner))
                (attributes
                    ++ declaredAttributes def TagInput.hint TagInput.required
                    ++ locking bound TagInput.readOnly
                    ++ [ TagInput.settings (Settings.withLocale view.locale Settings.default)
                       , TagInput.label def.label
                       , TagInput.errorMaybe (problemOf bound def)
                       ]
                )
                state

        _ ->
            mismatch bound field "tags"


fileDrop : View msg -> Field (List FileDrop.FileInfo) -> List (FileDrop.Attribute msg) -> Html msg
fileDrop ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SFiles state ) ->
            FileDrop.view (\inner -> view.toMsg (FilesMsg def.key inner))
                (attributes
                    ++ declaredAttributes def FileDrop.hint FileDrop.required
                    ++ locking bound FileDrop.disabled
                    ++ [ FileDrop.settings (Settings.default |> Settings.withLocale view.locale)
                       , FileDrop.label def.label
                       , FileDrop.errorMaybe (problemOf bound def)
                       ]
                )
                state

        _ ->
            mismatch bound field "files"


{-| A rule builder for a `conditions` field. The label, hint and required mark
are the declaration's, and a problem with the rule as a whole ("Add a
condition") is shown under it; the problems of single conditions are shown on
the conditions. The fields (what a rule can talk about, with the options the
user chooses among) and the other settings are the application's attributes.
-}
ruleBuilder : View msg -> Field Rule.Rule -> List (Rule.Field ()) -> List (RuleBuilder.Attribute () msg) -> Html msg
ruleBuilder ((View view) as bound) field fieldList attributes =
    case fieldDef bound field of
        Just ( def, SRule state ) ->
            RuleBuilder.view (\inner -> view.toMsg (RuleMsg def.key inner))
                (RuleBuilder.settings (Settings.withLocale view.locale Settings.default)
                    :: attributes
                    ++ declaredAttributes def RuleBuilder.hint RuleBuilder.required
                    ++ [ RuleBuilder.fields fieldList
                       , RuleBuilder.label def.label
                       , RuleBuilder.errorMaybe
                            (if List.isEmpty (RuleBuilder.issues view.locale fieldList state) then
                                problemOf bound def

                             else
                                Nothing
                            )
                       ]
                )
                state

        _ ->
            mismatch bound field "conditions"


{-| A switch for a `toggle` field. The hint of the declaration is its
description.
-}
switch : View msg -> Field Bool -> List (Switch.Attribute msg) -> Html msg
switch ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SToggle value ) ->
            Switch.view
                (attributes
                    ++ locking bound Switch.readOnly
                    ++ List.filterMap identity
                        [ Maybe.map Switch.hint def.hint
                        , Maybe.map Switch.error (problemOf bound def)
                        ]
                    ++ [ Switch.settings (Settings.withLocale view.locale Settings.default)
                       , Switch.id def.key
                       , Switch.label def.label
                       , Switch.checked value
                       , Switch.onCheck (\on -> view.toMsg (Toggled def.key on))
                       ]
                )

        _ ->
            mismatch bound field "a switch"


{-| A checkbox for a `toggle` field, for a choice that is saved with the form
("I accept the terms of delivery"). The label, the hint, the problem and the
value are the form's; `Spec.rule identity` makes ticking it a must.
-}
checkbox : View msg -> Field Bool -> List (Checkbox.Attribute msg) -> Html msg
checkbox ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SToggle value ) ->
            Checkbox.view
                (attributes
                    ++ locking bound Checkbox.readOnly
                    ++ List.filterMap identity
                        [ Maybe.map Checkbox.hint def.hint
                        , Maybe.map Checkbox.error (problemOf bound def)
                        ]
                    ++ [ Checkbox.id def.key
                       , Checkbox.label def.label
                       , Checkbox.checked value
                       , Checkbox.onCheck (\on -> view.toMsg (Toggled def.key on))
                       ]
                )

        _ ->
            mismatch bound field "a toggle"


{-| Radio buttons for a `choice` field, for two to five options that people
should see all at once. The options are the same `Select.Option` values a
`select` takes (`Select.option`, `Select.withDescription`,
`Select.disabledOption`), so a choice can move between the two controls without
a change to its options. The label is the legend of the group.
-}
radio : View msg -> Field (Maybe id) -> List (Select.Option id) -> List (Radio.Attribute String msg) -> Html msg
radio ((View view) as bound) ((Field field) as handle) options attributes =
    case fieldDef bound handle of
        Just ( def, SSelect state ) ->
            Radio.view
                (attributes
                    ++ declaredAttributes def Radio.hint Radio.required
                    ++ locking bound Radio.readOnly
                    ++ [ Radio.id def.key
                       , Radio.label def.label
                       , Radio.errorMaybe (problemOf bound def)
                       , Radio.options (List.map (radioOption field.toRaw) options)
                       , Radio.selected (Select.value state)
                       , Radio.onChange (\key -> view.toMsg (Picked def.key key))
                       ]
                )

        _ ->
            mismatch bound handle "a choice"


segmented : View msg -> Field (Maybe id) -> List (Select.Option id) -> List (SegmentedControl.Attribute String msg) -> Html msg
segmented ((View view) as bound) ((Field field) as handle) options attributes =
    case fieldDef bound handle of
        Just ( def, SSelect state ) ->
            SegmentedControl.view
                (attributes
                    ++ declaredAttributes def SegmentedControl.hint SegmentedControl.required
                    ++ locking bound SegmentedControl.readOnly
                    ++ [ SegmentedControl.id def.key
                       , SegmentedControl.label def.label
                       , SegmentedControl.errorMaybe (problemOf bound def)
                       , SegmentedControl.options (List.map (segmentOption field.toRaw) options)

                       -- No segment has the empty key: nothing is chosen yet.
                       , SegmentedControl.selected (Select.value state |> Maybe.withDefault "")
                       , SegmentedControl.onChange (\key -> view.toMsg (Picked def.key key))
                       ]
                )

        _ ->
            mismatch bound handle "a choice"


segmentOption : (Maybe id -> Raw) -> Select.Option id -> SegmentedControl.Option String
segmentOption toRaw choice_ =
    SegmentedControl.option (keyOf toRaw (Just (Option.value choice_))) (Option.label choice_)
        |> (if Option.isDisabled choice_ then
                SegmentedControl.disabledOption

            else
                identity
           )


slider : View msg -> Field (Maybe Float) -> List (Slider.Attribute msg) -> Html msg
slider ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SNumber state ) ->
            Slider.view
                (attributes
                    ++ declaredAttributes def Slider.hint Slider.required
                    ++ locking bound Slider.readOnly
                    ++ [ Slider.id def.key
                       , Slider.settings (Settings.withLocale view.locale Settings.default)
                       , Slider.label def.label
                       , Slider.errorMaybe (problemOf bound def)
                       , Slider.onInput (\value -> view.toMsg (Slid def.key value))
                       ]
                    ++ List.filterMap identity
                        [ Maybe.map Slider.min def.limits.min
                        , Maybe.map Slider.max def.limits.max
                        , Maybe.map (\places -> Slider.step (1 / toFloat (10 ^ places))) def.limits.decimals
                        , Maybe.map Slider.value (NumberInput.value state)
                        ]
                )

        _ ->
            mismatch bound field "a number"


radioOption : (Maybe id -> Raw) -> Select.Option id -> Radio.Option String
radioOption toRaw choice_ =
    Radio.option (keyOf toRaw (Just (Option.value choice_))) (Option.label choice_)
        |> (case Option.description choice_ of
                Just text_ ->
                    Radio.withDescription text_

                Nothing ->
                    identity
           )
        |> (if Option.isDisabled choice_ then
                Radio.disabledOption

            else
                identity
           )


{-| A date picker for a `date` field. The limits of `Spec.minDate` and
`Spec.maxDate` are given to the calendar for you; the `settings` of the application
(for the marker, the "Today" button and short forms such as `+3`) and a limit that
depends on today are the application's attributes (`DatePicker.settings model.settings`,
`DatePicker.min` with the day from `Settings.today`).
-}
datePicker : View msg -> Field (Maybe Date) -> List (DatePicker.Attribute msg) -> Html msg
datePicker ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SDate state ) ->
            DatePicker.view (\inner -> view.toMsg (DateMsg def.key inner))
                (DatePicker.settings (Settings.withLocale view.locale Settings.default)
                    :: attributes
                    ++ declaredAttributes def DatePicker.hint DatePicker.required
                    ++ locking bound DatePicker.readOnly
                    ++ [ DatePicker.label def.label
                       , DatePicker.errorMaybe (problemOf bound def)
                       ]
                    ++ dateLimits def.limits
                )
                state

        _ ->
            mismatch bound field "a date"


timePicker : View msg -> Field (Maybe TimePicker.Time) -> List (TimePicker.Attribute msg) -> Html msg
timePicker ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, STime state ) ->
            TimePicker.view (\inner -> view.toMsg (TimeMsg def.key inner))
                (attributes
                    ++ declaredAttributes def TimePicker.hint TimePicker.required
                    ++ locking bound TimePicker.readOnly
                    ++ [ TimePicker.settings (Settings.withLocale view.locale Settings.default)
                       , TimePicker.label def.label
                       , TimePicker.errorMaybe (problemOf bound def)
                       ]
                )
                state

        _ ->
            mismatch bound field "a time"


dateTimePicker : View msg -> Field (Maybe DateTimePicker.DateTime) -> List (DateTimePicker.Attribute msg) -> Html msg
dateTimePicker ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SDateTime state ) ->
            DateTimePicker.view (\inner -> view.toMsg (DateTimeMsg def.key inner))
                (DateTimePicker.settings (Settings.withLocale view.locale Settings.default)
                    :: attributes
                    ++ declaredAttributes def DateTimePicker.hint DateTimePicker.required
                    ++ locking bound DateTimePicker.readOnly
                    ++ [ DateTimePicker.label def.label
                       , DateTimePicker.errorMaybe (problemOf bound def)
                       ]
                )
                state

        _ ->
            mismatch bound field "a date and time"


dateRangePicker : View msg -> Field (Maybe ( Date, Date )) -> List (DateRangePicker.Attribute msg) -> Html msg
dateRangePicker ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SPeriod state ) ->
            DateRangePicker.view (\inner -> view.toMsg (PeriodMsg def.key inner))
                (DateRangePicker.settings (Settings.withLocale view.locale Settings.default)
                    :: attributes
                    ++ declaredAttributes def DateRangePicker.hint DateRangePicker.required
                    ++ locking bound DateRangePicker.readOnly
                    ++ [ DateRangePicker.label def.label
                       , DateRangePicker.errorMaybe (problemOf bound def)
                       ]
                )
                state

        _ ->
            mismatch bound field "a period"


{-| An amount field for a `money` field, in the currency of the declaration.
The limits of `Spec.minMoney` and `Spec.maxMoney` (and with them whether a
negative amount is allowed) are given to the field for you.
-}
moneyInput : View msg -> Field (Maybe Money) -> List (MoneyInput.Attribute msg) -> Html msg
moneyInput ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SMoney state ) ->
            MoneyInput.view (\inner -> view.toMsg (MoneyMsg def.key inner))
                (attributes
                    ++ declaredAttributes def MoneyInput.hint MoneyInput.required
                    ++ locking bound MoneyInput.readOnly
                    ++ [ MoneyInput.settings (Settings.default |> Settings.withLocale view.locale)
                       , MoneyInput.label def.label
                       , MoneyInput.errorMaybe (problemOf bound def)
                       ]
                    ++ moneyLimits def.limits
                )
                state

        _ ->
            mismatch bound field "an amount"


{-| A masked field for a `masked` field: the identifier is written in its groups
as it is typed, and its check digit is checked.
-}
maskedInput : View msg -> Field (Maybe String) -> List (MaskedInput.Attribute msg) -> Html msg
maskedInput ((View view) as bound) field attributes =
    case fieldDef bound field of
        Just ( def, SMasked state ) ->
            MaskedInput.view (\inner -> view.toMsg (MaskedMsg def.key inner))
                (attributes
                    ++ declaredAttributes def MaskedInput.hint MaskedInput.required
                    ++ locking bound MaskedInput.readOnly
                    ++ [ MaskedInput.settings (Settings.default |> Settings.withLocale view.locale)
                       , MaskedInput.label def.label
                       , MaskedInput.errorMaybe (problemOf bound def)
                       ]
                )
                state

        _ ->
            mismatch bound field "an identifier"


quantityInput : View msg -> Field (Maybe { amount : Float, unit : id }) -> List (QuantityInput.Unit id) -> List (QuantityInput.Attribute msg) -> Html msg
quantityInput ((View view) as bound) ((Field field) as handle) units attributes =
    let
        unitKey id =
            case field.toRaw (Just { amount = 0, unit = id }) of
                RQuantity _ (Just key) ->
                    key

                _ ->
                    ""
    in
    case fieldDef bound handle of
        Just ( def, SQuantity held ) ->
            QuantityInput.view (\inner -> view.toMsg (QuantityMsg def.key view.locale inner))
                (attributes
                    ++ declaredAttributes def QuantityInput.hint QuantityInput.required
                    ++ locking bound QuantityInput.readOnly
                    ++ [ QuantityInput.settings (Settings.withLocale view.locale Settings.default)
                       , QuantityInput.label def.label
                       , QuantityInput.errorMaybe (problemOf bound def)
                       ]
                )
                { ids = Ids.make { toKey = identity, fromKey = Just }
                , units = List.map (Quantity.mapUnit unitKey) units
                }
                -- Drawn untouched: the control then shows the form's problem, never its
                -- own, so the field and the summary say the same.
                (Quantity.setUntouched (shownQuantity view.locale held))

        _ ->
            mismatch bound handle "a quantity"


{-| The button that adds a row to a group, with the group's problem under it
("Add at least 1") when that is showing. The new row is added at the end and its
first field gets the focus. The button's DOM id is the group's: it is where the
summary and the focus after removing the last row lead.

    Fm.addRow v f.contacts [] "Add contact"

-}
addRow : View msg -> Field (Rows rowFields) -> List (Button.Attribute msg) -> String -> Html msg
addRow ((View view) as bound) (Field field) attributes label =
    case Dict.get field.key view.defs of
        -- klar-live: verified the field is declared when the form is drawn the first time; the region is not toggled
        Just def ->
            let
                order =
                    case Dict.get field.key view.slots of
                        Just (SRows group) ->
                            group.order

                        _ ->
                            []

                full =
                    Maybe.map (\plan -> atLimit plan order) def.rows |> Maybe.withDefault False
            in
            Html.div []
                [ Button.view
                    (Button.icon Icon.plus
                        :: attributes
                        ++ [ Button.id def.key
                           , Button.disabled view.submitting
                           , Button.ariaDisabled full
                           , Button.onClick (view.toMsg (AddRow def.key))
                           ]
                    )
                    label
                , case problemOf bound def of
                    Just message ->
                        Html.p [ Internal.cls [ "klar-field__error" ] ] [ Html.text message ]

                    Nothing ->
                        Html.text ""

                -- Always drawn, so a screen reader hears each change to the rows.
                , Html.p [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ]
                    [ Html.text (rowNoteText bound def (List.length order) (Dict.get field.key view.rowNotes)) ]
                ]

        Nothing ->
            Html.text ""


rowNoteText : View msg -> Def -> Int -> Maybe RowNote -> String
rowNoteText (View view) def count note =
    case ( def.rows, note ) of
        ( Just (RowsPlan plan), Just change ) ->
            let
                item =
                    plan.item

                total =
                    Locale.pick view.locale
                        { nb = " Antall: " ++ String.fromInt count ++ "."
                        , en = " Rows: " ++ String.fromInt count ++ "."
                        }
            in
            case change of
                RowAdded position ->
                    Locale.pick view.locale
                        { nb = item ++ " " ++ String.fromInt position ++ " er lagt til."
                        , en = item ++ " " ++ String.fromInt position ++ " added."
                        }
                        ++ total

                RowRemoved position ->
                    Locale.pick view.locale
                        { nb = item ++ " " ++ String.fromInt position ++ " er fjernet."
                        , en = item ++ " " ++ String.fromInt position ++ " removed."
                        }
                        ++ total

                RowMoved position ->
                    Locale.pick view.locale
                        { nb = item ++ " er flyttet til plass " ++ String.fromInt position ++ " av " ++ String.fromInt count ++ "."
                        , en = item ++ " moved to position " ++ String.fromInt position ++ " of " ++ String.fromInt count ++ "."
                        }

        _ ->
            ""


{-| A button that moves the row at this position one place up or down (`-1`, `1`).
-}
moveRow : View msg -> Field (Rows rowFields) -> Int -> Int -> List (Button.Attribute msg) -> Html msg
moveRow (View view) (Field field) delta position attributes =
    case
        ( Dict.get field.key view.defs |> Maybe.andThen .rows
        , Dict.get field.key view.slots
        )
    of
        ( Just (RowsPlan plan), Just (SRows group) ) ->
            case List.drop position group.order |> List.head of
                Just id ->
                    let
                        item =
                            String.toLower plan.item ++ " " ++ String.fromInt (position + 1)
                    in
                    Button.iconOnly
                        (Button.ghost
                            :: attributes
                            ++ [ Button.id (moveButtonId field.key id delta)
                               , Button.disabled view.submitting
                               , Button.ariaDisabled (position + delta < 0 || position + delta >= List.length group.order)
                               , Button.onClick (view.toMsg (MoveRow field.key id delta))
                               ]
                        )
                        (if delta < 0 then
                            Icon.arrowUp

                         else
                            Icon.arrowDown
                        )
                        (if delta < 0 then
                            Locale.pick view.locale { nb = "Flytt " ++ item ++ " opp", en = "Move " ++ item ++ " up" }

                         else
                            Locale.pick view.locale { nb = "Flytt " ++ item ++ " ned", en = "Move " ++ item ++ " down" }
                        )

                Nothing ->
                    Html.text ""

        _ ->
            Html.text ""


removeRow : View msg -> Field (Rows rowFields) -> Int -> List (Button.Attribute msg) -> Html msg
removeRow (View view) (Field field) position attributes =
    case
        ( Dict.get field.key view.defs |> Maybe.andThen .rows
        , Dict.get field.key view.slots
        )
    of
        ( Just (RowsPlan plan), Just (SRows group) ) ->
            case List.drop position group.order |> List.head of
                Just id ->
                    Button.iconOnly
                        (Button.ghost
                            :: attributes
                            ++ [ Button.onClick (view.toMsg (RemoveRow field.key id)) ]
                        )
                        Icon.trash
                        (Locale.pick view.locale
                            { nb = "Fjern " ++ String.toLower plan.item ++ " " ++ String.fromInt (position + 1)
                            , en = "Remove " ++ String.toLower plan.item ++ " " ++ String.fromInt (position + 1)
                            }
                        )

                Nothing ->
                    Html.text ""

        _ ->
            Html.text ""


stepper : View msg -> List (Stepper.Attribute msg) -> Html msg
stepper (View view) attributes =
    if List.isEmpty view.stepInfo then
        Html.text ""

    else
        Stepper.view
            (attributes
                ++ [ Stepper.current view.current
                   , Stepper.onSelect (\index -> view.toMsg (GoStep index))

                   -- going forward checks the steps on the way (see `GoStep`)
                   , Stepper.nonLinear
                   , Stepper.settings (Settings.withLocale view.locale Settings.default)
                   ]
            )
            (List.map
                (\info ->
                    if info.failed then
                        Stepper.step info.label |> Stepper.failed

                    else
                        Stepper.step info.label
                )
                view.stepInfo
            )


{-| The fields of the current step, drawn by the application. Every child has a key
of the step it is on, so when the form moves to the next step Elm makes new inputs
and does not reuse the focused input of the old step for the field at the same place
in the new one (it would blur it with the focus move, which shows "Required" on a
field nobody has touched).
-}
stepBody : View msg -> List (Html msg) -> Html msg
stepBody view children =
    Keyed.node "div" [] (stepKeys view children)


{-| The children with the keys that `stepBody` gives them: the prefix of the form,
the step and the place in the step.
-}
stepKeys : View msg -> List (Html msg) -> List ( String, Html msg )
stepKeys (View view) children =
    List.indexedMap
        (\place child -> ( view.prefix ++ "-step-" ++ String.fromInt view.current ++ "-" ++ String.fromInt place, child ))
        children


summary : View msg -> Html msg
summary (View view) =
    if List.isEmpty view.listed then
        case view.anchor of
            Just label ->
                -- nothing to list, but a step with no fields of the form needs a place for the focus to land
                Html.div
                    [ Attr.id (view.prefix ++ "-summary")
                    , Attr.tabindex -1
                    , Attr.attribute "role" "group"
                    , Attr.attribute "aria-label" label
                    ]
                    []

            Nothing ->
                Html.text ""

    else
        FormLayout.errorSummary
            [ FormLayout.id view.prefix
            , FormLayout.settings (Settings.withLocale view.locale Settings.default)
            , FormLayout.labels (List.map (\p -> ( p.field, p.label )) view.listed)
            , FormLayout.onFocusField (\key -> view.toMsg (FocusField (stepOfListed view.listed key) key))
            ]
            (List.map (\p -> { field = p.field, message = p.message }) view.listed)



-- TESTS


{-| For a test: loads a record with your `fill` function into a new form and
reads it back. A form that loses a value, or two fields of the same type that
were swapped in `Fields` or `Values`, gives something else than the record. Use
a sample with a different value in every field.

    Fm.roundTrip form fill sample
        |> Expect.equal (Ok sample)

-}
roundTrip : Form step fields values -> (values -> State step -> State step) -> values -> Result (List (Problem step)) values
roundTrip declared fill values =
    init declared |> fill values |> toValues Locale.en declared


{-| For a test: the values that do not survive `toKey` and `fromKey`. An empty
list is what you want.

    Fm.lostIds countryIds [ CountryId "no", CountryId "se" ]
        |> Expect.equal []

-}
lostIds : Ids id -> List id -> List id
lostIds codec values =
    List.filter (\value -> Ids.fromKey codec (Ids.toKey codec value) /= Just value) values


locking : View msg -> (Bool -> attribute) -> List attribute
locking (View view) attribute =
    if view.submitting then
        [ attribute True ]

    else
        []


{-| Begins one validated save; see Klar.Form.submit.
-}
submit : Locale -> Form step fields values -> State step -> { state : State step, cmd : Cmd Msg, request : Maybe { ticket : Submission.Ticket, values : values } }
submit locale declared ((State data) as current) =
    let
        attempt =
            Submission.begin
                (toValues locale declared (State { data | server = Dict.empty, submission = Submission.reset data.submission })
                    |> Result.mapError (List.map (\p -> { field = p.field, message = p.message }))
                )
                data.submission

        next =
            { data
                | submission =
                    if attempt.request == Nothing && Submission.status attempt.state /= FormLayout.Submitting then
                        Submission.reset attempt.state

                    else
                        attempt.state
                , submitted =
                    case attempt.request of
                        Just _ ->
                            Just (Dict.map (\_ slot -> stable (rawOf slot)) data.slots)

                        Nothing ->
                            data.submitted
            }
    in
    { state =
        State
            (if attempt.request == Nothing && Submission.status attempt.state /= FormLayout.Submitting then
                revealSteps (allSteps declared) (expandedDefs declared next) next

             else
                next
            )
    , cmd = Cmd.map SubmissionMsg attempt.cmd
    , request = attempt.request
    }


{-| Settles one save and preserves the baseline of the values actually submitted.
-}
finishSubmission : Submission.Ticket -> Result Submission.Error String -> Form step fields values -> State step -> ( State step, Cmd Msg )
finishSubmission ticket result declared ((State data) as current) =
    let
        normalized =
            Result.mapError
                (\error ->
                    case error of
                        Submission.Rejected found ->
                            Submission.Rejected (List.map (normalizeProblem (expandedDefs declared data)) found)

                        other ->
                            other
                )
                result

        ( nextSubmission, cmd ) =
            Submission.finish ticket normalized data.submission

        next =
            { data | submission = nextSubmission, submitted = Nothing }
    in
    if nextSubmission == data.submission then
        ( current, Cmd.none )

    else
        ( State
            (case result of
                Ok _ ->
                    { next | baseline = Maybe.withDefault data.baseline data.submitted }

                Err (Submission.Rejected _) ->
                    let
                        defs =
                            expandedDefs declared next

                        firstStep =
                            submissionProblems next defs |> List.head |> Maybe.map .step |> Maybe.withDefault next.current
                    in
                    revealSteps (allSteps declared) defs { next | current = firstStep }

                Err (Submission.Failed _) ->
                    next
            )
        , Cmd.map SubmissionMsg cmd
        )


{-| The shared save lifecycle of a declared form.
-}
submission : State step -> Submission.State
submission (State data) =
    data.submission


normalizeProblem : List Def -> Submission.Problem -> Submission.Problem
normalizeProblem defs p =
    case findDef p.field defs of
        Just _ ->
            p

        Nothing ->
            case List.filter (\def -> def.serverKey == p.field) defs of
                [ def ] ->
                    { p | field = def.key }

                _ ->
                    p
