module Page.InvoiceForms exposing
    ( PayFields
    , PayValues
    , payFields
    , payForm
    )

{-| The payment form of the invoice page. Split out of
`Page.Invoice` to keep that module under the size bar.
-}

import Copy.Invoice as C
import Copy.Invoices as T
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids


type alias PayFields =
    { date : Form.Field (Maybe Date.Date)
    , amount : Form.Field (Maybe Float)
    , account : Form.Field (Maybe String)
    }


type alias PayValues =
    { date : Date.Date
    , amount : Float
    , account : String
    }


payForm : Form.Form () PayFields PayValues
payForm =
    Spec.define "payment" PayFields PayValues
        |> Spec.with (Spec.date "Payment date" |> Spec.required |> Spec.serverKey "date" |> Spec.label C.date)
        |> Spec.with (Spec.number "Amount" |> Spec.required |> Spec.range 0.01 100000000 |> Spec.label C.amount)
        |> Spec.with (Spec.choice Ids.string "Bank account" |> Spec.required |> Spec.serverKey "bankAccountId" |> Spec.label T.bankAccount)
        |> Spec.build


payFields : PayFields
payFields =
    Form.fields payForm
