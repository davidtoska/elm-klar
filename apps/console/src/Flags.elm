module Flags exposing (Flags, decode)

{-| What `boot.js` hands to `Main.init`: a seed for the idempotency keys, the language of the browser
and the stored preferences. Anything missing or malformed falls back to the defaults; a person who has not
chosen a mode gets the one of the device, on the pages before the sign-in too. `browser` is the settings of
somebody who has chosen nothing.
-}

import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type alias Flags =
    { seed : String, settings : Settings, browser : Settings }


decode : Decode.Value -> Flags
decode raw =
    let
        flags =
            Decode.decodeValue decoder raw
                |> Result.withDefault { seed = "seed", language = "en", preferences = Encode.object [] }

        fallback =
            Settings.default
                |> Settings.withMode Theme.System
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.en)
    in
    { seed = flags.seed
    , settings =
        Decode.decodeValue (Settings.preferencesDecoder fallback) flags.preferences
            |> Result.withDefault fallback
    , browser = fallback
    }


decoder : Decode.Decoder { seed : String, language : String, preferences : Decode.Value }
decoder =
    Decode.map3 (\seed language preferences -> { seed = seed, language = language, preferences = preferences })
        (Decode.oneOf [ Decode.field "seed" Decode.string, Decode.succeed "seed" ])
        (Decode.oneOf [ Decode.field "language" Decode.string, Decode.succeed "en" ])
        (Decode.oneOf [ Decode.field "preferences" Decode.value, Decode.succeed (Encode.object []) ])
