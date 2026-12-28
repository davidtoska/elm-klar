module SettingsTest exposing (suite)

{-| The language and the look of the person who signs in, on a Norwegian browser where somebody chose English and
dark before.
-}

import Api.Session as Session
import Clock
import Expect
import Flags
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Test exposing (Test, describe, test)


start : Flags.Flags
start =
    """{"seed":"s","language":"nb-NO","preferences":"{\\"locale\\":\\"en\\",\\"mode\\":\\"dark\\",\\"density\\":\\"compact\\"}"}"""
        |> Decode.decodeString Decode.value
        |> Result.withDefault Encode.null
        |> Flags.decode


look : Settings -> ( String, Theme.Mode, Theme.Density )
look settings =
    ( Locale.toCode (Settings.locale settings), Settings.mode settings, Settings.density settings )


{-| The settings of somebody with these stored preferences and this language in the school's records.
-}
signedIn : Encode.Value -> Maybe String -> ( String, Theme.Mode, Theme.Density )
signedIn preferences language =
    let
        session : Session.Session
        session =
            { user = { id = 1, email = "", name = "", role = "" }
            , role = ""
            , permissions = []
            , preferences = preferences
            , demo = False
            , nowMs = 0
            , zoneName = ""
            , eras = []
            , school = { name = "" }
            , staffId = Nothing
            , guardianId = Nothing
            , homeroomGroupId = Nothing
            , language = language
            }
    in
    look (Clock.startSettings start.browser session start.settings)


suite : Test
suite =
    describe "the settings of a session"
        [ test "the sign-in page is as it was chosen last" <|
            \_ -> look start.settings |> Expect.equal ( "en", Theme.Dark, Theme.Compact )
        , test "somebody who never chose gets the browser's" <|
            \_ -> signedIn Encode.null Nothing |> Expect.equal ( "nb", Theme.Light, Theme.Normal )
        , test "a guardian who never chose gets the language of the school's records" <|
            \_ -> signedIn Encode.null (Just "en") |> Expect.equal ( "en", Theme.Light, Theme.Normal )
        , test "what was chosen wins over both" <|
            \_ -> signedIn (Encode.object [ ( "locale", Encode.string "nb" ), ( "mode", Encode.string "dark" ) ]) (Just "en") |> Expect.equal ( "nb", Theme.Dark, Theme.Normal )
        ]
