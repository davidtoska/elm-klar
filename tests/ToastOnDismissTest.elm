module ToastOnDismissTest exposing (suite)

{-| `Toast.onDismiss`: the message the application gets when the user closes a toast
(the close button, or Escape in it), and only then. The button sends the message of the
application and the same event bubbles on to the stack, which dismisses the toast: one
element cannot send two messages.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Overlay as Overlay
import Klar.Toast as Toast
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = ToastMsg Toast.Msg
    | Read
    | Undo


stack : List (Toast.Attribute Msg) -> Toast.State Msg
stack attributes =
    Toast.init "toasts" |> Toast.push (Toast.message "Meeting at 14:00" :: attributes) |> Tuple.first


drawn : Toast.State Msg -> Query.Single Msg
drawn state =
    Overlay.host { attributes = [], page = [], overlays = [ Toast.view ToastMsg [] state ] }
        |> Query.fromHtml


closeButton : Toast.State Msg -> Query.Single Msg
closeButton state =
    drawn state |> Query.find [ Selector.id "toasts-1-close" ]


escape : ( String, Encode.Value )
escape =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string "Escape" ) ])


{-| A press on the stack while the element with these fields, inside a `div`, has focus.
-}
pressWith : List ( String, String ) -> Event.Event Msg
pressWith fields =
    let
        parent =
            Encode.object (( "parentElement", Encode.null ) :: List.map (Tuple.mapSecond Encode.string) fields)

        active =
            Encode.object [ ( "tagName", Encode.string "DIV" ), ( "className", Encode.string "" ), ( "parentElement", parent ) ]
    in
    drawn (stack [])
        |> Query.find [ Selector.class "klar-toasts" ]
        |> Event.simulate
            (Event.custom "mousedown"
                (Encode.object [ ( "target", Encode.object [ ( "ownerDocument", Encode.object [ ( "activeElement", active ) ] ) ] ) ])
            )


{-| What is left after a message of the stack.
-}
left : Toast.State Msg -> Result String Msg -> Result String Int
left state result =
    case result of
        Ok (ToastMsg inner) ->
            Ok (Toast.count (Tuple.first (Toast.update inner state)))

        Ok _ ->
            Err "a message of the application"

        Err reason ->
            Err reason


suite : Test
suite =
    describe "Toast.onDismiss"
        [ test "the close button sends it" <|
            \_ ->
                closeButton (stack [ Toast.onDismiss Read ])
                    |> Event.simulate Event.click
                    |> Event.expect Read
        , test "and the click that bubbles on dismisses the toast" <|
            \_ ->
                let
                    state =
                        stack [ Toast.onDismiss Read ]
                in
                drawn state
                    |> Query.find [ Selector.class "klar-toast" ]
                    |> Query.children [ Selector.class "klar-contents" ]
                    |> Query.first
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> left state
                    |> Expect.equal (Ok 0)
        , test "Escape on the close button sends it" <|
            \_ ->
                closeButton (stack [ Toast.onDismiss Read ])
                    |> Event.simulate escape
                    |> Event.expect Read
        , test "Escape on the action sends it, and not the message of the action" <|
            \_ ->
                drawn (stack [ Toast.onDismiss Read, Toast.action "Undo" Undo ])
                    |> Query.find [ Selector.id "toasts-1-action" ]
                    |> Event.simulate escape
                    |> Event.expect Read
        , test "a click on the action sends only the message of the action" <|
            \_ ->
                drawn (stack [ Toast.onDismiss Read, Toast.action "Undo" Undo ])
                    |> Query.find [ Selector.id "toasts-1-action" ]
                    |> Event.simulate Event.click
                    |> Event.expect Undo
        , test "Escape in a toast dismisses it, with or without onDismiss" <|
            \_ ->
                let
                    state =
                        stack []
                in
                drawn state
                    |> Query.find [ Selector.class "klar-toast" ]
                    |> Event.simulate escape
                    |> Event.toResult
                    |> left state
                    |> Expect.equal (Ok 0)
        , test "without onDismiss the close button dismisses the toast itself" <|
            \_ ->
                let
                    state =
                        stack []
                in
                closeButton state
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> left state
                    |> Expect.equal (Ok 0)
        , test "a press while a form or a comment has the focus leaves it there, so the toast stays under the pointer" <|
            \_ ->
                Expect.all
                    [ \_ -> pressWith [ ( "tagName", "TEXTAREA" ), ( "className", "klar-comment-thread__composer" ) ] |> Event.expectPreventDefault
                    , \_ -> pressWith [ ( "tagName", "INPUT" ), ( "className", "" ) ] |> Event.toResult |> Expect.err
                    , \_ -> pressWith [ ( "tagName", "FORM" ) ] |> Event.expectPreventDefault
                    , \_ -> pressWith [ ( "tagName", "BODY" ) ] |> Event.toResult |> Expect.err
                    ]
                    ()
        , test "the button keeps its name" <|
            \_ ->
                closeButton (stack [ Toast.onDismiss Read ])
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Dismiss notification") ]
        ]
