module SettingsPreferencesTest exposing (suite)

{-| Keeping the person's choices: `Settings.encodePreferences` and
`Settings.preferencesDecoder`. The decoder must never fail, so a broken or old
preference never stops an application from starting.
-}

import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Density(..), Mode(..))
import Test exposing (Test, describe, test)
import Time


suite : Test
suite =
    describe "Settings preferences"
        [ encoding
        , roundTrip
        , missingFields
        , unknownValues
        , oldJson
        , keepsTheRest
        ]


{-| The application's own starting point: a theme of its own and the language of the browser.
-}
base : Settings
base =
    Settings.default
        |> Settings.withTheme Theme.ocean
        |> Settings.withLocale Locale.nb
        |> Settings.withMode System


decode : String -> Result Decode.Error Settings
decode text =
    Decode.decodeString (Settings.preferencesDecoder base) text


{-| What the three choices are after decoding, as comparable values.
-}
choices : Settings -> { locale : String, mode : Mode, density : Density }
choices settings =
    { locale = Locale.toCode (Settings.locale settings)
    , mode = Settings.mode settings
    , density = Settings.density settings
    }


expectChoices : { locale : String, mode : Mode, density : Density } -> Result Decode.Error Settings -> Expect.Expectation
expectChoices expected result =
    Expect.equal (Ok expected) (result |> Result.map choices |> Result.mapError Decode.errorToString)


baseChoices : { locale : String, mode : Mode, density : Density }
baseChoices =
    { locale = "nb", mode = System, density = Normal }


encoding : Test
encoding =
    describe "encodePreferences"
        [ test "writes the language, the mode and the density as short tokens" <|
            \_ ->
                Settings.default
                    |> Settings.withLocale Locale.nb
                    |> Settings.withMode Dark
                    |> Settings.withDensity Compact
                    |> Settings.encodePreferences
                    |> Encode.encode 0
                    |> Expect.equal "{\"locale\":\"nb\",\"mode\":\"dark\",\"density\":\"compact\"}"
        , test "always writes the language, English when none was given" <|
            \_ ->
                Settings.default
                    |> Settings.encodePreferences
                    |> Encode.encode 0
                    |> Expect.equal "{\"locale\":\"en\",\"mode\":\"light\",\"density\":\"normal\"}"
        , test "does not write the zone, the time now, the keyboard or the theme" <|
            \_ ->
                Settings.default
                    |> Settings.withZone (Time.customZone 60 [])
                    |> Settings.withNow (Time.millisToPosix 1710252300000)
                    |> Settings.withPlatform Settings.mac
                    |> Settings.withTheme Theme.plum
                    |> Settings.encodePreferences
                    |> Encode.encode 0
                    |> Expect.equal "{\"locale\":\"en\",\"mode\":\"light\",\"density\":\"normal\"}"
        ]


roundTrip : Test
roundTrip =
    describe "round trip"
        (List.concatMap
            (\locale ->
                List.concatMap
                    (\mode ->
                        List.map
                            (\density ->
                                test (Locale.toCode locale ++ " " ++ Theme.modeKey mode ++ " " ++ densityName density) <|
                                    \_ ->
                                        Settings.default
                                            |> Settings.withLocale locale
                                            |> Settings.withMode mode
                                            |> Settings.withDensity density
                                            |> Settings.encodePreferences
                                            |> Decode.decodeValue (Settings.preferencesDecoder Settings.default)
                                            |> expectChoices { locale = Locale.toCode locale, mode = mode, density = density }
                            )
                            [ Compact, Normal, Comfortable ]
                    )
                    Theme.modes
            )
            Locale.all
        )


densityName : Density -> String
densityName density =
    case density of
        Compact ->
            "compact"

        Normal ->
            "normal"

        Comfortable ->
            "comfortable"


