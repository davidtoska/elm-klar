module Page.EventEdit.Merge exposing (Draft, apply, fields, view)

{-| Two versions of one event side by side after a 409: what the page says about it, the fields the
resolver shows, and the chosen values written back into the draft. Every value a save sends is among the
fields: the draft goes on at their version, so one that is left out here would undo what they changed.
-}

import Api.EventEdit exposing (Editor)
import Context exposing (Context)
import Copy.Calendar as Copy
import Copy.Event
import Copy.Schedule
import Event.Options as Options
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Recurrence as Recurrence
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote exposing (Remote)
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Page.EventEdit.Fields as Fields
import Page.EventEdit.Guests as Guests
import Page.EventEdit.Rooms as Rooms
import Page.EventEdit.Wall exposing (dateOf, endOf, orTime, repeatFor, ruleOf, startOf, timeOf)


{-| What the page holds of the event: the form, and the room and the rule beside it.
-}
type alias Draft a =
    { a
        | form : Form.State ()
        , base : Remote Editor
        , names : Guests.Names
        , rooms : Rooms.State
        , repeat : RecurrencePicker.State
        , repeatEdited : Bool
    }


{-| One value: how a stored event shows it, how the draft does, and how the draft takes the stored one.
-}
type alias Part a =
    { key : String
    , label : Locale -> String
    , stored : Locale -> Draft a -> Editor -> String
    , typed : Locale -> Draft a -> Maybe String
    , take : Editor -> Draft a -> Draft a
    }


parts : List (Part a)
parts =
    [ inForm "title" Copy.title (\_ -> .title) (\_ -> Form.get f.title >> Just) (.title >> Form.set f.title)
    , inForm "allDay" Copy.allDay (\l -> .allDay >> Copy.Schedule.yesNo l) (\l -> Form.get f.allDay >> Copy.Schedule.yesNo l >> Just) (.allDay >> Form.set f.allDay)
    , inForm "start" Copy.starts (\l e -> stamp l e.allDay (startOf e)) (typedAt f.startDate f.startTime) (startOf >> setAt f.startDate f.startTime)
    , inForm "end" Copy.ends (\l e -> stamp l e.allDay (endOf e)) (typedAt f.endDate f.endTime) (endOf >> setAt f.endDate f.endTime)
    , inForm "zone" Copy.zone (\_ -> .zone) (\_ -> Form.get f.zone) (.zone >> Just >> Form.set f.zone)
    , inForm "color" Copy.color (\l -> .color >> Options.colorName l) (\l -> Form.get f.color >> Maybe.withDefault "" >> Options.colorName l >> Just) (.color >> Just >> Form.set f.color)
    , { key = "guests"
      , label = Copy.guests
      , stored = \_ draft e -> Guests.text draft.names e.guests
      , typed = \_ draft -> Just (Guests.text draft.names (Form.get f.guests draft.form))
      , take = \e draft -> { draft | form = Form.setOptions f.guests (List.map (Guests.option draft.names) e.guests) draft.form }
      }
    , { key = "room"
      , label = Copy.Event.room
      , stored = \l draft e -> roomsText l draft e.rooms
      , typed = \l draft -> Just (roomsText l draft (Rooms.chosen draft.rooms))
      , take = \e draft -> { draft | rooms = Rooms.setChosen e.rooms draft.rooms }
      }
    , inForm "location" Copy.location (\_ -> .location) (\_ -> Form.get f.location >> Just) (.location >> Form.set f.location)
    , { key = "repeats"
      , label = Copy.Event.repeats
      , stored = \l _ e -> ruleText l (dateOf (startOf e)) e.rrule
      , typed = \l draft -> Just (ruleText l (Just (RecurrencePicker.start draft.repeat)) (ruleOf draft.repeat (Remote.toMaybe draft.base)))
      , take = \e draft -> { draft | repeat = repeatFor e, repeatEdited = False }
      }
    , inForm "visibility" Copy.Event.visibility (\l -> .visibility >> Copy.Schedule.visibilityName l) (\l -> Form.get f.visibility >> Maybe.map (Copy.Schedule.visibilityName l)) (.visibility >> Just >> Form.set f.visibility)
    , inForm "description" Copy.description (\_ -> .description) (\_ -> Form.get f.description >> Just) (.description >> Form.set f.description)
    ]


f : Fields.Fields
f =
    Fields.fields


