module Klar.Table.Keyboard exposing (..)

{-| Row keyboard, range selection and control-target event decoders.
-}

import Array
import Json.Decode as Decode exposing (Decoder)
import Klar.Internal.Composition as Composition
import Klar.Internal.Window as Window
import Klar.Table.DomIds exposing (rowDomId)
import Klar.Table.Identity exposing (isJust, keysBetween)
import Klar.Table.Selection exposing (isLongClientTable, openKeys, rowIsDisabled, selectAllMsg, selectableKeys)
import Klar.Table.Types exposing (Ctx, Msg(..), RowInfo, VisualRow(..))


{-| The keys Ctrl+A selects, in the order of the table: the rows of the page that
can be selected, or every matching one in a client table that scrolls (in a
grouped one those of collapsed groups too). Only asked for when the user acts.
-}
allKeys : Ctx row msg -> List String
allKeys ctx =
    if isLongClientTable ctx then
        selectableKeys ctx

    else
        ctx.pageKeys


{-| The keys a Shift range runs over, in the order of the table: those of
`allKeys`, except that in a grouped table that scrolls the range follows the rows
as drawn, so the rows of a collapsed group are left out. Only asked for when the
user makes a range.
-}
rangeKeys : Ctx row msg -> List String
rangeKeys ctx =
    if isLongClientTable ctx && ctx.grouped then
        openKeys ctx

    else
        allKeys ctx


{-| The message of a Shift range that ends on this row, which gets the state the
row is about to get (`checked`), as in a mail client; `Nothing` without an anchor
on this page.
-}
rangeMsg : Ctx row msg -> String -> Bool -> Maybe msg
rangeMsg ctx key checked =
    ctx.model.anchor
        |> Maybe.andThen (\anchorKey -> keysBetween anchorKey key (rangeKeys ctx))
        |> Maybe.map (\keys -> ctx.toMsg (RangeSelected keys checked key))


{-| Keys on a focused row, and the keys that move between rows on its checkbox
and its menu button.
-}
rowKeys : Ctx row msg -> RowInfo msg -> Decoder ( msg, Bool )
rowKeys ctx info =
    Composition.unlessComposing
        (rowKeysUnguarded ctx info)


