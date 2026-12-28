module FormFrame exposing (view)

import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Settings as Settings


view : Settings.Settings -> Model -> Html Msg
view settings model =
    FormLayout.view [ FormLayout.onSubmit Save ]
        [ FormLayout.section [] [ FormLayout.unsavedFlag [ FormLayout.settings settings ] (Form.isDirty model.form) ]
        , Form.summary FormMsg [] model.form
        , FormLayout.actions [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form) ]
        ]
