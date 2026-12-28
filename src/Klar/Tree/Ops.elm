module Klar.Tree.Ops exposing (..)

{-| Operations on the state of `Klar.Tree`: scrolling, opening, clicking, ranges, type-ahead and the list searches they use. Not exposed.
-}

import Browser.Dom as Dom
import Klar.Tree.Core exposing (..)
import Klar.Tree.Types exposing (..)
import Set exposing (Set)
import Task


scrollDomId : String -> String
scrollDomId treeId =
    treeId ++ "-scroll"


scrollTo : String -> Float -> Cmd Action
scrollTo treeId top =
    Dom.setViewportOf (scrollDomId treeId) 0 top |> Task.attempt (\_ -> Noop)


{-| A new filter text starts at the top of the rows. Nothing to do (and no
command) for a tree that is not scrolled, which is every tree that is not `virtual`.
-}
scrollBack : StateData -> Cmd Action
scrollBack s =
    if s.scrollTop == 0 then
        Cmd.none

    else
        scrollTo s.id 0


applyOpen : OpenRequest -> StateData -> StateData
applyOpen request s =
    if String.trim s.query /= "" then
        -- While filtering the nodes with matches below are open by default;
        -- the user's toggles are remembered as differences from that.
        { s
            | flips =
                if request.open == request.forced then
                    Set.remove request.id s.flips

                else
                    Set.insert request.id s.flips
        }

    else
        { s
            | expanded =
                if request.open then
                    Set.insert request.id s.expanded

                else
                    Set.remove request.id s.expanded
        }


applyClick : String -> ClickMode -> List String -> StateData -> StateData
applyClick id mode visible s =
    case mode of
        Replace ->
            { s | selected = Set.singleton id, anchor = Just id, focused = Just id }

        ReplaceOrClear ->
            if s.selected == Set.singleton id then
                { s | selected = Set.empty, anchor = Just id, focused = Just id }

            else
                { s | selected = Set.singleton id, anchor = Just id, focused = Just id }

        Toggle ->
            { s
                | selected =
                    if Set.member id s.selected then
                        Set.remove id s.selected

                    else
                        Set.insert id s.selected
                , anchor = Just id
                , focused = Just id
            }

        Range ->
            case ( Maybe.andThen (\from -> indexOf from visible) s.anchor, indexOf id visible ) of
                ( Just a, Just b ) ->
                    let
                        ( low, high ) =
                            ( min a b, max a b )
                    in
                    { s
                        | selected = visible |> List.drop low |> List.take (high - low + 1) |> Set.fromList
                        , focused = Just id
                    }

                _ ->
                    -- The anchor is not on screen (or cannot be selected):
                    -- start a new range here.
                    { s | selected = Set.singleton id, anchor = Just id, focused = Just id }


{-| Select the rows that can be selected between the start of the range and this
row, both included, by their places among the visible rows. The row itself can be
one that cannot be selected (`Shift`+`End` on a disabled last node).
-}
extendRange : String -> List String -> List String -> StateData -> StateData
extendRange id visible selectable s =
    case ( Maybe.andThen (\from -> indexOf from visible) s.anchor, indexOf id visible ) of
        ( Just a, Just b ) ->
            let
                allowed =
                    Set.fromList selectable
            in
            { s
                | selected =
                    visible
                        |> List.drop (min a b)
                        |> List.take (abs (a - b) + 1)
                        |> List.filter (\key -> Set.member key allowed)
                        |> Set.fromList
            }

        _ ->
            if List.member id selectable then
                { s | selected = Set.singleton id, anchor = Just id }

            else
                s


{-| The row `delta` steps from the one that has the focus (the first or the last
row when nothing has it yet), never beyond the ends.
-}
stepTarget : StateData -> Int -> List String -> Maybe String
stepTarget s delta visible =
    -- No `List.length`: the list can hold 100 000 rows, and a step past the
    -- end lands on the last one anyway.
    case s.focused |> Maybe.andThen (\id -> indexOf id visible) of
        Just current ->
            case List.drop (max 0 (current + delta)) visible of
                target :: _ ->
                    Just target

                [] ->
                    lastOf visible

        Nothing ->
            if delta > 0 then
                List.head visible

            else
                lastOf visible


lastOf : List a -> Maybe a
lastOf list =
    case list of
        [] ->
            Nothing

        [ only ] ->
            Just only

        _ :: rest ->
            lastOf rest


pairIndex : String -> Int -> List ( String, String ) -> Maybe Int
pairIndex id index pairs =
    case pairs of
        [] ->
            Nothing

        ( key, _ ) :: rest ->
            if sameKey key id then
                Just index

            else
                pairIndex id (index + 1) rest


{-| The first row at place `start` or after whose text starts with the letters.
-}
typeAheadFrom : String -> Int -> Int -> List ( String, String ) -> Maybe ( String, String )
typeAheadFrom buffer start index pairs =
    case pairs of
        [] ->
            Nothing

        (( _, text ) as pair) :: rest ->
            if index >= start && String.startsWith buffer text then
                Just pair

            else
                typeAheadFrom buffer start (index + 1) rest


{-| The first row before place `start` whose text starts with the letters (the
search wraps around).
-}
typeAheadUntil : String -> Int -> Int -> List ( String, String ) -> Maybe ( String, String )
typeAheadUntil buffer start index pairs =
    case pairs of
        [] ->
            Nothing

        (( _, text ) as pair) :: rest ->
            if index >= start then
                Nothing

            else if String.startsWith buffer text then
                Just pair

            else
                typeAheadUntil buffer start (index + 1) rest


{-| Whether two keys are the same. `compare` on two strings is one plain
comparison, while `==` is Elm's deep equality, which costs an allocation per call:
the loops over 100 000 rows use this.
-}
sameKey : String -> String -> Bool
sameKey a b =
    case compare a b of
        EQ ->
            True

        _ ->
            False


indexOf : String -> List String -> Maybe Int
indexOf target items =
    indexOfFrom target 0 items


indexOfFrom : String -> Int -> List String -> Maybe Int
indexOfFrom target index items =
    case items of
        [] ->
            Nothing

        item :: rest ->
            if sameKey item target then
                Just index

            else
                indexOfFrom target (index + 1) rest


findNode : String -> List (Node id) -> Maybe (Node id)
findNode id nodes =
    case nodes of
        [] ->
            Nothing

        ((Node n) as node) :: rest ->
            if n.id == id then
                Just node

            else
                case findNode id (childNodes n.children) of
                    Just found ->
                        Just found

                    Nothing ->
                        findNode id rest
