module Page.Shifts.Form exposing (Fields, Values, form)

{-| The form of the shift dialog: who, from and to, on the day the dialog is opened for.
-}

import Copy.Shifts as Copy
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.TimePicker as TimePicker


type alias Fields =
    { agent : Form.Field (Maybe Int)
    , from : Form.Field (Maybe TimePicker.Time)
    , to : Form.Field (Maybe TimePicker.Time)
    }


type alias Values =
    { agent : Int, from : TimePicker.Time, to : TimePicker.Time }


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "shift" Fields Values
        |> Spec.with (Spec.choice Ids.int (Copy.agent l) |> Spec.required |> Spec.serverKey "agentId")
        |> Spec.with (Spec.time (Copy.from l) |> Spec.required |> Spec.initial (Just { hour = 8, minute = 0 }) |> Spec.serverKey "startsAt")
        |> Spec.with (Spec.time (Copy.to l) |> Spec.required |> Spec.initial (Just { hour = 16, minute = 0 }) |> Spec.hint Copy.toHint |> Spec.serverKey "endsAt")
        |> Spec.build
