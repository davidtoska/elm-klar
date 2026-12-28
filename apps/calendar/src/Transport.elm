module Transport exposing (send, sendOld, sendTask)

{-| The one module that talks HTTP. It sends the requests that `Klar.Api` makes, and those of the
Google-shaped routes, which `Api` makes in the same form.

An address that starts with `/` is resolved beside the application, so the same client works at the
root and under the showcase's `/calendar-app/` mount. Absolute Google addresses keep their origin.

No request says its language: the cookie that `boot.js` keeps tells the server which one the page is in.

-}

import Http
import Klar.Api as KlarApi
import Task exposing (Task)


send : KlarApi.Request answer -> (answer -> msg) -> Cmd msg
send =
    sendFor 20000


{-| The Google-shaped routes answer with a whole period or calendar, so they get more time.
-}
sendOld : KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendOld =
    sendFor 30000


sendFor : Float -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendFor timeout request toMsg =
    Http.request
        { method = request.method
        , headers = headersOf request
        , url = localUrl request.url
        , body = bodyOf request
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
        , timeout = Just timeout
        , tracker = Nothing
        }


{-| An import: one event after another, or a whole calendar at once.
-}
sendTask : KlarApi.Request (Result problem a) -> Task problem a
sendTask request =
    Http.task
        { method = request.method
        , headers = headersOf request
        , url = localUrl request.url
        , body = bodyOf request
        , resolver = Http.stringResolver (answerOf >> request.read)
        , timeout = Just 60000
        }


headersOf : KlarApi.Request answer -> List Http.Header
headersOf request =
    List.map (\( name, value ) -> Http.header name value) request.headers


bodyOf : KlarApi.Request answer -> Http.Body
bodyOf request =
    request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody


localUrl : String -> String
localUrl url =
    if String.startsWith "/" url then
        String.dropLeft 1 url

    else
        url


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
