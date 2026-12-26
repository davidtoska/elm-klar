module FocusTakenOutTest exposing (suite)

{-| Which `blur` and `focusout` a component hears (`Klar.Internal.Event.onBlur`): all of them,
except the one Chrome fires for an element that is taken out of the page while Elm draws. And
what tells a component afterwards (`Klar.Overlay.Focus.watch`). The events are those of a
real Chrome; `scripts/replaced-page-browser.test.mjs` runs the same in one.
-}

import Expect
import Html
import Html.Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Internal.Event as Event
import Klar.NumberInput as NumberInput
import Klar.Overlay.Focus as Focus
import Klar.TextInput as TextInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Simulate
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Focus of an element that is taken out"
        [ describe "onBlur and onFocusOut"
            [ heard "an empty event, as a test sends it" []
            , dropped "nothing got the focus, and no key or press did it" (event [])
            , heard "another element got the focus" (event [ ( "relatedTarget", element "BUTTON" ) ])
            , heard "a press or a key took the focus" (event [ ( "sourceCapabilities", Encode.object [] ) ])
            , heard "the window lost the focus: the element is still the active one"
                (event [ ( "target", target (element "INPUT") [] ) ])
            , heard "the element was disabled" (event [ ( "target", target (element "BODY") [ ( "disabled", Encode.bool True ) ] ) ])
            , heard "the fieldset around it was disabled"
                (event [ ( "target", target (element "BODY") [ ( "parentElement", Encode.object [ ( "disabled", Encode.bool True ) ] ) ] ) ])
            , heard "the part around it was made inert"
                (event [ ( "target", target (element "BODY") [ ( "parentElement", Encode.object [ ( "inert", Encode.bool True ) ] ) ] ) ])
            , test "a browser without sourceCapabilities: every event is heard" <|
                \_ ->
                    [ ( "relatedTarget", Encode.null ), ( "target", target (element "BODY") [] ) ]
                        |> hears
                        |> Expect.equal [ True, True ]
            ]
        , test "TextInput.onBlur follows it" <|
            \_ ->
                let
                    send fields =
                        TextInput.view [ TextInput.id "name", TextInput.onBlur "left" ]
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "input" ]
                            |> Simulate.simulate (Simulate.custom "blur" (Encode.object fields))
                            |> Simulate.toResult
                            |> Result.toMaybe
                in
                Expect.equal ( Just "left", Nothing ) ( send [], send (event []) )
        , describe "Focus.watch"
            [ test "says that the focus is gone" <|
                \_ -> watched "klar-focus-lost" "" |> Expect.equal (Just "gone")
            , test "says nothing when only the window lost the focus" <|
                \_ -> watched "klar-focus-lost" "mine" |> Expect.equal Nothing
            , test "says nothing for another animation" <|
                \_ -> watched "klar-pop" "" |> Expect.equal Nothing
            ]
        , test "a number typed in a field that was away is written when the field is drawn again" <|
            \_ ->
                let
                    typed =
                        NumberInput.init "amount"
                            |> send Simulate.focus
                            |> send (Simulate.input "7.456")

                    send simulated state =
                        draw state
                            |> Query.find [ Selector.tag "input" ]
                            |> Simulate.simulate simulated
                            |> Simulate.toResult
                            |> Result.map (\msg -> NumberInput.update msg state |> Tuple.first)
                            |> Result.withDefault state

                    draw state =
                        NumberInput.view identity [ NumberInput.decimals 2 ] state |> Query.fromHtml

                    back =
                        draw typed
                            |> Query.find [ Selector.class "klar-focus-watch" ]
                            |> Simulate.simulate (animation "klar-focus-lost" "")
                            |> Simulate.toResult
                            |> Result.map (\msg -> NumberInput.update msg typed |> Tuple.first)
                            |> Result.withDefault typed
                in
                Expect.all
                    [ \_ -> draw back |> Query.has [ Selector.attribute (Html.Attributes.value "7.46") ]
                    , \_ -> draw back |> Query.hasNot [ Selector.class "klar-focus-watch" ]
                    ]
                    ()
        ]


heard : String -> List ( String, Encode.Value ) -> Test
heard name fields =
    test ("sent: " ++ name) <| \_ -> hears fields |> Expect.equal [ True, True ]


dropped : String -> List ( String, Encode.Value ) -> Test
dropped name fields =
    test ("not sent: " ++ name) <| \_ -> hears fields |> Expect.equal [ False, False ]


hears : List ( String, Encode.Value ) -> List Bool
hears fields =
    [ ( "blur", Event.onBlur ), ( "focusout", Event.onFocusOut ) ]
        |> List.map
            (\( name, on ) ->
                Html.input [ on (Decode.succeed ()) ] []
                    |> Query.fromHtml
                    |> Simulate.simulate (Simulate.custom name (Encode.object fields))
                    |> Simulate.toResult
                    |> Result.toMaybe
                    |> (/=) Nothing
            )


{-| The event Chrome fires when the element goes, with some fields replaced.
-}
event : List ( String, Encode.Value ) -> List ( String, Encode.Value )
event replaced =
    [ ( "relatedTarget", Encode.null )
    , ( "sourceCapabilities", Encode.null )
    , ( "target", target (element "BODY") [] )
    ]
        |> List.filter (\( name, _ ) -> not (List.member name (List.map Tuple.first replaced)))
        |> (++) replaced


target : Encode.Value -> List ( String, Encode.Value ) -> Encode.Value
target active fields =
    Encode.object (( "ownerDocument", Encode.object [ ( "activeElement", active ) ] ) :: fields)


element : String -> Encode.Value
element tag =
    Encode.object [ ( "tagName", Encode.string tag ) ]


animation : String -> String -> ( String, Encode.Value )
animation name active =
    Simulate.custom "animationstart"
        (Encode.object
            [ ( "animationName", Encode.string name )
            , ( "target", target (Encode.object [ ( "id", Encode.string active ) ]) [] )
            ]
        )


watched : String -> String -> Maybe String
watched name active =
    Html.div [] [ Focus.watch ((==) "mine") "gone" ]
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-focus-watch" ]
        |> Simulate.simulate (animation name active)
        |> Simulate.toResult
        |> Result.toMaybe
