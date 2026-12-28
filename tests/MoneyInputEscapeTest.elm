module MoneyInputEscapeTest exposing (suite)

{-| `Klar.MoneyInput`: Escape throws away the text being typed and brings back the
amount from before, as `Klar.NumberInput` does; with nothing typed it is left alone,
so that a dialog around the field can close.
-}

import Expect
import Json.Encode as Encode exposing (Value)
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Input MoneyInput.Msg


key : String -> ( String, Value )
key name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


step : ( String, Value ) -> MoneyInput.State -> Result String MoneyInput.State
step event state =
    MoneyInput.view Input [] state
        |> Query.fromHtml
        |> Query.find [ Selector.tag "input" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Input inner) -> Tuple.first (MoneyInput.update inner state))


saved : MoneyInput.State
saved =
    MoneyInput.init "price" Money.nok |> MoneyInput.setValue (Money.fromMinor Money.nok 12500)


minor : MoneyInput.State -> Maybe Int
minor state =
    MoneyInput.value state |> Maybe.map Money.toMinor


suite : Test
suite =
    describe "MoneyInput Escape"
        [ test "Escape brings back the amount from before the typing" <|
            \_ ->
                step Event.focus saved
                    |> Result.andThen (step (Event.input "99"))
                    |> Result.andThen (step (key "Escape"))
                    |> Result.map (\state -> ( minor state, MoneyInput.text Locale.en state ))
                    |> Expect.equal (Ok ( Just 12500, "125.00" ))
        , test "Escape also takes away text that is not an amount, and its error" <|
            \_ ->
                step Event.focus saved
                    |> Result.andThen (step (Event.input "12x"))
                    |> Result.andThen (step (key "Escape"))
                    |> Result.map (\state -> ( minor state, MoneyInput.problem [] state ))
                    |> Expect.equal (Ok ( Just 12500, Nothing ))
        , test "with nothing typed Escape is left alone" <|
            \_ -> step (key "Escape") saved |> Expect.err
        , test "a second Escape is left alone, so that a dialog can close" <|
            \_ ->
                step Event.focus saved
                    |> Result.andThen (step (Event.input "99"))
                    |> Result.andThen (step (key "Escape"))
                    |> Result.andThen (step (key "Escape"))
                    |> Expect.err
        , test "after setCurrency there is no amount from before to bring back" <|
            \_ ->
                step Event.focus saved
                    |> Result.andThen (step (Event.input "99"))
                    |> Result.map (MoneyInput.setCurrency Money.usd)
                    |> Result.andThen (step (key "Escape"))
                    |> Expect.err
        ]
