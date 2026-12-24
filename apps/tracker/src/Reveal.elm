module Reveal exposing (control)

{-| Bring a control into sight before a key opens its list.
-}

import Browser.Dom as Dom
import Task



-- KLAR GAP: Select.open and MultiSelect.open leave the scroll position alone, so a list opened by a
-- shortcut can lie below the visible part of the shell's content.


{-| Scroll the shell's content so that the control with this id has room for its list under it. Nothing
moves when it lies in the upper half already.
-}
control : msg -> String -> Cmd msg
control done id =
    Task.map3 target (Dom.getElement id) (Dom.getElement content) (Dom.getViewportOf content)
        |> Task.andThen (\y -> Dom.setViewportOf content 0 y)
        |> Task.attempt (\_ -> done)


content : String
content =
    "tracker-shell-content"


target : Dom.Element -> Dom.Element -> Dom.Viewport -> Float
target item frame view =
    let
        offset =
            item.element.y - frame.element.y
    in
    if offset >= 0 && offset < view.viewport.height / 2 then
        view.viewport.y

    else
        view.viewport.y + offset - view.viewport.height / 3
