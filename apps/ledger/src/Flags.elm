module Flags exposing (Flags, decode, unchosen)

{-| What `boot.js` hands to `Main.init`: a seed for the idempotency keys, the stored language
and the stored preferences. Anything missing or malformed falls back to the defaults. `browser` is what
somebody who has chosen nothing gets (`unchosen`), whoever used the page before.
-}

import Json.Decode as Decode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)


type alias Flags =
    { seed : String, settings : Settings, browser : Settings }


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
    , browser = fallback
    }


{-| The language, the mode and the density of the browser in place of those of the person before, for the
server's preferences to be laid over: the server words its messages in the browser's language for somebody
who has not chosen one.
-}
unchosen : Settings -> Settings -> Settings
unchosen browser settings =
    settings
        |> Settings.withLocale (Settings.locale browser)
        |> Settings.withMode (Settings.mode browser)
        |> Settings.withDensity (Settings.density browser)


decoder : Decode.Decoder { seed : String, language : String, preferences : Maybe String }
decoder =
    Decode.map3 (\seed language preferences -> { seed = seed, language = language, preferences = preferences })
        (Decode.oneOf [ Decode.field "seed" Decode.string, Decode.succeed "seed" ])
        (Decode.oneOf [ Decode.field "language" Decode.string, Decode.succeed "en" ])
        (Decode.oneOf [ Decode.field "preferences" (Decode.nullable Decode.string), Decode.succeed Nothing ])
