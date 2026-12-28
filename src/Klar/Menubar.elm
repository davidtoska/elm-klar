module Klar.Menubar exposing
    ( view
    , State, Msg, init, update, isOpen, close, triggerId
    , Menu, menu
    , Attribute, ariaLabel, menus, settings
    )

{-| A row of menus, as at the top of a desktop application: "File", "Edit",
"View". Each name opens a menu made of the same items as a
[Klar.Menu](Klar-Menu): actions, check and radio items, headings, separators
and submenus.

Use when: a screen has many commands that belong in a few named groups, as in an editor or a designer.
Do not use when: there are a few actions (use `Klar.Menu` or buttons), or the row is navigation between pages (use `Klar.Tabs` or `Klar.SideNav`).
Quick path: `init`, `update`, `view`, `menu`

    import Klar.Menu as Menu
    import Klar.Menubar as Menubar

    -- model:   bar : Menubar.State        (Menubar.init "editor-menus")

    -- update
    MenubarMsg m ->
        let
            ( bar, cmd ) =
                Menubar.update m model.bar
        in
        ( { model | bar = bar }, Cmd.map MenubarMsg cmd )

    -- view
    Menubar.view MenubarMsg
        [ Menubar.ariaLabel "Order editor"
        , Menubar.menus
            [ Menubar.menu "File"
                [ Menu.item "New order" NewOrder
                , Menu.submenu "Export"
                    [ Menu.item "CSV" (Export Csv)
                    , Menu.item "Excel" (Export Excel)
                    ]
                ]
            , Menubar.menu "View"
                [ Menu.checkItem "Show archived" model.showArchived (ShowArchived (not model.showArchived)) ]
            ]
        ]
        model.bar

Picking an item sends the item's own message and closes the menu.

**Keyboard** (the WAI-ARIA menubar pattern). The bar is one stop for `Tab`: the
arrows to the left and right move between the names (and wrap around), `Home`
and `End` go to the first and the last, and typing a letter goes to the next name
that starts with it. `Enter`, `Space` and the arrow down open a menu at its first
item, the arrow up at its last one. In an open menu the keys are those of
`Klar.Menu`, and in addition the arrow to the left (at the top level of the menu)
and the arrow to the right (on an item without a submenu) open the menu beside it.
`Escape` closes the menu and puts focus back on its name; `Tab` closes it and
moves on. While a menu is open, the pointer resting on another name opens that
one instead.

**Screen readers** get a `menubar` named by `ariaLabel`, with a `menuitem` for each
name that has a menu (`aria-haspopup`), expanded or not.

A name whose menu has nothing to pick still opens it (empty): leave such a name
out instead. If an item opens a dialog, name the menu's name as the opener
(`Modal.open (Menubar.triggerId model.bar)`), as with `Klar.Menu`.

The menubar has no built-in text, so there is no language to set: the names
and the items come from your application.


# View

@docs view


# State

@docs State, Msg, init, update, isOpen, close, triggerId


# Menus

@docs Menu, menu


# Attributes

@docs Attribute, ariaLabel, menus, settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Menu as KlarMenu
import Klar.Menu.Core as Core exposing (Highlight(..), MenuMsg, MenuState(..))
import Klar.Menu.Popup as Popup
import Klar.Settings as Settings exposing (Settings)



-- STATE


{-| The state of a menubar: which name has the keyboard and which menu is open.
Create it with `init` and keep it in your model.
-}
type State
    = State
        { id : String

        -- the name that is the bar's stop for Tab
        , current : Int

        -- the menu that the state of `menu` belongs to
        , index : Int
        , menu : MenuState
        }


{-| The messages of the menubar. Wrap it in a constructor of your own message
type and hand it to `update`.
-}
type Msg
    = Focus Int
    | Focused Int
    | Open Int Highlight
    | Toggle Int Highlight
    | Hovered Int
    | Inner Int MenuMsg
    | Dismiss
    | Noop


{-| A menubar with every menu closed. The id must be unique on the page; the ids
of the names and of the menus start with it.
-}
init : String -> State
init id =
    State { id = id, current = 0, index = 0, menu = KlarMenu.init (menuId id 0) }


{-| Is one of the menus open?
-}
isOpen : State -> Bool
isOpen (State state) =
    KlarMenu.isOpen state.menu


{-| Closes the open menu, if any, and gives focus back to its name.
-}
close : State -> ( State, Cmd Msg )
close (State state) =
    let
        ( inner, cmd ) =
            Popup.close state.menu
    in
    ( State { state | menu = inner }, Cmd.map (Inner state.index) cmd )


{-| Moves the keyboard between the names, opens and closes the menus, and moves
the highlight in the open one. Picking an item does not go through here: it
sends the message of the item.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg ((State state) as current) =
    case msg of
        Focus index ->
            ( State { state | current = index }, Internal.focus (nameId state.id index) Noop )

        Focused index ->
            ( State { state | current = index }, Cmd.none )

        Open index target ->
            openAt index target current

        Toggle index target ->
            if KlarMenu.isOpen state.menu && state.index == index then
                close current

            else
                openAt index target current

        -- The pointer switches menus only while one is open, as in a desktop
        -- application; the keyboard focus goes with the menu.
        Hovered index ->
            if KlarMenu.isOpen state.menu && state.index /= index then
                openAt index NoItem current

            else
                ( current, Cmd.none )

        Inner index inner ->
            if index == state.index then
                let
                    ( menuState, cmd ) =
                        Popup.update inner state.menu
                in
                ( State { state | menu = menuState }, Cmd.map (Inner index) cmd )

            else
                ( current, Cmd.none )

        Dismiss ->
            close current

        Noop ->
            ( current, Cmd.none )


openAt : Int -> Highlight -> State -> ( State, Cmd Msg )
openAt index target (State state) =
    let
        ( menuState, cmd ) =
            Core.openWith target (KlarMenu.init (menuId state.id index))
    in
    ( State { state | current = index, index = index, menu = menuState }, Cmd.map (Inner index) cmd )


{-| The DOM id of the name of the menu that is open, or was open last. Give it to
`Modal.open` (or `Drawer.open`, `ConfirmDialog.open`) when an item opens a
dialog, so that focus goes back to that name when the dialog closes.

    OpenExportDialog ->
        ( { model | export = Modal.open (Menubar.triggerId model.bar) model.export }, Cmd.none )

-}
triggerId : State -> String
triggerId (State state) =
    nameId state.id state.index


menuId : String -> Int -> String
menuId id index =
    id ++ "-" ++ String.fromInt index


{-| The name of a menu is the button of that menu (`Klar.Menu.triggerId`).
-}
nameId : String -> Int -> String
nameId id index =
    Core.triggerIdOf (menuId id index)



-- MENUS


{-| One name of the bar and the menu it opens. The items are those of
[Klar.Menu](Klar-Menu).
-}
type Menu msg
    = Menu String (List (Popup.Item msg))


{-| A name and its items: `Menubar.menu "File" [ Menu.item "New order" NewOrder ]`.
Keep the names to one short word where you can.
-}
menu : String -> List (KlarMenu.Item msg) -> Menu msg
menu =
    Menu



-- ATTRIBUTES


{-| A setting of a menubar. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { label : String
    , menus : List (Menu msg)
    , settings : Settings
    }


{-| The name of the bar for screen readers, such as "Order editor"; it is not
shown. Every menubar needs one.
-}
ariaLabel : String -> Attribute msg
ariaLabel text =
    Attribute (\config -> { config | label = text })


{-| The menus, from left to right.
-}
menus : List (Menu msg) -> Attribute msg
menus value =
    Attribute (\config -> { config | menus = value })


{-| The settings of the application (`Klar.Settings`): the keyboard that the
shortcuts of `Menu.withShortcut` are drawn and announced for, and the language of
the "(opens in a new tab)" text of a `Menu.link`.
-}
settings : Settings -> Attribute msg
settings value =
    Attribute (\config -> { config | settings = value })



-- VIEW


{-| The bar and, while one is open, its menu; `toMsg` wraps the messages of the
menubar.
-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes (State state) =
    let
        config =
            List.foldl (\(Attribute change) acc -> change acc)
                { label = "", menus = [], settings = Settings.default }
                attributes

        count =
            List.length config.menus

        -- the stop for Tab is a name that exists
        stop =
            if state.current < count then
                state.current

            else
                0

        openIndex =
            if KlarMenu.isOpen state.menu && state.index < count then
                Just state.index

            else
                Nothing

        names =
            List.indexedMap (\index (Menu name _) -> ( index, name )) config.menus
    in
    Html.div
        [ Internal.cls
            [ "klar-menubar"
            , if openIndex /= Nothing then
                "klar-menubar--open"

              else
                ""
            ]
        , Attr.attribute "role" "menubar"
        , Internal.attrIf (config.label /= "") (Attr.attribute "aria-label" config.label)
        ]
        (List.indexedMap
            (\index (Menu name entries) ->
                viewMenu toMsg
                    { id = state.id
                    , index = index
                    , count = count
                    , name = name
                    , entries = entries
                    , isStop = index == stop
                    , isOpen = openIndex == Just index
                    , anyOpen = openIndex /= Nothing
                    , names = names
                    , settings = config.settings
                    }
                    state.menu
            )
            config.menus
        )


type alias MenuView msg =
    { id : String
    , index : Int
    , count : Int
    , name : String
    , entries : List (Popup.Item msg)
    , isStop : Bool
    , isOpen : Bool
    , anyOpen : Bool
    , names : List ( Int, String )
    , settings : Settings
    }


viewMenu : (Msg -> msg) -> MenuView msg -> MenuState -> Html msg
viewMenu toMsg m menuState =
    let
        previous =
            modBy m.count (m.index - 1)

        next =
            modBy m.count (m.index + 1)
    in
    Html.div [ Internal.cls [ "klar-anchor", "klar-menubar__menu" ], Attr.attribute "role" "none" ]
        [ Html.button
            [ Internal.cls
                [ "klar-menubar__item"
                , if m.isOpen then
                    "klar-menubar__item--open"

                  else
                    ""
                ]
            , Attr.type_ "button"
            , Attr.id (nameId m.id m.index)
            , Attr.attribute "role" "menuitem"
            , Attr.attribute "aria-haspopup" "menu"
            , Attr.attribute "aria-expanded"
                (if m.isOpen then
                    "true"

                 else
                    "false"
                )
            , Internal.attrIf m.isOpen (Attr.attribute "aria-controls" (Core.popupId (menuId m.id m.index)))
            , Attr.tabindex
                (if m.isStop then
                    0

                 else
                    -1
                )
            , Events.onFocus (toMsg (Focused m.index))
            , Event.on "click" (nameClick toMsg m.index)
            , Event.on "pointerenter" (mouseOnly (toMsg (Hovered m.index)))
            , Event.preventDefaultOn "keydown" (nameKeys toMsg m)
            ]
            [ Html.text m.name ]
        , if m.isOpen then
            Popup.viewPopup (\inner -> toMsg (Inner m.index inner))
                { items = m.entries
                , alignEnd = False
                , settings = m.settings
                , sideKeys =
                    if m.count > 1 then
                        Just { previous = toMsg (Open previous FirstItem), next = toMsg (Open next FirstItem) }

                    else
                        Nothing
                }
                menuState

          else
            Html.text ""
        ]


{-| Only a mouse rests on a name: a finger's tap also sends a `pointerenter`, which
would open the menu just before the tap's click closes it again.
-}
mouseOnly : msg -> Decoder msg
mouseOnly msg =
    Decode.field "pointerType" Decode.string
        |> Decode.andThen
            (\kind ->
                if kind == "mouse" then
                    Decode.succeed msg

                else
                    Decode.fail "not a mouse"
            )


{-| A click made with the keyboard (`detail` 0) opens the menu at its first item,
a click with the pointer with nothing highlighted; a click on the name of the
open menu closes it.
-}
nameClick : (Msg -> msg) -> Int -> Decoder msg
nameClick toMsg index =
    Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 1 ]
        |> Decode.map
            (\detail ->
                toMsg
                    (Toggle index
                        (if detail == 0 then
                            FirstItem

                         else
                            NoItem
                        )
                    )
            )


nameKeys : (Msg -> msg) -> MenuView msg -> Decoder ( msg, Bool )
nameKeys toMsg m =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                if event.ctrl || event.meta || event.alt || event.shift then
                    Decode.fail "a key with a modifier"

                else
                    case event.key of
                        "Escape" ->
                            if m.anyOpen then
                                Decode.succeed ( toMsg Dismiss, True )

                            else
                                Decode.fail "nothing to close"

                        "ArrowRight" ->
                            Decode.succeed ( toMsg (Focus (modBy m.count (m.index + 1))), True )

                        "ArrowLeft" ->
                            Decode.succeed ( toMsg (Focus (modBy m.count (m.index - 1))), True )

                        "Home" ->
                            Decode.succeed ( toMsg (Focus 0), True )

                        "End" ->
                            Decode.succeed ( toMsg (Focus (m.count - 1)), True )

                        "ArrowDown" ->
                            Decode.succeed ( toMsg (Open m.index FirstItem), True )

                        "ArrowUp" ->
                            Decode.succeed ( toMsg (Open m.index LastItem), True )

                        _ ->
                            if String.length event.key == 1 && event.key /= " " then
                                case nextNamed event.key m of
                                    Just index ->
                                        Decode.succeed ( toMsg (Focus index), True )

                                    Nothing ->
                                        Decode.fail "no name starts with it"

                            else
                                Decode.fail "not a key of the menubar"
            )


{-| The next name after this one that starts with the letter, wrapping around.
-}
nextNamed : String -> MenuView msg -> Maybe Int
nextNamed letter m =
    let
        wanted =
            String.toLower letter

        ordered =
            List.drop (m.index + 1) m.names ++ List.take (m.index + 1) m.names
    in
    ordered
        |> List.filter (\( _, name ) -> String.startsWith wanted (String.toLower (String.trim name)))
        |> List.head
        |> Maybe.map Tuple.first
