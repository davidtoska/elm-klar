module LabelInSpec exposing (spec, view)

import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Klar.TextInput as TextInput


spec =
    Spec.define "order" (\name -> { name = name })
        |> Spec.field (Spec.text "Name" |> Spec.label (\locale -> Locale.pick locale { en = "Name", nb = "Navn" }))


view bound f model =
    [ Form.textInput bound f.name [ TextInput.hint "As on the invoice" ]
    , TextInput.view [ TextInput.label "Search" ] model.search
    , Form.summary bound
    ]
