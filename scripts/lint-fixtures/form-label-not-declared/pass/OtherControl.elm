module OtherControl exposing (chosen, inline, view)

import Html
import Klar.Form as Form
import Klar.TextInput as TextInput


view bound f model =
    let
        name =
            Form.textInput bound f.name []

        search =
            TextInput.view [ TextInput.label "Search" ] model.search
    in
    Html.div [] [ name, search ]


inline bound f model =
    let name = Form.textInput bound f.name []
        search = TextInput.view [ TextInput.label "Search" ] model.search
    in
    Html.div [] [ name, search ]


chosen bound f model =
    if model.editing then Form.textInput bound f.name [] else TextInput.view [ TextInput.label "Search" ] model.search


branch bound f model =
    case model.mode of
        Editing ->
            Form.textInput bound f.name []

        Searching ->
            TextInput.view [ TextInput.label "Search" ] model.search
