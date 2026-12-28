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


{-| A request in the language of the settings: for what is asked before the server knows the person (sign-in,
the session), and for the way out.
-}
send : Locale -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
send locale =
    sendWith [ Http.header "Accept-Language" (Locale.toCode locale) ]


{-| A request that leaves the language to the server: it answers a signed-in person in the language they have
stored, whatever the browser says, and in the browser's when they have stored none. The page does the same
(`Preferences.withSession`).
-}
sendPlain : KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendPlain =
    sendWith []


sendWith : List Http.Header -> KlarApi.Request answer -> (answer -> msg) -> Cmd msg
sendWith more request toMsg =
    Http.request
        { method = request.method
        , headers = more ++ List.map (\( name, value ) -> Http.header name value) request.headers
        , url = request.url
        , body = request.body |> Maybe.map Http.jsonBody |> Maybe.withDefault Http.emptyBody
        , expect = Http.expectStringResponse (either >> toMsg) (answerOf >> request.read >> Ok)
        , timeout = Just 30000
        , tracker = Nothing
        }


{-| One file as the part `file` of a multipart body, tracked for progress and cancel. The key is one of
`Klar.Api.newKey`, kept with the file: a retry gives the same key, so the server stores the file once.
-}
upload : { url : String, file : File, key : String, tracker : String } -> Decoder a -> (Result Remote.Problem a -> msg) -> Cmd msg
upload config decoder toMsg =
    Http.request
        { method = "POST"
        , headers = [ Http.header "Idempotency-Key" config.key ]
        , url = config.url
        , body = Http.multipartBody [ Http.filePart "file" config.file ]
        , expect = Http.expectStringResponse toMsg (answerOf >> KlarApi.read decoder)
        , timeout = Just 120000
        , tracker = Just config.tracker
        }


either : Result a a -> a
either result =
    case result of
        Ok a ->
            a

        Err a ->
            a


{-| What `Klar.Api` reads: the status and the body, or that no answer came.
-}
answerOf : Http.Response String -> KlarApi.Answer
answerOf response =
    case response of
        Http.GoodStatus_ metadata body ->
            KlarApi.Answered metadata.statusCode body

        Http.BadStatus_ metadata body ->
            KlarApi.Answered metadata.statusCode body

        Http.Timeout_ ->
            KlarApi.TimedOut

        Http.NetworkError_ ->
            KlarApi.NoAnswer

        Http.BadUrl_ _ ->
            KlarApi.NoAnswer
