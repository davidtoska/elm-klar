module Klar.Popover exposing
    ( view
    , State, Msg, init, setInitialFocus, update, isOpen
    , open, close, toggle
    , Attribute, icon, iconOnly, trigger, customTrigger
    , title, closeButton, width, alignEnd, noPadding
    , settings
    )

{-| A small panel anchored to a button, with any content: a quick filter, a few
settings, a short form, an explanation with a link.

Use when: a small panel next to a button must hold any content, such as a quick filter or a few settings, and stay open while the user works in it.
Do not use when: you only need a list of actions (use `Klar.Menu`) or the work needs the full attention of the user (use `Klar.Modal`).
Quick path: `init`, `update`, `view`, `open`, `close`, `isOpen`

    -- model:   popover : Popover.State
    --          (Popover.init "filter-popover" |> Popover.setInitialFocus [ "filter-customer" ])

    -- update
    PopoverMsg m ->
        let
            ( popover, cmd ) =
                Popover.update m model.popover
        in
        ( { model | popover = popover }, Cmd.map PopoverMsg cmd )

    ApplyFilter ->
        let
            ( popover, cmd ) =
                Popover.close model.popover
        in
        ( { model | popover = popover }
        , Cmd.batch [ loadOrders model.customer, Cmd.map PopoverMsg cmd ]
        )

    -- view
    Popover.view PopoverMsg
        [ Popover.icon Icon.filter
        , Popover.title "Quick filter"
        , Popover.closeButton
        ]
        model.popover
        "Filter"
        [ TextInput.view
            [ TextInput.id "filter-customer"
            , TextInput.label "Customer"
            , TextInput.value model.customer
            , TextInput.onInput CustomerChanged
            ]
        , Button.view [ Button.primary, Button.onClick ApplyFilter ] "Apply"
        ]

The button opens the panel with a click, `Enter`, `Space` or `ArrowDown`. Where
the browser supports CSS anchor positioning, the panel is drawn next to the
button, is never clipped by a table or a dialog, flips above the button when
there is no room below, and is moved sideways into the window when it fits on neither
side of the button (a wide panel on a phone). A panel too tall for the room above and the
room below is moved over the button, so all of it is in the window. Other browsers get
plain positioning. Clicks inside the
panel do not close it, and neither does selecting text in it with a drag that
ends outside. A click outside, `Escape` or the close button do, and
focus returns to the button. `Tab` out of the panel closes it too, and focus
goes where the user was heading. `Escape` pressed in a select or a menu that is
open inside the panel closes only that popup. The panel also leaves alone an
`Escape` that a control in it handled and prevented the default of (a field of
your own that clears its text with `Html.Events.preventDefaultOn`, say), and one
that ends an IME composition. If the element that has focus in the panel is removed or
disabled (an "Apply" that becomes "Applying ..."), focus moves to the panel, so that
`Escape` and `Tab` keep working. [Klar.Modal](Klar-Modal) describes these rules,
shared by all popups and dialogs, in one place.

The label (`"Filter"` above) is a required argument of `view`: it is the text of
the button, or the name of an `iconOnly` button, and it names the panel when the
panel has no `title`. The panel is announced as a dialog. The only built-in text
is the label of the close button; it follows `settings`.
If a button in the panel opens a dialog, give the dialog to
[`Overlay.host`](Klar-Overlay#host): the page is then `inert`, so closing the panel,
which gives focus back to its button, cannot take focus away from the dialog.


# View

@docs view


# State

@docs State, Msg, init, setInitialFocus, update, isOpen


# Opening and closing

The button opens and closes the panel by itself. These functions are for the
rest: closing the panel when the work in it is done, or opening it from a
keyboard shortcut.

@docs open, close, toggle


# The button

@docs Attribute, icon, iconOnly, trigger, customTrigger


# The panel

@docs title, closeButton, width, alignEnd, noPadding


# Texts

@docs settings

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.ChoicePopup as ChoicePopup
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay.Focus as Focus
import Klar.Settings as Settings exposing (Settings)
import Task



-- STATE


{-| The state of one popover: whether its panel is open. Create it with `init`,
keep it in your model, and change it with `open`, `close`, `toggle` and
`update`.
-}
type State
    = State
        { id : String
        , open : Bool

        -- Where focus goes when the panel opens (the first that exists).
        , focus : List String

        -- The last press of the pointer began inside the panel: the click that
        -- ends a text selection dragged out of the panel lands on the layer, and
        -- must not close it.
        , pressedInside : Bool

        -- The DOM id of the button, as the last click on it reported (a Button.id of
        -- the application, or `<id>-trigger`): where focus returns when the panel closes.
        , trigger : String

        -- It has been open: from then on it draws the lookout that tells where focus is
        -- when it closes.
        , used : Bool
        }


{-| A closed popover. The id must be unique on the page; the ids of the button
and of the panel start with it.
-}
init : String -> State
init id =
    State { id = id, open = False, focus = [], pressedInside = False, trigger = triggerId id, used = False }


{-| The ids of elements inside the panel that get focus when it opens, the first
one that exists: a search field, the first field of a short form. The button,
`open` and `toggle` all use them. Without it (the default) the panel itself gets
focus. Set it once, when you create the state:

    Popover.init "filter-popover" |> Popover.setInitialFocus [ "filter-customer" ]

-}
setInitialFocus : List String -> State -> State
setInitialFocus ids (State state) =
    State { state | focus = ids }


{-| Is the panel open? It follows the user (the button, a click outside the panel,
`Escape`) as well as your calls to `open` and `close`.
-}
isOpen : State -> Bool
isOpen (State state) =
    state.open


{-| The messages of the popover (opening, closing, focus). Wrap it in a
constructor of your own message type, such as `PopoverMsg Popover.Msg`, and hand
it to `update`.
-}
type Msg
    = Toggle String
    | Seen String
    | Close
    | Pressed Bool
    | Dismiss
    | CloseQuiet
    | Lost
    | Nowhere (List String)
    | FocusPanel
    | Noop


{-| Handles opening, closing and focus. Map its command into your own message
with `Cmd.map`.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg ((State state) as current) =
    case msg of
        Toggle seen ->
            toggle
                (if seen == "" then
                    current

                 else
                    State { state | trigger = seen }
                )

        Seen seen ->
            ( if seen == "" then
                current

              else
                State { state | trigger = seen }
            , Cmd.none
            )

        Close ->
            close current

        Pressed inside ->
            ( State { state | pressedInside = inside }, Cmd.none )

        Dismiss ->
            -- A click on the layer: outside the panel, unless the press that began
            -- it was inside (a text selection that ended outside).
            if state.pressedInside then
                ( State { state | pressedInside = False }, Cmd.none )

            else
                close current

        CloseQuiet ->
            ( State { state | open = False, pressedInside = False }, Cmd.none )

        Lost ->
            -- The element that had focus in the panel was removed or disabled, and
            -- focus fell to the page, where `Escape` no longer reaches the panel.
            -- Look again first: a panel or a dialog that closed inside this one is
            -- giving focus back to its button in here.
            ( current
            , if state.open then
                Focus.look state.id (Internal.focusFirstTask [ popupId state.id ]) Noop

              else
                Cmd.none
            )

        Nowhere ids ->
            -- The answer to `Focus.look`: nothing has focus.
            ( current
            , if state.open then
                Internal.focusFirst ids Noop

              else
                Focus.giveBackNow ids |> Task.attempt (\_ -> Noop)
            )

        FocusPanel ->
            ( current
            , if state.open then
                Internal.focusFirst [ popupId state.id ] Noop

              else
                Cmd.none
            )

        Noop ->
            ( current, Cmd.none )


{-| Opens the panel and moves focus into it, as the button does: to the first
element of `setInitialFocus` that exists, or else to the panel itself.
-}
open : State -> ( State, Cmd Msg )
open (State state) =
    ( State { state | open = True, pressedInside = False, used = True }
    , Internal.focusFirst (state.focus ++ [ popupId state.id ]) Noop
    )


{-| Closes the panel and gives focus back to its button. Call it from a button
inside the panel when the work is done, such as "Apply". Focus that the same update moved
to an element outside the panel stays there (see [`Modal.close`](Klar-Modal#close)).
-}
close : State -> ( State, Cmd Msg )
close (State state) =
    ( State { state | open = False, pressedInside = False }
    , if state.open then
        Focus.look state.id (Focus.giveBack [ state.trigger ]) Noop

      else
        Cmd.none
    )


{-| Opens the panel if it is closed (focus moves in as with `open`), closes it if
it is open (focus goes back to the button).
-}
toggle : State -> ( State, Cmd Msg )
toggle ((State state) as current) =
    if state.open then
        close current

    else
        open current


maybeList : (a -> b) -> Maybe a -> List b
maybeList change maybe =
    case maybe of
        Just value ->
            [ change value ]

        Nothing ->
            []


triggerId : String -> String
triggerId id =
    id ++ "-trigger"


popupId : String -> String
popupId id =
    id ++ "-popup"


titleId : String -> String
titleId id =
    id ++ "-title"



-- ATTRIBUTES


{-| A setting of a popover. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type alias Config msg =
    { icon : Maybe Icon
    , iconOnly : Bool
    , triggerAttrs : List (Button.Attribute msg)
    , custom : Maybe (List (Html.Attribute msg) -> Html msg)
    , title : Maybe String
    , closeButton : Bool
    , alignEnd : Bool
    , width : Int
    , padding : Bool
    , locale : Locale
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { icon = Nothing
        , iconOnly = False
        , triggerAttrs = []
        , custom = Nothing
        , title = Nothing
        , closeButton = False
        , alignEnd = False
        , width = 320
        , padding = True
        , locale = Locale.default
        }
        attributes


{-| An icon on the button, before the label.
-}
icon : Icon -> Attribute msg
icon value =
    Attribute (\config -> { config | icon = Just value })


{-| The button shows only its icon (three dots if you give no `icon`), and the
label of `view` becomes its accessible name.

    Popover.view HelpMsg [ Popover.icon Icon.help, Popover.iconOnly ] model.help "What is priority?" [ explanation ]

-}
iconOnly : Attribute msg
iconOnly =
    Attribute (\config -> { config | iconOnly = True })


{-| Style the button: `Popover.trigger [ Button.ghost, Button.small ]`. The
attributes add up when you use it more than once. It has no effect with
`customTrigger`.

The id of the button is `<id>-trigger`, where `<id>` is the one given to
`Popover.init`, unless the list has a `Button.id`: then the button keeps that id
(`Popover.trigger [ Button.id "bell-button" ]`) and focus returns to it when the
panel closes. The popover learns that id when the button first gets focus or a click,
so a panel opened with `open` before the user has reached the button returns focus to
the page start.

-}
trigger : List (Button.Attribute msg) -> Attribute msg
trigger value =
    Attribute (\config -> { config | triggerAttrs = config.triggerAttrs ++ value })


{-| Use your own element as the button. The function receives the attributes it
must put on that element (`id`, `aria-haspopup`, `aria-expanded`, the click
handler and the `ArrowDown` handler); without them the panel cannot open and
focus cannot return to the element. Your element shows its own text; the label of
`view` still names the panel when it has no `title`.

    Popover.customTrigger (\attrs -> Button.view [ Button.htmlAttrs attrs ] "Filter")

-}
customTrigger : (List (Html.Attribute msg) -> Html msg) -> Attribute msg
customTrigger value =
    Attribute (\config -> { config | custom = Just value })


{-| A heading in the panel; it is also the accessible name of the panel, instead
of the label.
-}
title : String -> Attribute msg
title value =
    Attribute (\config -> { config | title = Just value })


{-| A close button in the header of the panel. Its label follows `settings`. The
header is shown when the panel has a `title` or a close button.
-}
closeButton : Attribute msg
closeButton =
    Attribute (\config -> { config | closeButton = True })


{-| Align the right edge of the panel with the right edge of the button, so that
the panel extends to the left. Use it for a button near the right edge of the
window. A panel that does not fit that way takes the other side, or is moved into the
window, so the same setting works on a phone.
-}
alignEnd : Attribute msg
alignEnd =
    Attribute (\config -> { config | alignEnd = True })


{-| Width of the panel in pixels. The default is 320. The panel is never wider
than 520px or the window (with 8px free on each side), so there is no need to follow the
width of the window.
-}
width : Int -> Attribute msg
width value =
    Attribute (\config -> { config | width = value })


{-| No padding around the content, for lists and tables that go edge to edge.
Content taller than 70% of the window (at most 520px) scrolls.
-}
noPadding : Attribute msg
noPadding =
    Attribute (\config -> { config | padding = False })


{-| The settings of the application (`Klar.Settings`), which give the language of the built-in text, which is the label of the close button
("Close" by default). The default language is
[`Locale.default`](Klar-Locale#default), which is English.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- VIEW


{-| The button labelled `label` and, while open, the panel with `content`. The
label is the text of the button (its accessible name with `iconOnly`), and it
names the panel when the panel has no `title`. `toMsg` wraps the messages of the
popover. The content is laid out in a column, one item below the other.
-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> String -> List (Html msg) -> Html msg
view toMsg attributes (State state) label content =
    let
        config =
            configure attributes

        triggerAttributes =
            [ Attr.attribute "aria-haspopup" "dialog"
            , Attr.attribute "aria-expanded"
                (if state.open then
                    "true"

                 else
                    "false"
                )
            , Internal.attrIf state.open (Attr.attribute "aria-controls" (popupId state.id))
            , Event.on "click" (Decode.map (toMsg << Toggle) buttonId)
            , Event.on "focus" (Decode.map (toMsg << Seen) buttonId)
            , Internal.onKeys [ ( "ArrowDown", toMsg (Toggle "") ) ]
            ]

        triggerView =
            case config.custom of
                Just build ->
                    build (Attr.id (triggerId state.id) :: triggerAttributes)

                Nothing ->
                    if config.iconOnly then
                        Button.iconOnly
                            (Button.id (triggerId state.id) :: config.triggerAttrs ++ [ Button.htmlAttrs triggerAttributes ])
                            (Maybe.withDefault Icon.moreHorizontal config.icon)
                            label

                    else
                        Button.view
                            (maybeList Button.icon config.icon
                                ++ (Button.id (triggerId state.id) :: config.triggerAttrs)
                                ++ [ Button.htmlAttrs triggerAttributes ]
                            )
                            label
    in
    Html.div [ Internal.cls [ "klar-anchor", "klar-popover" ] ]
        [ triggerView
        , if state.open then
            viewPanel toMsg config state.id label content

          else
            Html.text ""
        , Internal.viewIf state.used
            (Focus.lookout Focus.Idle
                state.id
                [ if state.open then
                    popupId state.id

                  else
                    state.trigger
                ]
                (Nowhere >> toMsg)
            )
        ]


{-| The DOM id of the element a handler is on (the button).
-}
buttonId : Decode.Decoder String
buttonId =
    Decode.oneOf [ Decode.at [ "currentTarget", "id" ] Decode.string, Decode.succeed "" ]


viewPanel : (Msg -> msg) -> Config msg -> String -> String -> List (Html msg) -> Html msg
viewPanel toMsg config id label content =
    let
        hasHeader =
            config.title /= Nothing || config.closeButton
    in
    Html.div
        [ Internal.cls [ "klar-layer" ]

        -- Where each press begins, without taking over the press (text selection,
        -- focus): the click that follows closes the panel only if it began outside.
        -- A press outside the panel while a list in it (a Select, a MultiSelect)
        -- is open closes only that list: the press keeps focus in the list, and
        -- the click moves it to the panel. The next press closes the panel.
        , Event.preventDefaultOn "mousedown"
            (Decode.map2 (\inside listOpen -> ( toMsg (Pressed inside), listOpen && not inside ))
                (Decode.field "target" (Focus.isInside (popupId id)))
                ChoicePopup.listOpenInside
            )
        , Event.on "click"
            (ChoicePopup.listOpenInside
                |> Decode.map
                    (\listOpen ->
                        if listOpen then
                            toMsg FocusPanel

                        else
                            toMsg Dismiss
                    )
            )
        , Event.preventDefaultOn "keydown" (Focus.escape (popupId id) (toMsg Close))
        ]
        [ Html.div
            ([ Internal.cls
                [ "klar-popup"
                , "klar-popover__popup"
                , if config.alignEnd then
                    "klar-popup--end"

                  else
                    ""
                ]
             , Attr.id (popupId id)
             , Attr.tabindex -1
             , Attr.attribute "role" "dialog"
             , Internal.styleVars [ ( "width", Internal.px config.width ) ]
             , Internal.onClickStop (toMsg Noop)
             , focusLeft (popupId id) (toMsg CloseQuiet)
             ]
                ++ (case config.title of
                        Just _ ->
                            [ Attr.attribute "aria-labelledby" (titleId id) ]

                        Nothing ->
                            [ Attr.attribute "aria-label" label ]
                   )
            )
            [ Internal.viewIf hasHeader
                (Html.div [ Internal.cls [ "klar-popover__header" ] ]
                    [ Html.div [ Internal.cls [ "klar-popover__title" ], Attr.id (titleId id) ]
                        [ Html.text (Maybe.withDefault "" config.title) ]
                    , Internal.viewIf config.closeButton
                        (Button.iconOnly
                            [ Button.ghost, Button.small, Button.onClick (toMsg Close) ]
                            Icon.close
                            (Locale.pick config.locale { nb = "Lukk", en = "Close" })
                        )
                    ]
                )
            , Html.div
                [ Internal.cls
                    [ "klar-popover__body"
                    , if config.padding then
                        ""

                      else
                        "klar-popover__body--flush"
                    ]
                ]
                content

            -- Watches for focus that falls out of the panel (the focused element was
            -- removed or disabled). Only the innermost open panel keeps watch.
            , Focus.guard Focus.Idle (toMsg Lost)
            ]
        ]



-- EVENTS


{-| Focus moved from inside the panel to an element outside it.
-}
focusLeft : String -> msg -> Html.Attribute msg
focusLeft panelId msg =
    Event.on "focusout"
        (Decode.field "relatedTarget" (Decode.nullable (Focus.isInside panelId))
            |> Decode.andThen
                (\found ->
                    case found of
                        Just False ->
                            Decode.succeed msg

                        _ ->
                            Decode.fail "focus stays inside"
                )
        )
