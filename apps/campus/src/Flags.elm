module Flags exposing (Flags, decode)

{-| What `boot.js` hands to `Main.init`: a seed for the Idempotency-Keys, the browser's
language and the stored preferences (the text of `campus.preferences`, or null). Anything
missing or malformed falls back to the defaults. The theme of Campus is sand.
-}

import Json.Decode as Decode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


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
                |> Settings.withTheme Theme.sand
                |> Settings.withLocale (languageOf flags.language)
    in
    { seed = flags.seed
    , settings =
        flags.preferences
            |> Maybe.andThen (\text -> Decode.decodeString (Settings.preferencesDecoder fallback) text |> Result.toMaybe)
            |> Maybe.withDefault fallback
    }


{-| `nb-NO`, `nn` and `no` are Norwegian; everything else is English.
-}
languageOf : String -> Locale.Locale
languageOf language =
    if List.member (String.left 2 (String.toLower language)) [ "nb", "nn", "no" ] then
        Locale.nb

    else
        Locale.en


decoder : Decode.Decoder { seed : String, language : String, preferences : Maybe String }
decoder =
    Decode.map3 (\seed language preferences -> { seed = seed, language = language, preferences = preferences })
        (Decode.oneOf [ Decode.field "seed" Decode.string, Decode.succeed "seed" ])
        (Decode.oneOf [ Decode.field "language" Decode.string, Decode.succeed "en" ])
        (Decode.oneOf [ Decode.field "preferences" (Decode.nullable Decode.string), Decode.succeed Nothing ])
