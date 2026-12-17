module MenuLinkTest exposing (suite)

{-| Link items (`Menu.link`): a real `<a role="menuitem" href>` in the menu, which
the browser follows (Enter, a click, Ctrl or the middle button for a new tab).
-}

import Expect exposing (Expectation)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.ContextMenu as ContextMenu
import Klar.Icon as Icon
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Menubar as Menubar
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.SplitButton as SplitButton
import Klar.Table as Table
import Support.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = MenuMsg Menu.Msg
    | BarMsg Menubar.Msg
    | Context (ContextMenu.Msg String)
    | Split SplitButton.Msg
    | TableMsg Table.Msg
    | Picked String


menuId : String
menuId =
    "row-actions"


itemId : Int -> String
itemId index =
    menuId ++ "-item-" ++ String.fromInt index


{-| "Open" 0 (a link), "Archive" 1, "Track" 2 (a link to another site), "Export" 3
(a file), "Invoice" 4 (a disabled link).
-}
entries : List (Menu.Item Msg)
entries =
    [ Menu.link "Open" (Link.internal "/orders/10001") |> Menu.withIcon Icon.externalLink
    , Menu.item "Archive" (Picked "archive")
    , Menu.link "Track" (Link.external "https://example.com/track/10001" |> Maybe.withDefault (Link.internal "/"))
        |> Menu.withHint "Carrier"
    , Menu.link "Export" (Link.download { fileName = "order-10001.csv", mimeType = "text/csv", content = "id\n10001" })
        |> Menu.withShortcut (Shortcut.mod (Shortcut.char 'e'))
        |> Menu.danger
    , Menu.link "Invoice" (Link.internal "/orders/10001/invoice") |> Menu.disabledItem
    ]


draw : List (Menu.Attribute Msg) -> Menu.State -> Html Msg
draw attributes state =
    Menu.view MenuMsg (Menu.label "Actions" :: Menu.items entries :: attributes) state


opened : Menu.State
opened =
    Tuple.first (Menu.open (Menu.init menuId))


{-| The menu with the item at this index highlighted, as the arrow keys leave it.
-}
highlighting : Int -> Menu.State
highlighting index =
    List.foldl (\_ state -> afterKey "ArrowDown" state) opened (List.range 1 index)


afterKey : String -> Menu.State -> Menu.State
afterKey name state =
    draw [] state
        |> Query.fromHtml
        |> Query.find onMenu
        |> Event.simulate (key name)
        |> Event.toResult
        |> (\result ->
                case result of
                    Ok (MenuMsg inner) ->
                        Tuple.first (Menu.update inner state)

                    _ ->
                        state
           )


onMenu : List Selector
onMenu =
    [ attr "role" "menu" ]


row : Int -> List Selector
row index =
    [ Selector.id (itemId index) ]


attr : String -> String -> Selector
attr name value =
    Selector.attribute (Attr.attribute name value)


key : String -> ( String, Encode.Value )
key name =
    keyOn { ctrl = False, shift = False, target = "" } name


{-| A key with modifiers, pressed on the element with this id (`target.id`).
-}
keyOn : { ctrl : Bool, shift : Bool, target : String } -> String -> ( String, Encode.Value )
keyOn { ctrl, shift, target } name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool shift )
            , ( "target", Encode.object [ ( "id", Encode.string target ) ] )
            ]
        )


{-| The state after this message of the menu (anything else leaves it).
-}
step : Menu.State -> Result String Msg -> Menu.State
step state result =
    case result of
        Ok (MenuMsg inner) ->
            Tuple.first (Menu.update inner state)

        _ ->
            state


find : List Selector -> Menu.State -> Query.Single Msg
find selectors state =
    draw [] state |> Query.fromHtml |> Query.find selectors


highlights : Int -> Menu.State -> Expectation
highlights index state =
    find onMenu state |> Query.has [ attr "aria-activedescendant" (itemId index) ]


isMenuMsg : Result String Msg -> Expectation
isMenuMsg result =
    case result of
        Ok (MenuMsg _) ->
            Expect.pass

        other ->
            Expect.fail ("expected a message of the menu, got " ++ Debug.toString other)


suite : Test
suite =
    describe "Klar.Menu.link"
        [ markupTests
        , newTabTests
        , keyTests
        , reuseTests
        ]