inForm : String -> (Locale -> String) -> (Locale -> Editor -> String) -> (Locale -> Form.State () -> Maybe String) -> (Editor -> Form.State () -> Form.State ()) -> Part a
inForm key label stored typed take =
    { key = key
    , label = label
    , stored = \l _ -> stored l
    , typed = \l draft -> typed l draft.form
    , take = \e draft -> { draft | form = take e draft.form }
    }


listed : List String -> String
listed =
    List.sort >> String.join ", "


roomsText : Locale -> Draft a -> List String -> String
roomsText l draft ids =
    if List.isEmpty ids then
        Copy.Event.noRoom l

    else
        List.map (Rooms.nameOf draft.rooms) ids |> listed


ruleText : Locale -> Maybe Date -> String -> String
ruleText l start rrule =
    if rrule == "" then
        Copy.Schedule.once l

    else
        Recurrence.fromRRule { start = Maybe.withDefault (Date.fromEpochDay 0) start } rrule
            |> Result.map (Recurrence.describe l)
            |> Result.withDefault rrule


{-| A date of an all-day event has no time: the hidden time stays.
-}
setAt : Form.Field (Maybe Date) -> Form.Field (Maybe TimePicker.Time) -> String -> Form.State () -> Form.State ()
setAt date time text state =
    state |> Form.set date (dateOf text) |> Form.set time (orTime (timeOf text) (Form.get time state))


typedAt : Form.Field (Maybe Date) -> Form.Field (Maybe TimePicker.Time) -> Locale -> Form.State () -> Maybe String
typedAt date time l state =
    if Form.get f.allDay state then
        Form.get date state |> Maybe.map (Format.dateLong l)

    else
        Maybe.map2 (moment l) (Form.get date state) (Form.get time state)


moment : Locale -> Date -> TimePicker.Time -> String
moment l date time =
    Format.dateLong l date ++ ", " ++ TimePicker.toString time


stamp : Locale -> Bool -> String -> String
stamp l allDay text =
    case ( dateOf text, timeOf text ) of
        ( Just date, Just time ) ->
            if allDay then
                Format.dateLong l date

            else
                moment l date time

        ( Just date, Nothing ) ->
            Format.dateLong l date

        _ ->
            text


fields : Locale -> Draft a -> Editor -> List (ConflictResolver.Field String)
fields l draft theirs =
    List.map
        (\part ->
            ConflictResolver.field part.key
                (part.label l)
                { base = Remote.toMaybe draft.base |> Maybe.map (part.stored l draft)
                , yours = part.typed l draft
                , theirs = Just (part.stored l draft theirs)
                }
        )
        parts


{-| A chosen value that is theirs is taken from their event; any other one is in the draft already.
-}
apply : Locale -> Editor -> List ( String, Maybe String ) -> Draft a -> Draft a
apply l theirs chosen draft =
    let
        isTheirs part =
            List.any (\( key, value ) -> key == part.key && value == Just (part.stored l draft theirs) && value /= part.typed l draft) chosen
    in
    List.filter isTheirs parts |> List.foldl (\part -> part.take theirs) { draft | base = Remote.Loaded theirs }


{-| Nothing until a save was refused. While another save is on its way the values cannot be applied: a form
that is being sent takes none. The page puts the focus on the alert, which says what to do; the
two versions are right below it.
-}
view : Context -> { toMsg : ConflictResolver.Msg -> msg, apply : List ( String, Maybe String ) -> msg, retry : msg } -> Draft a -> Remote Editor -> ConflictResolver.State -> Html msg
view ctx on draft latest state =
    let
        l =
            Context.locale ctx
    in
    if Remote.isNotAsked latest then
        Html.text ""

    else
        Layout.stack [ Layout.gap 3 ]
            [ Alert.view [ Alert.tone Theme.Warning, Alert.id "event-elsewhere", Alert.settings ctx.settings ] (Copy.Schedule.changedElsewhere l)
            , ConflictResolver.view on.toMsg
                [ ConflictResolver.onApply on.apply, ConflictResolver.onRetry on.retry, ConflictResolver.saving (Submission.status (Form.submission draft.form) == FormLayout.Submitting), ConflictResolver.settings ctx.settings ]
                { label = Copy.Schedule.bothVersions l
                , ids = Ids.string
                , fields = Remote.map (fields l draft) latest
                }
                state
            ]
