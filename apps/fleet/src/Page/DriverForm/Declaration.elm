module Page.DriverForm.Declaration exposing
    ( Fields
    , Values
    , emptyValues
    , encode
    , fields
    , fill
    , form
    , valuesOf
    )

{-| The driver form as one declaration (plan screen 19): its fields with their labels as
functions of the language, the way a loaded driver is put in, and the JSON the server takes.
-}

import Api.Drivers exposing (Detail)
import Copy.Drivers as Words
import Json.Encode as E
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Validate as Validate


type alias Fields =
    { employeeNo : Form.Field String
    , name : Form.Field String
    , phone : Form.Field String
    , depot : Form.Field (Maybe Int)
    , licence : Form.Field (Maybe String)
    , licenceExpiresOn : Form.Field (Maybe Date)
    , coldChain : Form.Field Bool
    , contractHours : Form.Field (Maybe Float)
    , hourly : Form.Field (Maybe Money)
    }


type alias Values =
    { employeeNo : String
    , name : String
    , phone : Maybe String
    , depot : Int
    , licence : String
    , licenceExpiresOn : Date
    , coldChain : Bool
    , contractHours : Float
    , hourly : Maybe Money
    }


say : String -> Locale -> String
say key locale =
    Words.word locale key


form : Form.Form () Fields Values
form =
    Spec.define "driver" Fields Values
        |> Spec.with (Spec.text "Employee number" |> Spec.label (say "employeeNo") |> Spec.required |> Spec.rules [ Validate.maxLength 20 ] |> Spec.serverKey "employeeNo")
        |> Spec.with (Spec.text "Name" |> Spec.label (say "name") |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Phone" |> Spec.label (say "phone") |> Spec.rules [ Validate.norwegianPhone ] |> Spec.serverKey "phone")
        |> Spec.with (Spec.choice Ids.int "Depot" |> Spec.label (say "depot") |> Spec.required |> Spec.serverKey "depotId")
        |> Spec.with (Spec.choice Ids.string "Licence" |> Spec.label (say "licence") |> Spec.required |> Spec.serverKey "licence")
        |> Spec.with (Spec.date "Licence expires" |> Spec.label (say "licenceExpires") |> Spec.required |> Spec.serverKey "licenceExpiresOn")
        |> Spec.with (Spec.toggle "Cold chain" |> Spec.label (say "coldChain") |> Spec.serverKey "coldChain")
        |> Spec.with
            (Spec.number "Contract hours"
                |> Spec.label (say "contractHours")
                |> Spec.range 0 50
                |> Spec.initial (Just 37.5)
                |> Spec.required
                |> Spec.serverKey "contractMinWeek"
            )
        |> Spec.with (Spec.money Money.nok "Hourly rate" |> Spec.label (say "hourly") |> Spec.serverKey "hourlyMinor")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A new driver: no licence yet, the standard contract.
-}
emptyValues : Date -> Values
emptyValues expires =
    { employeeNo = ""
    , name = ""
    , phone = Nothing
    , depot = 0
    , licence = "B"
    , licenceExpiresOn = expires
    , coldChain = False
    , contractHours = 37.5
    , hourly = Nothing
    }


{-| Minutes as hours with two decimals, which is close enough to give the same minutes back.
-}
hours : Int -> Float
hours minutes =
    toFloat (round (toFloat minutes * 100 / 60)) / 100


valuesOf : Detail -> Date -> Values
valuesOf detail fallback =
    let
        r =
            detail.row
    in
    { employeeNo = r.employeeNo
    , name = r.name
    , phone =
        if r.phone == "" then
            Nothing

        else
            Just r.phone
    , depot = r.depotId
    , licence = r.licence
    , licenceExpiresOn = Date.fromIso r.licenceExpiresOn |> Maybe.withDefault fallback
    , coldChain = r.coldChain
    , contractHours = hours r.contractMinWeek
    , hourly = Money.fromMinor Money.nok r.hourlyMinor
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.employeeNo v.employeeNo
        |> Form.set fields.name v.name
        |> Form.set fields.phone (Maybe.withDefault "" v.phone)
        |> Form.set fields.depot (Just v.depot)
        |> Form.set fields.licence (Just v.licence)
        |> Form.set fields.licenceExpiresOn (Just v.licenceExpiresOn)
        |> Form.set fields.coldChain v.coldChain
        |> Form.set fields.contractHours (Just v.contractHours)
        |> Form.set fields.hourly v.hourly


{-| The JSON of a save: the version of an edit, the fields.
-}
encode : Maybe Int -> Values -> E.Value
encode version v =
    E.object
        (List.filterMap identity
            [ Maybe.map (\n -> ( "version", E.int n )) version
            , Just ( "employeeNo", E.string (String.trim v.employeeNo) )
            , Just ( "name", E.string (String.trim v.name) )
            , Just ( "phone", E.string (Maybe.withDefault "" v.phone |> String.trim) )
            , Just ( "depotId", E.int v.depot )
            , Just ( "licence", E.string v.licence )
            , Just ( "licenceExpiresOn", E.string (Date.toIso v.licenceExpiresOn) )
            , Just ( "coldChain", E.bool v.coldChain )
            , Just ( "contractMinWeek", E.int (round (v.contractHours * 60)) )
            , Just ( "hourlyMinor", E.int (Maybe.map Money.toMinor v.hourly |> Maybe.withDefault 0) )
            ]
        )
