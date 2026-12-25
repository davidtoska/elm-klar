module Api.Json exposing (answer, day, moment, momentOr)

{-| The decoder helpers every `Api.<Area>` module shares. No transport here.
-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Klar.ServerList as ServerList
import Time


{-| A moment is Unix milliseconds (COMMON 1.11).
-}
moment : Decoder Time.Posix
moment =
    Decode.map Time.millisToPosix Decode.int


{-| A day is "2027-01-31".
-}
day : Decoder Date
day =
    Decode.string
        |> Decode.andThen
            (\text ->
                case Date.fromIso text of
                    Just date ->
                        Decode.succeed date

                    Nothing ->
                        Decode.fail ("not a day: " ++ text)
            )


{-| A moment that may be `null` (the server has none yet): the start of 1970 stands for it.
-}
momentOr : Decoder Time.Posix
momentOr =
    Decode.oneOf [ moment, Decode.succeed (Time.millisToPosix 0) ]


{-| A server list answers `{ items, total, page, pageSize }`.
-}
answer : Decoder row -> Decoder (ServerList.Answer row)
answer rowDecoder =
    Decode.map2 (\rows total -> { rows = rows, total = Just total })
        (Decode.field "items" (Decode.list rowDecoder))
        (Decode.field "total" Decode.int)
