module Transport exposing (send, sendIn, upload)

{-| The one module that talks HTTP. It sends the requests that `Klar.Api` and `Api` make, under `/api/v1/`;
`Klar.Api` knows how every answer is read.
-}

import File exposing (File)
import Http
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)


{-| A request of a signed-in person: the server answers in the language they saved.
-}
send : KlarApi.Request answer -> (answer -> msg) -> Cmd msg
send =
    sendWith []


{-| A request before the server knows the person, in the language of the screen.
-}
sendIn : Locale -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendIn locale =
    sendWith [ Http.header "Accept-Language" (Locale.toCode locale) ]


sendWith : List Http.Header -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendWith language request toMsg =
    http
        { method = request.method
        , headers = language ++ List.map (\( name, value ) -> Http.header name value) request.headers
        , path = request.url
        , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        }
        (request.read >> toMsg)


{-| A file with the revision of the record it belongs to. The id is also the Idempotency-Key.
-}
upload : { path : String, id : String, revision : Int, file : File } -> (KlarApi.Answer -> msg) -> Cmd msg
upload what =
    http
        { method = "POST"
        , headers = [ Http.header "Idempotency-Key" what.id ]
        , path = what.path
        , body = Http.multipartBody [ Http.stringPart "uploadID" what.id, Http.stringPart "revision" (String.fromInt what.revision), Http.filePart "file" what.file ]
        }


http : { method : String, headers : List Http.Header, path : String, body : Http.Body } -> (KlarApi.Answer -> msg) -> Cmd msg
http request toMsg =
    Http.request
        { method = request.method
        , headers = request.headers
        , url = "/api/v1/" ++ request.path
        , body = request.body
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> Ok)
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
