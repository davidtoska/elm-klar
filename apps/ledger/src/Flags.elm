module Flags exposing (Flags, decode)

{-| What `boot.js` hands to `Main.init`: a seed for the idempotency keys, the stored language
and the stored preferences. Anything missing or malformed falls back to the defaults.
-}

import Json.Decode as Decode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)


type alias Flags =
    { seed : String, settings : Settings }


decode : Decode.Value -> Flags
decode raw =
    let
        flags =
            Decode.decodeValue decoder raw
                |> Result.withDefault { seed = "seed", language = "en", preferences = Nothing }

        fallback =
            Settings.default
                |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.en)
    in
    { seed = flags.seed
    , settings =
        flags.preferences
            |> Maybe.andThen (Decode.decodeString (Settings.preferencesDecoder fallback) >> Result.toMaybe)
            |> Maybe.withDefault fallback
    }


decoder : Decode.Decoder { seed : String, language : String, preferences : Maybe String }
decoder =
    Decode.map3 (\seed language preferences -> { seed = seed, language = language, preferences = preferences })
        (Decode.oneOf [ Decode.field "seed" Decode.string, Decode.succeed "seed" ])
        (Decode.oneOf [ Decode.field "language" Decode.string, Decode.succeed "en" ])
        (Decode.oneOf [ Decode.field "preferences" (Decode.nullable Decode.string), Decode.succeed Nothing ])
