module Api.Changes exposing (Change, decoder, list)

{-| The changes of an audit row: `{"changes":[{field, from, to}]}`, which the server sends as
the text of the row's `detail`. A side with nothing in it is `Nothing`.
-}

import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Change =
    { field : String, from : Maybe String, to : Maybe String }


{-| Reads the `detail` text; a row without changes has an empty list.
-}
decoder : Decoder (List Change)
decoder =
    D.string |> D.map (D.decodeString (D.field "changes" list) >> Result.withDefault [])


{-| The changes themselves, as a run of an automation has them.
-}
list : Decoder (List Change)
list =
    D.list (D.map3 Change (D.field "field" D.string) (side "from") (side "to"))


side : String -> Decoder (Maybe String)
side name =
    D.oneOf [ D.field name (D.nullable D.string), D.field name D.value |> D.map (E.encode 0 >> Just), D.succeed Nothing ]
        |> D.map
            (\value ->
                if value == Just "" then
                    Nothing

                else
                    value
            )
