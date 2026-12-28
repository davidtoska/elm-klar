module InternalKeysTest exposing (suite)

import Expect
import Klar.Internal.Keys as Keys
import Test exposing (Test, describe, test)


type alias Press =
    { key : String, code : String, ctrl : Bool, meta : Bool, alt : Bool, shift : Bool, mac : Bool }


press : String -> String -> Press
press key code =
    { key = key, code = code, ctrl = False, meta = False, alt = False, shift = False, mac = False }


shifted : Press -> Press
shifted p =
    { p | shift = True }


{-| `Keys.pressed` is the matcher of the components that take `Keys` of the
application (WorkQueue, Table, History): a symbol with Shift is found by its
key there too, as in `Klar.Shortcut`.
-}
suite : Test
suite =
    describe "Klar.Internal.Keys matching"
        [ test "Shift and the period key on a US keyboard is > and shift+." <|
            \_ -> Expect.equal [ ">", "shift+." ] (Keys.pressed (shifted (press ">" "Period")))
        , test "Shift and the period key on a Norwegian keyboard is : and shift+." <|
            \_ -> Expect.equal [ ":", "shift+." ] (Keys.pressed (shifted (press ":" "Period")))
        , test "the period key without Shift has no shifted name" <|
            \_ -> Expect.equal [ "." ] (Keys.pressed (press "." "Period"))
        , test "Shift and the 1 key" <|
            \_ -> Expect.equal (Just "shift+1") (Keys.shiftedSymbol False (shifted (press "!" "Digit1")))
        , test "Ctrl, Shift and the period key keeps the modifier" <|
            \_ -> Expect.equal (Just "mod+shift+.") (Keys.shiftedSymbol False (shifted { press_ | ctrl = True }))
        , test "a shifted letter is not a symbol" <|
            \_ -> Expect.equal Nothing (Keys.shiftedSymbol False (shifted (press "K" "KeyK")))
        , test "Option and Shift with a symbol on a Mac is text" <|
            \_ -> Expect.equal Nothing (Keys.shiftedSymbol False (shifted { press_ | key = "˘", alt = True, mac = True }))
        , test "a key without a known place" <|
            \_ -> Expect.equal Nothing (Keys.shiftedSymbol False (shifted (press ">" "IntlBackslash")))
        , test "the shifted name is written as the binding of shift (char '.')" <|
            \_ -> Expect.equal [ "shift+." ] (Keys.steps "shift+.")
        ]


press_ : Press
press_ =
    press ">" "Period"
