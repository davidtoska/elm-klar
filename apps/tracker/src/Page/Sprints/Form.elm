module Page.Sprints.Form exposing (Fields, Values, fields, form)

{-| The declared form of a sprint.
-}

import Copy
import Copy.Sprint as CopySprint
import Klar.Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Validate as Validate


type alias Fields =
    { project : Form.Field (Maybe Int)
    , name : Form.Field String
    , goal : Form.Field String
    , startDate : Form.Field (Maybe Date)
    , endDate : Form.Field (Maybe Date)
    , capacity : Form.Field (Maybe Float)
    }


type alias Values =
    { project : Int
    , name : String
    , goal : Maybe String
    , startDate : Date
    , endDate : Date
    , capacity : Maybe Float
    }


form : Form.Form () Fields Values
form =
    Spec.define "sprint" Fields Values
        |> Spec.with (Spec.choice Ids.int "Project" |> Spec.label Copy.project |> Spec.required |> Spec.serverKey "projectId")
        |> Spec.with (Spec.text "Name" |> Spec.label Copy.name |> Spec.required |> Spec.rules [ Validate.maxLength 60 ])
        |> Spec.with (Spec.text "Goal" |> Spec.label Copy.goal |> Spec.rules [ Validate.maxLength 500 ])
        |> Spec.with (Spec.date "Start date" |> Spec.label Copy.startDate |> Spec.required |> Spec.serverKey "startDate")
        |> Spec.with (Spec.date "End date" |> Spec.label Copy.endDate |> Spec.required |> Spec.serverKey "endDate")
        |> Spec.with (Spec.number "Capacity" |> Spec.label CopySprint.capacity |> Spec.whole |> Spec.range 0 1000)
        |> Spec.build


fields : Fields
fields =
    Form.fields form
