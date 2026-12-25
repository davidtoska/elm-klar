module Page.CloseSpec exposing (Fields, Step(..), Values, encode, fields, form)

{-| The declaration of the close-term wizard (screen 23): step 1 checks the sections (no fields), step 2
asks for the issue date, the signatory and whether the cards are published at once, step 3 confirms.
A constant; `Page.CloseTerm` keeps the `Form.State` and draws it.
-}

import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale exposing (Locale)
import Klar.Validate as Validate


type Step
    = Check
    | Cards
    | Confirm


type alias Fields =
    { issuedOn : Form.Field (Maybe Date)
    , signatory : Form.Field String
    , publish : Form.Field Bool
    }


type alias Values =
    { issuedOn : Date
    , signatory : String
    , publish : Bool
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


form : Form.Form Step Fields Values
form =
    Spec.define "close-term" Fields Values
        |> Spec.step Check (say "Kontroll" "Check")
        |> Spec.step Cards (say "Vitnemål" "Report cards")
        |> Spec.with (Spec.date "issuedOn" |> Spec.label (say "Utstedelsesdato" "Issue date") |> Spec.required)
        |> Spec.with (Spec.text "signatory" |> Spec.label (say "Signatar" "Signatory") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ])
        |> Spec.with (Spec.toggle "publish" |> Spec.label (say "Publiser vitnemålene med en gang" "Publish the report cards at once"))
        |> Spec.step Confirm (say "Bekreft" "Confirm")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "version", Encode.int version )
        , ( "issuedOn", Encode.string (Date.toIso v.issuedOn) )
        , ( "signatory", Encode.string v.signatory )
        , ( "publish", Encode.bool v.publish )
        ]
