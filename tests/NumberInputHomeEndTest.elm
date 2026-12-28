module NumberInputHomeEndTest exposing (suite)

{-| `Klar.NumberInput`: Home and End put in `min` and `max`, as in a spin button,
and are left to the caret when the field has no such limit or Shift is held.
-}

import Expect
import Json.Encode as Encode exposing (Value)
import Klar.NumberInput as NumberInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Number NumberInput.Msg


key : Bool -> String -> ( String, Value )
key shift name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shift )
            , ( "altKey", Encode.bool False )
            ]
        )


step : List (NumberInput.Attribute Msg) -> ( String, Value ) -> NumberInput.State -> Result String NumberInput.State
step attributes event state =
    NumberInput.view Number attributes state
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Number inner) -> Tuple.first (NumberInput.update inner state))


twelve : NumberInput.State
twelve =
    NumberInput.init "n" |> NumberInput.setValue (Just 12)


limits : List (NumberInput.Attribute Msg)
limits =
    [ NumberInput.min 1, NumberInput.max 500 ]


suite : Test
suite =
    describe "NumberInput Home and End"
        [ test "Home puts in min" <|
            \_ -> step limits (key False "Home") twelve |> Result.map NumberInput.value |> Expect.equal (Ok (Just 1))
        , test "End puts in max" <|
            \_ -> step limits (key False "End") twelve |> Result.map NumberInput.value |> Expect.equal (Ok (Just 500))
        , test "End replaces a half-typed number and counts as a visit" <|
            \_ ->
                step limits (Event.input "7") twelve
                    |> Result.andThen (step limits (key False "End"))
                    |> Result.map (\state -> ( NumberInput.value state, NumberInput.isTouched state, NumberInput.isValid state ))
                    |> Expect.equal (Ok ( Just 500, True, True ))
        , test "without min, Home is left to the caret" <|
            \_ -> step [ NumberInput.max 500 ] (key False "Home") twelve |> Expect.err
        , test "without max, End is left to the caret" <|
            \_ -> step [ NumberInput.min 1 ] (key False "End") twelve |> Expect.err
        , test "Shift with Home selects text instead" <|
            \_ -> step limits (key True "Home") twelve |> Expect.err
        , test "a read-only field ignores the keys" <|
            \_ -> step (NumberInput.readOnly True :: limits) (key False "End") twelve |> Expect.err
        ]
