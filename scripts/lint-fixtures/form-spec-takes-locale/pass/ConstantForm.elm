module ConstantForm exposing (spec)

import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale


spec : Form.Form () { name : Form.Field String } { name : String }
spec =
    Spec.define "item" (\name -> { name = name }) (\name -> { name = name })
        |> Spec.with (Spec.text "Name" |> Spec.label (\loc -> Locale.pick loc { en = "Name", nb = "Navn" }))
        |> Spec.build
