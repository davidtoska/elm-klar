module Page.CoverSpec exposing (Fields, Values, encode, fields, form, reasons)

{-| The declaration of the absence form of Cover (screen 33): which teacher, which days, why. A
constant; `Page.Cover` keeps the `Form.State` and draws it.
-}

import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type alias Fields =
    { teacher : Form.Field (Maybe Int)
    , period : Form.Field (Maybe ( Date, Date ))
    , reason : Form.Field (Maybe String)
    , note : Form.Field String
    }


type alias Values =
    { teacher : Int
    , period : ( Date, Date )
    , reason : String
    , note : Maybe String
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


reasons : List String
reasons =
    [ "illness", "course", "leave", "other" ]


form : Form.Form () Fields Values
form =
    Spec.define "absence" Fields Values
        |> Spec.with (Spec.choice Ids.int "teacher" |> Spec.label (say "Lærer" "Teacher") |> Spec.required |> Spec.serverKey "staffId")
        |> Spec.with (Spec.dateRange "period" |> Spec.label (say "Dager" "Days") |> Spec.required |> Spec.serverKey "from")
        |> Spec.with (Spec.choice Ids.string "reason" |> Spec.label (say "Grunn" "Reason") |> Spec.required |> Spec.serverKey "reason")
        |> Spec.with (Spec.text "note" |> Spec.label (say "Merknad" "Remark") |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "note")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| The body of POST `/api/staff-absences`.
-}
encode : Values -> Encode.Value
encode v =
    Encode.object
        [ ( "staffId", Encode.int v.teacher )
        , ( "from", Encode.string (Date.toIso (Tuple.first v.period)) )
        , ( "to", Encode.string (Date.toIso (Tuple.second v.period)) )
        , ( "reason", Encode.string v.reason )
        , ( "note", Encode.string (Maybe.withDefault "" v.note) )
        ]
