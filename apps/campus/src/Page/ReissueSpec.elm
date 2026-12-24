module Page.ReissueSpec exposing (Fields, Values, encode, fields, fill, form, marks)

{-| The form that corrects a published report card (S34): one course, its mark, percent and comment, and
the reason. A constant; `Page.Reissue` keeps the state and draws it.
-}

import Api.ReportCards exposing (Line)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type alias Fields =
    { line : Form.Field (Maybe Int)
    , mark : Form.Field (Maybe String)
    , percent : Form.Field (Maybe Float)
    , comment : Form.Field String
    , reason : Form.Field String
    }


type alias Values =
    { line : Int
    , mark : String
    , percent : Maybe Float
    , comment : Maybe String
    , reason : String
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


marks : List String
marks =
    [ "6", "5", "4", "3", "2", "1", "IV" ]


form : Form.Form () Fields Values
form =
    Spec.define "reissue" Fields Values
        |> Spec.with (Spec.choice Ids.int "line" |> Spec.label (say "Fag" "Course") |> Spec.required |> Spec.serverKey "lines.0.id")
        |> Spec.with (Spec.choice Ids.string "mark" |> Spec.label (say "Riktig karakter" "Correct mark") |> Spec.required |> Spec.serverKey "lines.0.mark")
        |> Spec.with (Spec.number "percent" |> Spec.label (say "Prosent" "Percent") |> Spec.range 0 100 |> Spec.serverKey "lines.0.percentBp")
        |> Spec.with (Spec.text "comment" |> Spec.label (say "Lærerens kommentar" "Teacher's comment") |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "lines.0.comment")
        |> Spec.with (Spec.text "reason" |> Spec.label (say "Hvorfor rettes vitnemålet?" "Why is the card corrected?") |> Spec.required |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "reason")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| The chosen course's line as it stands on the card.
-}
fill : Line -> Form.State () -> Form.State ()
fill line state =
    state
        |> Form.set fields.mark
            (if List.member line.mark marks then
                Just line.mark

             else
                Nothing
            )
        |> Form.set fields.percent (Maybe.map (\bp -> toFloat bp / 100) line.percentBp)
        |> Form.set fields.comment line.comment


{-| The body of POST `/api/report-cards/{id}/reissue`.
-}
encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "reason", Encode.string v.reason )
        , ( "lines"
          , Encode.list identity
                [ Encode.object
                    [ ( "id", Encode.int v.line )
                    , ( "mark", Encode.string v.mark )
                    , ( "percentBp", v.percent |> Maybe.map (\p -> Encode.int (round (p * 100))) |> Maybe.withDefault Encode.null )
                    , ( "comment", Encode.string (Maybe.withDefault "" v.comment) )
                    ]
                ]
          )
        ]
