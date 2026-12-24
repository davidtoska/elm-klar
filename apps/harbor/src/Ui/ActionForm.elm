module Ui.ActionForm exposing (view)

{-| The form for a server-described business action, drawn from the server's field
descriptions: per field the control of its declared type (money, date, date and time,
number; `Ui.TypedField`), a select where the server gives choices, a text area or a text
field, the workflow builder for process definitions, and the command buttons. The wire
values are the ones the server has always read. The actions of the demo journeys get their
own typed forms in their pages as those pages are built; this module draws the long tail.
-}

import Api.Records exposing (Field)
import Command exposing (Editor, Msg(..))
import Copy
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.Process as Process
import Ui.TypedField as TypedField


view : Settings -> Command.State -> Editor -> Html Msg
view settings state editor =
    let
        locale =
            Settings.locale settings

        busy =
            Command.isBusy state
    in
    Card.view [ Card.accent Theme.Primary ]
        [ Html.h2 [ Attr.id "action-heading", Attr.tabindex -1 ] [ Html.text editor.action.label ]
        , Text.paragraph editor.action.description
        , Text.caption ("Reviewing revision " ++ String.fromInt editor.revision ++ ". Changes are committed only after the service accepts this command.")
        , if editor.recovered == Nothing then
            Html.text ""

          else
            Button.view [ Button.secondary, Button.onClick RecoverDraft, Button.settings settings ] (Copy.recoverDraft locale)
        , FormLayout.view [ FormLayout.id "command-form", FormLayout.onSubmit Submit, FormLayout.settings settings ]
            [ FormLayout.errorSummary [ FormLayout.id "command-form", FormLayout.settings settings, FormLayout.labels (List.map (\field -> ( field.key, field.label )) editor.action.fields), FormLayout.onFocusField FocusField ] (Submission.problems editor.submission)
            , FormLayout.grid 2 (List.map (fieldView settings editor) editor.action.fields)
            , Submission.view [ FormLayout.settings settings, FormLayout.onRetry Submit, FormLayout.labels (List.map (\field -> ( field.key, field.label )) editor.action.fields), FormLayout.onFocusField FocusField ] editor.submission
            , if state.uncertain then
                Alert.view [ Alert.tone Theme.Warning, Alert.settings settings, Alert.title "Outcome unknown", Alert.actions [ Button.view [ Button.primary, Button.onClick Reconcile, Button.settings settings ] (Copy.checkOutcome locale), Button.view [ Button.secondary, Button.onClick RetryCommand, Button.settings settings ] (Copy.retryCommand locale) ] ] "The server may have committed this command. Reconcile its identity before starting another business action."

              else
                Html.text ""
            , FormLayout.actions
                [ Button.view [ Button.primary, Button.submit, Button.loading (busy && not state.uncertain), Button.disabled busy, Button.settings settings ] (Copy.reviewAndSubmit locale)
                , Button.view [ Button.secondary, Button.onClick SaveDraft, Button.disabled busy, Button.settings settings ] (Copy.saveDraft locale)
                , Button.view [ Button.ghost, Button.onClick CloseEditor, Button.disabled busy, Button.settings settings ] (Copy.cancelEditing locale)
                , FormLayout.unsavedFlag [ FormLayout.settings settings ] editor.dirty
                ]
            ]
        ]


fieldView : Settings -> Editor -> Field -> Html Msg
fieldView settings editor field =
    let
        value =
            Dict.get field.key editor.fields |> Maybe.withDefault ""

        problem =
            Submission.problems editor.submission |> List.filter (\p -> p.field == field.key) |> List.head |> Maybe.map .message

        locale =
            Settings.locale settings
    in
    if field.key == "edges" then
        Html.text ""

    else if field.key == "nodes" then
        FormLayout.fullRow
            (Process.view { selected = editor.selectedNode, onSelect = ProcessSelected, onChange = ProcessChanged, onAdd = ProcessAdded, locale = locale } value (Dict.get "edges" editor.fields |> Maybe.withDefault ""))

    else if not (List.isEmpty field.options) then
        Select.view (Choice field.key)
            ([ Select.label field.label, Select.hint field.hint, Select.options (List.map (\option -> Select.option option.value option.label) (Dict.get field.key editor.found |> Maybe.withDefault field.options)), Select.errorMaybe problem, Select.settings (Settings.withLocale locale Settings.default), Select.valueText identity ]
                ++ (if field.type_ == "lookup" then
                        [ Select.serverSearch ]

                    else if field.type_ == "choice" then
                        []

                    else
                        -- a free text with suggestions
                        [ Select.creatable identity ]
                   )
            )
            (Dict.get field.key editor.selects |> Maybe.withDefault (Select.init ("field-" ++ field.key)))

    else if Dict.member field.key editor.controls then
        Dict.get field.key editor.controls
            |> Maybe.map (TypedField.view (Settings.withLocale locale settings) field problem (Typed field.key))
            |> Maybe.withDefault (Html.text "")

    else if field.multiline then
        FormLayout.fullRow (TextArea.view [ TextArea.id ("field-" ++ field.key), TextArea.label field.label, TextArea.hint field.hint, TextArea.value value, TextArea.onInput (Edit field.key), TextArea.errorMaybe problem, TextArea.rows 5, TextArea.settings (Settings.withLocale locale Settings.default) ])

    else
        TextInput.view [ TextInput.id ("field-" ++ field.key), TextInput.label field.label, TextInput.hint field.hint, TextInput.value value, TextInput.onInput (Edit field.key), TextInput.errorMaybe problem, TextInput.settings (Settings.withLocale locale Settings.default) ]
