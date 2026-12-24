module PreferencesTest exposing (suite)

import Expect
import Preferences
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "one save of the preferences at a time"
        [ test "the first choice is sent, the next two wait, and one save follows the answer" <|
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
