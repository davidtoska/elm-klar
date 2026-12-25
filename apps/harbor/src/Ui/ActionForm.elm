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
import Copy.Record as T
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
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
        , if editor.recovered == Nothing then
            Html.text ""

          else
            Button.view [ Button.secondary, Button.onClick RecoverDraft, Button.settings settings ] (Copy.recoverDraft locale)
        , FormLayout.view [ FormLayout.id "command-form", FormLayout.onSubmit Submit, FormLayout.settings settings ]
            [ FormLayout.errorSummary [ FormLayout.id "command-form", FormLayout.settings settings, FormLayout.labels (labels editor), FormLayout.onFocusField FocusField ] (Submission.problems editor.submission)
            , FormLayout.grid 2 (List.map (fieldView settings editor) editor.action.fields)
            , Submission.view [ FormLayout.settings settings, FormLayout.onRetry Submit, FormLayout.labels (labels editor), FormLayout.onFocusField FocusField ] editor.submission
            , if state.uncertain then
                Alert.view [ Alert.tone Theme.Warning, Alert.settings settings, Alert.title (T.outcomeUnknown locale), Alert.actions [ Button.view [ Button.primary, Button.onClick Reconcile, Button.settings settings ] (Copy.checkOutcome locale), Button.view [ Button.secondary, Button.onClick RetryCommand, Button.settings settings ] (Copy.retryCommand locale) ] ] (T.outcomeText locale)

              else
                Html.text ""
            , FormLayout.actions
                -- ariaDisabled: a natively disabled button drops the focus, and a refusal without a field gives it to nothing else.
                [ Button.view [ Button.primary, Button.submit, Button.loading (busy && not state.uncertain), Button.ariaDisabled busy, Button.settings settings ] (Copy.reviewAndSubmit locale)
                , Button.view [ Button.secondary, Button.onClick SaveDraft, Button.ariaDisabled busy, Button.settings settings ] (Copy.saveDraft locale)
                , Button.view [ Button.ghost, Button.onClick CloseEditor, Button.ariaDisabled busy, Button.settings settings ] (Copy.cancelEditing locale)
                , FormLayout.unsavedFlag [ FormLayout.settings settings ] editor.dirty
                ]
            ]
        ]


{-| The fields by name for the error summary, the lines of an invoice included.
-}
labels : Editor -> List ( String, String )
labels editor =
    List.map (\field -> ( field.key, field.label )) (editor.action.fields ++ List.concatMap (\line -> [ line.quantity, line.price ]) editor.lines)


fieldView : Settings -> Editor -> Field -> Html Msg
fieldView settings editor field =
    let
        value =
            Dict.get field.key editor.fields |> Maybe.withDefault ""

        problem =
            Submission.problems editor.submission |> List.filter (\p -> p.field == field.key) |> List.head |> Maybe.map .message

        locale =
            Settings.locale settings

        required attribute =
            if field.required then
                [ attribute ]

            else
                []
    in
    if field.key == "edges" then
        Html.text ""

    else if field.key == "nodes" then
        FormLayout.fullRow
            (Process.view { selected = editor.selectedNode, onSelect = ProcessSelected, onChange = ProcessChanged, onAdd = ProcessAdded, locale = locale } value (Dict.get "edges" editor.fields |> Maybe.withDefault ""))

    else if field.type_ == "invoiceLines" then
        FormLayout.fullRow
            (Layout.stack [ Layout.gap 2 ]
                [ Html.h3 [] [ Html.text field.label ]
                , Text.caption
                    (if List.isEmpty editor.lines then
                        T.choosePurchase locale

                     else
                        T.invoiceLinesHint locale
                    )
                , FormLayout.grid 2 (List.concatMap (\line -> [ fieldView settings editor line.quantity, fieldView settings editor line.price ]) editor.lines)
                ]
            )

    else if not (List.isEmpty field.options) || field.type_ == "lookup" then
        Select.view (Choice field.key)
            ([ Select.label field.label, Select.hint field.hint, Select.options (List.map (\option -> Select.option option.value option.label) (Dict.get field.key editor.found |> Maybe.withDefault field.options)), Select.errorMaybe problem, Select.settings (Settings.withLocale locale Settings.default), Select.valueText (optionLabel editor field) ]
                ++ required Select.required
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
        FormLayout.fullRow (TextArea.view (required TextArea.required ++ [ TextArea.id ("field-" ++ field.key), TextArea.label field.label, TextArea.hint field.hint, TextArea.value value, TextArea.onInput (Edit field.key), TextArea.errorMaybe problem, TextArea.rows 5, TextArea.settings (Settings.withLocale locale Settings.default) ]))

    else
        TextInput.view (required TextInput.required ++ [ TextInput.id ("field-" ++ field.key), TextInput.label field.label, TextInput.hint field.hint, TextInput.value value, TextInput.onInput (Edit field.key), TextInput.errorMaybe problem, TextInput.settings (Settings.withLocale locale Settings.default) ])


{-| The name of a chosen record: from the last search, or from the field itself.
-}
optionLabel : Editor -> Field -> String -> String
optionLabel editor field value =
    (Dict.get field.key editor.found |> Maybe.withDefault [])
        ++ field.options
        |> List.filter (\option -> option.value == value)
        |> List.head
        |> Maybe.map .label
        |> Maybe.withDefault value
