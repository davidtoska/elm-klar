module Api exposing (currencies, explain, fieldMessage, upload, vatRates)

{-| What the areas share at the HTTP boundary besides `Klar.Api` and `Transport`: the file upload, and
how a problem is told outside a form. The types and decoders of each area live in `Api.Accounts`,
`Api.Journal`, `Api.Customers`, `Api.Invoices`, `Api.Session`, `Api.Reports` and `Api.Json`.
-}

import Dict
import Http
import Json.Decode exposing (Decoder)
import Klar.Api as KlarApi
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Transport


currencies : List String
currencies =
    [ "NOK", "EUR", "USD", "SEK", "GBP", "DKK" ]


vatRates : List Int
vatRates =
    [ 0, 1200, 1500, 2500 ]


fieldMessage : String -> Remote.Problem -> Maybe String
fieldMessage name problem =
    Dict.get name (KlarApi.fields problem)


{-| The sentence for a problem that is shown on its own, outside a form: the server's message, or
what happened when there was none. The code never reaches the screen.
-}
explain : Locale -> Remote.Problem -> String
explain locale problem =
    Remote.detail locale problem |> Maybe.withDefault (Remote.title locale problem)


{-| One file upload: `multipart/form-data`, the Idempotency-Key of the file (a retry sends the same
one, so the same file is stored once), the language of the settings and a tracker for progress
and for cancelling (`Http.track`, `Http.cancel`).
-}
upload :
    Locale
    ->
        { path : String
        , key : String
        , parts : List Http.Part
        , tracker : String
        , decoder : Decoder a
        , toMsg : Result Remote.Problem a -> msg
        }
    -> Cmd msg
upload locale config =
    Http.request
        { method = "POST"
        , headers = [ Http.header "Accept-Language" (Locale.toCode locale), Http.header "Idempotency-Key" config.key ]
        , url = config.path
        , body = Http.multipartBody config.parts
        , expect = Http.expectStringResponse config.toMsg (Transport.answerOf >> KlarApi.read config.decoder)
        , timeout = Just 60000
        , tracker = Just config.tracker
        }
