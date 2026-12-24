module MenuSubmenuTest exposing (suite)

{-| Submenus (`Menu.submenu`): the WAI-ARIA menu keys, the pointer, the ids and
the ARIA of nested menus.
-}

import Expect
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Icon as Icon
import Klar.Menu as Menu
import Klar.Menu.Core as Core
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


{-| The number of the last pointer move of the state.
-}
pointerAt : Menu.State -> Int
pointerAt (Core.MenuState state) =
    state.pointerAt


{-| The pointer move that waited, after its pause.
-}
settleWith : Int -> Core.Pointed -> Menu.State -> Menu.State
settleWith counter pointed state =
    Tuple.first (Menu.update (Core.HoverSettled counter pointed) state)


{-| The pause of the last pointer move, which is still the last: the move it
waited for (the item 3 of the top menu, or the row of the second submenu).
-}
settled : Menu.State -> Menu.State
settled ((Core.MenuState s) as state) =
    let
        pointed =
            if s.path == [ 0 ] then
                Core.OnSubmenu [ 1 ]

            else
                Core.OnItem [] 3
    in
    settleWith s.pointerAt pointed state


twoSubmenus : List (Menu.Item Msg)
twoSubmenus =
    [ Menu.submenu "Export" [ Menu.item "CSV" (Picked "csv") ]
    , Menu.submenu "Move to" [ Menu.item "Warehouse A" (Picked "a") ]
    ]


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
        , test "the pointer on an item of the top menu closes the open submenu once it rests there" <|
            \_ ->
                on (Selector.id "m-item-1") Event.mouseEnter opened
                    |> on (Selector.id "m-item-3") Event.mouseEnter
                    |> settled
                    |> Expect.all
                        [ \s -> view s |> Query.findAll [ Selector.id "m-popup-1" ] |> Query.count (Expect.equal 0)
                        , activeIs "m-item-3"
                        ]
        , test "the pointer crossing another row on its way to the submenu leaves the submenu open" <|
            \_ ->
                on (Selector.id "m-item-1") Event.mouseEnter opened
                    |> on (Selector.id "m-item-3") Event.mouseEnter
                    |> view
                    |> Query.findAll [ Selector.id "m-popup-1" ]
                    |> Query.count (Expect.equal 1)
        , test "reaching the submenu drops the move that waited" <|
            \_ ->
                let
                    crossed =
                        on (Selector.id "m-item-1") Event.mouseEnter opened
                            |> on (Selector.id "m-item-3") Event.mouseEnter
                in
                crossed
                    |> on (Selector.id "m-item-1-0") Event.mouseEnter
                    |> settleWith (pointerAt crossed) (Core.OnItem [] 3)
                    |> Expect.all
                        [ \s -> view s |> Query.findAll [ Selector.id "m-popup-1" ] |> Query.count (Expect.equal 1)
                        , activeIs "m-item-1-0"
                        ]
        , test "a key drops the move that waited" <|
            \_ ->
                let
                    crossed =
                        on (Selector.id "m-item-1") Event.mouseEnter opened
                            |> on (Selector.id "m-item-3") Event.mouseEnter
                in
                crossed
                    |> press "ArrowDown"
                    |> settleWith (pointerAt crossed) (Core.OnItem [] 3)
                    |> view
                    |> Query.findAll [ Selector.id "m-popup-1" ]
                    |> Query.count (Expect.equal 1)
        , test "the pointer on another submenu's row waits too, then opens that one" <|
            \_ ->
                let
                    menu s =
                        Menu.view MenuMsg [ Menu.label "Actions", Menu.items twoSubmenus ] s |> Query.fromHtml

                    hover id s =
                        case menu s |> Query.find [ Selector.id id ] |> Event.simulate Event.mouseEnter |> Event.toResult of
                            Ok (MenuMsg msg) ->
                                Tuple.first (Menu.update msg s)

                            _ ->
                                s

                    crossed =
                        opened |> hover "m-item-0" |> hover "m-item-1"
                in
                Expect.all
                    [ \s -> menu s |> Query.findAll [ Selector.id "m-popup-0" ] |> Query.count (Expect.equal 1)
                    , \s -> menu (settled s) |> Query.findAll [ Selector.id "m-popup-0" ] |> Query.count (Expect.equal 0)
                    , \s -> menu (settled s) |> Query.findAll [ Selector.id "m-popup-1" ] |> Query.count (Expect.equal 1)
                    ]
                    crossed
        , test "a move that waited is dropped when the menu closed meanwhile" <|
            \_ ->
                let
                    crossed =
                        on (Selector.id "m-item-1") Event.mouseEnter opened
                            |> on (Selector.id "m-item-3") Event.mouseEnter
                in
                crossed
                    |> Menu.close
                    |> Tuple.first
                    |> settleWith (pointerAt crossed) (Core.OnItem [] 3)
                    |> Menu.isOpen
                    |> Expect.equal False
        , test "an item that arrives above moves neither the highlight nor the open submenu" <|
            \_ ->
                let
                    before =
                        [ Menu.item "Copy" (Picked "copy"), Menu.submenu "Export" [ Menu.item "PDF" (Picked "pdf"), Menu.item "Excel" (Picked "excel") ] ]

                    late =
                        Menu.item "Invite" (Picked "invite") :: before

                    draw items state =
                        Menu.view MenuMsg [ Menu.label "Actions", Menu.items items ] state |> Query.fromHtml

                    pressIn items key state =
                        draw items state
                            |> Query.find [ Selector.id "m-popup" ]
                            |> Event.simulate (keydown key)
                            |> Event.toResult
                            |> (\result ->
                                    case result of
                                        Ok (MenuMsg m) ->
                                            Menu.update m state |> Tuple.first

                                        _ ->
                                            state
                               )

                    enter items state =
                        draw items state
                            |> Query.find [ Selector.id "m-popup" ]
                            |> Event.simulate (keydown "Enter")
                            |> Event.toResult

                    onExport =
                        pressIn before "ArrowDown" opened

                    onExcel =
                        onExport |> pressIn before "ArrowRight" |> pressIn before "ArrowDown"
                in
                Expect.all
                    [ \_ -> draw late onExport |> Query.find [ Selector.id "m-popup" ] |> Query.has [ attribute "aria-activedescendant" "m-item-2" ]
                    , \_ -> draw late onExcel |> Query.findAll [ Selector.id "m-popup-2" ] |> Query.count (Expect.equal 1)
                    , \_ -> enter late onExcel |> Expect.equal (Ok (Picked "excel"))
                    , \_ -> pressIn late "ArrowUp" onExport |> draw late |> Query.find [ Selector.id "m-popup" ] |> Query.has [ attribute "aria-activedescendant" "m-item-1" ]
                    ]
                    ()
        , test "an item that arrives above a menu just opened with the keyboard does not take the highlight" <|
            \_ ->
                let
                    before =
                        [ Menu.item "Copy" (Picked "copy"), Menu.item "Delete" (Picked "delete") ]

                    late =
                        Menu.item "Invite" (Picked "invite") :: before

                    popupEvent items event state =
                        Menu.view MenuMsg [ Menu.label "Actions", Menu.items items ] state
                            |> Query.fromHtml
                            |> Query.find [ Selector.id "m-popup" ]
                            |> Event.simulate event
                            |> Event.toResult

                    focused state =
                        case popupEvent before Event.focus state of
                            Ok (MenuMsg m) ->
                                Tuple.first (Menu.update m state)

                            _ ->
                                state

                    atLast =
                        Tuple.first (Menu.update (Core.OpenWith Core.LastItem) (Menu.init "m"))
                in
                Expect.all
                    [ \_ -> focused opened |> popupEvent late (keydown "Enter") |> Expect.equal (Ok (Picked "copy"))
                    , \_ -> focused atLast |> popupEvent (late ++ [ Menu.item "Archive" (Picked "archive") ]) (keydown "Enter") |> Expect.equal (Ok (Picked "delete"))
                    ]
                    ()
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
