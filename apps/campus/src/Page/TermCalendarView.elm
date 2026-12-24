module Page.TermCalendarView exposing (facts, monthName, toEvent, viewConfirm, viewForm)

{-| The parts of the term calendar that draw one event and know nothing of the page's model: the event in
the month, its facts for a person who only reads, the form, and the question before lessons change.
-}

import Api.SchoolCalendar exposing (Event, Touched)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date exposing (Date)
import Klar.DateRangePicker as DateRangePicker
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.TimePicker as TimePicker
import Page.TermCalendarSpec as Spec
import Timetable


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


{-| "December 2026".
-}
monthName : Locale -> Date -> String
monthName locale day =
    -- KLAR GAP: Klar.Format has no month and year as words
    let
        names =
            if locale == Locale.nb then
                [ "Januar", "Februar", "Mars", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Desember" ]

            else
                [ "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" ]
    in
    (names |> List.drop (Date.month day - 1) |> List.head |> Maybe.withDefault "") ++ " " ++ String.fromInt (Date.year day)


tone : Event -> Theme.Tone
tone event =
    if event.noSchool then
        Theme.Warning

    else
        case event.kind of
            "exam" ->
                Theme.Danger

            "deadline" ->
                Theme.Neutral

            "holiday" ->
                Theme.Success

            _ ->
                Theme.Info


toEvent : Locale -> Event -> TimeGrid.Event Int
toEvent locale event =
    TimeGrid.event event.id
        { title = (event.startsMin |> Maybe.map (\m -> Timetable.clock m ++ " ") |> Maybe.withDefault "") ++ event.title
        , when = TimeGrid.AllDay { from = event.from, to = event.to }
        }
        [ TimeGrid.tone (tone event)
        , TimeGrid.detail
            (if event.noSchool then
                text locale "Skolefri" "No school"

             else
                Spec.kindName locale event.kind
            )
        ]


facts : Settings -> Event -> Html msg
facts settings event =
    let
        locale =
            Settings.locale settings

        times =
            [ event.startsMin, event.endsMin ] |> List.filterMap (Maybe.map Timetable.clock) |> String.join " – "
    in
    DescriptionList.view [ DescriptionList.settings settings ]
        [ DescriptionList.html (text locale "Type" "Kind")
            (Badge.view [ Badge.tone (tone event), Badge.settings settings ]
                (if event.noSchool then
                    text locale "Skolefri" "No school"

                 else
                    Spec.kindName locale event.kind
                )
            )
        , DescriptionList.text (text locale "Dager" "Days")
            (if event.from == event.to then
                Format.date locale event.from

             else
                Format.date locale event.from ++ " – " ++ Format.date locale event.to
            )
        , DescriptionList.text (text locale "Tid" "Time") times
        , DescriptionList.text (text locale "Gjelder" "For") (Spec.audienceName locale event.audience)
        , DescriptionList.text (text locale "Beskrivelse" "Description") event.description
        ]


{-| The form of an event; with an event it can also be deleted.
-}
viewForm :
    { toMsg : Form.Msg -> msg, onSave : msg, onClose : msg, onRemove : Maybe msg }
    -> Context
    -> Bool
    -> Form.State ()
    -> Html msg
viewForm on context busy form =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        bound =
            Form.bind locale on.toMsg Spec.form form

        f =
            Spec.fields
    in
    FormLayout.view
        [ FormLayout.id "event-form", FormLayout.onSubmit on.onSave, FormLayout.saving busy, FormLayout.settings settings ]
        [ Form.summary bound
        , Form.textInput bound f.title [ TextInput.autofocus, TextInput.settings settings ]
        , FormLayout.grid 2
            [ Form.select bound f.kind (Remote.Loaded (List.map (\k -> Select.option k (Spec.kindName locale k)) Spec.kinds)) [ Select.settings settings ]
            , Form.select bound f.audience (Remote.Loaded (List.map (\a -> Select.option a (Spec.audienceName locale a)) Spec.audiences)) [ Select.settings settings ]
            ]
        , Form.dateRangePicker bound f.period [ DateRangePicker.settings settings ]
        , Form.checkbox bound f.noSchool []
        , FormLayout.grid 2
            [ Form.timePicker bound f.starts [ TimePicker.settings settings ]
            , Form.timePicker bound f.ends [ TimePicker.settings settings ]
            ]
        , Form.textArea bound f.description [ TextArea.settings settings ]
        , FormLayout.actions
            [ case on.onRemove of
                Nothing ->
                    Html.text ""

                Just remove ->
                    Button.view [ Button.danger, Button.id "event-remove", Button.disabled busy, Button.onClick remove, Button.settings settings ] (text locale "Slett" "Delete")
            , Submission.view [ FormLayout.onRetry on.onSave, FormLayout.settings settings ] (Form.submission form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.id "event-cancel", Button.onClick on.onClose, Button.settings settings ] (text locale "Avbryt" "Cancel")
            , Button.view [ Button.primary, Button.submit, Button.id "event-save", Button.loading busy, Button.settings settings ] (text locale "Lagre" "Save")
            ]
        ]


{-| The question before lessons change, or before an event is deleted, with the counts.
-}
viewConfirm :
    { toMsg : ConfirmDialog.Msg -> msg, onConfirm : msg, onCancel : msg }
    -> Settings
    -> { removes : Bool, touched : Touched }
    -> ConfirmDialog.State
    -> Overlay msg
viewConfirm on settings { removes, touched } state =
    let
        locale =
            Settings.locale settings

        sentences =
            List.filterMap identity
                [ if touched.cancels > 0 then
                    Just (count locale touched.cancels ++ text locale " blir avlyst." " will be cancelled.")

                  else
                    Nothing
                , if touched.restores > 0 then
                    Just (count locale touched.restores ++ text locale " blir satt opp igjen." " will be put back.")

                  else
                    Nothing
                ]
    in
    ConfirmDialog.view on.toMsg
        [ ConfirmDialog.message
            (if List.isEmpty sentences then
                text locale "Ingen timer endres." "No lessons change."

             else
                String.join " " sentences
            )
        , if removes then
            ConfirmDialog.tone Theme.Danger

          else
            ConfirmDialog.tone Theme.Warning
        , ConfirmDialog.confirmLabel
            (if removes then
                text locale "Slett hendelsen" "Delete event"

             else
                text locale "Lagre og endre timene" "Save and change the lessons"
            )
        , ConfirmDialog.onConfirm on.onConfirm
        , ConfirmDialog.onCancel on.onCancel
        , ConfirmDialog.settings settings
        ]
        state
        (if removes then
            text locale "Slette hendelsen?" "Delete this event?"

         else
            text locale "Endre skoledagene?" "Change the school days?"
        )


count : Locale -> Int -> String
count locale n =
    String.fromInt n
        ++ (if n == 1 then
                text locale " time" " lesson"

            else
                text locale " timer" " lessons"
           )
