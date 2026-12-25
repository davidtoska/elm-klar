module Page.MyStop.Refusal exposing (fieldId, settled)

{-| What a refused recording does on the stop page: where the focus goes, and how long a message
stays on its field.
-}

import Api exposing (Failure)
import Dict exposing (Dict)
import Ui.Refused as Refused


{-| Where a refusal is put right: the first field it names, or the message above the form.
-}
fieldId : Failure -> String
fieldId f =
    Refused.field [ ( "parcelsDone", "stop-parcels" ), ( "reason", "stop-reason" ), ( "note", "stop-note" ), ( "codCollectedMinor", "stop-cash" ), ( "lateReason", "stop-late" ), ( "deliveryCode", "stop-code" ) ] f
        |> Maybe.withDefault "stop-problem"


{-| A message on a field stays until its value is another: the focus alone is a message too.
-}
settled : Bool -> String -> Dict String String -> Dict String String
settled changed name fields =
    if changed then
        Dict.remove name fields

    else
        fields