{-| "Print" 0 (a page of the application, `newTab`), "Archive" 1 (an action,
`newTab`), "Export" 2 (a file, `newTab`), "Invoice" 3 (a disabled link, `newTab`).
-}
newTabEntries : List (Menu.Item Msg)
newTabEntries =
    [ Menu.link "Print" (Link.internal "/print/orders/10001") |> Menu.newTab
    , Menu.item "Archive" (Picked "archive") |> Menu.newTab
    , Menu.link "Export" (Link.download { fileName = "order-10001.csv", mimeType = "text/csv", content = "id\n10001" }) |> Menu.newTab
    , Menu.link "Invoice" (Link.internal "/orders/10001/invoice") |> Menu.newTab |> Menu.disabledItem
    ]


findNewTab : List (Menu.Attribute Msg) -> Int -> Query.Single Msg
findNewTab attributes index =
    Menu.view MenuMsg (Menu.label "Actions" :: Menu.items newTabEntries :: attributes) opened
        |> Query.fromHtml
        |> Query.find (row index)


newTabTests : Test
newTabTests =
    describe "newTab"
        [ test "a page of the application opens in a new tab, says so to screen readers and is marked with an arrow" <|
            \_ ->
                findNewTab [] 0
                    |> Expect.all
                        [ Query.has [ Selector.tag "a", attr "href" "/print/orders/10001", attr "target" "_blank", attr "rel" "noopener noreferrer" ]
                        , Query.find [ Selector.class "klar-sr-only" ] >> Query.has [ Selector.text "(opens in a new tab)" ]
                        , Query.find [ Selector.class "klar-menu__external" ] >> Query.has [ attr "aria-hidden" "true" ]
                        ]
        , test "the text for screen readers follows the language of settings" <|
            \_ ->
                findNewTab [ Menu.settings (Settings.withLocale Locale.nb Settings.default) ] 0
                    |> Query.find [ Selector.class "klar-sr-only" ]
                    |> Query.has [ Selector.text "(åpnes i en ny fane)" ]
        , test "an action, a file link and a disabled link stay as they are" <|
            \_ ->
                Expect.all
                    (List.map
                        (\index ->
                            \_ ->
                                findNewTab [] index
                                    |> Expect.all
                                        [ Query.hasNot [ attr "target" "_blank" ]
                                        , Query.findAll [ Selector.class "klar-sr-only" ] >> Query.count (Expect.equal 0)
                                        , Query.findAll [ Selector.class "klar-menu__external" ] >> Query.count (Expect.equal 0)
                                        ]
                        )
                        [ 1, 2, 3 ]
                    )
                    ()
        ]


markupTests : Test
markupTests =
    describe "markup"
        [ test "a link item is an <a role=menuitem href> with the item's id, out of the tab order" <|
            \_ ->
                find (row 0) opened
                    |> Expect.all
                        [ Query.has [ Selector.tag "a", attr "role" "menuitem", attr "href" "/orders/10001", Selector.attribute (Attr.tabindex -1) ]
                        , Query.has [ Selector.class "klar-menu__item", Selector.text "Open" ]
                        , Query.hasNot [ attr "target" "_blank" ]
                        ]
        , test "an action stays a div with role menuitem" <|
            \_ -> find (row 1) opened |> Query.has [ Selector.tag "div", attr "role" "menuitem" ]
        , test "withIcon puts the icon before the label of a link" <|
            \_ -> find (row 0) opened |> Query.has [ Selector.class "klar-icon--external-link" ]
        , test "a link to another site opens in a new tab, says so to screen readers and is marked with an arrow" <|
            \_ ->
                find (row 2) opened
                    |> Expect.all
                        [ Query.has [ attr "href" "https://example.com/track/10001", attr "target" "_blank", attr "rel" "noopener noreferrer" ]
                        , Query.find [ Selector.class "klar-sr-only" ] >> Query.has [ Selector.text "(opens in a new tab)" ]
                        , Query.find [ Selector.class "klar-menu__external" ] >> Query.has [ attr "aria-hidden" "true" ]
                        , Query.has [ Selector.class "klar-menu__hint", Selector.text "Carrier" ]
                        ]
        , test "the text for screen readers follows the language of settings" <|
            \_ ->
                draw [ Menu.settings (Settings.withLocale Locale.nb Settings.default) ] opened
                    |> Query.fromHtml
                    |> Query.find (row 2)
                    |> Query.find [ Selector.class "klar-sr-only" ]
                    |> Query.has [ Selector.text "(åpnes i en ny fane)" ]
        , test "a link inside the application has no new-tab text or arrow" <|
            \_ ->
                find (row 0) opened
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-sr-only" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.class "klar-menu__external" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a download link saves its file under the name given, and takes danger and a shortcut" <|
            \_ ->
                find (row 3) opened
                    |> Query.has
                        [ attr "download" "order-10001.csv"
                        , Selector.class "klar-menu__item--danger"
                        , attr "aria-keyshortcuts" "Control+E"
                        ]
        , test "a disabled link has no href, says it is disabled, and Browser.application leaves its click alone" <|
            \_ ->
                find (row 4) opened
                    |> Expect.all
                        [ Query.has [ Selector.tag "a", attr "aria-disabled" "true", attr "target" "_self", Selector.class "klar-menu__item--disabled" ]
                        , Query.hasNot [ attr "href" "/orders/10001/invoice" ]
                        , Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
                        ]
        , test "a click on a disabled link is kept from the layer, so the menu stays open" <|
            \_ ->
                find (row 4) opened
                    |> Event.simulate Event.click
                    |> Event.expectStopPropagation
        , test "a click on a link is the browser's: the link has no click handler of its own" <|
            \_ ->
                find (row 0) opened
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Expect.err
        , test "a click that reaches the layer closes the menu" <|
            \_ ->
                draw [] opened
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-layer" ]
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> isMenuMsg
        ]


