module MenuSubmenuTest exposing (suite)

{-| Submenus (`Menu.submenu`): the WAI-ARIA menu keys, the pointer, the ids and
the ARIA of nested menus.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Icon as Icon
import Klar.Menu as Menu
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = MenuMsg Menu.Msg
    | Picked String


entries : List (Menu.Item Msg)
entries =
    [ Menu.item "Edit" (Picked "edit")
    , Menu.submenu "Export"
        [ Menu.item "CSV" (Picked "csv")
        , Menu.item "Excel" (Picked "excel")
        , Menu.submenu "More" [ Menu.item "PDF" (Picked "pdf") ]
        ]
        |> Menu.withIcon Icon.download
    , Menu.submenu "Archive" [ Menu.item "Now" (Picked "now") ] |> Menu.disabledItem
    , Menu.item "Delete" (Picked "delete")
    ]


view : Menu.State -> Query.Single Msg
view state =
    Menu.view MenuMsg [ Menu.label "Actions", Menu.items entries ] state
        |> Query.fromHtml


opened : Menu.State
opened =
    Tuple.first (Menu.open (Menu.init "m"))


keydown : String -> ( String, Encode.Value )
keydown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| The message an event on an element sends.
-}
sent : Selector -> ( String, Encode.Value ) -> Menu.State -> Result String Msg
sent selector event state =
    view state
        |> Query.find [ selector ]
        |> Event.simulate event
        |> Event.toResult


{-| Applies the menu message an event on an element sends; any other result
leaves the state as it is.
-}
on : Selector -> ( String, Encode.Value ) -> Menu.State -> Menu.State
on selector event state =
    case sent selector event state of
        Ok (MenuMsg msg) ->
            Tuple.first (Menu.update msg state)

        _ ->
            state


press : String -> Menu.State -> Menu.State
press key =
    on (Selector.id "m-popup") (keydown key)


keys : List String -> Menu.State -> Menu.State
keys names state =
    List.foldl press state names


attribute : String -> String -> Selector
attribute name value =
    Selector.attribute (Attr.attribute name value)


activeIs : String -> Menu.State -> Expect.Expectation
activeIs id state =
    view state
        |> Query.find [ Selector.id "m-popup" ]
        |> Query.has [ attribute "aria-activedescendant" id ]


