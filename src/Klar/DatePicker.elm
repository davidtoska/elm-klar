module Klar.DatePicker exposing
    ( view
    , State, init, Msg, update
    , value, isValid, problem, text, isEditing, setValue, clear, setText, setLimits
    , isOpen, open, close, visibleMonth
    , Attribute, settings, min, max, disabledWhen
    , markers, weekNumbers, alignEnd
    , label, labelHidden, hint, error, errorMaybe, required, optionalText
    , placeholder, size, disabled, readOnly, clearable, name
    )

{-| A date field: type the date or pick it in a calendar.

Use when: the user enters one date in a form (a due date, a delivery date).
Do not use when: the user chooses a period (as `Klar.DateRangePicker`), a date with a time of day (as `Klar.DateTimePicker`) or the calendar should always be visible (as `Klar.Calendar`).
Quick path: `init`, `update`, `view`, `value`

See also [Klar.DateRangePicker](Klar-DateRangePicker),
[Klar.DateTimePicker](Klar-DateTimePicker) and [Klar.Calendar](Klar-Calendar).

    import Klar.DatePicker as DatePicker
    import Klar.Settings as Settings exposing (Settings)

    -- model
    { dueDate : DatePicker.State }   -- DatePicker.init "due-date"

    -- msg
    DueDateMsg DatePicker.Msg

    -- the limits of the field, in one place: view and setLimits use the same list
    dueDateLimits : Settings -> List (DatePicker.Attribute msg)
    dueDateLimits settings =
        List.filterMap identity
            [ Just (DatePicker.settings settings)
            , Maybe.map DatePicker.min (Settings.today settings)
            ]

    -- update
    DueDateMsg m ->
        let
            ( dueDate, cmd ) =
                DatePicker.update m model.dueDate
        in
        ( { model | dueDate = dueDate }, Cmd.map DueDateMsg cmd )

    Submitted ->
        let
            dueDate =
                DatePicker.setLimits (dueDateLimits model.settings) model.dueDate
        in
        if DatePicker.isValid dueDate then
            save (DatePicker.value dueDate) { model | dueDate = dueDate }

        else
            ( { model | dueDate = dueDate }, Cmd.none )

    -- view
    DatePicker.view DueDateMsg
        (dueDateLimits model.settings
            ++ [ DatePicker.label "Due date", DatePicker.clearable ]
        )
        model.dueDate

    -- read
    DatePicker.value model.dueDate   -- Maybe Date

Here `model.settings` is the [Klar.Settings](Klar-Settings) of the application.
The library never reads the clock: the application reads the time with `Time.now`
and gives it to the settings with `Settings.withNow` (and the zone with
`Settings.withZone`). Every real field needs `settings`: until the settings know
the day, the "Today" button and the short forms (`t`, `+3`, `20.10`) are missing.

The state holds the chosen date, and there are no out-messages: compare
`DatePicker.value` before and after `update` to react to a change. The date is
accepted when the user leaves the field, presses `Enter`, types a complete
date, or picks a day. Until then `value` keeps the last accepted date. When the
text cannot be read, `value` is `Nothing`, `isValid` is `False`, and the field
shows a message such as "Invalid date" or "The date cannot be before
2026-01-01". That message replaces an `error` of your own for as long as it
lasts. A form should call `setLimits` when it is submitted, because the user may
never have left the field.

Typed dates are read leniently. With the default English locale the field shows
`2026-10-20`, and with the Norwegian locale (`Locale.nb`) `20.10.2026`; both forms are
understood whatever the locale, and so are `20/10/2026` (slash dates are day
first, never month first), `20.10.26` (a two-digit year), `20102026` or
`20261020` (digits only), `20.10` (this year), `t` or `today`, and `+3` or `-7`
(days from today). The Norwegian shortcuts `i dag` and `idag` also mean today,
and work in every locale. A two-digit year counts as 20xx up to ten years after
the current year and as 19xx beyond that, unless only the other century fits
`min` and `max`: in a field with `max` set to today, a year that would lie in the
future counts as 19xx, so `01.01.30` is 1930 in 2026.

The application gives the field `settings` (for the marker in the calendar, the
"Today" button and the short forms above) and, when needed, `min`, `max` and
`disabledWhen`.

Keyboard: `ArrowDown` or `Alt+ArrowDown` in the field opens the calendar. So
does `Enter`, unless the user has just typed something that was not taken yet:
then `Enter` takes the text as the date. `Escape` in the field, after the user
has typed in it, undoes the typing: the field shows what it showed before and
`value` is the date it had then (once the text has been taken by leaving the
field or `Enter`, there is nothing left to undo, and `Escape` goes on to an
enclosing [Klar.Modal](Klar-Modal)). In the calendar the arrow keys,
`PageUp`, `PageDown`, `Home` and `End` move, `Enter` picks, and `Escape` closes
the calendar and returns to the field (inside the month and year choosers it
goes back one step first). `Tab` out of the calendar closes it. The keys of the
calendar are described in [Klar.Calendar](Klar-Calendar).

The calendar is a `role="dialog"` popup. Where the browser supports CSS anchor
positioning, it is never clipped by a table, card or modal body and opens above
the field when there is no room below. Other browsers draw it just below the
field with plain positioning: a parent that scrolls or hides its overflow can
clip it there, and it does not move above the field. It closes on a press
outside it. `Escape` closes only the calendar, not an enclosing
[Klar.Modal](Klar-Modal). The built-in text (placeholder, button labels, error
messages, month and weekday names) comes from the language of `settings`; the default is English.


# View

@docs view


# State

@docs State, init, Msg, update


# The date

@docs value, isValid, problem, text, isEditing, setValue, clear, setText, setLimits


# The calendar popup

@docs isOpen, open, close, visibleMonth


# Limits and today

@docs Attribute, settings, min, max, disabledWhen


# Calendar

@docs markers, weekNumbers, alignEnd


# Label, hint and error

@docs label, labelHidden, hint, error, errorMaybe, required, optionalText


# Look and behavior

@docs placeholder, size, disabled, readOnly, clearable, name

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar.Button as Button
import Klar.Calendar as Calendar
import Klar.Calendar.Core as CalendarCore
import Klar.Calendar.Parse as Parse exposing (Bounds, Problem, Reading, Rules)
import Klar.Calendar.Popup as Popup
import Klar.Calendar.Util as Util
import Klar.Date as Date exposing (Date)
import Klar.DatePicker.Setup as Setup
import Klar.Field as Field
import Klar.Field.Config as FieldConfig
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..))



