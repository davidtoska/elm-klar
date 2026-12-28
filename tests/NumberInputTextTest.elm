module NumberInputTextTest exposing (suite)

{-| `Klar.NumberInput.text`: the text that is not (yet) a formatted number, so an
application can tell an empty field from one with text that is not a number.
-}

import Expect
import Json.Encode exposing (Value)
import Klar.NumberInput as NumberInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Number NumberInput.Msg


step : ( String, Value ) -> NumberInput.State -> Result String NumberInput.State
step event state =
    NumberInput.view Number [ NumberInput.label "Quantity" ] state
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Number inner) -> Tuple.first (NumberInput.update inner state))


fresh : NumberInput.State
fresh =
    NumberInput.init "quantity"


reading : NumberInput.State -> ( Maybe Float, String )
reading state =
    ( NumberInput.value state, NumberInput.text state )


suite : Test
suite =
    describe "NumberInput.text"
        [ test "an empty field has no text" <|
            \_ -> reading fresh |> Expect.equal ( Nothing, "" )
        , test "a number set by the application has no text" <|
            \_ -> reading (NumberInput.setValue (Just 12) fresh) |> Expect.equal ( Just 12, "" )
        , test "text that is not a number is kept after the field is left" <|
            \_ ->
                step (Event.input "12 boxes") fresh
                    |> Result.andThen (step Event.blur)
                    |> Result.map reading
                    |> Expect.equal (Ok ( Nothing, "12 boxes" ))
        , test "a number being typed is the text until the field is left" <|
            \_ ->
                step (Event.input "12") fresh
                    |> Result.map reading
                    |> Expect.equal (Ok ( Just 12, "12" ))
        , test "a number is formatted on leaving, and the text is gone" <|
            \_ ->
                step (Event.input "12") fresh
                    |> Result.andThen (step Event.blur)
                    |> Result.map reading
                    |> Expect.equal (Ok ( Just 12, "" ))
        , test "clear empties the text" <|
            \_ ->
                step (Event.input "abc") fresh
                    |> Result.map (NumberInput.clear >> reading)
                    |> Expect.equal (Ok ( Nothing, "" ))
        ]
