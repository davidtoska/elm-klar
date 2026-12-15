module CopyFieldTest exposing (suite)

{-| `Klar.CopyField`: the button's message carries the field's text and the button
says "Copied" after it, a copy by the browser's own command is announced too, a mouse
press in the text without focus is taken over (to select all) and one with focus is
not, the button is described by the label, and both languages come from `settings`.

Not covered here (elm-test cannot see inside a `Cmd`): that `update` hands the text to
the port, the timer that takes "Copied" away, and the selection itself (measured in
Chrome over CDP, see the report of run 32).

-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.CopyField as CopyField
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Field CopyField.Msg


link : String
link =
    "https://example.com/invitations/7f3a/accept"


render : List (CopyField.Attribute Msg) -> CopyField.State -> Query.Single Msg
render attributes state =
    CopyField.view Field (CopyField.label "Accept link" :: attributes) link state
        |> Query.fromHtml


noPort : String -> Cmd CopyField.Msg
noPort _ =
    Cmd.none


{-| Simulate an event on the element the selector finds and run its message through
`update`.
-}
after : List Selector.Selector -> ( String, Encode.Value ) -> CopyField.State -> Result String CopyField.State
after selector event state =
    render [] state
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Field inner) -> CopyField.update noPort inner state |> Tuple.first)


button : List Selector.Selector
button =
    [ Selector.class "klar-copy-field__button" ]


input : List Selector.Selector
input =
    [ Selector.tag "input" ]


status : CopyField.State -> Query.Single Msg
status state =
    render [] state |> Query.find [ Selector.attribute (Attr.attribute "role" "status") ]


mouseDown : Int -> ( String, Encode.Value )
mouseDown which =
    ( "mousedown", Encode.object [ ( "button", Encode.int which ) ] )


buttonMessage : String -> Result String Msg
buttonMessage text =
    CopyField.view Field [ CopyField.label "Accept link" ] text (CopyField.init "accept-link")
        |> Query.fromHtml
        |> Query.find button
        |> Event.simulate Event.click
        |> Event.toResult


suite : Test
suite =
    describe "CopyField"
        [ test "the text is in a read-only input named by the label" <|
            \_ ->
                render [] (CopyField.init "accept-link")
                    |> Query.find input
                    |> Expect.all
                        [ Query.has [ Selector.attribute (Attr.id "accept-link") ]
                        , Query.has [ Selector.attribute (Attr.readonly True) ]
                        , Query.has [ Selector.attribute (Attr.value link) ]
                        ]
        , test "the button says Copy and is described by the field's label" <|
            \_ ->
                render [] (CopyField.init "accept-link")
                    |> Expect.all
                        [ Query.find button >> Query.has [ Selector.text "Copy", Selector.attribute (Attr.attribute "aria-describedby" "accept-link-label") ]
                        , Query.find [ Selector.tag "label" ] >> Query.has [ Selector.attribute (Attr.id "accept-link-label"), Selector.text "Accept link" ]
                        ]
        , test "a hidden label still describes the button" <|
            \_ ->
                render [ CopyField.labelHidden ] (CopyField.init "accept-link")
                    |> Query.find [ Selector.tag "label" ]
                    |> Query.has [ Selector.attribute (Attr.id "accept-link-label") ]
        , test "the button's message carries the field's text" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal (buttonMessage link) (buttonMessage link)
                    , \_ -> Expect.notEqual (buttonMessage link) (buttonMessage "ORD-2026-104233")
                    , \_ -> buttonMessage link |> Expect.ok
                    ]
                    ()
        , test "the live region is there before anything is copied, and empty" <|
            \_ -> status (CopyField.init "accept-link") |> Query.has [ Selector.exactText "" ]
        , test "after the button the button and the live region say Copied" <|
            \_ ->
                case after button Event.click (CopyField.init "accept-link") of
                    Ok state ->
                        Expect.all
                            [ \_ -> render [] state |> Query.find button |> Query.has [ Selector.text "Copied", Selector.class "klar-copy-field__button--copied" ]
                            , \_ -> status state |> Query.has [ Selector.text "Copied" ]
                            ]
                            ()

                    Err problem ->
                        Expect.fail problem
        , test "a second copy changes the live region's text, so it is announced again" <|
            \_ ->
                let
                    once =
                        after button Event.click (CopyField.init "accept-link")
                in
                case ( once, Result.andThen (after button Event.click) once ) of
                    ( Ok first, Ok second ) ->
                        Expect.all
                            [ \_ -> status first |> Query.has [ Selector.exactText "Copied" ]
                            , \_ -> status second |> Query.has [ Selector.exactText "Copied\u{00A0}" ]
                            ]
                            ()

                    _ ->
                        Expect.fail "no message"
        , test "a copy by the browser's own command is announced" <|
            \_ ->
                after input ( "copy", Encode.object [] ) (CopyField.init "accept-link")
                    |> Result.map (\state -> status state |> Query.has [ Selector.text "Copied" ])
                    |> Result.withDefault (Expect.fail "no message")
        , test "a press in the text without focus is kept from placing a caret" <|
            \_ ->
                render [] (CopyField.init "accept-link")
                    |> Query.find input
                    |> Event.simulate (mouseDown 0)
                    |> Event.expectPreventDefault
        , test "a press in the text with focus is left to the mouse" <|
            \_ ->
                case after input ( "focus", Encode.object [] ) (CopyField.init "accept-link") of
                    Ok state ->
                        render [] state
                            |> Query.find input
                            |> Event.simulate (mouseDown 0)
                            |> Event.toResult
                            |> Expect.err

                    Err problem ->
                        Expect.fail problem
        , test "a right-button press is left to the browser" <|
            \_ ->
                render [] (CopyField.init "accept-link")
                    |> Query.find input
                    |> Event.simulate (mouseDown 2)
                    |> Event.toResult
                    |> Expect.err
        , test "Norwegian from settings" <|
            \_ ->
                render [ CopyField.settings (Settings.withLocale Locale.nb Settings.default) ] (CopyField.init "accept-link")
                    |> Query.find button
                    |> Query.has [ Selector.text "Kopier" ]
        , test "Norwegian Copied" <|
            \_ ->
                case after button Event.click (CopyField.init "accept-link") of
                    Ok state ->
                        render [ CopyField.settings (Settings.withLocale Locale.nb Settings.default) ] state
                            |> Query.find button
                            |> Query.has [ Selector.text "Kopiert" ]

                    Err problem ->
                        Expect.fail problem
        ]
