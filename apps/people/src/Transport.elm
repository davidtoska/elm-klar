module Transport exposing (answerOf, send)

{-| The one module that talks HTTP, except for the upload in `Api`. It sends the requests that
`Klar.Api` makes; that module knows how every answer is read, and keeps the `Idempotency-Key`s.
-}

import Http
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)


{-| A request in the language of the screen, so the server's words come in it before any choice has
reached the server: on the sign-in page, and for somebody who never stored one.
-}
send : Locale -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
send locale request toMsg =
    Http.request
        { method = request.method
        , headers = Http.header "Accept-Language" (Locale.toCode locale) :: List.map (\( name, value ) -> Http.header name value) request.headers
        , url = request.url
        , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
        , timeout = Just 30000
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