keyTests : Test
keyTests =
    describe "keys"
        [ test "the menu opens with a link as its first item highlighted" <|
            \_ -> highlights 0 opened
        , test "the arrow keys move the highlight across links and actions" <|
            \_ -> Expect.all [ \_ -> highlights 1 (highlighting 1), \_ -> highlights 2 (highlighting 2) ] ()
        , test "the disabled link is skipped: ArrowDown from the last link wraps to the first item" <|
            \_ -> highlights 0 (afterKey "ArrowDown" (highlighting 3))
        , test "Enter on a focused link is left to the browser (not prevented) but goes no further than the menu" <|
            \_ ->
                find onMenu opened
                    |> Event.simulate (keyOn { ctrl = False, shift = False, target = itemId 0 } "Enter")
                    |> Expect.all [ Event.expectNotPreventDefault, Event.expectStopPropagation ]
        , test "Enter on the menu itself with a link highlighted moves focus to the link (prevented)" <|
            \_ ->
                find onMenu opened
                    |> Event.simulate (keyOn { ctrl = False, shift = False, target = menuId ++ "-popup" } "Enter")
                    |> Expect.all
                        [ Event.expectPreventDefault
                        , Event.expectStopPropagation
                        , Event.toResult >> isMenuMsg
                        ]
        , test "Ctrl+Enter and Shift+Enter on a link have no handler: the browser opens a tab or a window" <|
            \_ ->
                Expect.all
                    [ \selectors -> draw [] opened |> Query.fromHtml |> Query.find selectors |> Event.simulate (keyOn { ctrl = True, shift = False, target = itemId 0 } "Enter") |> Event.toResult |> Expect.err
                    , \selectors -> draw [] opened |> Query.fromHtml |> Query.find selectors |> Event.simulate (keyOn { ctrl = False, shift = True, target = itemId 0 } "Enter") |> Event.toResult |> Expect.err
                    , \_ -> draw [] opened |> Query.fromHtml |> Query.find [ Selector.class "klar-layer" ] |> Event.simulate (keyOn { ctrl = True, shift = False, target = itemId 0 } "Enter") |> Event.toResult |> Expect.err
                    ]
                    onMenu
        , test "a space typed after a letter goes to type-ahead, not to the link's do-nothing Space" <|
            \_ ->
                find onMenu (afterKey "t" opened)
                    |> Event.simulate (key " ")
                    |> Expect.all [ Event.expectPreventDefault, Event.expectNotStopPropagation ]
        , test "Enter on an action after a link was highlighted picks the action (no stale handler)" <|
            \_ ->
                find onMenu (afterKey "ArrowUp" (highlighting 2))
                    |> Event.simulate (key "Enter")
                    |> Event.expect (Picked "archive")
        , test "the menu that gets focus back from one of its own rows (the pointer moved the highlight) keeps it" <|
            \_ ->
                find onMenu opened
                    |> Event.simulate (Event.custom "focus" (Encode.object [ ( "relatedTarget", Encode.object [ ( "id", Encode.string (itemId 2) ) ] ) ]))
                    |> Event.toResult
                    |> Expect.err
        , test "Enter on a highlighted link is not prevented by the layer either, so the browser follows the link" <|
            \_ ->
                draw [] opened
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-layer" ]
                    |> Event.simulate (key "Enter")
                    |> Event.toResult
                    |> Expect.err
        , test "Enter on a highlighted action still picks it and the layer still closes the menu" <|
            \_ ->
                Expect.all
                    [ \state -> find onMenu state |> Event.simulate (key "Enter") |> Event.expect (Picked "archive")
                    , \state ->
                        draw [] state
                            |> Query.fromHtml
                            |> Query.find [ Selector.class "klar-layer" ]
                            |> Event.simulate (key "Enter")
                            |> Event.expectPreventDefault
                    ]
                    (highlighting 1)
        , test "Space on a highlighted link does nothing: prevented, and kept from the layer" <|
            \_ ->
                find onMenu opened
                    |> Event.simulate (key " ")
                    |> Expect.all [ Event.expectPreventDefault, Event.expectStopPropagation ]
        , test "the menu that gets focus with a link highlighted hands focus to the link" <|
            \_ ->
                find onMenu opened
                    |> Event.simulate Event.focus
                    |> Event.toResult
                    |> isMenuMsg
        , test "the menu that gets focus with an action highlighted keeps it" <|
            \_ ->
                find onMenu (highlighting 1)
                    |> Event.simulate Event.focus
                    |> Event.toResult
                    |> Expect.err
        , test "type-ahead finds a link by its label" <|
            \_ -> highlights 2 (afterKey "t" opened)
        , test "the pointer on a link highlights it" <|
            \_ ->
                find (row 2) opened
                    |> Event.simulate Event.mouseEnter
                    |> Event.toResult
                    |> Result.map
                        (\msg ->
                            case msg of
                                MenuMsg inner ->
                                    Tuple.first (Menu.update inner opened)

                                _ ->
                                    opened
                        )
                    |> Result.map (highlights 2)
                    |> Result.withDefault (Expect.fail "no message")
        ]


