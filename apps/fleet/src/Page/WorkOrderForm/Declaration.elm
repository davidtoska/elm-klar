module Page.WorkOrderForm.Declaration exposing
    ( Fields
    , LineFields
    , LineValues
    , Values
    , encode
    , fields
    , fill
    , form
    , lineTotal
    , valuesOf
    )

{-| The work order form as one declaration (plan screen 24): its fields, and the repeating lines
(`Spec.rows`, sent as `lines`, so a server message for `lines.1.unitMinor` lands on the unit price
of the second line). Quantity is typed as a number and sent as hundredths, the unit price is typed
in kroner and sent in øre.
-}

import Api.WorkOrders exposing (Detail)
import Copy.WorkOrders as Words
import Json.Encode as E
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)


type alias LineFields =
    { description : Form.Field String
    , qty : Form.Field (Maybe Float)
    , unit : Form.Field (Maybe Money)
    }


type alias LineValues =
    { description : String
    , qty : Float
    , unit : Maybe Money
    }


type alias Fields =
    { vehicle : Form.Field (Maybe Int)
    , kind : Form.Field (Maybe String)
    , title : Form.Field String
    , dueOn : Form.Field (Maybe Date)
    , fromOn : Form.Field (Maybe Date)
    , toOn : Form.Field (Maybe Date)
    , workshop : Form.Field String
    , note : Form.Field String
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { vehicle : Maybe Int
    , kind : String
    , title : String
    , dueOn : Date
    , fromOn : Maybe Date
    , toOn : Maybe Date
    , workshop : Maybe String
    , note : Maybe String
    , lines : List LineValues
    }


say : String -> Locale -> String
say key locale =
    Words.word locale key


lineForm : Form.Form () LineFields LineValues
lineForm =
    Spec.define "line" LineFields LineValues
        |> Spec.with (Spec.text "Description" |> Spec.label (say "description") |> Spec.required |> Spec.serverKey "description")
        |> Spec.with (Spec.number "Quantity" |> Spec.label (say "qty") |> Spec.range 0.01 10000 |> Spec.initial (Just 1) |> Spec.required |> Spec.serverKey "qtyX100")
        |> Spec.with (Spec.money Money.nok "Unit price" |> Spec.label (say "unit") |> Spec.serverKey "unitMinor")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "workorder" Fields Values
        |> Spec.with (Spec.choice Ids.int "Vehicle" |> Spec.label (say "vehicle") |> Spec.serverKey "vehicleId")
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.label (say "kind") |> Spec.initial (Just "repair") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.text "Title" |> Spec.label (say "workOrderTitle") |> Spec.required |> Spec.serverKey "title")
        |> Spec.with (Spec.date "Due" |> Spec.label (say "dueOn") |> Spec.required |> Spec.serverKey "dueOn")
        |> Spec.with (Spec.date "From" |> Spec.label (say "fromOn") |> Spec.serverKey "fromOn")
        |> Spec.with (Spec.date "To" |> Spec.label (say "toOn") |> Spec.serverKey "toOn")
        |> Spec.with (Spec.text "Workshop" |> Spec.label (say "workshop") |> Spec.serverKey "workshop")
        |> Spec.with (Spec.text "Note" |> Spec.label (say "note") |> Spec.serverKey "note")
        |> Spec.with
            (Spec.rows { label = "lines", item = \_ -> "Line" } lineForm
                |> Spec.label (say "linesSection")
                |> Spec.atMost 40
                |> Spec.serverKey "lines"
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


valuesOf : Detail -> Date -> Values
valuesOf d fallback =
    { vehicle = Just d.row.vehicleId
    , kind = d.row.kind
    , title = d.row.title
    , dueOn = Date.fromIso d.row.dueOn |> Maybe.withDefault fallback
    , fromOn = d.row.fromOn |> Maybe.andThen Date.fromIso
    , toOn = d.row.toOn |> Maybe.andThen Date.fromIso
    , workshop = Just d.row.workshop
    , note = Just d.note
    , lines = List.map (\l -> { description = l.description, qty = toFloat l.qtyX100 / 100, unit = Money.fromMinor Money.nok l.unitMinor }) d.lines
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.vehicle v.vehicle
        |> Form.set fields.kind (Just v.kind)
        |> Form.set fields.title v.title
        |> Form.set fields.dueOn (Just v.dueOn)
        |> Form.set fields.fromOn v.fromOn
        |> Form.set fields.toOn v.toOn
        |> Form.set fields.workshop (Maybe.withDefault "" v.workshop)
        |> Form.set fields.note (Maybe.withDefault "" v.note)
        |> Form.fillRows fields.lines fillLine v.lines


fillLine : LineValues -> LineFields -> Form.State () -> Form.State ()
fillLine l row state =
    state
        |> Form.set row.description l.description
        |> Form.set row.qty (Just l.qty)
        |> Form.set row.unit l.unit


{-| A line's amount in øre, as the server rounds it: quantity in hundredths times the unit price.
-}
lineTotal : Maybe Float -> Maybe Money -> Int
lineTotal qty unit =
    case ( qty, unit ) of
        ( Just q, Just u ) ->
            (round (q * 100) * Money.toMinor u + 50) // 100

        _ ->
            0


{-| The JSON of a save: the version of an edit, the fields, the lines.
-}
encode : Maybe Int -> Values -> E.Value
encode version v =
    let
        day =
            Maybe.map (\d -> E.string (Date.toIso d)) >> Maybe.withDefault (E.string "")

        line l =
            E.object
                [ ( "description", E.string (String.trim l.description) )
                , ( "qtyX100", E.int (round (l.qty * 100)) )
                , ( "unitMinor", E.int (Maybe.map Money.toMinor l.unit |> Maybe.withDefault 0) )
                ]
    in
    E.object
        (List.filterMap identity
            [ Maybe.map (\n -> ( "version", E.int n )) version
            , Maybe.map (\n -> ( "vehicleId", E.int n )) v.vehicle
            , Just ( "kind", E.string v.kind )
            , Just ( "title", E.string (String.trim v.title) )
            , Just ( "dueOn", day (Just v.dueOn) )
            , Just ( "fromOn", day v.fromOn )
            , Just ( "toOn", day v.toOn )
            , Just ( "workshop", E.string (String.trim (Maybe.withDefault "" v.workshop)) )
            , Just ( "note", E.string (String.trim (Maybe.withDefault "" v.note)) )
            , Just ( "lines", E.list line v.lines )
            ]
        )