-- STATE


{-| The state of one date field: the accepted date, any text that is still
being typed, whether the calendar is open, and the calendar itself. Make it with
`init`, keep it in your model, and read it with `value`, `text` and `isValid`.
-}
type State
    = State Inner


type alias Inner =
    { id : String
    , date : Maybe Date
    , draft : Maybe String
    , problem : Maybe Problem
    , open : Bool
    , calendar : Calendar.State

    -- The field as it was before the user started typing, for `Escape` in the
    -- field; `Nothing` when there is no typing to undo.
    , undo : Maybe Snapshot
    }


type alias Snapshot =
    { date : Maybe Date
    , draft : Maybe String
    , problem : Maybe Problem
    }


{-| An empty field. The `String` is the DOM id of the text input and must be
unique on the page; the calendar button and the popup get ids derived from it
(`<id>-button` and `<id>-popup`).

    DatePicker.init "due-date"

-}
init : String -> State
init id =
    State
        { id = id
        , date = Nothing
        , draft = Nothing
        , problem = Nothing
        , open = False
        , calendar = Calendar.init (id ++ "-popup-cal")
        , undo = Nothing
        }


{-| The accepted date, or `Nothing` when the field is empty or its text could not
be read. While the user is typing it keeps the previous value until the text is
complete or confirmed (see the module documentation).

A field that is taken off the page while the user is in it (a dialog that your code closes, a
field that is hidden) does not hear that the user left it: the date is not read until it is drawn again. Call `setLimits` before
you read `value` there, as on submit.

-}
value : State -> Maybe Date
value (State s) =
    s.date


{-| The text in the field that has not been replaced by the formatted date yet:
text the user is still typing, or text that could not be read. Together with
`value` it tells an empty field from garbage: `value == Nothing && text /= ""`
means there is text that is not a date (yet). Use `isValid` to ask whether the
text was tried and rejected.
-}
text : State -> String
text (State s) =
    Maybe.withDefault "" s.draft


