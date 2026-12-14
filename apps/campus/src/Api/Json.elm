module Api.Json exposing (answer, listDecoder, maybeInt, maybeString, req)

{-| The decoder helpers every `Api.<Area>` module shares. No transport here.
-}

import Json.Decode as Decode exposing (Decoder)
import Klar.ServerList as ServerList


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


{-| A server list answers `{ items, total, page, pageSize }`.
-}
answer : Decoder row -> Decoder (ServerList.Answer row)
answer rowDecoder =
    Decode.map2 (\rows total -> { rows = rows, total = Just total })
        (Decode.field "items" (Decode.list rowDecoder))
        (Decode.field "total" Decode.int)


{-| The `items` of a list answer.
-}
listDecoder : Decoder row -> Decoder (List row)
listDecoder rowDecoder =
    Decode.field "items" (Decode.list rowDecoder)
