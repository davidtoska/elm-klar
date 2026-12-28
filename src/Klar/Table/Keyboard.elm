module Klar.Table.Keyboard exposing (..)

{-| Row keyboard, range selection and control-target event decoders.
-}

import Array
import Json.Decode as Decode exposing (Decoder)
import Klar.Internal.Composition as Composition
import Klar.Internal.KeyBindings as KeyBindings
import Klar.Internal.Window as Window
import Klar.Table.DomIds exposing (rowDomId)
import Klar.Table.Identity exposing (isJust, keysBetween)
import Klar.Table.Selection exposing (isLongClientTable, openKeys, rowIsDisabled, selectAllMsg, selectableKeys)
import Klar.Table.Types exposing (Ctx, Msg(..), RowInfo, VisualRow(..))
import Set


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
    rangeKeysTo ctx key
        |> Maybe.map (\keys -> ctx.toMsg (RangeSelected keys checked key))


{-| The keys of the rows from the anchor to this one, when both are shown.
-}
rangeKeysTo : Ctx row msg -> String -> Maybe (List String)
rangeKeysTo ctx key =
    ctx.model.anchor
        |> Maybe.andThen (\anchorKey -> keysBetween anchorKey key (rangeKeys ctx))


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
                    -- On the row's checkbox, menu button or link the keys that move to other
                    -- rows still work, unless the control used the key itself (the
                    -- menu button opens its menu with ArrowDown).
                    if
                        not event.alt
                            && (List.member event.key [ "ArrowDown", "ArrowUp", "Home", "End", "PageDown", "PageUp" ]
                                    && not event.command
                                    || isFirstOrLast event
                               )
                    then
                        Decode.map3 (\targetType rowControl prevented -> { targetType = targetType, rowControl = rowControl, prevented = prevented })
                            (Decode.oneOf [ Decode.at [ "target", "type" ] Decode.string, Decode.succeed "" ])
                            isRowControl
                            (Decode.oneOf [ Decode.field "defaultPrevented" Decode.bool, Decode.succeed False ])
                            |> Decode.andThen
                                (\target ->
                                    if
                                        not target.prevented
                                            && (target.targetType
                                                    == "checkbox"
                                                    || event.targetId
                                                    == info.menuTrigger
                                                    || target.rowControl
                                               )
                                    then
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

                else
                -- the application's keys (`onKey`) first: they never take a key
                -- of the table's own (`reservedSteps`), and leave the end of a shortcut
                -- of two keys to the page
                if
                    List.isEmpty info.appKeys
                then
                    ownRowKeys ctx info event

                else
                    Decode.oneOf
                        [ KeyBindings.hear
                            { recent = ctx.model.recentKeys, shortcuts = Nothing, remember = KeysHeard >> ctx.toMsg, ignore = ctx.toMsg NoOp }
                            { own = [], ownOnce = [], app = info.appKeys }
                        , ownRowKeys ctx info event
                        ]
            )


{-| The steps the rows keep for themselves (see "Keyboard" in `Klar.Table`), in the
notation of `Klar.Internal.Keys`: a binding of `Table.onKey` for one of them is
dropped. Ctrl+Shift+A, Ctrl+Shift+Home and Ctrl+Shift+End are here because
`ownRowKeys` takes them as Ctrl+A, Ctrl+Home and Ctrl+End.
-}
reservedSteps : List String
reservedSteps =
    [ "up"
    , "down"
    , "left"
    , "right"
    , "home"
    , "end"
    , "pageup"
    , "pagedown"
    , "enter"
    , "space"
    , "tab"
    , "esc"
    , "contextmenu"
    , "shift+up"
    , "shift+down"
    , "shift+left"
    , "shift+right"
    , "shift+home"
    , "shift+end"
    , "shift+pageup"
    , "shift+pagedown"
    , "shift+enter"
    , "shift+space"
    , "shift+tab"
    , "shift+esc"
    , "shift+f10"
    , "shift+contextmenu"
    , "mod+a"
    , "mod+home"
    , "mod+end"
    , "mod+shift+a"
    , "mod+shift+home"
    , "mod+shift+end"
    ]


{-| The table's own keys on the focused row itself.
-}
ownRowKeys : Ctx row msg -> RowInfo msg -> { key : String, targetId : String, command : Bool, alt : Bool, shift : Bool } -> Decoder ( msg, Bool )
ownRowKeys ctx info event =
    if event.command && not event.alt && String.toLower event.key == "a" && ctx.hasSelect then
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


{-| The menu key and Shift+F10 can also arrive as a `contextmenu` event, which
the browser answers with its own menu unless the page does something with it.
That event has `button` 0 when it comes from the keyboard (or a long press) and
2 from a right click, which keeps the browser's menu.
-}
rowContextMenu : RowInfo msg -> Decoder ( msg, Bool )
rowContextMenu info =
    Decode.map2 Tuple.pair (Decode.field "button" Decode.int) isRowControl
        |> Decode.andThen
            (\( button, onLink ) ->
                case ( button, info.menu ) of
                    ( 0, Just msg ) ->
                        if onLink then
                            -- the menu key on the link of a `Table.link` column is the
                            -- browser's link menu (open in a new tab, copy the address)
                            Decode.fail "the menu key on a link"

                        else
                            Decode.succeed ( msg, True )

                    _ ->
                        Decode.fail "a right click, or a row without a menu"
            )