missingFields : Test
missingFields =
    describe "missing fields keep the settings given"
        [ test "an empty object" <|
            \_ -> decode "{}" |> expectChoices baseChoices
        , test "only the density" <|
            \_ -> decode "{\"density\":\"comfortable\"}" |> expectChoices { baseChoices | density = Comfortable }
        , test "null (nothing kept yet)" <|
            \_ -> decode "null" |> expectChoices baseChoices
        , test "a value that is not an object" <|
            \_ ->
                Expect.equal
                    [ Ok baseChoices, Ok baseChoices, Ok baseChoices ]
                    (List.map (decode >> Result.map choices >> Result.mapError Decode.errorToString) [ "42", "\"dark\"", "[1,2]" ])
        , test "a saved language wins over the browser's at the next start" <|
            \_ ->
                Settings.default
                    |> Settings.withLocale Locale.en
                    |> Settings.withMode Dark
                    |> Settings.encodePreferences
                    |> Decode.decodeValue (Settings.preferencesDecoder base)
                    |> expectChoices { locale = "en", mode = Dark, density = Normal }
        ]


unknownValues : Test
unknownValues =
    describe "unknown or wrong values keep the settings given, field by field"
        [ test "unknown tokens" <|
            \_ ->
                decode "{\"locale\":\"sv\",\"mode\":\"sepia\",\"density\":\"cozy\"}"
                    |> expectChoices baseChoices
        , test "wrong types" <|
            \_ ->
                decode "{\"locale\":1,\"mode\":true,\"density\":null}"
                    |> expectChoices baseChoices
        , test "one bad field does not spoil the others" <|
            \_ ->
                decode "{\"locale\":\"en\",\"mode\":\"sepia\",\"density\":\"compact\"}"
                    |> expectChoices { locale = "en", mode = System, density = Compact }
        , test "fields it does not know are ignored" <|
            \_ ->
                decode "{\"v\":7,\"mode\":\"dark\",\"sidebar\":\"open\"}"
                    |> expectChoices { baseChoices | mode = Dark }
        , test "the mode and the density are read exactly as written" <|
            \_ ->
                decode "{\"mode\":\"Dark\",\"density\":\"COMPACT\"}"
                    |> expectChoices baseChoices
        ]


oldJson : Test
oldJson =
    describe "JSON written before this decoder existed"
        [ test "a hand-written object in the same shape (as the fleet application keeps)" <|
            \_ ->
                decode "{\"locale\":\"en\",\"mode\":\"light\",\"density\":\"comfortable\"}"
                    |> expectChoices { locale = "en", mode = Light, density = Comfortable }
        , test "a browser language code kept as it came" <|
            \_ ->
                Expect.equal
                    [ Ok "en", Ok "nb", Ok "nb" ]
                    (List.map
                        (\code -> decode ("{\"locale\":\"" ++ code ++ "\"}") |> Result.map (Settings.locale >> Locale.toCode) |> Result.mapError Decode.errorToString)
                        [ "en-US", "nb-NO", "no" ]
                    )
        , test "a field named differently is ignored, not misread" <|
            \_ ->
                decode "{\"language\":\"en\",\"theme\":\"dark\"}"
                    |> expectChoices baseChoices
        ]


keepsTheRest : Test
keepsTheRest =
    test "the theme, keyboard and zone of the settings given are kept" <|
        \_ ->
            let
                given =
                    base
                        |> Settings.withPlatform Settings.mac
                        |> Settings.withZone (Time.customZone 60 [])
            in
            case Decode.decodeString (Settings.preferencesDecoder given) "{\"mode\":\"dark\"}" of
                Ok settings ->
                    Expect.equal
                        { theme = Theme.key Theme.ocean, platform = Settings.mac, time = "15:05" }
                        { theme = Theme.key (Settings.theme settings)
                        , platform = Settings.platform settings
                        , time = Settings.time settings (Time.millisToPosix 1710252300000)
                        }

                Err error ->
                    Expect.fail (Decode.errorToString error)
