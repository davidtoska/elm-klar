module Page.StatusEditor.Component exposing (fields, fill, form, view)

{-| The dialog of one component of the status page (screen 25): its name, group, description and services. Its answer
is a step of the draft, not a request.
-}

import Context exposing (Context)
import Copy.StatusEditor as Copy
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import StatusDraft exposing (Draft, Part)


type alias Fields =
    { name : Form.Field String, group : Form.Field String, description : Form.Field String, services : Form.Field (List String) }


type alias Values =
    { name : String, group : String, description : Maybe String, services : List String }


form : Form.Form () Fields Values
form =
    let
        named en nb locale =
            Locale.pick locale { en = en, nb = nb }
    in
    Spec.define "status-component" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (named "Name" "Navn") |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 60 ])
        |> Spec.with (Spec.text "Group" |> Spec.label (named "Group" "Gruppe") |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 40 ])
        |> Spec.with (Spec.text "Description" |> Spec.label (named "Description" "Beskrivelse") |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.with (Spec.choices Ids.string "Services" |> Spec.label (named "Services" "Tjenester"))
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Part -> Form.State ()
fill part =
    Form.init form
        |> Form.set fields.name part.name
        |> Form.set fields.group part.group
        |> Form.set fields.description part.description
        |> Form.set fields.services part.services
        |> Form.markClean


view :
    Context
    -> { modal : Modal.Msg -> msg, form : Form.Msg -> msg, close : msg, apply : msg }
    -> Draft
    -> { model | dialog : Modal.State, part : Form.State (), editing : Maybe String, services : Remote (List ( String, String )) }
    -> Overlay msg
view ctx to draft model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l to.form form model.part

        title =
            model.editing
                |> Maybe.andThen (\key -> List.filter (\p -> p.key == key) draft.parts |> List.head)
                |> Maybe.map (.name >> Copy.editComponent l)
                |> Maybe.withDefault (Copy.addComponent l)
    in
    Modal.view to.modal
        [ Modal.onRequestClose to.close, Modal.settings ctx.settings ]
        model.dialog
        title
        [ FormLayout.view [ FormLayout.id "status-component-form", FormLayout.onSubmit to.apply ]
            [ Form.summary v
            , Form.textInput v fields.name []
            , Form.textInput v fields.group [ TextInput.hint (Copy.groupHint l (List.map Tuple.first (StatusDraft.groups draft))) ]
            , Form.textInput v fields.description []
            , Form.multiSelect v fields.services (Remote.map (List.map (\( key, name ) -> Select.option key (name ++ " (" ++ key ++ ")"))) model.services) []
            , FormLayout.actions
                [ Layout.spacer
                , Button.view [ Button.onClick to.close, Button.settings ctx.settings ] (Copy.cancel l)
                , Button.view [ Button.primary, Button.submit, Button.id "status-component-apply", Button.settings ctx.settings ] (Copy.apply l)
                ]
            ]
        ]
