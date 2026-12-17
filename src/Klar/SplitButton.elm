module Klar.SplitButton exposing
    ( view
    , State, init, Msg, update, isOpen, open, close, mainId, triggerId
    , Attribute, primary, secondary, ghost, danger, small, large, size, icon, loading, disabled, menuLabel, settings, htmlAttrs
    )

{-| A main action with a few alternatives: a button joined to a small arrow that
opens a menu. "Save" with "Save and close" and "Save as draft" behind the arrow.

Use when: one main action has a few alternatives behind an arrow, such as "Save" and "Save and close".
Do not use when: the actions are equal (as `Klar.ButtonGroup`) or there is no main action (as `Klar.Menu`).
Quick path: `init`, `update`, `view`, `isOpen`

    import Klar.Menu as Menu
    import Klar.SplitButton as SplitButton

    -- model:   saveSplit : SplitButton.State   (SplitButton.init "order-save")

    -- update
    SaveSplitMsg m ->
        let
            ( split, cmd ) =
                SplitButton.update m model.saveSplit
        in
        ( { model | saveSplit = split }, Cmd.map SaveSplitMsg cmd )

    -- view
    SplitButton.view SaveSplitMsg
        [ SplitButton.primary, SplitButton.loading model.saving ]
        { label = "Save"
        , onClick = Save
        , items =
            [ Menu.item "Save and close" SaveAndClose
            , Menu.item "Save as draft" SaveDraft
            , Menu.separator
            , Menu.item "Discard changes" Discard |> Menu.danger
            ]
        }
        model.saveSplit

The main part sends `onClick`, the one message that every split button must
have. The arrow opens a [Klar.Menu](Klar-Menu): the items are made with
`Menu.item`, `Menu.separator`, `Menu.withIcon`, `Menu.danger` and the other
functions of that module (`Menu.checkItem`, `Menu.radioItem` and `Menu.submenu`
too), and picking one sends its own message and closes the menu. The menu is the menu of that module, so it opens below the button with its
right edge level with the button's (it flips above when there is no room), is
never cut off by a table or a dialog, and shuts when the user clicks outside it.
A split button without items has no arrow and looks like an ordinary button, and
the main button stays the same element when items arrive later (remote data), so
it keeps the keyboard focus.

**Keyboard.** The two parts are two buttons in the Tab order. Enter and Space on the
main part send `onClick`; on the arrow they open the menu with the first item
highlighted. `ArrowDown` on either part opens the menu at the first item, and so
does `Alt+ArrowDown` (the key that opens a list in most programs); `ArrowUp` on
the arrow opens it at the last item. The focus moves into the menu: `ArrowDown`
and `ArrowUp` move the highlight, a letter jumps to the next item that starts
with it, Enter or Space picks it, `Home` and `End` jump to the first and last,
`Escape` closes the menu and gives focus back to the arrow, and `Tab` leaves the
menu. Screen readers get a button, and a second button named "More options for
Save" that has a menu (`aria-haspopup`) and says whether it is open
(`aria-expanded`); the arrow shows that name as its tooltip.

While the button is `loading` the main part shows a spinner and does nothing, and
the arrow cannot open the menu; with `disabled` both parts are dimmed and do
nothing. In both cases the parts are `aria-disabled` and stay in the tab order, so
a user who has just picked an item (or pressed the main part) keeps the keyboard
focus. This is the same as `Button.ariaDisabled`, on purpose: neither part gets
the HTML `disabled` attribute, so `element.disabled` is `false` and a test must
check `aria-disabled="true"` (and the class `klar-button--disabled`) instead. A
click, Enter or Space on a disabled main part sends nothing, and on a disabled
arrow they do not open the menu (the handlers are not attached to the main part;
the arrow ignores them and `update` refuses to open); `ArrowDown`, `ArrowUp` and
`Alt+ArrowDown` open nothing either. A menu that is open when this happens stays open and working until it is
closed (`close`, `Escape`, a click outside): the state is never faked. If the
items go away while the menu is open, the empty menu stays until it is closed,
and focus then goes to the main part. The look (`primary`, `secondary`, `ghost`,
`danger`, the sizes) is the look of a [Klar.Button](Klar-Button), and the same for
both parts. Each split button needs a `State` and an id of its own. The built-in
text ("More options for") follows `settings`.

To show the keyboard shortcut of the main action ("Save", Ctrl+S) in a tooltip,
hand `Tooltip.attrs` to `htmlAttrs`, as with a [Klar.Button](Klar-Button).

A dialog opened from the main part or from an item names its opener, so that
focus goes back there when it closes: `mainId` for the main part, `triggerId`
for the arrow.

For two buttons that are separate actions, side by side, use a
[Klar.ButtonGroup](Klar-ButtonGroup); for a menu with no main action
[Klar.Menu](Klar-Menu) itself.


# View

@docs view


# State

@docs State, init, Msg, update, isOpen, open, close, mainId, triggerId


# Attributes

@docs Attribute, primary, secondary, ghost, danger, small, large, size, icon, loading, disabled, menuLabel, settings, htmlAttrs

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Button as Button
import Klar.Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Menu as Menu
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme exposing (Size(..))



-- STATE


{-| The state of one split button: whether its menu is open and which item is
highlighted. Make it with `init` and keep it in your model.
-}
type State
    = State { id : String, menu : Menu.State }


{-| A split button with a closed menu. The `String` is a DOM id that must be
unique on the page; the ids of the main part (`mainId`), the arrow (`triggerId`),
the menu and its items start with it.

    SplitButton.init "order-save"

-}
init : String -> State
init id =
    State { id = id, menu = Menu.init id }


{-| Is the menu open?
-}
isOpen : State -> Bool
isOpen (State state) =
    Menu.isOpen state.menu


{-| The DOM id of the main part. Give it to `Modal.open` (or `ConfirmDialog.open`)
when the main action opens a dialog ("Save..."), so that focus goes back to it
when the dialog closes.
-}
mainId : State -> String
mainId (State state) =
    mainIdOf state.id


{-| The DOM id of the arrow that opens the menu. Give it to `Modal.open` when an
item of the menu opens a dialog.
-}
triggerId : State -> String
triggerId (State state) =
    Menu.triggerId state.menu


mainIdOf : String -> String
mainIdOf id =
    id ++ "-main"


{-| The messages of the split button: opening and closing the menu and moving the
highlight. Wrap it in a constructor of your own message type and hand it to
`update`. The click on the main part is not one of them: it sends your `onClick`.
-}
type Msg
    = MenuMsg { inactive : Bool, noItems : Bool } Menu.Msg
    | OpenFromKey
    | Noop


{-| Handles the menu and moves keyboard focus into it and back to the arrow.
Map its command into your own message with `Cmd.map`. Picking an item does not go
through here: it sends the message of the item.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg ((State state) as current) =
    case msg of
        -- The flags say how the split button was drawn when the message was
        -- made. A message of a loading or disabled one cannot open a menu that is
        -- closed. A menu that closes after its items went away gives focus to the
        -- main part: the arrow is not drawn without items.
        MenuMsg drawn inner ->
            let
                ( menu, cmd ) =
                    Menu.update inner state.menu

                opened =
                    not (Menu.isOpen state.menu) && Menu.isOpen menu

                closed =
                    Menu.isOpen state.menu && not (Menu.isOpen menu)
            in
            if (drawn.inactive || drawn.noItems) && opened then
                ( current, Cmd.none )

            else if drawn.noItems && closed then
                ( State { state | menu = menu }, Internal.focus (mainIdOf state.id) Noop )

            else
                wrap state.id ( menu, cmd )

        -- `Alt+ArrowDown` also reaches this from inside the open menu, where it
        -- must not start the menu over.
        OpenFromKey ->
            if Menu.isOpen state.menu then
                ( current, Cmd.none )

            else
                open current

        Noop ->
            ( current, Cmd.none )


{-| Opens the menu with the first item highlighted and moves keyboard focus into
it, for example from a keyboard shortcut.
-}
open : State -> ( State, Cmd Msg )
open (State state) =
    Menu.open state.menu
        |> wrap state.id


{-| Closes the menu and gives focus back to the arrow. The menu closes by itself
when the user picks an item, clicks outside it or presses `Escape`.
-}
close : State -> ( State, Cmd Msg )
close (State state) =
    Menu.close state.menu
        |> wrap state.id


wrap : String -> ( Menu.State, Cmd Menu.Msg ) -> ( State, Cmd Msg )
wrap id ( menu, cmd ) =
    ( State { id = id, menu = menu }, Cmd.map (MenuMsg { inactive = False, noItems = False }) cmd )



-- ATTRIBUTES


{-| A setting of a split button. Make them with the functions below and pass a
list to `view`; later attributes win over earlier ones. What the button does is in
the arguments of `view`.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type Variant
    = Primary
    | Secondary
    | Ghost


type alias Config msg =
    { variant : Maybe Variant
    , danger : Bool
    , size : Size
    , icon : Maybe Icon
    , loading : Bool
    , disabled : Bool
    , menuLabel : Maybe String
    , settings : Settings
    , htmlAttrs : List (Html.Attribute msg)
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { variant = Nothing
        , danger = False
        , size = Medium
        , icon = Nothing
        , loading = False
        , disabled = False
        , menuLabel = Nothing
        , settings = Settings.default
        , htmlAttrs = []
        }
        attributes


{-| The one main action of a page or dialog: solid blue. Use it once per view.
-}
primary : Attribute msg
primary =
    Attribute (\config -> { config | variant = Just Primary })


{-| The default look: white with a thin gray border.
-}
secondary : Attribute msg
secondary =
    Attribute (\config -> { config | variant = Just Secondary })


{-| A quiet button with no border until the pointer is over it, for toolbars.
-}
ghost : Attribute msg
ghost =
    Attribute (\config -> { config | variant = Just Ghost })


{-| A destructive action. On its own (or with `primary`) the button is solid red;
with `secondary` or `ghost` it keeps that look and only the text (and the border
of a `secondary` button) turns red, exactly as with
[`Button.danger`](Klar-Button#danger).
-}
danger : Attribute msg
danger =
    Attribute (\config -> { config | danger = True })


{-| A compact button, 26px high.
-}
small : Attribute msg
small =
    Attribute (\config -> { config | size = Small })


{-| A large button, 40px high.
-}
large : Attribute msg
large =
    Attribute (\config -> { config | size = Large })


{-| Sets the size from a variable. The default is `Medium` (32px). `small` and
`large` are shorthands.
-}
size : Size -> Attribute msg
size value =
    Attribute (\config -> { config | size = value })


{-| An icon before the text of the main part.
-}
icon : Icon -> Attribute msg
icon value =
    Attribute (\config -> { config | icon = Just value })


{-| While `True` the main part shows a spinner instead of its icon, announces
`aria-busy` and ignores clicks, and the arrow cannot open the menu. Both parts
stay in the tab order (`aria-disabled`, not `disabled`), so a user who has just
picked an item from the menu keeps the keyboard focus. Pass a field of your
model, so the button cannot be clicked twice while a request is on its way.
-}
loading : Bool -> Attribute msg
loading value =
    Attribute (\config -> { config | loading = value })


{-| Turns both parts off: they are dimmed, send nothing and cannot open the menu,
and screen readers hear that they are unavailable (`aria-disabled="true"`). Neither
part has the HTML `disabled` attribute (as `Button.ariaDisabled`), so test it with
`aria-disabled`, not `.disabled`. They stay in the tab order, so a split button
that is disabled while the user is on it keeps the focus. A menu that is open stays open until it is closed. The default is
`False`.
-}
disabled : Bool -> Attribute msg
disabled value =
    Attribute (\config -> { config | disabled = value })


{-| The accessible name of the arrow, which has no text. The default is "More
options for" and the text of the main part ("More options for Save"), in the
language of `settings`. Set it when the default does not fit, for example "Save options".
-}
menuLabel : String -> Attribute msg
menuLabel value =
    Attribute (\config -> { config | menuLabel = Just value })


{-| The settings of the application (`Klar.Settings`): the language of the built-in
text (the accessible name of the arrow) and the keyboard that the
shortcuts of the menu items (`Menu.withShortcut`) are drawn and announced for
(`Settings.withPlatform`: a PC by default, with Ctrl, Alt, Shift, or a Mac, with ⌘ ⌥ ⇧).
The same language is used for the "(opens in a new tab)" text of a `Menu.link`.

    SplitButton.settings model.settings

-}
settings : Settings -> Attribute msg
settings value =
    Attribute (\config -> { config | settings = value })


{-| Raw HTML attributes for the main part, the same escape hatch as
[`Button.htmlAttrs`](Klar-Button#htmlAttrs). Several `htmlAttrs` add up. The
arrow keeps its own tooltip, its accessible name.

The usual use is a [Klar.Tooltip](Klar-Tooltip) that shows the keyboard shortcut
of the main action and announces it (`aria-keyshortcuts`), exactly as on a
`Button`. The tooltip only shows the keys: listen to them with
[Klar.Shortcut](Klar-Shortcut), with the same `Shortcut.Keys`.

    SplitButton.view SaveSplitMsg
        [ SplitButton.primary
        , SplitButton.htmlAttrs
            (Tooltip.attrs
                [ Tooltip.shortcut (Shortcut.mod (Shortcut.char 's'))
                , Tooltip.settings model.settings
                ]
                "Save"
            )
        ]
        { label = "Save", onClick = Save, items = saveItems }
        model.saveSplit

Do not set an `id` here: the main part's id is `mainId`. A `keydown` handler here
is dropped while the menu can open (the main part's own `keydown` opens it with
`ArrowDown`, and an element has one handler per event); page keys belong in
[Klar.Shortcut](Klar-Shortcut).

-}
htmlAttrs : List (Html.Attribute msg) -> Attribute msg
htmlAttrs value =
    Attribute (\config -> { config | htmlAttrs = config.htmlAttrs ++ value })



-- VIEW


{-| The main button and the arrow with its menu. The first argument turns the
messages of the menu into yours. The record is what every split button needs: the
text of the main part, the message it sends, and the items of the menu (see
`Menu.item`).
-}
view :
    (Msg -> msg)
    -> List (Attribute msg)
    -> { label : String, onClick : msg, items : List (Menu.Item msg) }
    -> State
    -> Html msg
view toMsg attributes content (State state) =
    let
        config =
            configure attributes

        inactive =
            config.disabled || config.loading

        noItems =
            List.isEmpty content.items

        -- A menu that is open when its items go away stays (empty) until it is
        -- closed, so that the focus in it is not thrown to the page.
        showArrow =
            not noItems || Menu.isOpen state.menu

        -- the keys that open the menu, when there is a menu that can open
        opensMenu =
            not inactive && not noItems

        look =
            lookOf config

        mainButton =
            Button.view
                (look
                    ++ [ Button.id (mainIdOf state.id)
                       , Button.loading config.loading

                       -- not `disabled`: a part that is turned off while it has focus keeps it
                       , Button.ariaDisabled config.disabled
                       , Button.onClick content.onClick

                       -- the application's attributes first: Elm keeps the last handler
                       -- of an event, so a `keydown` of theirs cannot take ArrowDown away
                       , Button.htmlAttrs config.htmlAttrs
                       , Button.htmlAttrs [ Internal.attrIf opensMenu (Internal.onKeys [ ( "ArrowDown", toMsg OpenFromKey ) ]) ]
                       ]
                    ++ (case config.icon of
                            Just leading ->
                                [ Button.icon leading ]

                            Nothing ->
                                []
                       )
                )
                content.label

        arrowName =
            case config.menuLabel of
                Just name ->
                    name

                Nothing ->
                    Locale.pick (Settings.locale config.settings) { nb = "Flere valg for ", en = "More options for " } ++ content.label
    in
    -- The same element whatever the items are, with the main button first, so that
    -- items that arrive later do not make Elm build the main button again (a
    -- button that has focus would lose it).
    Html.div
        [ Internal.cls
            [ "klar-split"
            , if showArrow then
                ""

              else
                "klar-split--single"
            , if config.size == Medium then
                ""

              else
                "klar-split--" ++ Internal.sizeSuffix config.size
            , if config.loading then
                "klar-split--loading"

              else
                ""
            ]

        -- Alt+ArrowDown from either part (and from inside the open menu, which
        -- `update` ignores).
        , Internal.attrIf opensMenu (Internal.onKeys [ ( "Alt+ArrowDown", toMsg OpenFromKey ) ])
        ]
        [ mainButton
        , if showArrow then
            Menu.view (\inner -> toMsg (MenuMsg { inactive = inactive, noItems = noItems } inner))
                [ Menu.label ""
                , Menu.alignEnd
                , Menu.items content.items
                , Menu.settings config.settings
                , Menu.trigger
                    (look
                        ++ [ Button.ariaLabel arrowName

                           -- Not `disabled`: the arrow may have the focus (the menu gives
                           -- it back after an item is picked), and an element that
                           -- becomes `disabled` throws its focus to the page.
                           , Button.ariaDisabled inactive

                           -- the name is also the tooltip, as on an icon-only button
                           , Button.htmlAttrs [ Attr.attribute "data-tip" arrowName ]
                           ]
                    )
                ]
                state.menu

          else
            Html.text ""
        ]


{-| The look of both parts: the variant, the danger tone and the size, as
`Klar.Button` has them.
-}
lookOf : Config msg -> List (Button.Attribute msg)
lookOf config =
    List.filterMap identity
        [ Maybe.map
            (\variant ->
                case variant of
                    Primary ->
                        Button.primary

                    Secondary ->
                        Button.secondary

                    Ghost ->
                        Button.ghost
            )
            config.variant
        , if config.danger then
            Just Button.danger

          else
            Nothing
        , Just (Button.size config.size)
        ]
