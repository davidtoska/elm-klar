module Page.InvoiceForms exposing
    ( CreditFields
    , CreditValues
    , PayFields
    , PayValues
    , creditFields
    , creditForm
    , payFields
    , payForm
    )

{-| The two small forms of the invoice page: register a payment and credit in full. Split out of
`Page.Invoice` to keep that module under the size bar.
-}

import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Validate as Validate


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
        |> Spec.with (Spec.date "Payment date" |> Spec.required |> Spec.serverKey "date")
        |> Spec.with (Spec.number "Amount" |> Spec.required |> Spec.range 0.01 100000000)
        |> Spec.with (Spec.choice Ids.string "Bank account" |> Spec.required |> Spec.serverKey "bankAccountId")
        |> Spec.build


payFields : PayFields
payFields =
    Form.fields payForm


type alias CreditFields =
    { date : Form.Field (Maybe Date.Date)
    , reason : Form.Field String
    }


type alias CreditValues =
    { date : Date.Date
    , reason : String
    }


creditForm : Form.Form () CreditFields CreditValues
creditForm =
    Spec.define "credit" CreditFields CreditValues
        |> Spec.with (Spec.date "Credit note date" |> Spec.required |> Spec.serverKey "date")
        |> Spec.with (Spec.text "Reason" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.build


creditFields : CreditFields
creditFields =
    Form.fields creditForm