suite : Test
suite =
    describe "Klar.Menu submenus"
        [ test "a submenu is a menuitem that has a menu, closed at first" <|
            \_ ->
                view opened
                    |> Query.find [ Selector.id "m-item-1" ]
                    |> Query.has
                        [ attribute "role" "menuitem"
                        , attribute "aria-haspopup" "menu"
                        , attribute "aria-expanded" "false"
                        , Selector.class "klar-icon--download"
                        ]
        , test "its menu is not drawn while it is closed" <|
            \_ ->
                view opened
                    |> Query.findAll [ Selector.id "m-popup-1" ]
                    |> Query.count (Expect.equal 0)
        , test "the arrow to the right opens it at its first item" <|
            \_ ->
                let
                    state =
                        keys [ "ArrowDown", "ArrowRight" ] opened
                in
                Expect.all
                    [ activeIs "m-item-1-0"
                    , \s ->
                        view s
                            |> Query.find [ Selector.id "m-item-1" ]
                            |> Query.has [ attribute "aria-expanded" "true", attribute "aria-controls" "m-popup-1" ]
                    , \s ->
                        view s
                            |> Query.find [ Selector.id "m-popup-1" ]
                            |> Query.has [ attribute "role" "menu", attribute "aria-labelledby" "m-item-1" ]
                    ]
                    state
        , test "Enter and Space on its item open it too" <|
            \_ ->
                Expect.all
                    [ \_ -> activeIs "m-item-1-0" (keys [ "ArrowDown", "Enter" ] opened)
                    , \_ -> activeIs "m-item-1-0" (keys [ "ArrowDown", " " ] opened)
                    ]
                    ()
        , test "the keys move inside the open submenu, and Enter picks its item" <|
            \_ ->
                keys [ "ArrowDown", "ArrowRight", "ArrowDown" ] opened
                    |> sent (Selector.id "m-popup") (keydown "Enter")
                    |> Expect.equal (Ok (Picked "excel"))
        , test "the arrows wrap within the submenu" <|
            \_ ->
                keys [ "ArrowDown", "ArrowRight", "ArrowUp" ] opened
                    |> activeIs "m-item-1-2"
        , test "the arrow to the left closes it and goes back to its item" <|
            \_ ->
                let
                    state =
                        keys [ "ArrowDown", "ArrowRight", "ArrowDown", "ArrowLeft" ] opened
                in
                Expect.all
                    [ activeIs "m-item-1"
                    , \s -> view s |> Query.findAll [ Selector.id "m-popup-1" ] |> Query.count (Expect.equal 0)
                    ]
                    state
        , test "Escape in a submenu closes only the submenu" <|
            \_ ->
                let
                    state =
                        keys [ "ArrowDown", "ArrowRight", "Escape" ] opened
                in
                Expect.all
                    [ \s -> Expect.equal True (Menu.isOpen s)
                    , activeIs "m-item-1"
                    ]
                    state
        , test "the arrow to the left at the top does nothing" <|
            \_ ->
                keys [ "ArrowDown", "ArrowLeft" ] opened
                    |> activeIs "m-item-1"
        , test "the arrow to the right on an action does nothing" <|
            \_ ->
                keys [ "ArrowRight" ] opened
                    |> activeIs "m-item-0"
        , test "a disabled submenu is skipped and does not open" <|
            \_ ->
                let
                    state =
                        keys [ "ArrowDown", "ArrowDown" ] opened
                in
                Expect.all
                    [ activeIs "m-item-3"
                    , \s ->
                        view s
                            |> Query.find [ Selector.id "m-item-2" ]
                            |> Query.has [ attribute "aria-disabled" "true", attribute "aria-expanded" "false" ]
                    ]
                    state
        , test "a submenu in a submenu has its own ids" <|
            \_ ->
                let
                    state =
                        keys [ "ArrowDown", "ArrowRight", "End", "ArrowRight" ] opened
                in
                Expect.all
                    [ activeIs "m-item-1-2-0"
                    , \s -> view s |> Query.find [ Selector.id "m-popup-1-2" ] |> Query.has [ attribute "aria-labelledby" "m-item-1-2" ]
                    , \s -> sent (Selector.id "m-popup") (keydown "Enter") s |> Expect.equal (Ok (Picked "pdf"))
                    ]
                    state
        , test "type-ahead looks in the open submenu" <|
            \_ ->
                keys [ "ArrowDown", "ArrowRight", "e" ] opened
                    |> activeIs "m-item-1-1"
        , test "the pointer opens a submenu with nothing in it highlighted" <|
            \_ ->
                let
                    state =
                        on (Selector.id "m-item-1") Event.mouseEnter opened
                in
                Expect.all
                    [ activeIs "m-item-1"
                    , \s -> view s |> Query.find [ Selector.id "m-popup-1" ] |> Query.findAll [ Selector.class "klar-menu__item--highlighted" ] |> Query.count (Expect.equal 0)
                    ]
                    state
        , test "after the pointer opened a submenu, Enter goes into it and keeps the menu open" <|
            \_ ->
                let
                    hovered =
                        on (Selector.id "m-item-1") Event.mouseEnter opened
                in
                hovered
                    |> press "Enter"
                    |> Expect.all
                        [ activeIs "m-item-1-0"
                        , \s -> Expect.equal True (Menu.isOpen s)
                        ]
        , test "a submenu with nothing to pick is disabled" <|
            \_ ->
                Menu.view MenuMsg [ Menu.label "Actions", Menu.items [ Menu.item "Edit" (Picked "edit"), Menu.submenu "Empty" [] ] ] opened
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "m-item-1" ]
                    |> Query.has [ attribute "aria-disabled" "true", attribute "aria-expanded" "false" ]
        , test "the pointer back on the row of the open submenu keeps its highlight" <|
            \_ ->
                keys [ "ArrowDown", "ArrowRight", "ArrowDown" ] opened
                    |> on (Selector.id "m-item-1") Event.mouseEnter
                    |> activeIs "m-item-1-1"
        , test "a click on a submenu's item opens it, and a click on an item in it sends its message" <|
            \_ ->
                let
                    state =
                        on (Selector.id "m-item-1") Event.click opened
                in
                Expect.all
                    [ \s -> view s |> Query.findAll [ Selector.id "m-popup-1" ] |> Query.count (Expect.equal 1)
                    , \s -> sent (Selector.id "m-item-1-0") Event.click s |> Expect.equal (Ok (Picked "csv"))
                    ]
                    state
        , test "the pointer on an item of the top menu closes the open submenu" <|
            \_ ->
                on (Selector.id "m-item-1") Event.mouseEnter opened
                    |> on (Selector.id "m-item-3") Event.mouseEnter
                    |> view
                    |> Query.findAll [ Selector.id "m-popup-1" ]
                    |> Query.count (Expect.equal 0)
        , test "a menu opened again starts with every submenu closed" <|
            \_ ->
                keys [ "ArrowDown", "ArrowRight" ] opened
                    |> Menu.close
                    |> Tuple.first
                    |> Menu.open
                    |> Tuple.first
                    |> view
                    |> Query.findAll [ Selector.id "m-popup-1" ]
                    |> Query.count (Expect.equal 0)
        ]
