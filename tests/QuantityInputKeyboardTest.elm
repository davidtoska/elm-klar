module QuantityInputKeyboardTest exposing (suite)

{-| `Klar.QuantityInput`: phones get the decimal keyboard, except for a quantity
whose limits go below zero (the decimal pad of an iPhone has no minus key), as in
`Klar.NumberInput`.
-}

import Expect
import Html.Attributes as Attr
import Klar.Ids as Ids
import Klar.QuantityInput as Quantity
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Unit
    = Celsius


catalogue : { ids : Ids.Ids Unit, units : List (Quantity.Unit Unit) }
catalogue =
    { ids = Ids.list (\_ -> "c") [ Celsius ]
    , units = [ Quantity.unit Celsius "Degrees Celsius" "°C" ]
    }


numberInput : List (Quantity.Attribute ()) -> Query.Single ()
numberInput attributes =
    Quantity.view (\_ -> ()) attributes catalogue (Quantity.init "temp")
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]


decimalPad : Selector.Selector
decimalPad =
    Selector.attribute (Attr.attribute "inputmode" "decimal")


limited : Maybe Quantity.Limits -> List (Quantity.Attribute ())
limited bounds =
    Maybe.map (Quantity.limits >> List.singleton) bounds |> Maybe.withDefault []


suite : Test
suite =
    describe "QuantityInput keyboard"
        [ test "the decimal keyboard without limits" <|
            \_ -> numberInput [] |> Query.has [ decimalPad ]
        , test "the decimal keyboard when the limits start at zero" <|
            \_ -> numberInput (limited (Quantity.between 0 100)) |> Query.has [ decimalPad ]
        , test "the full keyboard when the quantity may be below zero" <|
            \_ ->
                Expect.all
                    [ \_ -> numberInput (limited (Quantity.between -40 60)) |> Query.hasNot [ decimalPad ]
                    , \_ -> numberInput (limited (Quantity.atLeast -273.15)) |> Query.hasNot [ decimalPad ]
                    ]
                    ()
        , test "an upper limit alone keeps the decimal keyboard" <|
            \_ -> numberInput (limited (Quantity.atMost 60)) |> Query.has [ decimalPad ]
        ]
