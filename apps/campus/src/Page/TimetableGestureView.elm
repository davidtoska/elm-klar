module Page.TimetableGestureView exposing (alerts, keptReason, modal)

{-| The modal and the alert of the gesture path (S11): what is asked and what was refused in the modal,
and the answer of a series change above the grid.
-}

import Api.Timetable exposing (Verdict)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.DatePicker as DatePicker
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.TimetableGestureState as State exposing (Model, Msg(..), Scope(..), Slot(..))
import Page.TimetableLesson exposing (longDate, text)
import Plural
import Timetable
import Ui


modal : Context -> Model -> Overlay Msg
modal context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        title =
            case ( model.draft, model.adding ) of
                ( Just d, _ ) ->
                    tx "Flytt " "Move " ++ d.lesson.section

                ( Nothing, Just _ ) ->
                    tx "Legg til en time" "Add a lesson"

                _ ->
                    tx "Flytt time" "Move lesson"

        slot =
            case ( model.draft, model.adding ) of
                ( Just d, _ ) ->
                    Just ( d.date, d.room, State.slotOf model.periods { startsMin = d.startsMin, endsMin = d.endsMin, length = State.lengthOf model.periods d } )

                ( Nothing, Just a ) ->
                    Just ( a.date, a.room, State.slotOf model.periods { startsMin = a.startsMin, endsMin = a.endsMin, length = State.addLength model.periods a } )

                _ ->
                    Nothing

        summary =
            case slot of
                Just ( date, room, Fits from to ) ->
                    Html.p [ Html.Attributes.id "gesture-slot" ]
                        [ Html.text
                            (longDate locale date
                                ++ ", "
                                ++ Timetable.clock from
                                ++ "–"
                                ++ Timetable.clock to
                                ++ (if String.isEmpty room then
                                        ""

                                    else
                                        ", " ++ room
                                   )
                            )
                        ]

                Just ( _, _, NotAPeriod ) ->
                    unusable
                        (tx "Det klokkeslettet er ikke en time. Timene begynner " "That time is not a lesson period. The periods start at "
                            ++ String.join ", " (List.map (.startsMin >> Timetable.clock) model.periods)
                            ++ "."
                        )

                Just ( _, _, NotWholePeriods ) ->
                    unusable (tx "En time varer en eller to hele skoletimer." "A lesson lasts one or two whole periods.")

                Nothing ->
                    Html.text ""

        unusable message =
            Alert.view [ Alert.id "gesture-unusable", Alert.tone Theme.Warning, Alert.settings settings ] message

        usable =
            case slot of
                Just ( _, _, Fits _ _ ) ->
                    True

                _ ->
                    False

        adding =
            model.adding /= Nothing

        hasMeeting =
            adding || (model.draft |> Maybe.andThen (.lesson >> .meetingId) |> (/=) Nothing)

        scopeOptions =
            [ Radio.option ThisLesson
                (if adding then
                    tx "Én time" "One lesson"

                 else
                    tx "Bare denne timen" "This lesson only"
                )
            , Radio.option Series (tx "Hver uke fra" "Every week from")
                |> (if hasMeeting then
                        identity

                    else
                        Radio.disabledOption
                   )
            ]
    in
    Modal.view DialogMsg
        [ Modal.small
        , Modal.settings settings
        , Modal.busy model.busy
        , Modal.onRequestClose Cancel
        , Modal.footer
            [ Button.view [ Button.id "gesture-cancel", Button.ghost, Button.onClick Cancel, Button.settings settings ] (tx "Avbryt" "Cancel")
            , Button.view [ Button.id "gesture-save", Button.primary, Button.loading model.busy, Button.disabled (not usable), Button.onClick Save, Button.settings settings ] (tx "Lagre" "Save")
            ]
        ]
        model.dialog
        title
        [ Layout.stack [ Layout.gap 3 ]
            [ summary
            , case model.refusal of
                Just ( _, verdict ) ->
                    refusalView settings model verdict

                Nothing ->
                    Html.text ""
            , case model.error of
                Just message ->
                    Alert.view [ Alert.id "gesture-error", Alert.tone Theme.Danger, Alert.settings settings ] message

                Nothing ->
                    Html.text ""
            , if adding then
                Select.view SectionMsg
                    [ Select.label (tx "Gruppe" "Section")
                    , Select.serverSearch
                    , Select.remote model.found
                    , Select.onRetry RetrySections
                    , Select.settings settings
                    ]
                    model.sections

              else
                Html.text ""
            , Radio.view
                [ Radio.id "gesture-scope"
                , Radio.label (tx "Gjelder for" "Applies to")
                , Radio.options scopeOptions
                , Radio.selected (Just model.scope)
                , Radio.onChange ChooseScope
                ]
            , if model.scope == Series then
                DatePicker.view FromMsg
                    [ DatePicker.settings settings, DatePicker.label (tx "Fra dato" "From date") ]
                    model.from

              else
                Html.text ""
            ]
        ]


