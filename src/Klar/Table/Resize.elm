module Klar.Table.Resize exposing (..)

{-| The width rule of user-resizable columns, and what a key on the resize handle
does. Pure, so that the rule can be tested without a table.
-}

import Dict exposing (Dict)


{-| The widest a column can be made.
-}
maximum : Int
maximum =
    960


{-| The narrowest a column can be made: its `minWidth`.
-}
minimum : Int -> Int
minimum minWidth =
    min minWidth maximum


{-| A width kept in the state, held between the column's `minWidth` and `maximum`.
-}
clamp : Int -> Int -> Int
clamp minWidth px =
    px |> max (minimum minWidth) |> min maximum


{-| The width a column is drawn with: the one in the state (clamped), else the
declared one. `Nothing` means the column shares the free space.
-}
drawn : Int -> Maybe Int -> Maybe Int -> Maybe Int
drawn minWidth stored declared =
    case stored of
        Just px ->
            Just (clamp minWidth px)

        Nothing ->
            declared


{-| What a key on the handle does to a column that is `current` pixels wide:
`Just (Just px)` is a new width, `Just Nothing` goes back to the declared width,
`Nothing` is a key the handle does not use.
-}
key : { key : String, shift : Bool, minWidth : Int, current : Int } -> Maybe (Maybe Int)
key input =
    let
        step =
            if input.shift then
                64

            else
                16
    in
    case input.key of
        "ArrowLeft" ->
            Just (Just (clamp input.minWidth (input.current - step)))

        "ArrowRight" ->
            Just (Just (clamp input.minWidth (input.current + step)))

        "Home" ->
            Just (Just (minimum input.minWidth))

        "End" ->
            Just (Just maximum)

        "Enter" ->
            Just Nothing

        _ ->
            Nothing


{-| The width after a drag that started at `startWidth` and moved `delta` pixels.
-}
dragged : Int -> Int -> Float -> Int
dragged minWidth startWidth delta =
    clamp minWidth (startWidth + round delta)


{-| The narrowest width the state keeps (a column cannot be less wide than this
whatever its `minWidth`); the drawn width is held to the column's own minimum.
-}
floor : Int
floor =
    24


{-| What the state keeps for a width: between `floor` and `maximum`.
-}
store : Int -> Int
store px =
    px |> max floor |> min maximum


{-| Records (`Just`) or forgets (`Nothing`) the width of a column.
-}
setWidth : String -> Maybe Int -> Dict String Int -> Dict String Int
setWidth colId value widths =
    case value of
        Just px ->
            Dict.insert colId (store px) widths

        Nothing ->
            Dict.remove colId widths