{-| `True` while the user is in the middle of a date: the calendar is open, or the field
holds text that has not been read as a date (also a field just emptied, which `text` cannot
tell from an untouched one). `setValue` then throws that work away. A date that was accepted
and that `setLimits` refused later is nobody's typing: it stays in the field with its
message, and `isEditing` is `False` until the user changes it. A page that puts a date in by
itself (from the address, or with an answer that comes on a timer) asks first, as for
[DateRangePicker.isEditing](Klar-DateRangePicker#isEditing):

    asOf =
        if DatePicker.isEditing model.asOf then
            model.asOf

        else
            DatePicker.setValue (Just report.asOf) model.asOf

-}
isEditing : State -> Bool
isEditing (State s) =
    let
        -- `setLimits` forgets the typing when it refuses an accepted date
        refused =
            s.undo == Nothing && s.problem /= Nothing
    in
    s.open || (s.draft /= Nothing && not refused)


{-| `False` when the last attempt to read the field failed: the text is not a
date, the date is outside `min` and `max`, or the day is excluded by
`disabledWhen`. The field then shows the matching message. An empty field is
valid; whether a date is required is for the application to say.

Text is only tried when it is complete (a day, a month and a four-digit year,
such as `1.2.2026`, `20.10.2026` or `2026-10-20`), when the user leaves the
field or presses `Enter`, and when you call `setLimits`, so call `setLimits`
first when you check this on submit.

-}
isValid : State -> Bool
isValid (State s) =
    s.problem == Nothing


{-| The message the field shows under itself while `isValid` is `False`, in the
language of the attributes ("Invalid date", "The earliest date is 01.03.2026"), or
`Nothing` when the date is valid. Your own `error` is not part of it. For an error
summary of your own:

    DatePicker.problem dueAttributes model.dueDate

-}
problem : List (Attribute msg) -> State -> Maybe String
problem attributes (State s) =
    Maybe.map (Parse.message (configure attributes).locale) s.problem


{-| `True` while the calendar popup is open. A field that is `disabled` or
`readOnly` never draws it.
-}
isOpen : State -> Bool
isOpen (State s) =
    s.open


{-| The first month the calendar shows, as `{ year, month }` (January is 1).
For an application that loads marks (deliveries, public holidays) one month at a
time: compare it before and after `update` and fetch when it changes. Only
meaningful once the calendar has been opened; before that it is a placeholder.
-}
visibleMonth : State -> { year : Int, month : Int }
visibleMonth (State s) =
    Calendar.visibleMonth s.calendar


{-| Sets the date, or empties the field with `Nothing`. The field shows the
date formatted for the locale; text that was being typed is dropped, unless the
date is the one that text already gave (an answer to it from your server, say): then
the text stays until the user leaves the field or presses `Enter`. The date is
not checked against `min`, `max` or `disabledWhen` until `setLimits` is called.

    DatePicker.setValue (Just invoice.dueDate) model.dueDate

-}
setValue : Maybe Date -> State -> State
setValue maybeDate (State s) =
    let
        -- the user has typed exactly this date and is still in the field: without the
        -- text the Enter that ends the typing would open the calendar
        typedNow =
            s.undo /= Nothing && s.problem == Nothing && maybeDate /= Nothing && s.date == maybeDate && Maybe.map Parse.isComplete s.draft == Just True
    in
    if typedNow then
        State { s | calendar = Calendar.setValue maybeDate s.calendar }

    else
        State
            { s
                | date = maybeDate
                , draft = Nothing
                , problem = Nothing
                , calendar = Calendar.setValue maybeDate s.calendar
                , undo = Nothing
            }


{-| Empties the field. The same as `setValue Nothing`.
-}
clear : State -> State
clear =
    setValue Nothing


{-| Fills the field with text as if the user had typed it. The text is read when
the user leaves the field or presses `Enter`, or when you call `setLimits`; until
then `value` keeps its old date.

    DatePicker.setText "2026-10-20" model.dueDate

-}
setText : String -> State -> State
setText typed (State s) =
    State { s | draft = Just typed, problem = Nothing, undo = Nothing }


{-| Reads the field again with the limits of these attributes, as if the user
had left it: pending text that can be read becomes the date and is shown
formatted, and text that cannot sets the problem that `isValid` reports. A date
that was accepted before (or set with `setValue`) and that the limits no longer
allow keeps its text in the field, with the message, and `value` becomes
`Nothing`; it is never moved into the limits. Pass the same attributes as to
`view`, because the `settings`, the limits and the locale decide what is valid.

Use it when a form is submitted, since the user may never have left the field,
and after the limits change (a `min` that follows another field).

    DatePicker.setLimits (dueDateLimits model.settings) model.dueDate

-}
setLimits : List (Attribute msg) -> State -> State
setLimits attributes (State s) =
    let
        config =
            configure attributes

        rules =
            rulesOf config

        committed =
            commit (readPending rules s) s
    in
    case ( committed.draft, committed.date ) of
        ( Nothing, Just accepted ) ->
            case Parse.check rules accepted of
                Ok _ ->
                    State (settle committed)

                Err found ->
                    State
                        { committed
                            | date = Nothing
                            , draft = Just (Format.date config.locale accepted)
                            , problem = Just found
                            , undo = Nothing
                        }

        _ ->
            State (settle committed)


{-| Opens the calendar and moves the focus into it, after reading any pending
text. It opens on the chosen date, or else on the day today of the `settings`, kept
inside `min` and `max`. Pass the same attributes as to `view`: the limits come
from them. A field that is `disabled` or `readOnly` stays closed. A field that is
scrolled away is brought into view first, with its calendar; a field in view scrolls
nothing.
-}
open : List (Attribute msg) -> State -> ( State, Cmd Msg )
open attributes (State s) =
    let
        config =
            configure attributes

        rules =
            rulesOf config
    in
    if config.disabled || config.readOnly then
        ( State s, Cmd.none )

    else
        let
            (State opened) =
                Tuple.first (openPopup (Parse.boundsOf rules) (readPending rules s) s)
        in
        ( State opened, Cmd.map CalendarMsg (CalendarCore.focusRevealing s.id opened.calendar) )


{-| The pending text of the field, read with the rules.
-}
readPending : Rules -> Inner -> Reading
readPending rules s =
    Parse.read rules (Maybe.withDefault "" s.draft)


{-| Closes the calendar and gives the focus back to the field. Does nothing when
the calendar is already closed.
-}
close : State -> ( State, Cmd Msg )
close (State s) =
    closePopup s



-- UPDATE


{-| The messages of a date field. Wrap them in one constructor of your own `Msg`,
give that constructor to `view`, and pass what comes back to `update`.

A message holds plain data only (the view reads the text with the field's
rules and sends what it found), so messages can be compared with `==`, logged
and kept in the history of the Elm debugger.

-}
type Msg
    = Typed String (Result Problem (Maybe Date))
    | Blurred Reading
    | Entered Bounds Reading
    | OpenRequested Bounds Reading
    | Toggled Bounds Reading
    | Closed
    | Left
    | Escaped
    | CalendarMsg Calendar.Msg
    | PickedToday Date
    | Cleared
    | Restored
    | Noop


{-| Handles a message of the field: typing, keys, the calendar button, the
calendar and the clear button. Returns the new state and the command that moves
the browser focus. Map the command with the constructor of your own `Msg`.

    DueDateMsg m ->
        let
            ( dueDate, cmd ) =
                DatePicker.update m model.dueDate
        in
        ( { model | dueDate = dueDate }, Cmd.map DueDateMsg cmd )

-}
update : Msg -> State -> ( State, Cmd Msg )
update msg state =
    let
        ( State s, cmd ) =
            handle msg state
    in
    ( State (settle s), cmd )


{-| Forgets the field before the typing once there is no typed text left.
-}
settle : Inner -> Inner
settle s =
    if s.draft == Nothing then
        { s | undo = Nothing }

    else
        s


handle : Msg -> State -> ( State, Cmd Msg )
handle msg (State s) =
    case msg of
        Typed typed result ->
            let
                draft =
                    { s
                        | draft = Just typed
                        , problem = Nothing
                        , undo =
                            case s.undo of
                                Nothing ->
                                    Just { date = s.date, draft = s.draft, problem = s.problem }

                                kept ->
                                    kept
                    }
            in
            ( State
                (if Parse.isComplete typed then
                    accept { text = typed, result = result } draft

                 else
                    draft
                )
            , Cmd.none
            )

        Blurred reading ->
            ( State (commit reading s), Cmd.none )

        Entered bounds reading ->
            if s.draft /= Nothing && s.problem == Nothing then
                ( State (commit reading s), Cmd.none )

            else
                openPopup bounds reading s

        OpenRequested bounds reading ->
            openPopup bounds reading s

        Toggled bounds reading ->
            if s.open then
                closePopup s

            else
                openPopup bounds reading s

        Closed ->
            closePopup s

        Left ->
            ( State { s | open = False }, Cmd.none )

        Escaped ->
            case Calendar.back s.calendar of
                Just ( calendar, cmd ) ->
                    ( State { s | calendar = calendar }, Cmd.map CalendarMsg cmd )

                Nothing ->
                    closePopup s

        CalendarMsg inner ->
            let
                ( calendar, cmd, event ) =
                    CalendarCore.updateWithEvent inner s.calendar
            in
            case event of
                Just (CalendarCore.DayPicked day) ->
                    pick day { s | calendar = calendar }

                _ ->
                    ( State { s | calendar = calendar }, Cmd.map CalendarMsg cmd )

        PickedToday day ->
            pick day s

        Cleared ->
            ( State
                { s
                    | date = Nothing
                    , draft = Nothing
                    , problem = Nothing
                    , calendar = Calendar.setValue Nothing s.calendar
                }
            , Internal.focus s.id Noop
            )

        Restored ->
            case s.undo of
                Just before ->
                    ( State
                        { s
                            | date = before.date
                            , draft = before.draft
                            , problem = before.problem
                            , calendar = Calendar.setValue before.date s.calendar
                            , undo = Nothing
                        }
                    , Cmd.none
                    )

                Nothing ->
                    ( State s, Cmd.none )

        Noop ->
            ( State s, Cmd.none )


{-| Keeps what the reading of the typed text says, but leaves the text as typed.
A reading of another text (the field changed after the view made it) is
ignored: the text waits for the next reading.
-}
accept : Reading -> Inner -> Inner
accept reading s =
    case Parse.apply s.draft reading of
        Nothing ->
            s

        Just (Ok maybeDate) ->
            { s | date = maybeDate, problem = Nothing }

        Just (Err found) ->
            { s | date = Nothing, problem = Just found }


{-| Like `accept`, and replaces the text with the formatted date.
-}
commit : Reading -> Inner -> Inner
commit reading s =
    let
        accepted =
            accept reading s
    in
    if accepted.problem == Nothing && Parse.apply s.draft reading /= Nothing then
        { accepted | draft = Nothing }

    else
        accepted


openPopup : Bounds -> Reading -> Inner -> ( State, Cmd Msg )
openPopup bounds reading s =
    let
        committed =
            commit reading s

        -- The calendar opens on the date, or on today; kept inside the limits.
        target =
            (case committed.date of
                Just day ->
                    day

                Nothing ->
                    Maybe.withDefault (Calendar.focusedDay committed.calendar) bounds.today
            )
                |> Util.clampTo bounds.min bounds.max

        calendar =
            committed.calendar
                |> Calendar.setValue committed.date
                |> Calendar.showDate target
    in
    ( State (settle { committed | open = True, calendar = calendar })
    , Cmd.map CalendarMsg (Calendar.focus calendar)
    )


closePopup : Inner -> ( State, Cmd Msg )
closePopup s =
    ( State { s | open = False }
    , if s.open then
        Internal.focus s.id Noop

      else
        Cmd.none
    )


pick : Date -> Inner -> ( State, Cmd Msg )
pick day s =
    ( State
        { s
            | date = Just day
            , draft = Nothing
            , problem = Nothing
            , open = False
            , calendar = Calendar.setValue (Just day) s.calendar
        }
    , Internal.focus s.id Noop
    )



-- ATTRIBUTES


{-| A setting of a date field. Make them with the functions below and pass a
list to `view`, `setLimits` or `open`; later attributes win over earlier ones.
-}
type alias Attribute msg =
    Setup.Attribute msg


type alias Config =
    Setup.Config


configure : List (Attribute msg) -> Config
configure attributes =
    List.foldl (\(Setup.Attribute change) config -> change config)
        { field = Field.empty
        , placeholder = Nothing
        , disabled = False
        , readOnly = False
        , clearable = False
        , invalid = False
        , size = Medium
        , locale = Locale.default
        , today = Nothing
        , min = Nothing
        , max = Nothing
        , disabledWhen = \_ -> False
        , markers = []
        , weekNumbers = False
        , alignEnd = False
        , name = Nothing
        }
        attributes


updateField : (Field.Config -> Field.Config) -> Attribute msg
updateField change =
    Setup.Attribute (\config -> { config | field = change config.field })


{-| The label above the field, tied to the text input. Give every field a label,
or hide it with `labelHidden`: it is the name that screen readers announce.
-}
label : String -> Attribute msg
label given =
    updateField (Field.setLabel given)


{-| Keeps the label for screen readers but does not show it, for a field in a
toolbar or a table row. Needs `label`.
-}
labelHidden : Attribute msg
labelHidden =
    updateField Field.setLabelHidden


{-| A short help text below the field. It is linked to the input with
`aria-describedby`, so screen readers read it together with the field.
-}
hint : String -> Attribute msg
hint given =
    updateField (Field.setHint given)


{-| An error message from your application, shown below the field and read
with it by screen readers: a required date that is missing, or a date that conflicts
with another field. While the picker has a complaint of its own about the typed
text ("Invalid date"), that message is shown instead.

    DatePicker.error "Choose a due date"

-}
error : String -> Attribute msg
error given =
    updateField (Field.setError (Just given))


{-| Like `error`, but takes a `Maybe`: `Nothing` means no error. Convenient when
the message lives in a `Maybe` in your model.

    DatePicker.errorMaybe model.dueDateError

-}
errorMaybe : Maybe String -> Attribute msg
errorMaybe given =
    updateField (Field.setError given)


{-| Marks the field as required: an asterisk after the label, and
`aria-required` on the input. The picker does not enforce it; when the date is
missing, test `value` for `Nothing` yourself and pass an `error`.
-}
required : Attribute msg
required =
    updateField (Field.setRequired True)


{-| Text shown after the label of a field that is not `required`, such as
"(optional)". Default: none.
-}
optionalText : String -> Attribute msg
optionalText given =
    updateField (Field.setOptionalText given)


{-| The text shown in the empty field. Default: the format hint of the locale,
`yyyy-mm-dd` in English.
-}
placeholder : String -> Attribute msg
placeholder given =
    Setup.Attribute (\config -> { config | placeholder = Just given })


{-| Disables the field and its calendar button: the text cannot be focused or
changed and the calendar cannot be opened. Takes a `Bool` so that it can come
straight from your model, for example while a form is saving. Default: `False`.
-}
disabled : Bool -> Attribute msg
disabled given =
    Setup.Attribute (\config -> { config | disabled = given })


{-| The date can be seen, selected and copied but not changed, and the calendar
does not open. Unlike `disabled`, the field can still be focused. Default:
`False`.
-}
readOnly : Bool -> Attribute msg
readOnly given =
    Setup.Attribute (\config -> { config | readOnly = given })


{-| Shows a small × button in the field while it has text; it empties the field
and puts the focus back in it. The button is not in the tab order, and its
accessible name is "Clear field". Default: no button.
-}
clearable : Attribute msg
clearable =
    Setup.Attribute (\config -> { config | clearable = True })


{-| The size of the field, a `Size` from [Klar.Theme](Klar-Theme).
Default: `Medium`.
-}
size : Size -> Attribute msg
size given =
    Setup.Attribute (\config -> { config | size = given })


{-| The settings of the application (`Klar.Settings`): the language of the built-in text and of the date format (English without it, see
[Klar.Locale](Klar-Locale)); the picker marks the day today
from them (`Settings.today`, the day of `Settings.withNow` in `Settings.withZone`),
powers the "Today" button (which picks today and closes the calendar), completes the
short forms `20.10`, `t`, `+3` and `-7`, and decides how a two-digit year is read. Until
the application has given the time, no day is marked as today.

Without a known today there is no "Today" button, the short forms are not understood, and an
empty field opens its calendar on January 2000 (or on the nearest month inside
`min` and `max`).

    DatePicker.settings model.settings

-}
settings : Settings -> Attribute msg
settings given =
    Setup.Attribute (\config -> { config | today = Settings.today given, locale = Settings.locale given })


{-| The earliest date that can be chosen or typed. A typed date before it shows
"The date cannot be before" followed by the limit, and the calendar disables the
earlier days. Default: no limit.
-}
min : Date -> Attribute msg
min given =
    Setup.Attribute (\config -> { config | min = Just given })


{-| The latest date that can be chosen or typed. A typed date after it shows
"The date cannot be after" followed by the limit, and the calendar disables the
later days. Default: no limit.
-}
max : Date -> Attribute msg
max given =
    Setup.Attribute (\config -> { config | max = Just given })


{-| Dates that cannot be used, such as weekends or public holidays. The
calendar shows them disabled, and a typed one shows "The date is not available".
Default: every date is allowed.

    DatePicker.disabledWhen (\day -> Date.weekday day >= 6)

-}
disabledWhen : (Date -> Bool) -> Attribute msg
disabledWhen predicate =
    Setup.Attribute (\config -> { config | disabledWhen = predicate })


{-| Marks on days in the calendar, such as deliveries or deadlines. Make them
with `Calendar.dot` and `Calendar.count` from [Klar.Calendar](Klar-Calendar).
Default: none.
-}
markers : List Calendar.Marker -> Attribute msg
markers given =
    Setup.Attribute (\config -> { config | markers = given })


{-| Shows ISO 8601 week numbers in the calendar. Default: off.
-}
weekNumbers : Attribute msg
weekNumbers =
    Setup.Attribute (\config -> { config | weekNumbers = True })


{-| Aligns the right edge of the calendar popup with the right edge of the
field, instead of the left edges. Use it for a field near the right side of the
page, so that the popup does not run out of the window.
-}
alignEnd : Attribute msg
alignEnd =
    Setup.Attribute (\config -> { config | alignEnd = True })


{-| The `name` attribute of the text input, for a plain HTML `form`. The value
that is sent is the text in the field, formatted for the locale. Default: none.
-}
name : String -> Attribute msg
name given =
    Setup.Attribute (\config -> { config | name = Just given })


rulesOf : Config -> Rules
rulesOf config =
    { locale = config.locale
    , today = config.today
    , min = config.min
    , max = config.max
    , isDisabled = config.disabledWhen
    }


{-| The attributes of the calendar in the popup. It has no annotation, so that it
fits the type of the calendar's attributes whatever their type parameters are.
-}
calendarAttributes config =
    List.filterMap identity
        [ Maybe.map CalendarCore.today config.today
        , Maybe.map Calendar.min config.min
        , Maybe.map Calendar.max config.max
        , Just (Calendar.disabledWhen config.disabledWhen)
        , Just (CalendarCore.locale config.locale)
        , Just (Calendar.markers config.markers)
        , if config.weekNumbers then
            Just Calendar.weekNumbers

          else
            Nothing
        ]



-- VIEW


type alias Strings =
    { placeholder : String
    , openCalendar : String
    , dialog : String
    , today : String
    , clear : String
    }


strings : Locale -> Strings
strings lang =
    Locale.pick lang
        { nb =
            { placeholder = "dd.mm.åååå"
            , openCalendar = "Åpne kalender"
            , dialog = "Velg dato"
            , today = "I dag"
            , clear = "Tøm feltet"
            }
        , en =
            { placeholder = "yyyy-mm-dd"
            , openCalendar = "Open calendar"
            , dialog = "Choose date"
            , today = "Today"
            , clear = "Clear field"
            }
        }


{-| The field: a text input with a calendar button, and the calendar popup while
it is open. The first argument wraps the picker's messages in one of yours.

    DatePicker.view DueDateMsg
        [ DatePicker.label "Due date", DatePicker.settings model.settings ]
        model.dueDate

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes (State s) =
    let
        config =
            configure attributes

        rules =
            rulesOf config

        words =
            strings config.locale

        shown =
            case s.draft of
                Just typed ->
                    typed

                Nothing ->
                    s.date |> Maybe.map (Format.date config.locale) |> Maybe.withDefault ""

        field =
            config.field
                |> Field.setId s.id
                |> (case s.problem of
                        Just found ->
                            Field.setError (Just (Parse.message config.locale found))

                        Nothing ->
                            identity
                   )

        inactive =
            config.disabled || config.readOnly

        showClear =
            config.clearable && shown /= "" && not inactive

        bounds =
            Parse.boundsOf rules

        -- The text is read where the rules are known: here, at the moment of
        -- the event (the field's own text), so a message holds plain data.
        reading typed =
            Parse.read rules typed

        isOpen_ =
            s.open && not inactive
    in
    -- stable: the field makes messages of its own while the user types
    Field.view field
        (Html.div [ Internal.cls [ "klar-anchor", "klar-anchor--block", "klar-datepicker" ] ]
            [ Html.div
                [ -- Escape in the field undoes the typing; with nothing to undo it
                  -- is left alone, so an enclosing modal can take it.
                  Internal.attrIf (s.undo /= Nothing && not inactive && not isOpen_)
                    (Popup.onEscape (toMsg Restored))
                , Internal.cls
                    [ "klar-input"
                    , "klar-input--" ++ Internal.sizeSuffix config.size
                    , "klar-datepicker__box"
                    , if FieldConfig.error field /= Nothing || config.invalid then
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
                [ Html.input
                    (Field.controlAttributes field
                        ++ [ Internal.cls [ "klar-input__control" ]
                           , Internal.attrIf (config.invalid && FieldConfig.error field == Nothing) (Attr.attribute "aria-invalid" "true")
                           , Attr.type_ "text"
                           , Attr.value shown
                           , Attr.placeholder (Maybe.withDefault words.placeholder config.placeholder)
                           , Attr.disabled config.disabled
                           , Attr.readonly config.readOnly
                           , Attr.attribute "autocomplete" "off"
                           , Attr.attribute "aria-haspopup" "dialog"
                           , Attr.attribute "aria-keyshortcuts" "Alt+ArrowDown"
                           , Internal.attrMaybe Attr.name config.name
                           , Events.onInput (\typed -> toMsg (Typed typed (Parse.date rules typed)))
                           , Popup.onBlurValue (\typed -> toMsg (Blurred (reading typed)))
                           , if inactive then
                                Internal.noAttr

                             else
                                Popup.onFieldKeys
                                    [ ( "ArrowDown", \typed -> toMsg (OpenRequested bounds (reading typed)) )
                                    , ( "Alt+ArrowDown", \typed -> toMsg (OpenRequested bounds (reading typed)) )
                                    , ( "Enter", \typed -> toMsg (Entered bounds (reading typed)) )
                                    ]
                           ]
                    )
                    []
                , if showClear then
                    Html.button
                        [ Internal.cls [ "klar-input__clear" ]
                        , Attr.type_ "button"
                        , Attr.tabindex -1
                        , Attr.attribute "aria-label" words.clear
                        , Events.onClick (toMsg Cleared)
                        ]
                        [ Icon.view Icon.close ]

                  else
                    Html.text ""
                , Html.button
                    [ Internal.cls [ "klar-datepicker__button" ]
                    , Attr.type_ "button"
                    , Attr.id (s.id ++ "-button")
                    , Attr.tabindex -1
                    , Attr.attribute "aria-label" words.openCalendar
                    , Attr.attribute "aria-haspopup" "dialog"
                    , Attr.attribute "aria-expanded" (boolString isOpen_)
                    , Internal.attrIf isOpen_ (Attr.attribute "aria-controls" (s.id ++ "-popup"))
                    , Attr.disabled inactive
                    , Events.onClick (toMsg (Toggled bounds (readPending rules s)))
                    ]
                    [ Icon.view Icon.calendar ]
                , Internal.viewIf (s.undo /= Nothing && s.problem == Nothing && not isOpen_)
                    (Focus.watch ((==) s.id) (toMsg (Blurred (readPending rules s))))
                ]
            , if isOpen_ then
                viewPopup toMsg config rules words s

              else
                Html.text ""
            ]
        )


viewPopup : (Msg -> msg) -> Config -> Rules -> Strings -> Inner -> Html msg
viewPopup toMsg config rules words s =
    let
        todayBlocked =
            case config.today of
                Just day ->
                    Parse.check rules day |> Result.toMaybe |> (==) Nothing

                Nothing ->
                    True
    in
    Popup.dialog
        { prefix = s.id ++ "-popup"
        , label = Popup.dialogLabel (FieldConfig.label config.field) words.dialog
        , describedBy = Nothing
        , classes = [ "klar-datepicker__popup" ]
        , alignEnd = config.alignEnd
        , onClose = toMsg Closed
        , onEscape = toMsg Escaped
        , onLeave = toMsg Left
        , noop = toMsg Noop
        }
        [ Calendar.view (\inner -> toMsg (CalendarMsg inner)) (calendarAttributes config) s.calendar
        , case config.today of
            Just day ->
                Html.div [ Internal.cls [ "klar-datepicker__footer" ] ]
                    [ Button.view
                        [ Button.small
                        , Button.ghost
                        , Button.id (s.id ++ "-popup-today")
                        , Button.disabled todayBlocked
                        , Button.onClick (toMsg (PickedToday day))
                        ]
                        words.today
                    ]

            Nothing ->
                Html.text ""
        ]


boolString : Bool -> String
boolString given =
    if given then
        "true"

    else
        "false"
