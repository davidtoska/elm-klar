module Klar.Table.Selection exposing (..)

{-| Pure row-selection operations, disabled-row decisions and matching-row counts.
-}

import Klar.Ids as Ids exposing (Ids)
import Klar.Internal.Window as Window
import Klar.Table.Blocks exposing (Slot(..))
import Klar.Table.Identity exposing (idsOf, isJust, keysOf)
import Klar.Table.Types exposing (Config, Ctx, Msg(..), Picked(..), Selection(..), State(..))
import Klar.Table.Window exposing (virtualWindow)
import Set exposing (Set)


dropAllMatchingOf : Picked -> Picked
dropAllMatchingOf picked =
    case picked of
        AllPicked _ ->
            Picked Set.empty

        other ->
            other


selection : Ids id -> State id -> Selection id
selection ids (State model) =
    case model.selection of
        Picked keys ->
            Selected (idsOf ids keys)

        AllPicked except ->
            AllMatching { except = idsOf ids except }


selectedIds : Ids id -> State id -> List id
selectedIds ids (State model) =
    case model.selection of
        Picked keys ->
            idsOf ids keys

        AllPicked _ ->
            []


selectedCount : Int -> State id -> Int
selectedCount matching (State model) =
    case model.selection of
        Picked keys ->
            Set.size keys

        AllPicked except ->
            max 0 (matching - Set.size except)


isSelected : Ids id -> id -> State id -> Bool
isSelected ids id (State model) =
    isPicked model.selection (Ids.toKey ids id)


select : Ids id -> List id -> State id -> State id
select ids values (State model) =
    State { model | selection = pick (keysOf ids values) True model.selection }


deselect : Ids id -> List id -> State id -> State id
deselect ids values (State model) =
    State { model | selection = pick (keysOf ids values) False model.selection }


setSelectedIds : Ids id -> List id -> State id -> State id
setSelectedIds ids values (State model) =
    State { model | selection = Picked (Set.fromList (keysOf ids values)) }


clearSelection : State id -> State id
clearSelection (State model) =
    State { model | selection = Picked Set.empty }


dropAllMatching : State id -> State id
dropAllMatching (State model) =
    State { model | selection = dropAllMatchingOf model.selection }


pick : List String -> Bool -> Picked -> Picked
pick keys checked picked =
    case picked of
        Picked set ->
            Picked
                (if checked then
                    List.foldl Set.insert set keys

                 else
                    List.foldl Set.remove set keys
                )

        AllPicked except ->
            AllPicked
                (if checked then
                    List.foldl Set.remove except keys

                 else
                    List.foldl Set.insert except keys
                )


isPicked : Picked -> String -> Bool
isPicked picked key =
    case picked of
        Picked set ->
            Set.member key set

        AllPicked except ->
            not (Set.member key except)


{-| Would selecting these rows take the selection past `maxSelection`? Then the
control that selects them is read only (its click is refused in `Update`, and a
native checkbox whose click went through would show a tick the state does not
have).
-}
passesLimit : Ctx row msg -> List String -> Bool
passesLimit ctx keys =
    case ( ctx.config.maxSelection, ctx.model.selection ) of
        ( Just most, Picked picked ) ->
            Set.size (List.foldl Set.insert picked keys) > most

        ( Just _, AllPicked _ ) ->
            True

        ( Nothing, _ ) ->
            False


{-| Does the selection hold `maxSelection` rows (or more)?
-}
atLimit : Ctx row msg -> Bool
atLimit ctx =
    case ctx.config.maxSelection of
        Just most ->
            selectionTotal ctx >= most

        Nothing ->
            False


selectionTotal : Ctx row msg -> Int
selectionTotal ctx =
    case ctx.model.selection of
        Picked keys ->
            Set.size keys

        AllPicked except ->
            max 0 (ctx.data.total - Set.size except)


{-| Whether `selectionTotal` is a real count. After "select all matching" it is
worked out from the total, and a server that did not count (`server { total =
Nothing }`), or a block table still on its estimate, has only a guess: then the
table says "all matching" with no number.
-}
selectionCounted : Ctx row msg -> Bool
selectionCounted ctx =
    case ctx.model.selection of
        Picked _ ->
            True

        AllPicked _ ->
            ctx.data.totalKnown


{-| "3 selected", or "All matching selected" when the count is not known.
-}
selectionText : Ctx row msg -> String
selectionText ctx =
    case ( ctx.model.selection, selectionCounted ctx ) of
        ( AllPicked except, False ) ->
            ctx.t.selectedUncounted (Set.size except)

        _ ->
            ctx.t.selected (selectionTotal ctx)


