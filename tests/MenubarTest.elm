module MenubarTest exposing (suite)

{-| `Klar.Menubar`: the WAI-ARIA menubar keys (roving stop for Tab, arrows between
names and between open menus), the pointer, and the ARIA of the bar.
-}

import Expect
import Html
import Html.Attributes
import Json.Encode as Encode
import Klar.Menu as Menu
import Klar.Menubar as Menubar
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = BarMsg Menubar.Msg
    | Picked String


bar : List (Menubar.Menu Msg)
bar =
    [ Menubar.menu "File"
        [ Menu.item "New order" (Picked "new")
        , Menu.submenu "Export" [ Menu.item "CSV" (Picked "csv") ]
        , Menu.item "Close" (Picked "close")
        ]
    , Menubar.menu "Edit" [ Menu.item "Undo" (Picked "undo"), Menu.item "Redo" (Picked "redo") ]
    , Menubar.menu "View" [ Menu.checkItem "Show archived" False (Picked "archived") ]
    ]


view : Menubar.State -> Query.Single Msg
view state =
    Menubar.view BarMsg [ Menubar.ariaLabel "Order editor", Menubar.menus bar ] state
        |> Query.fromHtml


closed : Menubar.State
closed =
    Menubar.init "bar"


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


pointerEnter : String -> ( String, Encode.Value )
pointerEnter kind =
    Event.custom "pointerenter" (Encode.object [ ( "pointerType", Encode.string kind ) ])


click : Int -> ( String, Encode.Value )
click detail =
    Event.custom "click" (Encode.object [ ( "detail", Encode.int detail ) ])


{-| The message an event on the element sends.
-}
send : List Selector -> ( String, Encode.Value ) -> Menubar.State -> Result String Msg
send selectors event state =
    view state
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult


{-| The state after an event on the element.
-}
after : List Selector -> ( String, Encode.Value ) -> Menubar.State -> Menubar.State
after selectors event state =
    case send selectors event state of
        Ok (BarMsg msg) ->
            Tuple.first (Menubar.update msg state)

        _ ->
            state


name : Int -> List Selector
name index =
    [ Selector.id ("bar-" ++ String.fromInt index ++ "-trigger") ]


popup : Int -> List Selector
popup index =
    [ Selector.id ("bar-" ++ String.fromInt index ++ "-popup") ]


{-| The index of the name that is the stop for Tab.
-}
stopIs : Int -> Menubar.State -> Expect.Expectation
stopIs index state =
    view state
        |> Query.findAll [ Selector.attribute (Html.Attributes.tabindex 0) ]
        |> Expect.all
            [ Query.count (Expect.equal 1)
            , Query.first >> Query.has [ Selector.id ("bar-" ++ String.fromInt index ++ "-trigger") ]
            ]


attr : String -> String -> Html.Attribute msg
attr key value =
    Html.Attributes.attribute key value


{-| The open menu and what it highlights.
-}
openAt : Int -> String -> Menubar.State -> Expect.Expectation
openAt index item state =
    view state
        |> Query.find (popup index)
        |> Query.has [ Selector.attribute (attr "aria-activedescendant" item) ]


