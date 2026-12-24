module Klar.Menu.Core exposing (Highlight(..), MenuMsg(..), MenuState(..), Pointed(..), Row(..), openRevealing, openWith, popupId, triggerIdOf)

{-| The state and the messages of `Klar.Menu`, kept here so that
`Klar.ContextMenu` can open a menu with nothing highlighted after a right-click
(`openWith NoItem`), as a native context menu opens, while the keyboard opens it
at the first item.

Not meant for application code: `Klar.Menu.State` and `Klar.Menu.Msg` are these
types.

-}

import Browser.Dom as Dom
import Klar.Internal as Internal
import Klar.Menu.Scroll as Scroll
import Task


{-| The state of one menu (see `Klar.Menu.State`).
-}
type MenuState
    = MenuState
        { id : String
        , open : Bool
        , highlight : Highlight
        , typed : String
        , typedAt : Int

        -- the submenus that are open, from the top: the index of each one's item in
        -- its level; the highlight is in the deepest of them
        , path : List Int

        -- the rows `path` and `highlight` count in, as the last message from the
        -- drawn menu had them: when the application puts items in or takes them
        -- away while the menu is open, `Klar.Menu.Popup` finds the same rows again
        , rows : List Row

        -- the number of the last pointer move; a move that waits (see `Pointed`)
        -- is carried out only if no other move or key came after it
        , pointerAt : Int

        -- a key may have moved focus onto a row (a link item) and not back to the
        -- menu since: a pointer move then gives focus back to the menu
        , linkFocus : Bool
        }


{-| Which item is highlighted. The first and the last item are found when the
items are known (in `view`, or in a message made by it), so that a menu can be
opened at the first item without knowing the items.
-}
type Highlight
    = NoItem
    | FirstItem
    | LastItem
    | Index Int


{-| One row of a menu, as the state remembers it: its label ("" for a separator)
and, for a submenu, the rows in it.
-}
type Row
    = Row String (List Row)


{-| The messages of the menu (see `Klar.Menu.Msg`).
-}
type MenuMsg
    = Toggle Highlight
      -- a message of the drawn menu, with the rows its indices count in
    | Among (List Row) MenuMsg
    | OpenWith Highlight
    | Close
    | CloseQuiet
    | Hover Pointed
    | HoverSettled Int Pointed
    | Descend (List Int) Highlight
    | Ascend (List Int)
    | Step Int (List Int)
    | Jump Int (List Int)
    | Type String (List ( Int, String ))
    | TypedTimeout Int
      -- focus goes to this element of the menu: the highlighted link, or the menu itself (the id)
    | FocusItem String
      -- the menu got focus with `FirstItem` or `LastItem` highlighted: that is this row
      -- from now on, and it takes focus when it is a link (the id)
    | Pin Int (Maybe String)
    | Noop


{-| What the pointer rests on: an item (the path of its level and its index) or
the row of a submenu (the path to that submenu). On its way from the row of an
open submenu to that submenu, the pointer often crosses other rows of the same
menu; a move onto one of them that would close the open submenu waits a moment
(`HoverSettled`), and is dropped when the pointer reaches the submenu first.
-}
type Pointed
    = OnItem (List Int) Int
    | OnSubmenu (List Int)


{-| Opens the menu with this highlight and moves keyboard focus into it.
-}
openWith : Highlight -> MenuState -> ( MenuState, Cmd MenuMsg )
openWith target (MenuState state) =
    ( MenuState { state | open = True, highlight = target, typed = "", path = [], pointerAt = state.pointerAt + 1, linkFocus = False }
    , Cmd.batch
        [ Internal.focus (popupId state.id) Noop

        -- The last item of a long menu is at the bottom of the list.
        , if target == LastItem then
            Scroll.reveal { list = popupId state.id, item = "", edge = Scroll.Bottom } Noop

          else
            Cmd.none
        ]
    )


{-| `openWith FirstItem` for a menu opened from the application's code
(`Klar.Menu.open`), whose button may be out of view: a shortcut can open a menu
whose button is below the window or scrolled away inside a scrolling box (an
`AppShell` main area, a table). The menu is `position: fixed` and anchored to the
button, so focusing it scrolls nothing and it would be drawn beside the hidden
button, out of sight. Focusing the button first makes the browser scroll it into
view (in every scrolling ancestor, and only when it is out of view); the menu is
focused once that is done, and is drawn beside the visible button.

The two focus moves are one chained task, not a `Cmd.batch` (whose order Elm does
not promise: measured, the menu was focused first and the button took focus
back). Each `Browser.Dom.focus` waits for an animation frame, so the button holds
focus for one frame. A button that is hidden (`Klar.ContextMenu` draws one) or
missing takes no focus and scrolls nothing; the menu is focused all the same.

There is no test of whether the button is in view first (REVIEW36 L7): the
`Browser.Dom` measures give a button's place in the page, not whether a scrolling
box around it clips it, so a button hidden in a scrolled box (an `AppShell` main
area) and a visible one in a sticky table column measure alike. Testing the window
alone would leave the first one hidden. The cost is that a sticky button that is
on screen can still make its box scroll (a `Klar.Table` row menu: the table moves
sideways); a caller that knows its button is in view (the Table's `Shift F10` on a
focused row) should use `openWith FirstItem`, which focuses only the menu.

-}
openRevealing : MenuState -> ( MenuState, Cmd MenuMsg )
openRevealing ((MenuState state) as current) =
    let
        ( opened, _ ) =
            openWith FirstItem current
    in
    ( opened
    , Dom.focus (triggerIdOf state.id)
        |> Task.onError (\_ -> Task.succeed ())
        |> Task.andThen (\_ -> Dom.focus (popupId state.id))
        |> Task.attempt (\_ -> Noop)
    )


{-| The id of the button that opens the menu.
-}
triggerIdOf : String -> String
triggerIdOf id =
    id ++ "-trigger"


{-| The id of the open menu.
-}
popupId : String -> String
popupId id =
    id ++ "-popup"
