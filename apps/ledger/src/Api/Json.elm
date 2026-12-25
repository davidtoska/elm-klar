module Api.Json exposing (andMap, answer, itemsDecoder, listDecoder, moneyIn, nokMoney, optional, posixDecoder, req)

{-| The decoder helpers every `Api.<Area>` module shares. No transport here.
-}

import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date
import Klar.Money as Money exposing (Money)
import Klar.ServerList as ServerList
import Time


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    Decode.map2 (|>)


req : String -> Decoder a -> Decoder (a -> b) -> Decoder b
req name decoder =
    andMap (Decode.field name decoder)


{-| A field the server leaves out when it has nothing to say.
-}
optional : String -> Decoder a -> a -> Decoder (a -> b) -> Decoder b
optional name decoder default =
    andMap (Decode.oneOf [ Decode.field name decoder, Decode.succeed default ])


nokMoney : String -> Decoder Money
nokMoney name =
    Decode.field name (Money.minorDecoder Money.nok)


{-| An amount in the currency named by another field of the same object.
-}
moneyIn : String -> String -> Decoder Money
moneyIn currencyField name =
    Decode.field currencyField Decode.string
        |> Decode.andThen
            (\code ->
                Decode.field name (Money.minorDecoder (Money.currency code |> Maybe.withDefault Money.nok))
            )


posixDecoder : Decoder Time.Posix
posixDecoder =
    Decode.string
        |> Decode.andThen
            (\text ->
                case Date.posixFromIso text of
                    Just posix ->
                        Decode.succeed posix

                    Nothing ->
                        Decode.fail ("Not a timestamp: " ++ text)
            )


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


{-| `{ items, total }` as a plain list and the total, for a short list outside a table.
-}
itemsDecoder : Decoder row -> Decoder ( List row, Int )
itemsDecoder rowDecoder =
    Decode.map2 Tuple.pair
        (Decode.field "items" (Decode.list rowDecoder))
        (Decode.field "total" Decode.int)