suite : Test
suite =
    describe "Klar.Menubar"
        [ describe "the bar"
            [ test "is a named menubar of menuitems that have menus" <|
                \_ ->
                    view closed
                        |> Expect.all
                            [ Query.has [ Selector.attribute (attr "role" "menubar"), Selector.attribute (attr "aria-label" "Order editor") ]
                            , Query.findAll [ Selector.attribute (attr "role" "menuitem"), Selector.attribute (attr "aria-haspopup" "menu") ] >> Query.count (Expect.equal 3)
                            , Query.findAll [ Selector.attribute (attr "aria-expanded" "false") ] >> Query.count (Expect.equal 3)
                            , Query.hasNot [ Selector.attribute (attr "role" "menu") ]
                            ]
            , test "is one stop for Tab: the first name" <|
                \_ -> stopIs 0 closed
            , test "the arrow to the right moves the stop and wraps around" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowRight")
                        |> after (name 1) (keydown "ArrowRight")
                        |> after (name 2) (keydown "ArrowRight")
                        |> stopIs 0
            , test "the arrow to the left from the first goes to the last" <|
                \_ -> closed |> after (name 0) (keydown "ArrowLeft") |> stopIs 2
            , test "Home and End" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "End")
                        |> Expect.all
                            [ stopIs 2
                            , after (name 2) (keydown "Home") >> stopIs 0
                            ]
            , test "a letter goes to the next name that starts with it" <|
                \_ -> closed |> after (name 0) (keydown "v") |> stopIs 2
            , test "focus by Tab or the pointer moves the stop" <|
                \_ -> closed |> after (name 1) Event.focus |> stopIs 1
            ]
        , describe "opening"
            [ test "the arrow down opens the menu at its first item" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> Expect.all
                            [ openAt 0 "bar-0-item-0"
                            , \s -> view s |> Query.find (name 0) |> Query.has [ Selector.attribute (attr "aria-expanded" "true"), Selector.attribute (attr "aria-controls" "bar-0-popup") ]
                            , \s -> Expect.equal True (Menubar.isOpen s)
                            , \s -> view s |> Query.find (popup 0) |> Query.has [ Selector.attribute (attr "aria-labelledby" "bar-0-trigger") ]
                            ]
            , test "the arrow up opens it at its last item" <|
                \_ -> closed |> after (name 1) (keydown "ArrowUp") |> openAt 1 "bar-1-item-1"
            , test "Enter or Space (a click with detail 0) opens it at its first item" <|
                \_ -> closed |> after (name 1) (click 0) |> openAt 1 "bar-1-item-0"
            , test "a pointer click opens it with nothing highlighted, a second click closes it" <|
                \_ ->
                    closed
                        |> after (name 0) (click 1)
                        |> Expect.all
                            [ \s -> view s |> Query.find (popup 0) |> Query.hasNot [ Selector.attribute (attr "aria-activedescendant" "bar-0-item-0") ]
                            , after (name 0) (click 1) >> Menubar.isOpen >> Expect.equal False
                            ]
            , test "picking an item sends its message" <|
                \_ ->
                    closed
                        |> after (name 1) (keydown "ArrowDown")
                        |> send (popup 1) (keydown "Enter")
                        |> Expect.equal (Ok (Picked "undo"))
            , test "the menu has a class while open, so the names sit above the click-away layer" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> view
                        |> Query.has [ Selector.class "klar-menubar--open" ]
            ]
        , describe "between open menus"
            [ test "the arrow to the right on an item without a submenu opens the next menu" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> after (popup 0) (keydown "ArrowRight")
                        |> Expect.all
                            [ openAt 1 "bar-1-item-0"
                            , view >> Query.findAll [ Selector.attribute (attr "role" "menu") ] >> Query.count (Expect.equal 1)
                            , stopIs 1
                            ]
            , test "the arrow to the right on a submenu item opens the submenu instead" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> after (popup 0) (keydown "ArrowDown")
                        |> after (popup 0) (keydown "ArrowRight")
                        |> openAt 0 "bar-0-item-1-0"
            , test "the arrow to the right on the last menu wraps to the first" <|
                \_ ->
                    closed
                        |> after (name 2) (keydown "ArrowDown")
                        |> after (popup 2) (keydown "ArrowRight")
                        |> openAt 0 "bar-0-item-0"
            , test "the arrow to the left at the top level opens the previous menu" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> after (popup 0) (keydown "ArrowLeft")
                        |> openAt 2 "bar-2-item-0"
            , test "the arrow to the left in a submenu closes only the submenu" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> after (popup 0) (keydown "ArrowDown")
                        |> after (popup 0) (keydown "ArrowRight")
                        |> after (popup 0) (keydown "ArrowLeft")
                        |> openAt 0 "bar-0-item-1"
            , test "Escape closes the menu and keeps the stop on its name" <|
                \_ ->
                    closed
                        |> after (name 1) (keydown "ArrowDown")
                        |> after [ Selector.class "klar-layer" ] (keydown "Escape")
                        |> Expect.all
                            [ Menubar.isOpen >> Expect.equal False
                            , stopIs 1
                            ]
            , test "the pointer on another name switches menus while one is open" <|
                \_ ->
                    closed
                        |> after (name 0) (click 1)
                        |> after (name 2) (pointerEnter "mouse")
                        |> Expect.all
                            [ \s -> view s |> Query.find (popup 2) |> Query.has [ Selector.attribute (attr "role" "menu") ]
                            , view >> Query.findAll [ Selector.attribute (attr "role" "menu") ] >> Query.count (Expect.equal 1)
                            ]
            , test "the pointer on a name opens nothing while every menu is closed" <|
                \_ ->
                    closed
                        |> after (name 2) (pointerEnter "mouse")
                        |> Menubar.isOpen
                        |> Expect.equal False
            , test "a finger's tap on another name does not open it on the way (the tap's click does)" <|
                \_ ->
                    closed
                        |> after (name 0) (click 1)
                        |> after (name 2) (pointerEnter "touch")
                        |> view
                        |> Expect.all
                            [ Query.findAll (popup 2) >> Query.count (Expect.equal 0)
                            , Query.findAll (popup 0) >> Query.count (Expect.equal 1)
                            ]
            , test "Escape on a name closes the open menu" <|
                \_ ->
                    closed
                        |> after (name 0) (click 1)
                        |> after (name 1) (keydown "Escape")
                        |> Menubar.isOpen
                        |> Expect.equal False
            , test "triggerId names the name of the open menu" <|
                \_ ->
                    closed
                        |> after (name 2) (keydown "ArrowDown")
                        |> Menubar.triggerId
                        |> Expect.equal "bar-2-trigger"
            , test "with one menu the side arrows do not reopen it" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> Menubar.view BarMsg [ Menubar.menus [ Menubar.menu "File" [ Menu.item "New" (Picked "new"), Menu.item "Open" (Picked "open") ] ] ]
                        |> Query.fromHtml
                        |> Query.find (popup 0)
                        |> Event.simulate (keydown "ArrowRight")
                        |> Event.toResult
                        |> Expect.err
            , test "a menu whose name was taken away is not drawn" <|
                \_ ->
                    closed
                        |> after (name 2) (keydown "ArrowDown")
                        |> Menubar.view BarMsg [ Menubar.menus (List.take 2 bar) ]
                        |> Query.fromHtml
                        |> Query.hasNot [ Selector.attribute (attr "role" "menu") ]
            , test "close closes the open menu" <|
                \_ ->
                    closed
                        |> after (name 0) (keydown "ArrowDown")
                        |> Menubar.close
                        |> Tuple.first
                        |> Menubar.isOpen
                        |> Expect.equal False
            ]
        ]
