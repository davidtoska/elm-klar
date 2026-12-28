module MenuOpenRevealTest exposing (suite)

{-| `Menu.open` brings an off-screen button into view before it focuses the menu
(`Klar.Menu.Core.openRevealing`; measured in `scripts/menu-offscreen-browser.test.mjs`).
The command cannot be inspected here; these tests hold that the state it opens is the
state the keyboard opens (`openWith FirstItem`), so revealing the button changes only
the command.
-}

import Expect
import Klar.Menu as Menu
import Klar.Menu.Core as Core
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "Menu.open on an off-screen button"
        [ test "opens the same state as the keyboard opens at the first item" <|
            \_ ->
                Tuple.first (Menu.open (Menu.init "order-actions"))
                    |> Expect.equal (Tuple.first (Core.openWith Core.FirstItem (Menu.init "order-actions")))
        , test "the menu is open" <|
            \_ ->
                Menu.open (Menu.init "order-actions")
                    |> Tuple.first
                    |> Menu.isOpen
                    |> Expect.equal True
        , test "opening a menu that was open and closed again gives the same state as the keyboard" <|
            \_ ->
                let
                    closedAgain =
                        Menu.init "order-actions" |> Menu.open |> Tuple.first |> Menu.close |> Tuple.first
                in
                Tuple.first (Menu.open closedAgain)
                    |> Expect.equal (Tuple.first (Core.openWith Core.FirstItem closedAgain))
        ]
