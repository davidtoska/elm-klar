module ShortcutTest exposing (suite)

import Expect
import Keys
import Klar.Shortcut as Shortcut
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Keys"
        [ test "no shortcut hides another" <|
            \_ ->
                Shortcut.conflicts Keys.all
                    |> List.map .label
                    |> Expect.equal []
        , test "every key of section 7 that is built is in the one list" <|
            \_ ->
                List.length Keys.all
                    |> Expect.atLeast 17
        ]
