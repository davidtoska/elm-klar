module KeyboardCompositionTest exposing (suite)

{-| An IME composition (`isComposing`, or the key code 229) never triggers a
shortcut: the Enter that confirms a composed word is the input method's.
-}

import Expect
import Json.Encode as Encode
import Klar.Pagination as Pagination
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = GoTo Int


{-| A `keydown` of the jump input, with the value the input holds.
-}
keydown : String -> Bool -> Int -> ( String, Encode.Value )
keydown name isComposing code =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "isComposing", Encode.bool isComposing )
            , ( "keyCode", Encode.int code )
            , ( "target", Encode.object [ ( "value", Encode.string "3" ) ] )
            ]
        )


jumpInput : Query.Single Msg
jumpInput =
    Pagination.view
        [ Pagination.id "pages", Pagination.jumpToPage, Pagination.onPage GoTo ]
        { page = 1, pageSize = 10, total = 100 }
        |> Query.fromHtml
        |> Query.find [ Selector.id "pages-jump" ]


suite : Test
suite =
    describe "keyboard decoders and IME composition"
        [ describe "Pagination jump input"
            [ test "Enter jumps to the page" <|
                \_ ->
                    jumpInput
                        |> Event.simulate (keydown "Enter" False 13)
                        |> Event.expect (GoTo 3)
            , test "Enter while isComposing sends nothing" <|
                \_ ->
                    jumpInput
                        |> Event.simulate (keydown "Enter" True 229)
                        |> Event.toResult
                        |> Expect.err
            , test "Enter with key code 229 and isComposing false sends nothing" <|
                \_ ->
                    jumpInput
                        |> Event.simulate (keydown "Enter" False 229)
                        |> Event.toResult
                        |> Expect.err
            , test "another key sends nothing" <|
                \_ ->
                    jumpInput
                        |> Event.simulate (keydown "a" False 65)
                        |> Event.toResult
                        |> Expect.err
            ]
        ]