rowKeysUnguarded : Ctx row msg -> RowInfo msg -> Decoder ( msg, Bool )
rowKeysUnguarded ctx info =
    Decode.map5 (\key targetId command alt shift -> { key = key, targetId = targetId, command = command, alt = alt, shift = shift })
        (Decode.field "key" Decode.string)
        (Decode.oneOf [ Decode.at [ "target", "id" ] Decode.string, Decode.succeed "" ])
        (Decode.map2 (||)
            (Decode.field "ctrlKey" Decode.bool)
            (Decode.field "metaKey" Decode.bool)
        )
        (Decode.field "altKey" Decode.bool)
        (Decode.field "shiftKey" Decode.bool)
        |> Decode.andThen
            (\event ->
                if event.targetId /= info.domId then
                    -- On the row's checkbox or menu button the keys that move to other
                    -- rows still work, unless the control used the key itself (the
                    -- menu button opens its menu with ArrowDown).
                    if
                        not event.alt
                            && (List.member event.key [ "ArrowDown", "ArrowUp", "Home", "End", "PageDown", "PageUp" ]
                                    && not event.command
                                    || isFirstOrLast event
                               )
                    then
                        Decode.map2 Tuple.pair
                            (Decode.oneOf [ Decode.at [ "target", "type" ] Decode.string, Decode.succeed "" ])
                            (Decode.oneOf [ Decode.field "defaultPrevented" Decode.bool, Decode.succeed False ])
                            |> Decode.andThen
                                (\( targetType, prevented ) ->
                                    if not prevented && (targetType == "checkbox" || event.targetId == info.menuTrigger) then
                                        case rowKeyMsg ctx info event.key event.shift of
                                            Just msg ->
                                                Decode.succeed ( msg, True )

                                            Nothing ->
                                                Decode.fail "unhandled key"

                                    else
                                        Decode.fail "not on a control of the row"
                                )

                    else
                        Decode.fail "not on the row"

                else if event.command && not event.alt && String.toLower event.key == "a" && ctx.hasSelect then
                    -- Ctrl+A (Cmd+A): every row of the page, or every matching row of a table that scrolls
                    Decode.succeed ( selectAllMsg ctx (allKeys ctx), True )

                else if isFirstOrLast event then
                    -- Ctrl+Home and Ctrl+End (the grid pattern's first and last row): as Home and End
                    case rowKeyMsg ctx info event.key False of
                        Just msg ->
                            Decode.succeed ( msg, True )

                        Nothing ->
                            Decode.fail "unhandled key"

                else if event.command || event.alt then
                    Decode.fail "a key with Ctrl, Cmd or Alt"

                else
                    case rowKeyMsg ctx info event.key event.shift of
                        Just msg ->
                            Decode.succeed ( msg, True )

                        Nothing ->
                            Decode.fail "unhandled key"
            )


{-| The menu key and Shift+F10 can also arrive as a `contextmenu` event, which
the browser answers with its own menu unless the page does something with it.
That event has `button` 0 when it comes from the keyboard (or a long press) and
2 from a right click, which keeps the browser's menu.
-}
rowContextMenu : RowInfo msg -> Decoder ( msg, Bool )
rowContextMenu info =
    Decode.field "button" Decode.int
        |> Decode.andThen
            (\button ->
                case ( button, info.menu ) of
                    ( 0, Just msg ) ->
                        Decode.succeed ( msg, True )

                    _ ->
                        Decode.fail "a right click, or a row without a menu"
            )


{-| Ctrl+Home or Ctrl+End (Cmd on a Mac), with no Alt.
-}
isFirstOrLast : { a | key : String, command : Bool, alt : Bool } -> Bool
isFirstOrLast event =
    event.command && not event.alt && (event.key == "Home" || event.key == "End")


rowKeyMsg : Ctx row msg -> RowInfo msg -> String -> Bool -> Maybe msg
rowKeyMsg ctx info key shift =
    let
        focusMsg target =
            if target >= 0 && target < ctx.rowCount && target /= info.index then
                if ctx.config.virtual then
                    Just (FocusVirtualRow target (rowDomId ctx.model.id target) ctx.geometry)

                else
                    Just (FocusRow target (rowDomId ctx.model.id target))

            else
                Nothing

        focusRow target =
            Just (ctx.toMsg (Maybe.withDefault NoOp (focusMsg target)))

        -- Shift+ArrowUp and Shift+ArrowDown in a selectable table: move and take the
        -- row moved to into the selection (see extendSelection)
        moveOrExtend target =
            if shift && ctx.hasSelect then
                case ( focusMsg target, extendSelection ctx info target ) of
                    ( Just move, Just extension ) ->
                        Just (ctx.toMsg (SelectionExtended extension move))

                    _ ->
                        focusRow target

            else
                focusRow target

        -- ten rows at a time, or a screenful when the table scrolls; otherwise the
        -- page scrolls away from the focused row
        jump =
            if ctx.config.virtual then
                Window.rowsPerScreen ctx.geometry

            else
                10
    in
    case key of
        "ArrowDown" ->
            moveOrExtend (info.index + 1)

        "ArrowUp" ->
            moveOrExtend (info.index - 1)

        "Home" ->
            focusRow 0

        "End" ->
            focusRow (ctx.rowCount - 1)

        "PageDown" ->
            focusRow (min (ctx.rowCount - 1) (info.index + jump))

        "PageUp" ->
            focusRow (max 0 (info.index - jump))

        "Enter" ->
            case info.click of
                Just msg ->
                    Just msg

                Nothing ->
                    -- a row that does nothing else when clicked opens its menu
                    if isJust ctx.config.onRowClick || ctx.hasExpand then
                        Nothing

                    else
                        info.menu

        -- the context menu key and Shift+F10: the row's "more" menu
        "ContextMenu" ->
            info.menu

        "F10" ->
            if shift then
                info.menu

            else
                Nothing

        " " ->
            if ctx.hasSelect && not info.disabled then
                -- Shift+Space: the rows from the anchor to this one
                case
                    if shift then
                        rangeMsg ctx info.key (not info.selected)

                    else
                        Nothing
                of
                    Just msg ->
                        Just msg

                    Nothing ->
                        Just (ctx.toMsg (RowSelected info.key (not info.selected)))

            else
                Nothing

        "ArrowRight" ->
            if ctx.hasExpand && not info.expanded && not info.disabled then
                Just (ctx.toMsg (ExpandToggled info.key))

            else
                Nothing

        "ArrowLeft" ->
            if ctx.hasExpand && info.expanded && not info.disabled then
                Just (ctx.toMsg (ExpandToggled info.key))

            else if ctx.grouped then
                -- as in a tree: from a row to the row of its group
                groupRowAbove ctx info.index
                    |> Maybe.map focusRow
                    |> Maybe.withDefault Nothing

            else
                Nothing

        _ ->
            Nothing


{-| What Shift+ArrowUp or Shift+ArrowDown from this row to the row at `target`
does to the selection, as in a file manager. When the row with the focus is
selected and the anchor (the row picked last) is on the page, the rows from the
anchor to the target are selected, and a step back towards the anchor deselects
the row it leaves, so the range shrinks. Otherwise the range starts here: this
row and the target are selected and this row becomes the anchor. `Nothing` (the
focus only moves) for a target that cannot be selected, and in a grouped table or
one over server blocks, whose rows are not all at hand.
-}
extendSelection : Ctx row msg -> RowInfo msg -> Int -> Maybe { select : List String, deselect : List String, anchor : String }
extendSelection ctx info target =
    if ctx.grouped || isJust ctx.data.blockSlot || info.disabled then
        Nothing

    else
        rowKeyAt ctx target
            |> Maybe.map
                (\targetKey ->
                    let
                        fromAnchor =
                            if info.selected then
                                ctx.model.anchor
                                    |> Maybe.andThen
                                        (\anchorKey ->
                                            keysBetween anchorKey targetKey (rangeKeys ctx)
                                                |> Maybe.map (\range -> ( anchorKey, range ))
                                        )

                            else
                                Nothing
                    in
                    case fromAnchor of
                        Just ( anchorKey, range ) ->
                            if anchorKey == info.key || List.member info.key range then
                                { select = range, deselect = [], anchor = anchorKey }

                            else
                                -- back towards the anchor: the row left goes out of the range
                                { select = range, deselect = [ info.key ], anchor = anchorKey }

                        Nothing ->
                            { select = [ info.key, targetKey ], deselect = [], anchor = info.key }
                )


{-| The key of the data row at this index among the rows drawn (the page, or the
window of a table that scrolls), when it can be selected.
-}
rowKeyAt : Ctx row msg -> Int -> Maybe String
rowKeyAt ctx index =
    if index < ctx.data.first then
        Nothing

    else
        ctx.data.pageRows
            |> List.drop (index - ctx.data.first)
            |> List.head
            |> Maybe.andThen
                (\row ->
                    if rowIsDisabled ctx.config row then
                        Nothing

                    else
                        Just (ctx.keyOf (ctx.data.keyPosition (ctx.data.visualOffset + index)) row)
                )


{-| The index of the group row above a data row. On a page it is drawn (a page
that starts inside a group draws its group row again). A virtual table draws a
window of the rows: when the group row is above the window, its index among all
the rows, and `focusRow` scrolls it into view before it gets the focus.
-}
groupRowAbove : Ctx row msg -> Int -> Maybe Int
groupRowAbove ctx index =
    let
        search position =
            if position < 0 then
                Nothing

            else
                case Array.get position ctx.data.visual of
                    Just (GroupRow _) ->
                        Just (ctx.data.first + position)

                    Just (DataRow _) ->
                        search (position - 1)

                    Nothing ->
                        Nothing
    in
    case search (index - ctx.data.first - 1) of
        Just found ->
            Just found

        Nothing ->
            if ctx.config.virtual then
                ctx.data.groupRowAbove index

            else
                Nothing


{-| Keys on a group row: the keys that move between rows, as on any row, and
ArrowRight (expand; on an expanded group to its first row), ArrowLeft (collapse),
Enter and Space (either).
-}
groupRowKeys : Ctx row msg -> Int -> String -> Bool -> msg -> Decoder ( msg, Bool )
groupRowKeys ctx index domId expanded toggle =
    Composition.unlessComposing
        (Decode.map4 (\key command alt shift -> { key = key, command = command, alt = alt, shift = shift })
            (Decode.field "key" Decode.string)
            (Decode.map2 (||) (Decode.field "ctrlKey" Decode.bool) (Decode.field "metaKey" Decode.bool))
            (Decode.field "altKey" Decode.bool)
            (Decode.field "shiftKey" Decode.bool)
            |> Decode.andThen
                (\event ->
                    let
                        info =
                            { index = index
                            , key = ""
                            , domId = domId
                            , disabled = True
                            , selected = False
                            , expanded = expanded
                            , click = Nothing
                            , menu = Nothing
                            , menuTrigger = ""
                            }

                        answer =
                            if event.command && not event.alt && String.toLower event.key == "a" && ctx.hasSelect then
                                -- Ctrl+A (Cmd+A) as on a data row
                                Just (selectAllMsg ctx (allKeys ctx))

                            else if event.command || event.alt then
                                Nothing

                            else
                                case event.key of
                                    "ArrowRight" ->
                                        if expanded then
                                            -- as in a tree: into the first row of the
                                            -- group, the row drawn right below it
                                            rowKeyMsg ctx info "ArrowDown" False

                                        else
                                            Just toggle

                                    "ArrowLeft" ->
                                        if expanded then
                                            Just toggle

                                        else
                                            Just (ctx.toMsg NoOp)

                                    "Enter" ->
                                        Just toggle

                                    " " ->
                                        Just toggle

                                    _ ->
                                        rowKeyMsg ctx info event.key event.shift
                    in
                    case answer of
                        Just msg ->
                            Decode.succeed ( msg, True )

                        Nothing ->
                            Decode.fail "unhandled key"
                )
        )


{-| A row click, unless it started on a control inside the row (a button, a
link, a checkbox, a menu, an inline action).
-}
ignoreControls : msg -> Decoder msg
ignoreControls msg =
    Decode.field "target" (startsOnControl 0)
        |> Decode.andThen
            (\onControl ->
                if onControl then
                    Decode.fail "click on a control"

                else
                    Decode.succeed msg
            )


startsOnControl : Int -> Decoder Bool
startsOnControl depth =
    Decode.map2 Tuple.pair
        (Decode.oneOf [ Decode.field "tagName" Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.field "className" Decode.string, Decode.succeed "" ])
        |> Decode.andThen
            (\( tag, className ) ->
                if tag == "" || tag == "TR" || tag == "TABLE" || depth > 20 then
                    Decode.succeed False

                else if
                    List.member tag [ "A", "BUTTON", "INPUT", "SELECT", "TEXTAREA", "LABEL", "SUMMARY" ]
                        || String.contains "klar-anchor" className
                        || String.contains "klar-layer" className
                        || String.contains "klar-table__td--control" className
                then
                    Decode.succeed True

                else
                    Decode.oneOf
                        [ Decode.field "parentElement" (Decode.lazy (\_ -> startsOnControl (depth + 1)))
                        , Decode.succeed False
                        ]
            )
