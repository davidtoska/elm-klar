module Transport exposing (answerOf, send, upload)

{-| The one module that talks HTTP. It sends the requests that `Klar.Api` makes; that module knows how
every answer is read, and keeps the `Idempotency-Key`s.
-}

import Http
import Json.Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote


{-| A request in the language of the settings, so the server's words come in the language the screen
shows, also for somebody who never stored a choice.
-}
send : Locale -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
send locale request toMsg =
    Http.request
        { method = request.method
        , headers = language locale :: List.map (\( name, value ) -> Http.header name value) request.headers
        , url = request.url
        , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
        , timeout = Just 15000
        , tracker = Nothing
        }


language : Locale -> Http.Header
language locale =
    Http.header "Accept-Language" (Locale.toCode locale)


{-| A multipart form with one file, tracked for progress and cancel. The key is one of `Klar.Api.newKey`,
kept with the file, so that a retry sends the same. A file gets two minutes, not the fifteen seconds of
the other requests.
-}
upload : Locale -> { url : String, key : String, tracker : String, parts : List Http.Part } -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
upload locale { url, key, tracker, parts } decoder toMsg =
    Http.request
        { method = "POST"
        , headers = [ language locale, Http.header "Idempotency-Key" key ]
        , url = url
        , body = Http.multipartBody parts
        , expect = Http.expectStringResponse toMsg (answerOf >> KlarApi.read decoder)
        , timeout = Just 120000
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
