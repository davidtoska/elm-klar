module Page.LeaveBalances.Adjust exposing (Fields, Target(..), Values, body, fields, form)

{-| The adjustment form of the balances page, for one person or for the people selected.
The amount is in days (half days allowed, negative takes days away); the server counts
centidays.
-}

import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Validate as Validate


type Target
    = One Int
    | Many (List Int)


type alias Fields =
    { code : Form.Field (Maybe String)
    , amount : Form.Field (Maybe Float)
    , note : Form.Field String
    }


type alias Values =
    { code : String
    , amount : Float
    , note : String
    }


words : String -> String -> Locale.Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form () Fields Values
form =
    Spec.define "adjustment" Fields Values
        |> Spec.with (Spec.choice Ids.string "Type" |> Spec.label (words "Type" "Type") |> Spec.required |> Spec.serverKey "type")
        |> Spec.with
            (Spec.number "Days"
                |> Spec.label (words "Dager (negative tar bort)" "Days (negative takes away)")
                |> Spec.required
                |> Spec.range -1000 1000
                |> Spec.serverKey "amountC"
            )
        |> Spec.with (Spec.text "Note" |> Spec.label (words "Notat" "Note") |> Spec.required |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "note")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


body : Target -> Values -> E.Value
body target v =
    E.object
        ((case target of
            One id ->
                [ ( "employeeId", E.int id ) ]

            Many ids ->
                [ ( "ids", E.list E.int ids ) ]
         )
            ++ [ ( "type", E.string v.code )
               , ( "amountC", E.int (round (v.amount * 100)) )
               , ( "note", E.string v.note )
               ]
        )
