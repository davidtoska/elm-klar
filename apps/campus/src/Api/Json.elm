module Api.Json exposing (listDecoder, maybeInt, maybeString, req)

{-| The decoder helpers every `Api.<Area>` module shares. No transport here.
-}

import Json.Decode as Decode exposing (Decoder)


req : String -> Decoder a -> Decoder (a -> b) -> Decoder b
req name decoder =
    Decode.map2 (|>) (Decode.field name decoder)


{-| A field that may be missing or null, as a `Maybe`.
-}
maybeString : String -> Decoder (Maybe String)
maybeString name =
    Decode.oneOf [ Decode.field name (Decode.nullable Decode.string), Decode.succeed Nothing ]


maybeInt : String -> Decoder (Maybe Int)
maybeInt name =
    Decode.oneOf [ Decode.field name (Decode.nullable Decode.int), Decode.succeed Nothing ]


{-| The `items` of a list answer.
-}
listDecoder : Decoder row -> Decoder (List row)
listDecoder rowDecoder =
    Decode.field "items" (Decode.list rowDecoder)
