module Page.InvoiceActionSpec exposing (PayFields, PayValues, ReasonFields, ReasonValues, encodePay, pay, payFields, reason, reasonFields)

{-| The two small forms of an invoice (S30): a payment, at most what is open, and the reason of a void or
a reversal.
-}

import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Validate as Validate


type alias PayFields =
    { amount : Form.Field (Maybe Money)
    , receivedOn : Form.Field (Maybe Date)
    , method : Form.Field (Maybe String)
    , reference : Form.Field String
    }


type alias PayValues =
    { amount : Money, receivedOn : Date, method : String, reference : Maybe String }


type alias ReasonFields =
    { reason : Form.Field String }


type alias ReasonValues =
    { reason : String }


say : String -> String -> Locale -> String
say nb en locale =
    Locale.pick locale { nb = nb, en = en }


{-| `open` is what remains to be paid; its currency is the payment's.
-}
pay : Money -> Form.Form () PayFields PayValues
pay open =
    let
        currency =
            Money.currencyOf open
    in
    Spec.define "payment" PayFields PayValues
        |> Spec.with
            (Spec.money currency "amount"
                |> Spec.label (say "Beløp" "Amount")
                |> Spec.minMoney (Money.fromMinor currency 1 |> Maybe.withDefault open)
                |> Spec.maxMoney open
                |> Spec.required
                |> Spec.serverKey "amountMinor"
            )
        |> Spec.with (Spec.date "receivedOn" |> Spec.label (say "Mottatt" "Received on") |> Spec.required |> Spec.serverKey "receivedOn")
        |> Spec.with (Spec.choice Ids.string "method" |> Spec.label (say "Måte" "Method") |> Spec.required |> Spec.serverKey "method")
        |> Spec.with (Spec.text "reference" |> Spec.label (say "Referanse" "Reference") |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "reference")
        |> Spec.build


{-| The fields are the same whatever the limit is.
-}
payFields : PayFields
payFields =
    Form.fields (pay (Money.zero Money.nok))


reason : Form.Form () ReasonFields ReasonValues
reason =
    Spec.define "reason" ReasonFields ReasonValues
        |> Spec.with (Spec.text "text" |> Spec.label (say "Begrunnelse" "Reason") |> Spec.required |> Spec.rules [ Validate.maxLength 300 ] |> Spec.serverKey "reason")
        |> Spec.build


reasonFields : ReasonFields
reasonFields =
    Form.fields reason


encodePay : PayValues -> List ( String, Encode.Value )
encodePay v =
    [ ( "amountMinor", Money.encodeMinor v.amount )
    , ( "receivedOn", Encode.string (Date.toIso v.receivedOn) )
    , ( "method", Encode.string v.method )
    , ( "reference", Encode.string (Maybe.withDefault "" v.reference) )
    ]
