module TextAreaCtrlEnterTest exposing (suite)

{-| `TextArea.onCtrlEnter` handles the key as `MarkdownEditor.onCtrlEnter` does:
cancelled and not passed on.
-}

import Expect
import Json.Encode as Encode
import Klar.TextArea as TextArea
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Send


suite : Test
suite =
    describe "TextArea.onCtrlEnter"
        [ test "Ctrl+Enter is cancelled and goes no further, as in MarkdownEditor" <|
            \_ ->
                Query.fromHtml (TextArea.view [ TextArea.id "note", TextArea.onCtrlEnter Send ])
                    |> Query.find [ Selector.tag "textarea" ]
                    |> Event.simulate
                        (Event.custom "keydown"
                            (Encode.object
                                [ ( "key", Encode.string "Enter" )
                                , ( "code", Encode.string "Enter" )
                                , ( "ctrlKey", Encode.bool True )
                                , ( "metaKey", Encode.bool False )
                                , ( "shiftKey", Encode.bool False )
                                , ( "altKey", Encode.bool False )
                                , ( "isComposing", Encode.bool False )
                                ]
                            )
                        )
                    |> Expect.all
                        [ Event.expectPreventDefault
                        , Event.expectStopPropagation
                        , Event.expect Send
                        ]
        ]
