module Page.NoticeSpec exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    , pairs
    , reasons
    , valuesKey
    )

{-| The declaration of the absence notice form (the drawer of screen 16): who, which days, why.
A constant; `Page.Notices` keeps the `Form.State` and draws it.
-}

import Api.Notices exposing (Notice)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Select as Select
import Klar.Validate as Validate


type alias Fields =
    { student : Form.Field (Maybe Int)
    , period : Form.Field (Maybe ( Date, Date ))
    , reason : Form.Field (Maybe String)
    , text : Form.Field String
    , reportedBy : Form.Field String
    }


type alias Values =
    { student : Int
    , period : ( Date, Date )
    , reason : String
    , text : Maybe String
    , reportedBy : Maybe String
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


reasons : List String
reasons =
    [ "illness", "appointment", "family", "other" ]


form : Form.Form () Fields Values
form =
    Spec.define "notice" Fields Values
        |> Spec.with (Spec.choice Ids.int "student" |> Spec.label (say "Elev" "Student") |> Spec.required |> Spec.serverKey "studentId")
        |> Spec.with (Spec.dateRange "period" |> Spec.label (say "Dager" "Days") |> Spec.required |> Spec.serverKey "from")
        |> Spec.with (Spec.choice Ids.string "reason" |> Spec.label (say "Grunn" "Reason") |> Spec.required |> Spec.serverKey "reason")
        |> Spec.with (Spec.text "text" |> Spec.label (say "Merknad" "Remark") |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "text")
        |> Spec.with (Spec.text "reportedBy" |> Spec.label (say "Meldt av" "Reported by") |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "reportedBy")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| The draft of an existing notice; the student is fixed, so the option is only for the label.
-}
fill : Notice -> Form.State () -> Form.State ()
fill n state =
    state
        |> Form.setOption fields.student (Select.option n.studentId (n.student ++ " " ++ n.number))
        |> Form.set fields.student (Just n.studentId)
        |> Form.set fields.period (Maybe.map2 Tuple.pair (Date.fromIso n.from) (Date.fromIso n.to))
        |> Form.set fields.reason (Just n.reason)
        |> Form.set fields.text n.text
        |> Form.set fields.reportedBy n.reportedBy


{-| What the preview and the save are told about: the same four things, so a change of the
remark does not ask the server again.
-}
valuesKey : Values -> String
valuesKey v =
    String.fromInt v.student ++ " " ++ Date.toIso (Tuple.first v.period) ++ " " ++ Date.toIso (Tuple.second v.period)


{-| The body of POST and PUT; `version` 0 for a new notice.
-}
encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object (pairs version v)


pairs : Int -> Values -> List ( String, Encode.Value )
pairs version v =
    [ ( "version", Encode.int version )
    , ( "studentId", Encode.int v.student )
    , ( "from", Encode.string (Date.toIso (Tuple.first v.period)) )
    , ( "to", Encode.string (Date.toIso (Tuple.second v.period)) )
    , ( "reason", Encode.string v.reason )
    , ( "text", Encode.string (Maybe.withDefault "" v.text) )
    , ( "reportedBy", Encode.string (Maybe.withDefault "" v.reportedBy) )
    ]
