module DeclaredFormSummary exposing (viewForm)

import Klar.Form as Form
import Klar.Form.Layout as FormLayout


viewForm bound =
    FormLayout.view []
        [ Form.summary bound
        ]
