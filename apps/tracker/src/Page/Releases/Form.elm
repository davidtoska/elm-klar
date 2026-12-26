module Page.Releases.Form exposing (Fields, Values, body, clashes, fields, fill, form, problem, rebase, view)

{-| The declared form of a release, for a new one and for an edit.
-}

import Api exposing (Failure)
import Api.Releases exposing (Release)
import Copy
import Copy.Releases as T
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Settings as Settings exposing (Settings)
import Klar.TextInput as TextInput
import Klar.Validate as Validate


type alias Fields =
    { name : Form.Field String
    , targetDate : Form.Field (Maybe Date)
    , notes : Form.Field String
    }


type alias Values =
    { name : String
    , targetDate : Maybe Date
    , notes : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "release" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.rules [ Validate.maxLength 60 ])
        |> Spec.with (Spec.date "Target date" |> Spec.label T.targetDate |> Spec.serverKey "targetDate")
        |> Spec.with (Spec.text "Notes" |> Spec.label T.notes |> Spec.rules [ Validate.maxLength 20000 ])
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Release -> Form.State ()
fill r =
    Form.init form
        |> Form.set fields.name r.name
        |> Form.set fields.targetDate (Date.fromIso r.targetDate)
        |> Form.set fields.notes r.notes
        |> Form.markClean


{-| The open form on a newer record: what was typed stays, and the fields nobody touched show what the record
holds now, so the next save does not put the old values back.
-}
rebase : Release -> Release -> Form.State () -> Form.State ()
rebase before now state =
    let
        opened =
            fill before

        follow field newest =
            if Form.get field state == Form.get field opened then
                Form.set field newest

            else
                -- Written again: the refusal of the save before belongs to the older record.
                Form.set field (Form.get field state)
    in
    state
        |> follow fields.name now.name
        |> follow fields.targetDate (Date.fromIso now.targetDate)
        |> follow fields.notes now.notes


{-| The fields that were changed in the form and on the server, by name.
-}
clashes : Locale -> Release -> Release -> Form.State () -> List String
clashes l before now state =
    let
        clash field label =
            let
                ( opened, typed, newest ) =
                    ( Form.get field (fill before), Form.get field state, Form.get field (fill now) )
            in
            if typed /= opened && newest /= opened && typed /= newest then
                [ label ]

            else
                []
    in
    clash fields.name (Copy.name l) ++ clash fields.targetDate (T.targetDate l) ++ clash fields.notes (T.notes l)


body : Values -> List ( String, E.Value )
body v =
    [ ( "name", E.string v.name )
    , ( "targetDate", E.string (Maybe.map Date.toIso v.targetDate |> Maybe.withDefault "") )
    , ( "notes", E.string (Maybe.withDefault "" v.notes) )
    ]


{-| What a failed save says to the form: messages on their fields, or the failure with its retry.
-}
problem : Failure -> Submission.Error
problem failure =
    if failure.status == 422 && not (Dict.isEmpty failure.fields) then
        Submission.Rejected (List.map (\( field, message ) -> { field = field, message = message }) (Dict.toList failure.fields))

    else
        Submission.Failed (Api.failureProblem failure)


{-| The form; `extra` stands under the notes (the button that drafts them).
-}
view : Settings -> { toMsg : Form.Msg -> msg, save : msg } -> List (Html msg) -> Form.State () -> Html msg
view settings { toMsg, save } extra state =
    let
        l =
            Settings.locale settings

        v =
            Form.bind l toMsg form state

        saving =
            Submission.status (Form.submission state) == FormLayout.Submitting
    in
    FormLayout.view [ FormLayout.id "release-form", FormLayout.onSubmit save, FormLayout.saving saving, FormLayout.settings settings ]
        [ Form.summary v
        , FormLayout.section (T.release l)
            (T.sectionHint l)
            [ Layout.stack [ Layout.gap 4 ]
                ([ Form.textInput v fields.name [ TextInput.autofocus ]
                 , Form.datePicker v fields.targetDate [ DatePicker.settings settings ]
                 , Form.markdownEditor v fields.notes [ MarkdownEditor.settings settings ]
                 ]
                    ++ extra
                )
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty state)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry save, FormLayout.settings settings ] (Form.submission state)
            , Layout.spacer
            , Button.view [ Button.id "release-save", Button.primary, Button.submit, Button.loading saving, Button.settings settings ] (Copy.save l)
            ]
        ]
