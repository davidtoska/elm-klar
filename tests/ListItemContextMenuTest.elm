module ListItemContextMenuTest exposing (suite)

{-| A row of a `Klar.ListItem` list opens a `Klar.ContextMenu` with
`ListItem.contextMenu`: the list stays `ul > li`, and the handlers sit on the
element of the row that takes the focus.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.ContextMenu as ContextMenu
import Klar.ListItem as ListItem
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Context (ContextMenu.Msg String)
    | Opened


closed : ContextMenu.State String
closed =
    ContextMenu.init "orders-menu"


clickableRow : ContextMenu.State String -> Html Msg
clickableRow state =
    ListItem.view [ ListItem.id "order-1042", ListItem.onClick Opened, ListItem.contextMenu Context state "1042" ] "Order 1042"


plainRow : Html Msg
plainRow =
    ListItem.view [ ListItem.id "order-1043", ListItem.contextMenu Context closed "1043" ] "Order 1043"


{-| The context menu key on a focused element: Chrome sends a `PointerEvent`
with an empty `pointerType`.
-}
contextMenuKey : String -> Encode.Value
contextMenuKey focused =
    Encode.object
        [ ( "pointerType", Encode.string "" )
        , ( "button", Encode.int 0 )
        , ( "shiftKey", Encode.bool False )
        , ( "clientX", Encode.float 40 )
        , ( "clientY", Encode.float 20 )
        , ( "view", Encode.object [ ( "innerWidth", Encode.int 800 ), ( "innerHeight", Encode.int 600 ) ] )
        , ( "target"
          , Encode.object
                [ ( "tagName", Encode.string "BUTTON" )
                , ( "isContentEditable", Encode.bool False )
                , ( "ownerDocument", Encode.object [ ( "activeElement", Encode.object [ ( "id", Encode.string focused ) ] ) ] )
                ]
          )
        ]


fingerDown : Encode.Value
fingerDown =
    Encode.object
        [ ( "pointerType", Encode.string "touch" )
        , ( "clientX", Encode.float 40 )
        , ( "clientY", Encode.float 20 )
        , ( "timeStamp", Encode.float 1000 )
        , ( "view", Encode.object [ ( "innerWidth", Encode.int 800 ), ( "innerHeight", Encode.int 600 ) ] )
        , ( "target", Encode.object [ ( "tagName", Encode.string "BUTTON" ), ( "isContentEditable", Encode.bool False ) ] )
        ]


{-| The `li` of a row, found inside a `ul`, so that its own attributes are
checked and its own handlers are fired (a query on the row itself would also
look at what is inside it).
-}
theLi : Html Msg -> Query.Single Msg
theLi rowHtml =
    Html.ul [] [ rowHtml ]
        |> Query.fromHtml
        |> Query.find [ Selector.tag "li" ]


{-| Sends an event to the `li` of the clickable row (where a right-click on any
part of the row, or the context menu key on its button, arrives) and feeds the
message to `ContextMenu.update`.
-}
after : String -> Encode.Value -> ContextMenu.State String -> Maybe (ContextMenu.State String)
after event value state =
    case
        theLi (clickableRow state)
            |> Event.simulate (Event.custom event value)
            |> Event.toResult
    of
        Ok (Context msg) ->
            Just (Tuple.first (ContextMenu.update msg state))

        _ ->
            Nothing


keyShortcut : Selector.Selector
keyShortcut =
    Selector.attribute (Attr.attribute "aria-keyshortcuts" "Shift+F10")


suite : Test
suite =
    describe "ListItem.contextMenu"
        [ test "the list stays ul > li: every child of the ul is an li" <|
            \_ ->
                ListItem.list [ ListItem.ariaLabel "Orders" ] [ clickableRow closed, plainRow ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "ul" ]
                        , Query.children [] >> Query.count (Expect.equal 2)
                        , Query.children [] >> Query.each (Query.has [ Selector.tag "li" ])
                        , Query.hasNot [ Selector.class "klar-context-area" ]
                        ]
        , describe "a row with onClick: the whole li opens the menu, the button says the key"
            [ test "the button, which has the focus, names the key for a screen reader" <|
                \_ ->
                    clickableRow closed
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "button" ]
                        |> Query.has [ keyShortcut ]
            , test "the li is no tab stop and does not name the key" <|
                \_ ->
                    Html.ul [] [ clickableRow closed ]
                        |> Query.fromHtml
                        |> Expect.all
                            [ -- only the button names the key (elm-test matches a selector list against descendants too)
                              Query.findAll [ keyShortcut ] >> Query.count (Expect.equal 1)
                            , Query.findAll [ Selector.tag "button", keyShortcut ] >> Query.count (Expect.equal 1)
                            , Query.findAll [ Selector.attribute (Attr.tabindex 0) ] >> Query.count (Expect.equal 0)
                            ]
            , test "the handlers are on the li, not twice on the button" <|
                \_ ->
                    clickableRow closed
                        |> Query.fromHtml
                        |> Query.find [ Selector.tag "button" ]
                        |> Event.simulate (Event.custom "contextmenu" (contextMenuKey "order-1042"))
                        |> Event.toResult
                        |> Expect.err
            , test "the context menu key, bubbling up to the li, opens the menu for the row" <|
                \_ ->
                    after "contextmenu" (contextMenuKey "order-1042") closed
                        |> Maybe.andThen ContextMenu.target
                        |> Expect.equal (Just "1042")
            , test "while the menu is open for it, the whole row is tinted" <|
                \_ ->
                    case after "contextmenu" (contextMenuKey "order-1042") closed of
                        Just open ->
                            theLi (clickableRow open)
                                |> Query.has [ Selector.class "klar-context-area--active", Selector.class "klar-list-item" ]

                        Nothing ->
                            Expect.fail "the context menu key did not open the menu"
            , test "the finger that lifts after a long press does not click the row" <|
                \_ ->
                    case after "pointerdown" fingerDown closed of
                        Just pressed ->
                            theLi (clickableRow pressed)
                                |> Event.simulate (Event.custom "touchend" (Encode.object [ ( "timeStamp", Encode.float 1600 ) ]))
                                |> Event.expectPreventDefault

                        Nothing ->
                            Expect.fail "a finger did not start a press"
            , test "a tap still clicks the row" <|
                \_ ->
                    case after "pointerdown" fingerDown closed of
                        Just pressed ->
                            theLi (clickableRow pressed)
                                |> Event.simulate (Event.custom "touchend" (Encode.object [ ( "timeStamp", Encode.float 1100 ) ]))
                                |> Event.toResult
                                |> Expect.err

                        Nothing ->
                            Expect.fail "a finger did not start a press"
            ]
        , describe "a plain row: its li takes the focus"
            [ test "the li is a tab stop and names the key" <|
                \_ ->
                    theLi plainRow
                        |> Query.has [ Selector.id "order-1043", Selector.attribute (Attr.tabindex 0), keyShortcut ]
            , test "the li is named by its title" <|
                \_ ->
                    plainRow
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ Selector.attribute (Attr.attribute "aria-labelledby" "order-1043-title") ]
                            , Query.find [ Selector.id "order-1043-title" ] >> Query.has [ Selector.text "Order 1043" ]
                            ]
            , test "rowAriaLabel names it instead" <|
                \_ ->
                    ListItem.view [ ListItem.id "order-1043", ListItem.rowAriaLabel "Order 1043, shipped", ListItem.contextMenu Context closed "1043" ] "Order 1043"
                        |> theLi
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Order 1043, shipped") ]
            , test "without an id, the title is its aria-label" <|
                \_ ->
                    ListItem.view [ ListItem.contextMenu Context closed "1043" ] "Order 1043"
                        |> theLi
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Order 1043") ]
            , test "a right-click on the li opens the menu" <|
                \_ ->
                    theLi plainRow
                        |> Event.simulate (Event.custom "contextmenu" (contextMenuKey "order-1043"))
                        |> Event.toResult
                        |> Result.map (\_ -> ())
                        |> Expect.equal (Ok ())
            ]
        , test "without it a plain row is no tab stop and has no name of its own" <|
            \_ ->
                ListItem.view [ ListItem.id "order-1" ] "Order 1"
                    |> theLi
                    |> Expect.all
                        [ Query.hasNot [ Selector.attribute (Attr.tabindex 0) ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "aria-labelledby" "order-1-title") ]
                        ]
        , test "content ignores it" <|
            \_ ->
                ListItem.content [ ListItem.contextMenu Context closed "1042" ] "Order 1042"
                    |> Query.fromHtml
                    |> Query.hasNot [ keyShortcut ]
        ]
