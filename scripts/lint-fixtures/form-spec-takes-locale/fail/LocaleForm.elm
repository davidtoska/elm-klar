module LocaleForm exposing (spec)

import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale exposing (Locale)


spec : Locale -> Form.Form () { name : Form.Field String } { name : String }
spec loc =
    Spec.define "item" (\name -> { name = name }) (\name -> { name = name })
        |> Spec.with (Spec.text (Locale.pick loc { en = "Name", nb = "Navn" }))
        |> Spec.build
