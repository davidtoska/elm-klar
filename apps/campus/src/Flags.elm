module Flags exposing (Flags, decode)

{-| What `boot.js` hands to `Main.init`: a seed for the Idempotency-Keys, the browser's
language and the stored preferences (the text of `campus.preferences`, or null). Anything
missing or malformed falls back to the defaults. The theme of Campus is sand. `browser` is
how the page is for somebody who has chosen nothing, and `settings` has what was last chosen
at this machine, for the sign-in page.
-}

import Json.Decode as Decode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme


type alias Flags =
    { seed : String, browser : Settings, settings : Settings }


decode : Decode.Value -> Flags
decode raw =
    let
        flags =
            Decode.decodeValue decoder raw
                |> Result.withDefault { seed = "seed", language = "en", preferences = Nothing }

        browser =
            Settings.default
                |> Settings.withTheme Theme.sand
                |> Settings.withLocale (languageOf flags.language)
    in
    { seed = flags.seed
    , browser = browser
    , settings =
        flags.preferences
            |> Maybe.andThen (\text -> Decode.decodeString (Settings.preferencesDecoder browser) text |> Result.toMaybe)
            |> Maybe.withDefault browser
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
