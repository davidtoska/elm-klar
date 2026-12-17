module Page.VehicleForm.Declaration exposing
    ( Fields
    , Values
    , encode
    , fields
    , fill
    , form
    , valuesOf
    )

{-| The vehicle form as one declaration (plan screen 22): its fields with their labels as
functions of the language, the way a loaded vehicle is put in, and the JSON the server takes.
Weights are typed in kilograms and sent in grams, costs are typed in kroner and sent in øre.
-}

import Api.Vehicles exposing (Detail)
import Copy.Vehicles as Words
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Validate as Validate


type alias Fields =
    { plate : Form.Field String
    , depot : Form.Field (Maybe Int)
    , kind : Form.Field (Maybe String)
    , model : Form.Field String
    , capacityKg : Form.Field (Maybe Float)
    , capacityL : Form.Field (Maybe Float)
    , minLicence : Form.Field (Maybe String)
    , cooled : Form.Field Bool
    , tailLift : Form.Field Bool
    , rangeKm : Form.Field (Maybe Float)
    , odometerKm : Form.Field (Maybe Float)
    , kmCost : Form.Field (Maybe Money)
    , dayCost : Form.Field (Maybe Money)
    }


type alias Values =
    { plate : String
    , depot : Int
    , kind : String
    , model : Maybe String
    , capacityKg : Float
    , capacityL : Float
    , minLicence : String
    , cooled : Bool
    , tailLift : Bool
    , rangeKm : Maybe Float
    , odometerKm : Float
    , kmCost : Maybe Money
    , dayCost : Maybe Money
    }


say : String -> Locale -> String
say key locale =
    Words.word locale key


form : Form.Form () Fields Values
form =
    Spec.define "vehicle" Fields Values
        |> Spec.with (Spec.text "Plate" |> Spec.label (say "plate") |> Spec.required |> Spec.rules [ Validate.maxLength 12 ] |> Spec.serverKey "plate")
        |> Spec.with (Spec.choice Ids.int "Depot" |> Spec.label (say "depot") |> Spec.required |> Spec.serverKey "depotId")
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.label (say "kind") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.text "Model" |> Spec.label (say "model") |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "model")
        |> Spec.with
            (Spec.number "Capacity kg"
                |> Spec.label (say "capacityKg")
                |> Spec.range 1 40000
                |> Spec.whole
                |> Spec.required
                |> Spec.serverKey "capacityG"
            )
        |> Spec.with
            (Spec.number "Capacity litres"
                |> Spec.label (say "capacityL")
                |> Spec.range 1 200000
                |> Spec.whole
                |> Spec.required
                |> Spec.serverKey "capacityL"
            )
        |> Spec.with (Spec.choice Ids.string "Licence" |> Spec.label (say "minLicence") |> Spec.required |> Spec.serverKey "minLicence")
        |> Spec.with (Spec.toggle "Cooled" |> Spec.label (say "cooled") |> Spec.serverKey "cooled")
        |> Spec.with (Spec.toggle "Tail lift" |> Spec.label (say "tailLift") |> Spec.serverKey "tailLift")
        |> Spec.with (Spec.number "Range" |> Spec.label (say "range") |> Spec.range 1 1000 |> Spec.whole |> Spec.serverKey "rangeKm")
        |> Spec.with
            (Spec.number "Odometer"
                |> Spec.label (say "odometer")
                |> Spec.range 0 5000000
                |> Spec.whole
                |> Spec.initial (Just 0)
                |> Spec.required
                |> Spec.serverKey "odometerKm"
            )
        |> Spec.with (Spec.money Money.nok "Cost per km" |> Spec.label (say "kmCost") |> Spec.serverKey "kmMinor")
        |> Spec.with (Spec.money Money.nok "Cost per day" |> Spec.label (say "dayCost") |> Spec.serverKey "dayMinor")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


valuesOf : Detail -> Values
valuesOf detail =
    let
        r =
            detail.row
    in
    { plate = r.plate
    , depot = r.depotId
    , kind = r.kind
    , model =
        if r.model == "" then
            Nothing

        else
            Just r.model
    , capacityKg = toFloat r.capacityG / 1000
    , capacityL = toFloat r.capacityL
    , minLicence = r.minLicence
    , cooled = r.cooled
    , tailLift = r.tailLift
    , rangeKm = Maybe.map toFloat r.rangeKm
    , odometerKm = toFloat r.odometerKm
    , kmCost = Money.fromMinor Money.nok detail.kmMinor
    , dayCost = Money.fromMinor Money.nok detail.dayMinor
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.plate v.plate
        |> Form.set fields.depot (Just v.depot)
        |> Form.set fields.kind (Just v.kind)
        |> Form.set fields.model (Maybe.withDefault "" v.model)
        |> Form.set fields.capacityKg (Just v.capacityKg)
        |> Form.set fields.capacityL (Just v.capacityL)
        |> Form.set fields.minLicence (Just v.minLicence)
        |> Form.set fields.cooled v.cooled
        |> Form.set fields.tailLift v.tailLift
        |> Form.set fields.rangeKm v.rangeKm
        |> Form.set fields.odometerKm (Just v.odometerKm)
        |> Form.set fields.kmCost v.kmCost
        |> Form.set fields.dayCost v.dayCost


{-| The JSON of a save: the version of an edit, the fields.
-}
encode : Maybe Int -> Values -> E.Value
encode version v =
    E.object
        (List.filterMap identity
            [ Maybe.map (\n -> ( "version", E.int n )) version
            , Just ( "plate", E.string (String.trim v.plate) )
            , Just ( "depotId", E.int v.depot )
            , Just ( "kind", E.string v.kind )
            , Just ( "model", E.string (Maybe.withDefault "" v.model |> String.trim) )
            , Just ( "capacityG", E.int (round (v.capacityKg * 1000)) )
            , Just ( "capacityL", E.int (round v.capacityL) )
            , Just ( "minLicence", E.string v.minLicence )
            , Just ( "cooled", E.bool v.cooled )
            , Just ( "tailLift", E.bool v.tailLift )
            , Just ( "rangeKm", Maybe.map (round >> E.int) v.rangeKm |> Maybe.withDefault E.null )
            , Just ( "odometerKm", E.int (round v.odometerKm) )
            , Just ( "kmMinor", E.int (Maybe.map Money.toMinor v.kmCost |> Maybe.withDefault 0) )
            , Just ( "dayMinor", E.int (Maybe.map Money.toMinor v.dayCost |> Maybe.withDefault 0) )
            ]
        )
