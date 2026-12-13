module WithSummary exposing (view)

import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission


view model bound =
    [ Form.summary bound
    , Submission.view [ FormLayout.onRetry Retry ] model.submission
    ]