{-| A client-mode table that scrolls: there are no pages, so the checkbox in
the header and the bulk bar speak of all the matching rows.
-}
isLongClientTable : Ctx row msg -> Bool
isLongClientTable ctx =
    ctx.config.virtual && ctx.config.server == Nothing && not (isBlockTable ctx)


{-| The keys of the matching rows that can be selected. It goes through every
matching row: ask for it when the user acts, or when a selection is there to be
counted, and not on every view.
-}
selectableKeys : Ctx row msg -> List String
selectableKeys ctx =
    case ctx.data.blockSlot of
        Just slotAt ->
            loadedKeys ctx slotAt

        Nothing ->
            matchingKeys ctx


{-| A server table that scrolls over blocks: the keys of the loaded rows drawn, the
only rows the table has (a Shift range is among them).
-}
loadedKeys : Ctx row msg -> (Int -> Slot row) -> List String
loadedKeys ctx slotAt =
    let
        shown =
            Window.window virtualWindow ctx.geometry ctx.model.scroll
    in
    List.range shown.first (min ctx.data.rowCount shown.end - 1)
        |> List.filterMap
            (\index ->
                case slotAt index of
                    Present row ->
                        if rowIsDisabled ctx.config row then
                            Nothing

                        else
                            Just (ctx.keyOf index row)

                    _ ->
                        Nothing
            )


{-| A server table that scrolls over blocks of rows.
-}
isBlockTable : Ctx row msg -> Bool
isBlockTable ctx =
    case ctx.data.blockSlot of
        Just _ ->
            True

        Nothing ->
            False


{-| What selecting "all" means: in a server table that scrolls over blocks every
matching row, also those not loaded (`AllMatchingPicked`); elsewhere these keys.
-}
selectAllMsg : Ctx row msg -> List String -> msg
selectAllMsg ctx keys =
    case ctx.data.blockSlot of
        Just _ ->
            ctx.toMsg AllMatchingPicked

        Nothing ->
            ctx.toMsg (RowsSelected keys True)


{-| The keys of the rows of the open groups of a grouped table, in the order they
are drawn, that can be selected: the rows a Shift range in a table that scrolls
runs over (the rows of a collapsed group are not in it).
-}
openKeys : Ctx row msg -> List String
openKeys ctx =
    ctx.data.openRows ()
        |> List.filter (\( _, row ) -> not (rowIsDisabled ctx.config row))
        |> List.map (\( position, row ) -> ctx.keyOf position row)


matchingKeys : Ctx row msg -> List String
matchingKeys ctx =
    ctx.data.matchingRows ()
        |> List.indexedMap (\index row -> ( ctx.keyOf index row, rowIsDisabled ctx.config row ))
        |> List.filter (\( _, disabled ) -> not disabled)
        |> List.map Tuple.first


{-| Does every row of the table match, and can every one be selected? Then as many
selected keys as rows mean that all rows are selected, and the bulk bar need not
go through the rows to see it.
-}
everyRowCanBeSelected : Ctx row msg -> Bool
everyRowCanBeSelected ctx =
    ctx.data.total == ctx.data.available && not (isJust ctx.config.rowDisabled)


{-| How many matching rows can be selected. Without `rowDisabled` that is all of them.
-}
selectableCount : Ctx row msg -> Int
selectableCount ctx =
    if isJust ctx.config.rowDisabled then
        List.length (selectableKeys ctx)

    else
        ctx.data.total


{-| For the checkbox in the header of a table that scrolls: are all the matching
rows selected, and if not, are some?
-}
matchingSelectionState : Ctx row msg -> ( Bool, Bool )
matchingSelectionState ctx =
    case ( ctx.data.blockSlot, ctx.model.selection ) of
        ( Just _, Picked keys ) ->
            -- the rows that are not loaded cannot be told: some, never all
            ( False, not (Set.isEmpty keys) )

        ( Just _, AllPicked except ) ->
            ( Set.isEmpty except, not (Set.isEmpty except) )

        ( Nothing, _ ) ->
            matchingSelectionCount ctx


matchingSelectionCount : Ctx row msg -> ( Bool, Bool )
matchingSelectionCount ctx =
    let
        selected =
            case ctx.model.selection of
                Picked keys ->
                    if Set.isEmpty keys then
                        0

                    else if ctx.data.total == ctx.data.available then
                        Set.size keys

                    else
                        ctx.data.countMatching (\index row -> Set.member (ctx.keyOf index row) keys)

                AllPicked except ->
                    max 0 (ctx.data.total - Set.size except)

        all =
            selected > 0 && selected >= selectableCount ctx
    in
    ( all, selected > 0 && not all )


rowIsDisabled : Config row msg -> row -> Bool
rowIsDisabled config row =
    case config.rowDisabled of
        Just test ->
            test row

        Nothing ->
            False
