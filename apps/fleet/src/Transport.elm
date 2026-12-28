module Transport exposing (answerOf, send, sendPlain, upload)

{-| The one module that talks HTTP. It sends the requests that `Klar.Api` makes; that module knows how
every answer is read, and keeps the `Idempotency-Key`s.
-}

import File exposing (File)
import Http
import Json.Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote


{-| A request in the language of the settings, so the server's words come in the language the screen
shows, also for somebody who never stored a choice.
-}
send : Locale -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
send locale =
    sendWith [ language locale ]


{-| The same without the header, for the many loads that have no language at hand: the server then
answers in the language the person has stored, else in the browser's.
-}
sendPlain : KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendPlain =
    sendWith []


language : Locale -> Http.Header
language locale =
    Http.header "Accept-Language" (Locale.toCode locale)


sendWith : List Http.Header -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendWith extra request toMsg =
    Http.request
        { method = request.method
        , headers = extra ++ List.map (\( name, value ) -> Http.header name value) request.headers
        , url = request.url
        , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
        , timeout = Just 30000
        , tracker = Nothing
        }


{-| One file as multipart `file`, tracked for progress and cancel. The key is one of `Klar.Api.newKey`,
kept with the file, so that a retry sends the same.
-}
upload : Locale -> { url : String, key : String, tracker : String, file : File } -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
upload locale { url, key, tracker, file } decoder toMsg =
    Http.request
        { method = "POST"
        , headers = [ language locale, Http.header "Idempotency-Key" key ]
        , url = url
        , body = Http.multipartBody [ Http.filePart "file" file ]
        , expect = Http.expectStringResponse toMsg (answerOf >> KlarApi.read decoder)
        , timeout = Just 60000
        , tracker = Just tracker
        }


either : Result a a -> a
either result =
    case result of
        Ok a ->
            a

        Err a ->
            a


answerOf : Http.Response String -> KlarApi.Answer
answerOf response =
    case response of
        Http.GoodStatus_ meta text ->
            KlarApi.Answered meta.statusCode text

        Http.BadStatus_ meta text ->
            KlarApi.Answered meta.statusCode text

        Http.Timeout_ ->
            KlarApi.TimedOut

        Http.NetworkError_ ->
            KlarApi.NoAnswer

        Http.BadUrl_ _ ->
            KlarApi.Answered 0 ""
