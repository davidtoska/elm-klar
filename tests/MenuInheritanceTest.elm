module MenuInheritanceTest exposing (suite)

{-| The menus built on `Klar.Menu` (`Klar.ContextMenu`, `Klar.SplitButton`) get
its submenus and check items as they are: the keys reach the submenu, `Escape`
closes only the submenu, a second `Escape` the whole menu.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.ContextMenu as ContextMenu
import Klar.Menu as Menu
import Klar.SplitButton as SplitButton
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = Context (ContextMenu.Msg String)
    | Split SplitButton.Msg
    | Picked String


entries : List (Menu.Item Msg)
entries =
    [ Menu.item "Open" (Picked "open")
    , Menu.submenu "Export"
        [ Menu.item "CSV" (Picked "csv")
        , Menu.item "Excel" (Picked "excel")
        ]
    , Menu.checkItem "Pinned" True (Picked "pin")
    ]


keydown : String -> ( String, Encode.Value )
keydown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            ]
        )


attr : String -> String -> Selector
attr name value =
    Selector.attribute (Attr.attribute name value)


{-| The message a key on the top menu (the first `menu` on the page) sends.
-}
keyOnMenu : Html Msg -> String -> Result String Msg
keyOnMenu html key =
    Query.fromHtml html
        |> Query.findAll [ attr "role" "menu" ]
        |> Query.first
        |> Event.simulate (keydown key)
        |> Event.toResult


activeIs : String -> Html Msg -> Expect.Expectation
activeIs id html =
    Query.fromHtml html
        |> Query.findAll [ attr "role" "menu" ]
        |> Query.first
        |> Query.has [ attr "aria-activedescendant" id ]



-- CONTEXT MENU


contextView : ContextMenu.State String -> Html Msg
contextView state =
    Html.div []
        [ ContextMenu.area Context state { id = "row", target = "1042" } [ Html.text "Order 1042" ]
        , ContextMenu.view Context [] (\_ -> entries) state
        ]


contextKey : String -> ContextMenu.State String -> ContextMenu.State String
contextKey key state =
    case keyOnMenu (contextView state) key of
        Ok (Context msg) ->
            Tuple.first (ContextMenu.update msg state)

        _ ->
            state


{-| Opened with the context menu key (Shift+F10), so at its first item.
-}
contextOpened : ContextMenu.State String
contextOpened =
    let
        closed =
            ContextMenu.init "ctx"

        contextKeyEvent =
            Event.custom "contextmenu"
                (Encode.object
                    [ ( "clientX", Encode.float 20 )
                    , ( "clientY", Encode.float 30 )
                    , ( "view", Encode.object [ ( "innerWidth", Encode.int 1024 ), ( "innerHeight", Encode.int 768 ) ] )
                    , ( "currentTarget", Encode.object [ ( "id", Encode.string "row" ) ] )
                    , ( "button", Encode.int 0 )
                    , ( "pointerType", Encode.string "" )
                    ]
                )
    in
    case Query.fromHtml (contextView closed) |> Query.find [ Selector.id "row" ] |> Event.simulate contextKeyEvent |> Event.toResult of
        Ok (Context msg) ->
            Tuple.first (ContextMenu.update msg closed)

        _ ->
            closed



-- SPLIT BUTTON


splitView : SplitButton.State -> Html Msg
splitView state =
    SplitButton.view Split [] { label = "Save", onClick = Picked "save", items = entries } state


splitKey : String -> SplitButton.State -> SplitButton.State
splitKey key state =
    case keyOnMenu (splitView state) key of
        Ok (Split msg) ->
            Tuple.first (SplitButton.update msg state)

        _ ->
            state


splitOpened : SplitButton.State
splitOpened =
    SplitButton.init "save" |> SplitButton.open |> Tuple.first


suite : Test
suite =
    describe "Menus built on Klar.Menu"
        [ describe "Klar.ContextMenu"
            [ test "the arrow to the right opens a submenu at its first item" <|
                \_ ->
                    contextOpened
                        |> contextKey "ArrowDown"
                        |> contextKey "ArrowRight"
                        |> contextView
                        |> activeIs "ctx-item-1-0"
            , test "Escape in a submenu closes only the submenu, a second Escape the menu" <|
                \_ ->
                    let
                        inSub =
                            contextOpened |> contextKey "ArrowDown" |> contextKey "ArrowRight"

                        back =
                            contextKey "Escape" inSub
                    in
                    Expect.all
                        [ \_ -> activeIs "ctx-item-1" (contextView back)
                        , \_ -> Expect.equal True (ContextMenu.isOpen back)
                        ]
                        ()
            , test "Enter in a submenu picks its item" <|
                \_ ->
                    contextOpened
                        |> contextKey "ArrowDown"
                        |> contextKey "ArrowRight"
                        |> contextKey "ArrowDown"
                        |> contextView
                        |> (\html -> keyOnMenu html "Enter")
                        |> Expect.equal (Ok (Picked "excel"))
            , test "a check item is a menuitemcheckbox" <|
                \_ ->
                    contextView contextOpened
                        |> Query.fromHtml
                        |> Query.has [ attr "role" "menuitemcheckbox", attr "aria-checked" "true" ]
            ]
        , describe "Klar.SplitButton"
            [ test "the arrow to the right opens a submenu at its first item" <|
                \_ ->
                    splitOpened
                        |> splitKey "ArrowDown"
                        |> splitKey "ArrowRight"
                        |> splitView
                        |> Query.fromHtml
                        |> Query.findAll [ attr "role" "menu" ]
                        |> Query.count (Expect.equal 2)
            , test "Escape in a submenu leaves the menu open" <|
                \_ ->
                    splitOpened
                        |> splitKey "ArrowDown"
                        |> splitKey "ArrowRight"
                        |> splitKey "Escape"
                        |> SplitButton.isOpen
                        |> Expect.equal True
            , test "picking an item in a submenu sends its message" <|
                \_ ->
                    splitOpened
                        |> splitKey "ArrowDown"
                        |> splitKey "ArrowRight"
                        |> splitView
                        |> (\html -> keyOnMenu html "Enter")
                        |> Expect.equal (Ok (Picked "csv"))
            ]
        ]