reuseTests : Test
reuseTests =
    describe "in other components"
        [ test "a menu of a Menubar draws a link item as a link" <|
            \_ ->
                let
                    bar =
                        [ Menubar.menu "Order"
                            [ Menu.link "Open" (Link.internal "/orders/10001")
                            , Menu.item "Archive" (Picked "archive")
                            ]
                        ]

                    view state =
                        Menubar.view BarMsg [ Menubar.ariaLabel "Order editor", Menubar.menus bar ] state
                            |> Query.fromHtml

                    openedBar =
                        view (Menubar.init "bar")
                            |> Query.find [ Selector.id "bar-0-trigger" ]
                            |> Event.simulate (key "ArrowDown")
                            |> Event.toResult
                            |> (\result ->
                                    case result of
                                        Ok (BarMsg msg) ->
                                            Tuple.first (Menubar.update msg (Menubar.init "bar"))

                                        _ ->
                                            Menubar.init "bar"
                               )
                in
                view openedBar
                    |> Query.find [ Selector.tag "a", attr "role" "menuitem" ]
                    |> Query.has [ attr "href" "/orders/10001", Selector.text "Open" ]
        , test "a ContextMenu draws a link item as a link" <|
            \_ ->
                let
                    draw_ state =
                        Html.div []
                            [ ContextMenu.area Context state { id = "order-row", target = "1042" } [ Html.text "Order 1042" ]
                            , ContextMenu.view Context [] (\_ -> reused) state
                            ]

                    closed =
                        ContextMenu.init "order-context"
                in
                draw_ closed
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-row" ]
                    |> Event.simulate rightClick
                    |> Event.toResult
                    |> Result.map
                        (\msg ->
                            case msg of
                                Context inner ->
                                    expectReusedLink (draw_ (Tuple.first (ContextMenu.update inner closed)))

                                _ ->
                                    Expect.fail "the right click did not open the menu"
                        )
                    |> Result.withDefault (Expect.fail "no message")
        , test "a SplitButton draws a link item as a link" <|
            \_ ->
                SplitButton.view Split [] { label = "Save", onClick = Picked "save", items = reused } (Tuple.first (SplitButton.open (SplitButton.init "order-save")))
                    |> expectReusedLink
        , test "Table.rowActions draws a link item as a link" <|
            \_ ->
                let
                    draw_ state =
                        Table.view TableMsg
                            [ Table.columns [ Table.text (Table.columnId "customer") "Customer" .customer [] ]
                            , Table.remote (Loaded [ { number = "A-1", customer = "Acme Supplies" } ])
                            , Table.rowId Ids.strings .number
                            , Table.ariaLabel "Orders"
                            , Table.rowActions (\_ -> reused)
                            ]
                            state

                    closed =
                        Table.init "orders"
                in
                draw_ closed
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "orders-row-0" ]
                    |> Event.simulate (keyOn { ctrl = False, shift = False, target = "orders-row-0" } "Enter")
                    |> Event.toResult
                    |> Result.map
                        (\msg ->
                            case msg of
                                TableMsg inner ->
                                    expectReusedLink (draw_ (Tuple.first (Table.update inner closed)))

                                _ ->
                                    Expect.fail "Enter on the row did not open its menu"
                        )
                    |> Result.withDefault (Expect.fail "no message")
        , test "a submenu opened with the keyboard highlights its first link after a separator, a heading and a disabled row" <|
            \_ ->
                let
                    entries_ =
                        [ Menu.item "Edit" (Picked "edit")
                        , Menu.submenu "Go to"
                            [ Menu.separator
                            , Menu.heading "Pages"
                            , Menu.link "Customer" (Link.internal "/customers/7") |> Menu.disabledItem
                            , Menu.link "Invoice" (Link.internal "/invoices/7")
                            ]
                        ]

                    draw_ state =
                        Menu.view MenuMsg [ Menu.label "Actions", Menu.items entries_ ] state |> Query.fromHtml

                    onSubmenu =
                        draw_ opened
                            |> Query.find [ Selector.id (menuId ++ "-popup") ]
                            |> Event.simulate (key "ArrowDown")
                            |> Event.toResult
                            |> step opened

                    inSubmenu =
                        draw_ onSubmenu
                            |> Query.find [ Selector.id (menuId ++ "-popup") ]
                            |> Event.simulate (key "ArrowRight")
                            |> Event.toResult
                            |> step onSubmenu
                in
                draw_ inSubmenu
                    |> Expect.all
                        [ Query.find [ Selector.id (menuId ++ "-popup") ] >> Query.has [ attr "aria-activedescendant" (menuId ++ "-item-1-3") ]
                        , Query.find [ Selector.id (menuId ++ "-item-1-3") ] >> Query.has [ Selector.tag "a", attr "href" "/invoices/7" ]

                        -- the menu that gets focus hands it to the link of the submenu
                        , Query.find [ Selector.id (menuId ++ "-popup") ]
                            >> Event.simulate Event.focus
                            >> Event.toResult
                            >> step inSubmenu
                            >> (\after -> draw_ after |> Query.find [ Selector.id (menuId ++ "-popup") ] |> Query.has [ attr "aria-activedescendant" (menuId ++ "-item-1-3") ])
                        ]
        ]


{-| A link and an action, for the components that take menu items.
-}
reused : List (Menu.Item Msg)
reused =
    [ Menu.link "Open" (Link.internal "/orders/10001"), Menu.item "Archive" (Picked "archive") ]


expectReusedLink : Html Msg -> Expectation
expectReusedLink html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.tag "a", attr "role" "menuitem" ]
        |> Query.has [ attr "href" "/orders/10001", Selector.text "Open", Selector.attribute (Attr.tabindex -1) ]


rightClick : ( String, Encode.Value )
rightClick =
    Event.custom "contextmenu"
        (Encode.object
            [ ( "clientX", Encode.float 120 )
            , ( "clientY", Encode.float 80 )
            , ( "view", Encode.object [ ( "innerWidth", Encode.int 1024 ), ( "innerHeight", Encode.int 768 ) ] )
            , ( "currentTarget", Encode.object [ ( "id", Encode.string "order-row" ) ] )
            , ( "button", Encode.int 2 )
            , ( "pointerType", Encode.string "mouse" )
            ]
        )
