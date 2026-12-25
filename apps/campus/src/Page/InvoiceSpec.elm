module Page.InvoiceSpec exposing (Fields, LineFields, LineValues, Values, addFirstLine, encode, fields, fill, form, pickItems, rows, total)

{-| The form of a draft invoice (S30). `Spec.money` takes its currency in the declaration, so the form is a
function of the invoice's currency: the same currency goes to `init`, `update` and `view`.
-}

import Api.Fees exposing (Detail, FeeItem)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Validate as Validate


type alias LineFields =
    { item : Form.Field (Maybe Int)
    , description : Form.Field String
    , quantity : Form.Field (Maybe Float)
    , unit : Form.Field (Maybe Money)
    }


type alias LineValues =
    { item : Maybe Int, description : String, quantity : Float, unit : Money }


type alias Fields =
    { student : Form.Field (Maybe Int)
    , payer : Form.Field (Maybe Int)
    , kind : Form.Field (Maybe String)
    , term : Form.Field (Maybe Int)
    , lines : Form.Field (Form.Rows LineFields)
    , note : Form.Field String
    }


type alias Values =
    { student : Int
    , payer : Int
    , kind : String
    , term : Maybe Int
    , lines : List LineValues
    , note : Maybe String
    }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


{-| 100 000 of the currency, the server's limit for one line, down as well as up: a discount is a line.
-}
limit : Int -> Money.Currency -> Money
limit sign currency =
    Money.fromMinor currency (sign * 10000000) |> Maybe.withDefault (Money.zero currency)


lineForm : Money.Currency -> Form.Form () LineFields LineValues
lineForm currency =
    Spec.define "line" LineFields LineValues
        |> Spec.with (Spec.choice Ids.int "item" |> Spec.label (say "Fra prislisten" "From the price list") |> Spec.serverKey "feeItemId")
        |> Spec.with (Spec.text "description" |> Spec.label (say "Beskrivelse" "Description") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "description")
        |> Spec.with (Spec.number "quantity" |> Spec.label (say "Antall" "Quantity") |> Spec.initial (Just 1) |> Spec.whole |> Spec.range 1 1000 |> Spec.required |> Spec.serverKey "quantity")
        |> Spec.with
            (Spec.money currency "unit"
                |> Spec.label (say "Pris (minus er et avslag)" "Price (minus is a discount)")
                |> Spec.minMoney (limit -1 currency)
                |> Spec.maxMoney (limit 1 currency)
                |> Spec.required
                |> Spec.serverKey "unitMinor"
            )
        |> Spec.build


form : Money.Currency -> Form.Form () Fields Values
form currency =
    Spec.define "invoice" Fields Values
        |> Spec.with (Spec.choice Ids.int "student" |> Spec.label (say "Elev" "Student") |> Spec.required |> Spec.serverKey "studentId")
        |> Spec.with (Spec.choice Ids.int "payer" |> Spec.label (say "Betaler" "Payer") |> Spec.required |> Spec.serverKey "guardianId")
        |> Spec.with (Spec.choice Ids.string "kind" |> Spec.label (say "Gjelder" "For") |> Spec.required |> Spec.serverKey "kind")
        |> Spec.with (Spec.choice Ids.int "term" |> Spec.label (say "Termin" "Term") |> Spec.serverKey "termId")
        |> Spec.with
            (Spec.rows { label = "lines", item = say "Linje" "Line" } (lineForm currency)
                |> Spec.label (say "Linjer" "Lines")
                |> Spec.atLeast 1
                |> Spec.atMost 50
                |> Spec.serverKey "lines"
            )
        |> Spec.with (Spec.text "note" |> Spec.label (say "Merknad" "Note") |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "note")
        |> Spec.build


fields : Money.Currency -> Fields
fields currency =
    Form.fields (form currency)


rows : Money.Currency -> Form.State () -> List LineFields
rows currency =
    Form.rowFields (fields currency).lines


addFirstLine : Money.Currency -> Form.State () -> Form.State ()
addFirstLine currency =
    Form.fillRows (fields currency).lines (\_ _ state -> state) [ () ]


fill : Detail -> Form.State () -> Form.State ()
fill detail state =
    let
        f =
            fields detail.invoice.currency
    in
    state
        |> Form.set f.student (Just detail.invoice.studentId)
        |> Form.set f.payer (Just detail.invoice.guardianId)
        |> Form.set f.kind (Just detail.invoice.kind)
        |> Form.set f.term detail.invoice.termId
        |> Form.set f.note detail.invoice.note
        |> Form.fillRows f.lines
            (\line row ->
                Form.set row.item line.feeItemId
                    >> Form.set row.description line.description
                    >> Form.set row.quantity (Just (toFloat line.quantity))
                    >> Form.set row.unit (Just line.unit)
            )
            detail.lines


{-| A line whose price list choice changed since `before` takes the name and the price of the item.
-}
pickItems : Money.Currency -> List FeeItem -> Form.State () -> Form.State () -> Form.State ()
pickItems currency items before after =
    let
        was =
            rows currency before |> List.map (\row -> Form.get row.item before)

        apply ( old, row ) state =
            let
                chosen =
                    Form.get row.item state
            in
            case ( chosen == old, items |> List.filter (\i -> Just i.id == chosen) |> List.head ) of
                ( False, Just item ) ->
                    state |> Form.set row.description item.name |> Form.set row.unit (Just item.amount)

                _ ->
                    state
    in
    if List.length was == List.length (rows currency after) then
        List.foldl apply after (List.map2 Tuple.pair was (rows currency after))

    else
        after


{-| The sum of the lines that have a quantity and a price so far.
-}
total : Money.Currency -> Form.State () -> Maybe Money
total currency state =
    rows currency state
        |> List.filterMap
            (\row ->
                Maybe.map2 (\quantity unit -> Money.multiply (round quantity) unit |> Result.toMaybe)
                    (Form.get row.quantity state)
                    (Form.get row.unit state)
                    |> Maybe.andThen identity
            )
        |> Money.sum currency
        |> Result.toMaybe


encode : Money.Currency -> Int -> Values -> Encode.Value
encode currency version v =
    let
        maybe toValue =
            Maybe.map toValue >> Maybe.withDefault Encode.null
    in
    Encode.object
        [ ( "version", Encode.int version )
        , ( "studentId", Encode.int v.student )
        , ( "guardianId", Encode.int v.payer )
        , ( "kind", Encode.string v.kind )
        , ( "termId", maybe Encode.int v.term )
        , ( "currency", Encode.string (Money.currencyCode currency) )
        , ( "note", Encode.string (Maybe.withDefault "" v.note) )
        , ( "lines"
          , Encode.list
                (\line ->
                    Encode.object
                        [ ( "feeItemId", maybe Encode.int line.item )
                        , ( "description", Encode.string line.description )
                        , ( "quantity", Encode.int (round line.quantity) )
                        , ( "unitMinor", Money.encodeMinor line.unit )
                        ]
                )
                v.lines
          )
        ]
