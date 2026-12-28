module OverlayTipsEscapeTest exposing (suite)

{-| `Overlay.tipArea`: Escape hides the tooltips of a page outside `AppShell`
(WCAG 1.4.13) and the next pointer or focus move shows them again. Its key handler
is on an element of its own, so it never replaces the `Shortcut.listen` of the host
(an element keeps one `keydown` handler).
-}

import Expect
import Html
import Html.Attributes
import Json.Encode as Encode
import Klar.Overlay as Overlay
import Klar.Shortcut as Shortcut
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TipsHidden Bool
    | ShortcutMsg Shortcut.Msg
    | Search


shortcuts : List (Shortcut.Shortcut Msg)
shortcuts =
    [ Shortcut.shortcut (Shortcut.char 'k') "Orders" "Search" Search ]


{-| The wiring of the documentation: the area around a host that listens to the
shortcuts of the page.
-}
view : Bool -> Query.Single Msg
view hidden =
    Overlay.tipArea { onChange = TipsHidden, hidden = hidden }
        [ Overlay.host
            { attributes = [ Shortcut.listen ShortcutMsg shortcuts Shortcut.init ]
            , page = [ Html.text "page" ]
            , overlays = []
            }
        ]
        |> Query.fromHtml


keydown : List ( String, Encode.Value ) -> ( String, Encode.Value )
keydown fields =
    Event.custom "keydown"
        (Encode.object
            ([ ( "ctrlKey", Encode.bool False )
             , ( "metaKey", Encode.bool False )
             , ( "altKey", Encode.bool False )
             , ( "shiftKey", Encode.bool False )
             ]
                ++ fields
            )
        )


key : String -> ( String, Encode.Value )
key name =
    keydown [ ( "key", Encode.string name ) ]


{-| An element with a class, and its parent (`null` at the top).
-}
element : String -> Encode.Value -> Encode.Value
element className parent =
    Encode.object
        [ ( "className", Encode.string className )
        , ( "tagName", Encode.string "DIV" )
        , ( "parentElement", parent )
        ]


hiddenMark : Selector.Selector
hiddenMark =
    Selector.attribute (Html.Attributes.attribute "data-klar-tips-hidden" "")


suite : Test
suite =
    describe "Overlay.tipArea"
        [ test "an unused Escape hides the tips" <|
            \_ ->
                view False
                    |> Event.simulate (key "Escape")
                    |> Event.expect (TipsHidden True)
        , test "another key does nothing" <|
            \_ ->
                view False
                    |> Event.simulate (key "a")
                    |> Event.toResult
                    |> Expect.err
        , test "an Escape that was handled (a field, a dialog, a shortcut) does nothing" <|
            \_ ->
                view False
                    |> Event.simulate
                        (keydown
                            [ ( "key", Encode.string "Escape" )
                            , ( "defaultPrevented", Encode.bool True )
                            ]
                        )
                    |> Event.toResult
                    |> Expect.err
        , test "an Escape inside an open popup (a klar-layer) is the popup's" <|
            \_ ->
                view False
                    |> Event.simulate
                        (keydown
                            [ ( "key", Encode.string "Escape" )
                            , ( "defaultPrevented", Encode.bool False )
                            , ( "target"
                              , element "klar-menu__item"
                                    (element "klar-popup klar-menu__popup"
                                        (element "klar-layer" (element "klar-anchor" Encode.null))
                                    )
                              )
                            ]
                        )
                    |> Event.toResult
                    |> Expect.err
        , test "an Escape on a control outside any popup hides the tips" <|
            \_ ->
                view False
                    |> Event.simulate
                        (keydown
                            [ ( "key", Encode.string "Escape" )
                            , ( "defaultPrevented", Encode.bool False )
                            , ( "target", element "klar-button" (element "klar-overlay-host__page" Encode.null) )
                            ]
                        )
                    |> Event.expect (TipsHidden True)
        , test "the Escape that ends an IME composition does nothing" <|
            \_ ->
                view False
                    |> Event.simulate
                        (keydown
                            [ ( "key", Encode.string "Escape" )
                            , ( "isComposing", Encode.bool True )
                            ]
                        )
                    |> Event.toResult
                    |> Expect.err
        , test "the composition key code 229 (Safari) does nothing either" <|
            \_ ->
                view False
                    |> Event.simulate
                        (keydown
                            [ ( "key", Encode.string "Escape" )
                            , ( "isComposing", Encode.bool False )
                            , ( "keyCode", Encode.int 229 )
                            ]
                        )
                    |> Event.toResult
                    |> Expect.err
        , describe "together with Shortcut.listen on the host"
            [ test "the shortcut on the host still fires" <|
                \_ ->
                    case
                        view False
                            |> Query.find [ Selector.class "klar-overlay-host" ]
                            |> Event.simulate (key "k")
                            |> Event.toResult
                    of
                        Ok (ShortcutMsg m) ->
                            Shortcut.update shortcuts m Shortcut.init
                                |> Tuple.second
                                |> Expect.equal (Just Search)

                        _ ->
                            Expect.fail "expected the shortcut message from the host"
            , test "Escape on the host is not the host's: it bubbles on to the area" <|
                \_ ->
                    view False
                        |> Query.find [ Selector.class "klar-overlay-host" ]
                        |> Event.simulate (key "Escape")
                        |> Event.toResult
                        |> Expect.err
            , test "the shortcut fires while the tips are hidden too" <|
                \_ ->
                    case
                        view True
                            |> Query.find [ Selector.class "klar-overlay-host" ]
                            |> Event.simulate (key "k")
                            |> Event.toResult
                    of
                        Ok (ShortcutMsg _) ->
                            Expect.pass

                        _ ->
                            Expect.fail "expected the shortcut message from the host"
            , test "the area is an element of its own around the host" <|
                \_ ->
                    view False
                        |> Expect.all
                            [ Query.has [ Selector.class "klar-contents" ]
                            , Query.children [ Selector.class "klar-overlay-host" ]
                                >> Query.count (Expect.equal 1)
                            ]
            ]
        , test "hidden: the area is marked, and a pointer or focus move shows them again" <|
            \_ ->
                view True
                    |> Expect.all
                        [ Query.has [ hiddenMark ]
                        , Event.simulate (Event.custom "mousemove" (Encode.object []))
                            >> Event.expect (TipsHidden False)
                        , Event.simulate (Event.custom "focusin" (Encode.object []))
                            >> Event.expect (TipsHidden False)
                        ]
        , test "hidden: Escape again does nothing" <|
            \_ ->
                view True
                    |> Event.simulate (key "Escape")
                    |> Event.toResult
                    |> Expect.err
        , test "visible: nothing is marked" <|
            \_ ->
                view False
                    |> Query.findAll [ hiddenMark ]
                    |> Query.count (Expect.equal 0)
        ]