{-| The answer of a series change, above the grid.
-}
alerts : Context -> Model -> Html Msg
alerts context model =
    let
        settings =
            context.settings

        tx nb en =
            text (Settings.locale settings) nb en
    in
    case model.notice of
        Just answer ->
            Alert.view
                [ Alert.id "gesture-notice"
                , Alert.tone Theme.Success
                , Alert.onDismiss Dismiss
                , Alert.title (tx "Serien er endret" "The series is changed")
                , Alert.settings settings
                ]
                (Plural.count (Settings.locale settings) answer.generated { nb = ( "time er laget, ", "timer er laget, " ), en = ( "lesson made, ", "lessons made, " ) }
                    ++ String.fromInt answer.removed
                    ++ tx " fjernet." " removed."
                    ++ (if List.isEmpty answer.kept then
                            ""

                        else
                            tx " Beholdt uendret: " " Kept as they were: "
                                ++ String.join ", " (List.map (\k -> Ui.date settings k.date ++ " (" ++ keptReason (Settings.locale settings) k.reason ++ ")") answer.kept)
                       )
                )

        Nothing ->
            Html.text ""


{-| Why a lesson of the series was left alone: the server answers with its status.
-}
keptReason : Locale -> String -> String
keptReason locale reason =
    case reason of
        "cancelled" ->
            text locale "avlyst" "cancelled"

        "substituted" ->
            text locale "har vikar" "has a cover teacher"

        "moved" ->
            text locale "flyttet" "moved"

        "register taken" ->
            text locale "fraværslisten er ført" "register taken"

        other ->
            other


refusalView : Settings.Settings -> Model -> Verdict -> Html Msg
refusalView settings model verdict =
    let
        tx nb en =
            text (Settings.locale settings) nb en

        softOnly =
            verdict.overridable && List.all .soft verdict.clashes
    in
    Layout.stack [ Layout.gap 2 ]
        [ Alert.view
            [ Alert.id "gesture-clashes"
            , Alert.tone Theme.Danger
            , Alert.title (tx "Dette kolliderer med timeplanen" "This clashes with the timetable")
            , Alert.settings settings
            ]
            (verdict.clashes |> List.map .message |> String.join " ")
        , if softOnly then
            Layout.row [ Layout.gap 2, Layout.wrap, Layout.alignEnd ]
                [ TextInput.view
                    [ TextInput.id "gesture-override-reason"
                    , TextInput.label (tx "Begrunnelse for å gå videre" "Reason to go on anyway")
                    , TextInput.value model.reason
                    , TextInput.onInput SetReason
                    , TextInput.settings settings
                    ]
                , Button.view
                    [ Button.id "gesture-override-save"
                    , Button.primary
                    , Button.disabled (String.isEmpty (String.trim model.reason))
                    , Button.onClick SaveAnyway
                    , Button.settings settings
                    ]
                    (tx "Lagre likevel" "Save anyway")
                ]

          else
            Html.text ""
        , if List.isEmpty verdict.suggestions then
            Html.text ""

          else
            Layout.row [ Layout.gap 2, Layout.wrap ]
                (verdict.suggestions
                    |> List.indexedMap
                        (\i s ->
                            Button.view
                                [ Button.id ("gesture-suggestion-" ++ String.fromInt i), Button.secondary, Button.small, Button.onClick (Use s), Button.settings settings ]
                                (Ui.date settings s.date ++ " " ++ Timetable.clock s.startsMin ++ ", " ++ s.room)
                        )
                )
        ]
