module Api.Problem exposing (Change, body, changeDecoder)

{-| A problem reported on a route that is out, and what dispatch changed on it since the driver
last looked (`changes` of the run sheet, `unseen` of the route).
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E


{-| `kind` is `added`, `removed`, `moved` or `vehicle`; `name` is the recipient, or the new plate.
-}
type alias Change =
    { kind : String, orderNumber : String, name : String, seq : Int, before : Int }


changeDecoder : Decoder Change
changeDecoder =
    D.map5 Change
        (D.field "kind" D.string)
        (D.field "orderNumber" D.string)
        (D.field "name" D.string)
        (D.field "seq" D.int)
        (D.field "before" D.int)


body : String -> String -> E.Value
body kind note =
    E.object [ ( "kind", E.string kind ), ( "note", E.string (String.trim note) ) ]
