module FormFrame exposing (view)

import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Settings as Settings



-- expect: Form.Layout.unsavedFlag has no Form.Layout.settings
-- expect: Form.Submission.view has no Form.Layout.settings


view : Settings.Settings -> Model -> Html Msg
view settings model =
    FormLayout.view [ FormLayout.settings settings, FormLayout.onSubmit Save ]
        [ FormLayout.unsavedFlag [] (Form.isDirty model.form)
        , Form.summary FormMsg [] model.form
        , FormLayout.actions [ Submission.view [ FormLayout.onRetry Save ] (Form.submission model.form) ]
        ]
