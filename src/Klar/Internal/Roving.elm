module Klar.Internal.Roving exposing
    ( Axis(..)
    , Roving
    , keys
    , moves
    , resolve
    , tabIndex
    )

{-| The pure part of a "one Tab stop, the arrow keys move" group: a row of chips,
a header row, a list of tabs. The component keeps which item was current last (set
when an item gets focus), asks for the `tabindex` of each item, and binds the keys
through `Klar.Internal.Event` (`Internal.onKeys (Roving.keys ...)`); it moves focus
itself with `Internal.focus`, because only it knows the DOM id of an item.

An item is whatever the component names by an `id` (a column id, a chip id). The
current item is looked up in `ids` every time, so an item that was removed, hidden
or disabled hands the Tab stop to the first enabled one without any bookkeeping.
Disabled items are never the Tab stop and are skipped by the keys.

-}


{-| Which arrow keys move: Left and Right, Up and Down, or both pairs.
-}
type Axis
    = Horizontal
    | Vertical
    | Both


{-| The group: its items in order, the one that was current last (if any), what is
disabled, which arrows move, and whether the arrows wrap from one end to the other
(Home and End never wrap).
-}
type alias Roving id =
    { ids : List id
    , current : Maybe id
    , disabled : id -> Bool
    , axis : Axis
    , wrap : Bool
    }


{-| The item that holds the Tab stop: the current one when it is still in the group
and enabled, else the first enabled one. `Nothing` for a group with no enabled item.
-}
resolve : Roving id -> Maybe id
resolve group =
    let
        enabled =
            List.filter (\id -> not (group.disabled id)) group.ids
    in
    case group.current of
        Just id ->
            if List.member id enabled then
                Just id

            else
                List.head enabled

        Nothing ->
            List.head enabled


{-| The `tabindex` of an item: 0 for the one that holds the Tab stop, -1 for the
others, so exactly one item of the group is reached by Tab.
-}
tabIndex : Roving id -> id -> Int
tabIndex group id =
    if resolve group == Just id then
        0

    else
        -1


{-| The keys that move away from this item, with the item each goes to: the arrows
of the axis (one enabled item on, wrapping when asked), Home (the first enabled item)
and End (the last). A key that would go nowhere (an arrow at the end of a group that
does not wrap, Home on the first item, a group of one) is left out, so the browser
still has it.
-}
moves : Roving id -> id -> List ( String, id )
moves group from =
    let
        enabled =
            List.filter (\id -> not (group.disabled id)) group.ids

        position =
            enabled
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, id ) -> id == from)
                |> List.head
                |> Maybe.map Tuple.first

        count =
            List.length enabled

        at index =
            List.drop index enabled |> List.head

        step offset =
            case position of
                Just here ->
                    if group.wrap && count > 1 then
                        at (modBy count (here + offset))

                    else if here + offset < 0 then
                        Nothing

                    else
                        at (here + offset)

                Nothing ->
                    Nothing

        previous =
            step -1

        next =
            step 1

        arrows ( backKey, forwardKey ) =
            [ ( backKey, previous ), ( forwardKey, next ) ]

        axisKeys =
            case group.axis of
                Horizontal ->
                    arrows ( "ArrowLeft", "ArrowRight" )

                Vertical ->
                    arrows ( "ArrowUp", "ArrowDown" )

                Both ->
                    arrows ( "ArrowLeft", "ArrowRight" ) ++ arrows ( "ArrowUp", "ArrowDown" )

        ends =
            [ ( "Home", at 0 ), ( "End", at (count - 1) ) ]
    in
    (axisKeys ++ ends)
        |> List.filterMap
            (\( key, target ) ->
                case target of
                    Just id ->
                        if id == from then
                            Nothing

                        else
                            Just ( key, id )

                    Nothing ->
                        Nothing
            )


{-| The key bindings for `Internal.onKeys` on one item: `moves`, each turned into a
message by `toMsg` (usually "make this item current and focus it").
-}
keys : Roving id -> (id -> msg) -> id -> List ( String, msg )
keys group toMsg from =
    moves group from
        |> List.map (\( key, id ) -> ( key, toMsg id ))
