module Page.Customer.StandingForm exposing (Fields, Values, encode, fields, fill, form)

{-| The form of a standing order as one declaration (D3): the site, the window and the goods. The
rule is a `RecurrencePicker` beside the form (it has no binding in `Form`); its problems come in
through `Form.outside`.
-}

import Api.Standing exposing (Standing)
import Copy.Standing as Words
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.TimePicker as TimePicker


type alias Fields =
    { address : Form.Field (Maybe Int)
    , from : Form.Field (Maybe TimePicker.Time)
    , to : Form.Field (Maybe TimePicker.Time)
    , weight : Form.Field (Maybe Float)
    , volume : Form.Field (Maybe Float)
    , parcels : Form.Field (Maybe Float)
    , price : Form.Field (Maybe Money)
    , cooled : Form.Field Bool
    }


type alias Values =
    { address : Int
    , from : TimePicker.Time
    , to : TimePicker.Time
    , weight : Float
    , volume : Maybe Float
    , parcels : Float
    , price : Maybe Money
    , cooled : Bool
    }


say : String -> Locale -> String
say key locale =
    Words.word locale key


form : Form.Form () Fields Values
form =
    Spec.define "standing" Fields Values
        |> Spec.with (Spec.choice Ids.int "Address" |> Spec.label (say "address") |> Spec.required |> Spec.serverKey "addressId")
        |> Spec.with (Spec.time "Window from" |> Spec.label (say "windowFrom") |> Spec.initial (Just (TimePicker.fromMinutes 480)) |> Spec.required |> Spec.serverKey "windowFromMin")
        |> Spec.with (Spec.time "Window to" |> Spec.label (say "windowTo") |> Spec.initial (Just (TimePicker.fromMinutes 720)) |> Spec.required |> Spec.serverKey "windowToMin")
        |> Spec.with (Spec.number "Weight" |> Spec.label (say "weight") |> Spec.range 0.001 100000 |> Spec.required |> Spec.serverKey "weightG")
        |> Spec.with (Spec.number "Volume" |> Spec.label (say "volume") |> Spec.range 0 1000000 |> Spec.whole |> Spec.serverKey "volumeL")
        |> Spec.with (Spec.number "Parcels" |> Spec.label (say "parcels") |> Spec.range 1 999 |> Spec.whole |> Spec.initial (Just 1) |> Spec.required |> Spec.serverKey "parcels")
        |> Spec.with (Spec.money Money.nok "Price" |> Spec.label (say "price") |> Spec.serverKey "priceMinor")
        |> Spec.with (Spec.toggle "Cooled" |> Spec.label (say "cooled") |> Spec.serverKey "cooled")
        |> Spec.checkFields
            (\locale f state ->
                case ( Form.get f.from state, Form.get f.to state ) of
                    ( Just from, Just to ) ->
                        if TimePicker.toMinutes to - TimePicker.toMinutes from < 30 then
                            [ Form.problem f.to (Words.word locale "windowShort") ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


fill : Standing -> Form.State () -> Form.State ()
fill s state =
    state
        |> Form.set fields.address (Just s.addressId)
        |> Form.set fields.from (Just (TimePicker.fromMinutes s.windowFromMin))
        |> Form.set fields.to (Just (TimePicker.fromMinutes s.windowToMin))
        |> Form.set fields.weight (Just (toFloat s.weightG / 1000))
        |> Form.set fields.volume (Just (toFloat s.volumeL))
        |> Form.set fields.parcels (Just (toFloat s.parcels))
        |> Form.set fields.price
            (if s.priceMinor > 0 then
                Money.fromMinor Money.nok s.priceMinor

             else
                Nothing
            )
        |> Form.set fields.cooled s.cooled


{-| The JSON of a save: the customer of a new one or the version of a changed one, the rule with its
dates, and the fields.
-}
encode : Result Int Int -> { rrule : String, startOn : String, dates : List String } -> Values -> E.Value
encode target rule v =
    E.object
        ((case target of
            Ok customer ->
                ( "customerId", E.int customer )

            Err version ->
                ( "version", E.int version )
         )
            :: [ ( "addressId", E.int v.address )
               , ( "rrule", E.string rule.rrule )
               , ( "startOn", E.string rule.startOn )
               , ( "dates", E.list E.string rule.dates )
               , ( "windowFromMin", E.int (TimePicker.toMinutes v.from) )
               , ( "windowToMin", E.int (TimePicker.toMinutes v.to) )
               , ( "weightG", E.int (round (v.weight * 1000)) )
               , ( "volumeL", E.int (round (Maybe.withDefault 0 v.volume)) )
               , ( "parcels", E.int (round v.parcels) )
               , ( "cooled", E.bool v.cooled )
               , ( "priceMinor", E.int (Maybe.map Money.toMinor v.price |> Maybe.withDefault 0) )
               ]
        )