{-| Is the target of the event a control that a cell draws for the row, marked
`data-klar-row-control` (the link of a `Table.link` column)? The keys that move
between rows also work on it, as on the row's checkbox and menu button.
-}
isRowControl : Decoder Bool
isRowControl =
    Decode.oneOf
        [ Decode.at [ "target", "dataset", "klarRowControl" ] Decode.string |> Decode.map (\_ -> True)
        , Decode.succeed False
        ]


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
            extendOrMove False target

        -- Shift+Home, Shift+End, Shift+PageUp and Shift+PageDown: the same, over a
        -- longer way, so the range is taken from this row when no anchor holds it
        jumpOrExtend target =
            extendOrMove True target

        extendOrMove jumping target =
            if shift && ctx.hasSelect then
                case ( focusMsg target, extendSelection ctx info jumping target ) of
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
            jumpOrExtend 0

        "End" ->
            jumpOrExtend (ctx.rowCount - 1)

        "PageDown" ->
            jumpOrExtend (min (ctx.rowCount - 1) (info.index + jump))

        "PageUp" ->
            jumpOrExtend (max 0 (info.index - jump))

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

With `jumping` (Shift+Home, Shift+End, Shift+PageUp, Shift+PageDown) a range that
starts here takes every row from this one to the target, and a target that cannot
be selected gives way to the nearest row towards this one that can.

-}
extendSelection : Ctx row msg -> RowInfo msg -> Bool -> Int -> Maybe { select : List String, deselect : List String, anchor : String }
extendSelection ctx info jumping target =
    if ctx.grouped || isJust ctx.data.blockSlot || info.disabled then
        Nothing

    else
        (if jumping then
            nearestSelectableKey ctx info.index target

         else
            rowKeyAt ctx target
        )
            |> Maybe.map
                (\targetKey ->
                    let
                        -- every key in order is gone through once per key press, and only when needed
                        fromAnchor =
                            if info.selected then
                                ctx.model.anchor
                                    |> Maybe.andThen
                                        (\anchorKey ->
                                            let
                                                all =
                                                    rangeKeys ctx
                                            in
                                            keysBetween anchorKey targetKey all
                                                |> Maybe.map (\range -> { anchorKey = anchorKey, range = range, all = all })
                                        )

                            else
                                Nothing

                        rowsLeft found =
                            if jumping then
                                let
                                    kept =
                                        Set.fromList found.range
                                in
                                keysBetween found.anchorKey info.key found.all
                                    |> Maybe.withDefault [ info.key ]
                                    |> List.filter (\key -> not (Set.member key kept))

                            else
                                [ info.key ]
                    in
                    case fromAnchor of
                        Just found ->
                            if found.anchorKey == info.key || List.member info.key found.range then
                                { select = found.range, deselect = [], anchor = found.anchorKey }

                            else
                                -- back towards the anchor: the row left goes out of the range
                                -- (all the rows left, after a jump over several)
                                { select = found.range, deselect = rowsLeft found, anchor = found.anchorKey }

                        Nothing ->
                            { select =
                                if jumping then
                                    keysBetween info.key targetKey (rangeKeys ctx)
                                        |> Maybe.withDefault [ info.key, targetKey ]

                                else
                                    [ info.key, targetKey ]
                            , deselect = []
                            , anchor = info.key
                            }
                )


{-| The key of the data row at this index among the rows drawn (the page, or the
window of a table that scrolls), when it can be selected.
-}
rowKeyAt : Ctx row msg -> Int -> Maybe String
rowKeyAt ctx index =
    rowsAt ctx [ index ]
        |> List.head
        |> Maybe.andThen
            (\( position, row ) ->
                if rowIsDisabled ctx.config row then
                    Nothing

                else
                    Just (ctx.keyOf position row)
            )


{-| The rows at these indexes (each with the position its key is made from),
in the order given. A row in the window drawn is found there; in a client table
that scrolls the rest are found by position among all the matching rows, which
are gone through once (the target of Shift+End lies far outside the window).
-}
rowsAt : Ctx row msg -> List Int -> List ( Int, row )
rowsAt ctx indexes =
    let
        drawn index =
            if index < ctx.data.first then
                Nothing

            else
                ctx.data.pageRows
                    |> List.drop (index - ctx.data.first)
                    |> List.head
                    |> Maybe.map (\row -> ( ctx.data.keyPosition (ctx.data.visualOffset + index), row ))

        farAway =
            List.any (\index -> drawn index == Nothing) indexes

        everyRow =
            if farAway && isLongClientTable ctx && not ctx.grouped then
                Array.fromList (ctx.data.matchingRows ())

            else
                Array.empty
    in
    List.filterMap
        (\index ->
            case drawn index of
                Just found ->
                    Just found

                Nothing ->
                    Array.get index everyRow |> Maybe.map (Tuple.pair index)
        )
        indexes


{-| The key of the row at `target`, or when that row cannot be selected, of the
nearest row towards `from` that can (never `from` itself).
-}
nearestSelectableKey : Ctx row msg -> Int -> Int -> Maybe String
nearestSelectableKey ctx from target =
    let
        step =
            if target > from then
                -1

            else
                1

        -- the target first, then only the first rows of the way back: a run of rows that
        -- cannot be selected is rarely long, and the rows are looked up in one pass
        candidates =
            if target == from then
                []

            else
                List.range 0 (min 200 (abs (target - from)) - 1)
                    |> List.map (\distance -> target + step * distance)
    in
    rowsAt ctx candidates
        |> List.filter (\( _, row ) -> not (rowIsDisabled ctx.config row))
        |> List.head
        |> Maybe.map (\( position, row ) -> ctx.keyOf position row)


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

                    _ ->
                        -- the subtotal row of the group before, or off the page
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
                            , appKeys = []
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
