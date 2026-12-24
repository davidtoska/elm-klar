module Api.Away exposing (Stretch, end, mine, of_, set)

{-| Days out of office (N15b): `GET`, `POST` and `DELETE api/out-of-office[/<id>]`. The server puts
them in the calendar as an all-day event and answers the invitations they cover.
-}

import Api exposing (Failure)
import Api.Write exposing (Request)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Url.Builder as Builder


type alias Stretch =
    { id : String, from : Date, to : Date, note : String }


{-| My own days away, from today on.
-}
mine : (Result Failure (List Stretch) -> msg) -> Cmd msg
mine =
    Api.call { method = "GET", path = "api/out-of-office", key = Nothing, body = Nothing }
        (Decode.field "items" (Decode.list stretchDecoder))


{-| A colleague's days away; the note stays theirs.
-}
of_ : String -> (Result Failure (List Stretch) -> msg) -> Cmd msg
of_ email =
    Api.call { method = "GET", path = Builder.relative [ "api", "out-of-office" ] [ Builder.string "person" email ], key = Nothing, body = Nothing }
        (Decode.field "items" (Decode.list stretchDecoder))


{-| A new stretch as a request; the answer is the number of invitations declined.
-}
set : { from : Date, to : Date, note : String } -> Request Int
set days =
    { method = "POST"
    , path = "api/out-of-office"
    , body =
        Encode.object
            [ ( "from", Encode.string (Date.toIso days.from) )
            , ( "to", Encode.string (Date.toIso days.to) )
            , ( "note", Encode.string days.note )
            ]
    , decoder = Decode.field "declined" Decode.int
    }


end : String -> Request ()
end id =
    { method = "DELETE", path = Builder.relative [ "api", "out-of-office", id ] [], body = Encode.object [], decoder = Decode.succeed () }


stretchDecoder : Decoder Stretch
stretchDecoder =
    Decode.map4 Stretch
        (Decode.field "id" Decode.string)
        (Decode.field "from" dateDecoder)
        (Decode.field "to" dateDecoder)
        (Decode.oneOf [ Decode.field "note" Decode.string, Decode.succeed "" ])


dateDecoder : Decoder Date
dateDecoder =
    Decode.string
        |> Decode.andThen
            (\text ->
                case Date.fromIso text of
                    Just date ->
                        Decode.succeed date

                    Nothing ->
                        Decode.fail ("not a date: " ++ text)
            )
