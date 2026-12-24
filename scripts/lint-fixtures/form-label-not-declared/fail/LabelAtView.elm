module LabelAtView exposing (view)

import Klar.Form as Form
import Klar.Select as Select
import Klar.TextInput as TextInput


view bound f options =
    [ Form.textInput bound f.name [ TextInput.label "Navn" ]
    , Form.select bound
        f.customer
        options
        [ Select.label "Kunde"
        , Select.clearable
        ]
    , Form.summary bound
    ]
