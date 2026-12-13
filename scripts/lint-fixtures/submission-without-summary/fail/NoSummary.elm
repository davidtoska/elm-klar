module NoSummary exposing (view)

import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission


view model =
    Submission.view [ FormLayout.onRetry Retry ] model.submission
