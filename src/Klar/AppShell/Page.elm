module Klar.AppShell.Page exposing (view)

{-| The page element of `Klar.AppShell`, the element that takes the focus after a route
change and holds the application's content. Not exposed; a module of its own so that
its tests can compare what it draws.

@docs view

-}

import Html exposing (Html)
import Html.Keyed as Keyed


{-| The page element itself stays the same element (its id and tabindex are what
focus and the stylesheet's `> child` rules use); only its children are keyed,
`key:index`, so a new key matches none of the old children and elm/virtual-dom
removes the old ones and inserts the new ones without diffing them, which would
rewrite the shared `Html.map` tagger under the old page's elements. The last `:`
splits a key from its index, so two different keys never make the same one.

It is a keyed node with or without a `pageKey` (the key is then `""`): elm/virtual-dom
redraws a whole node whose kind changes from keyed to plain, which would replace the
page element on a switch between a page with a key and one without. Index keys that
stay the same diff the children in place, as a plain node does.

-}
view : Maybe String -> List (Html.Attribute msg) -> List (Html msg) -> Html msg
view key attributes content =
    let
        name =
            Maybe.withDefault "" key
    in
    Keyed.node "div"
        attributes
        (List.indexedMap (\index child -> ( name ++ ":" ++ String.fromInt index, child )) content)
