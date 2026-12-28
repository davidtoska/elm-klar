module Page.MyStop.Refusal exposing (fieldId)

{-| Where the focus goes when a recording on the stop page is refused.
-}

import Klar.Remote as Remote
import Ui.Refused as Refused


{-| Where a refusal is put right: the first field it names, or the message above the form.
-}
fieldId : Remote.Problem -> String
fieldId f =
    Refused.field [ ( "parcelsDone", "stop-parcels" ), ( "reason", "stop-reason" ), ( "note", "stop-note" ), ( "codCollectedMinor", "stop-cash" ), ( "lateReason", "stop-late" ), ( "deliveryCode", "stop-code" ) ] f
        |> Maybe.withDefault "stop-problem"
