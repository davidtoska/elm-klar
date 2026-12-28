module Transport exposing (answerOf, send, sendPlain)

{-| The one module that talks HTTP, except for the upload in `Api`. It sends the requests that
`Klar.Api` makes; that module knows how every answer is read, and keeps the `Idempotency-Key`s.
-}

import Http
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)


{-| A request in the language of the settings, so the server's words come in the language the screen
shows, also for somebody who never stored a choice.
-}
send : Locale -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
send locale =
    sendWith [ Http.header "Accept-Language" (Locale.toCode locale) ]


{-| The same without the header, for the many loads that have no language at hand: the server then
answers in the language the person has stored, else in the browser's.
-}
sendPlain : KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendPlain =
    sendWith []


sendWith : List Http.Header -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendWith language request toMsg =
    Http.request
        { method = request.method
        , headers = language ++ List.map (\( name, value ) -> Http.header name value) request.headers
        , url = request.url
        , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
        , timeout = Just 20000
        , tracker = Nothing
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
