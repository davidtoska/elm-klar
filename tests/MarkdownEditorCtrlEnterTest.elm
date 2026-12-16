module MarkdownEditorCtrlEnterTest exposing (suite)

{-| `MarkdownEditor.onCtrlEnter`: Ctrl+Enter or Cmd+Enter in the text area sends the
message of the application, cancelled and not passed on; a plain Enter is the
browser's new line, and the editor's own shortcuts still work beside it.
-}

import Expect
import Json.Encode as Encode
import Klar.MarkdownEditor as Editor
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = EditorMsg Editor.Msg
    | Send


suite : Test
suite =
    describe "MarkdownEditor.onCtrlEnter"
        [ test "Ctrl+Enter sends the message" <|
            \_ ->
                press [ Editor.onCtrlEnter Send ] { key = "Enter", ctrl = True, meta = False, shift = False, alt = False }
                    |> Expect.equal (Ok Send)
        , test "Cmd+Enter sends it too" <|
            \_ ->
                press [ Editor.onCtrlEnter Send ] { key = "Enter", ctrl = False, meta = True, shift = False, alt = False }
                    |> Expect.equal (Ok Send)
        , test "Ctrl+Shift+Enter sends it too" <|
            \_ ->
                press [ Editor.onCtrlEnter Send ] { key = "Enter", ctrl = True, meta = False, shift = True, alt = False }
                    |> Expect.equal (Ok Send)
        , test "the key press is cancelled and goes no further" <|
            \_ ->
                textarea [ Editor.onCtrlEnter Send ]
                    |> Event.simulate (keydown { key = "Enter", ctrl = True, meta = False, shift = False, alt = False })
                    |> Expect.all
                        [ Event.expectPreventDefault
                        , Event.expectStopPropagation
                        ]
        , test "a plain Enter is a new line: nothing is sent and nothing is prevented" <|
            \_ ->
                textarea [ Editor.onCtrlEnter Send ]
                    |> Event.simulate (keydown { key = "Enter", ctrl = False, meta = False, shift = False, alt = False })
                    -- the decoder fails, so the browser gets the key untouched (no message, no preventDefault)
                    |> Event.toResult
                    |> Expect.err
        , test "Shift+Enter is a new line too" <|
            \_ ->
                press [ Editor.onCtrlEnter Send ] { key = "Enter", ctrl = False, meta = False, shift = True, alt = False }
                    |> Expect.err
        , test "Ctrl+Alt+Enter sends nothing" <|
            \_ ->
                press [ Editor.onCtrlEnter Send ] { key = "Enter", ctrl = True, meta = False, shift = False, alt = True }
                    |> Expect.err
        , test "the Enter that ends an input method composition sends nothing" <|
            \_ ->
                textarea [ Editor.onCtrlEnter Send ]
                    |> Event.simulate
                        (Event.custom "keydown"
                            (Encode.object (( "isComposing", Encode.bool True ) :: fields { key = "Enter", ctrl = True, meta = False, shift = False, alt = False }))
                        )
                    |> Event.toResult
                    |> Expect.err
        , test "without onCtrlEnter, Ctrl+Enter is left to the browser" <|
            \_ ->
                press [] { key = "Enter", ctrl = True, meta = False, shift = False, alt = False }
                    |> Expect.err
        , test "the toolbar shortcuts still work beside it" <|
            \_ ->
                case press [ Editor.onCtrlEnter Send ] { key = "b", ctrl = True, meta = False, shift = False, alt = False } of
                    Ok (EditorMsg inner) ->
                        Editor.update inner (start "a b c")
                            |> Tuple.first
                            |> Editor.value
                            |> Expect.equal "a **b** c"

                    _ ->
                        Expect.fail "expected the bold shortcut of the editor"
        , test "it works in a read-only editor, as in TextArea" <|
            \_ ->
                press [ Editor.onCtrlEnter Send, Editor.readOnly True ] { key = "Enter", ctrl = True, meta = False, shift = False, alt = False }
                    |> Expect.equal (Ok Send)
        , test "a read-only editor still takes no formatting shortcut" <|
            \_ ->
                press [ Editor.onCtrlEnter Send, Editor.readOnly True ] { key = "b", ctrl = True, meta = False, shift = False, alt = False }
                    |> Expect.err
        ]



-- HELPERS


type alias Keys =
    { key : String, ctrl : Bool, meta : Bool, shift : Bool, alt : Bool }


start : String -> Editor.State
start text =
    Editor.setValue text (Editor.init "note")


textarea : List (Editor.Attribute Msg) -> Query.Single Msg
textarea attributes =
    Query.fromHtml (Editor.view EditorMsg attributes (start "a b c"))
        |> Query.find [ Selector.tag "textarea" ]


fields : Keys -> List ( String, Encode.Value )
fields keys =
    [ ( "key", Encode.string keys.key )
    , ( "code", Encode.string "" )
    , ( "ctrlKey", Encode.bool keys.ctrl )
    , ( "metaKey", Encode.bool keys.meta )
    , ( "shiftKey", Encode.bool keys.shift )
    , ( "altKey", Encode.bool keys.alt )
    , ( "target"
      , Encode.object
            [ ( "value", Encode.string "a b c" )
            , ( "selectionStart", Encode.int 2 )
            , ( "selectionEnd", Encode.int 3 )
            ]
      )
    ]


keydown : Keys -> ( String, Encode.Value )
keydown keys =
    Event.custom "keydown" (Encode.object (fields keys))


press : List (Editor.Attribute Msg) -> Keys -> Result String Msg
press attributes keys =
    textarea attributes
        |> Event.simulate (keydown keys)
        |> Event.toResult
