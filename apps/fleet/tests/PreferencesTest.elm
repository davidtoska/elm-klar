module PreferencesTest exposing (suite)

import Api exposing (User)
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Theme as Theme
import Preferences
import Test exposing (Test, describe, test)


{-| The answer of the session with these preferences.
-}
session : String -> Result D.Error User
session preferences =
    D.decodeString Api.userDecoder
        ("""{"id":1,"email":"a@b.no","name":"A","role":"dispatcher","depotIds":[],"permissions":[],"ui":"","zone":{"offset":60,"eras":[]},"now":0,"demo":true,"driverId":null,"preferences":""" ++ preferences ++ "}")


{-| The settings of somebody with these preferences, after a person who chose Norwegian and dark.
-}
settled : String -> Result D.Error ( String, Theme.Mode )
settled preferences =
    let
        browser =
            Preferences.fromBrowser (E.object [ ( "language", E.string "en-GB" ) ])

        before =
            browser |> Settings.withLocale Locale.nb |> Settings.withMode Theme.Dark
    in
    session preferences
        |> Result.map (\user -> Preferences.withSession browser user before)
        |> Result.map (\settings -> ( Locale.toCode (Settings.locale settings), Settings.mode settings ))


suite : Test
suite =
    describe "preferences"
        [ test "what a person never chose is the browser's, not the person's before" <|
            \_ ->
                List.map settled [ "null", "{}", """{"mode":"dark"}""", """{"locale":"nb"}""" ]
                    |> Expect.equal [ Ok ( "en", Theme.Light ), Ok ( "en", Theme.Light ), Ok ( "en", Theme.Dark ), Ok ( "nb", Theme.Light ) ]
        , test "the browser's Norwegian is any of nb, no and nn" <|
            \_ ->
                [ "nb-NO", "no", "nn", "NB", "sv", "en-US" ]
                    |> List.map (\language -> Preferences.fromBrowser (E.object [ ( "language", E.string language ) ]) |> Settings.locale |> Locale.toCode)
                    |> Expect.equal [ "nb", "nb", "nb", "nb", "en", "en" ]
        , test "the first choice is sent, the next two wait, and one save follows the answer" <|
            \_ ->
                let
                    ( first, sent ) =
                        Preferences.ask Preferences.idle

                    ( second, sentSecond ) =
                        Preferences.ask first

                    ( third, sentThird ) =
                        Preferences.ask second

                    ( after, again ) =
                        Preferences.answered third

                    ( done, more ) =
                        Preferences.answered after
                in
                Expect.equal ( [ sent, sentSecond, sentThird, again, more ], done )
                    ( [ True, False, False, True, False ], Preferences.idle )
        ]
