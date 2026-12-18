module ManualSummaryOnDeclaredForm exposing (viewForm)

import Klar.Form as Form
import Klar.Form.Layout as FormLayout


viewForm model =
    FormLayout.view []
        [ FormLayout.errorSummary [] (Form.problems model.form)
        ]
