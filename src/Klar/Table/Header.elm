module Klar.Table.Header exposing (..)

{-| Header cells, sorting controls and system-column headings.

The header row is one Tab stop (`Klar.Internal.Roving`). The current column
(`Model.headStop`, set when one of its controls gets focus; the first column with a
control when unset, hidden or removed) keeps the sort button, the filter button and
the resize handle of its cell in the Tab order (`tabindex` 0); every other column's
are -1. ArrowLeft, ArrowRight, Home and End on a sort or filter button move focus to
the sort button of the column they go to (its filter button when it cannot be
sorted, its resize handle when it has neither), over the visible columns in the order
they are drawn, pinned ones included. The keys on the resize handle keep resizing.

The column menu trigger (`Table.columnMenu`) follows the same `tabindex`: Tab
reaches it after the other controls of the current column. Its arrow keys belong to
the menu (ArrowDown opens it), so the arrows move between columns from the sort and
filter buttons; a column whose only control is its menu keeps its trigger as a Tab
stop of its own, since nothing there could take the arrows on.

With the column menu a header can also be dragged with the mouse to move its column
(`columnDrag`): the press is on the sort button or the label, a drag begins after 4
pixels (so a click still sorts), and the column moves among the visible columns on
its own side of the pins, as with Alt+Shift+Arrow and the Move items. While the
pointer is within 40 pixels of the start or end of the part of the table that
scrolls (inside the pinned columns), the table scrolls that way a step a frame, also
when the pointer holds still (for about 2 seconds; a nudge goes on), so a column can
be dropped at a place that was off screen (see `Update.edgeFrame`); a pinned
column's drag does not scroll. The scrolling assumes a left-to-right page. Only a mouse
starts a drag: a finger on a header scrolls the table sideways as before, and touch
and pen users move columns with the menu.

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode exposing (Decoder)
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Roving as Roving
import Klar.Menu as Menu
import Klar.Sortable.Machine as Machine
import Klar.Sortable.Order as SortableOrder
import Klar.Sortable.Session exposing (Device(..))
import Klar.Table.ColumnLogic exposing (isSortable)
import Klar.Table.DomIds exposing (columnMenuDomId, resizeDomId, sortDomId, triggerDomId)
import Klar.Table.HeaderFilters exposing (viewFilterButton)
import Klar.Table.Identity exposing (lookup)
import Klar.Table.Layout exposing (PinSide(..), alignClass, currentWidth, gridPart, menuWidth, pinClasses, pinSide, pinStyle, resizeFloor, selectWidth, systemPinStyle, usableFilter)
import Klar.Table.Order as Order
import Klar.Table.Resize as Resize
import Klar.Table.Selection exposing (isBlockTable, isLongClientTable, isPicked, matchingSelectionState, passesLimit, selectableKeys, selectionTotal)
import Klar.Table.Types as Types exposing (Align(..), ColumnConfig, Ctx, DataStatus(..), Direction(..), Msg(..), Popup(..))


viewHead : Ctx row msg -> Html msg
viewHead ctx =
    let
        t =
            ctx.t

        pinClass =
            if ctx.pinStart > 0 then
                "klar-table__cell--pinned"

            else
                ""

        pageSelected =
            List.filter (isPicked ctx.model.selection) ctx.pageKeys

        ( allOn, someOn ) =
            if isLongClientTable ctx then
                matchingSelectionState ctx

            else
                let
                    all =
                        not (List.isEmpty ctx.pageKeys) && List.length pageSelected == List.length ctx.pageKeys
                in
                ( all, not all && not (List.isEmpty pageSelected) )

        -- `maxSelection`: ticking the box would select past the limit, so it is read
        -- only and its click is refused (and announced). The keys are only looked
        -- up for a table with a limit.
        refusesAll =
            case ctx.config.maxSelection of
                Just most ->
                    not allOn
                        && (if isBlockTable ctx then
                                True

                            else if isLongClientTable ctx then
                                longTablePasses most

                            else
                                passesLimit ctx ctx.pageKeys
                           )

                Nothing ->
                    False

        -- Every matching row of a long client table: the bounds decide without
        -- walking the rows (on every scroll frame of a virtual table), except when
        -- disabled rows make the count of selectable rows unknown here.
        longTablePasses most =
            if selectionTotal ctx + ctx.data.total <= most then
                False

            else
                case ctx.config.rowDisabled of
                    Nothing ->
                        ctx.data.total > most || passesLimit ctx (selectableKeys ctx)

                    Just _ ->
                        passesLimit ctx (selectableKeys ctx)
    in
    Html.thead [ Internal.cls [ "klar-table__head" ] ]
        [ Html.tr [ Attr.attribute "aria-rowindex" "1", gridPart ctx "row" ]
            (List.concat
                [ if ctx.hasSelect then
                    [ Html.th
                        [ Internal.cls [ "klar-table__th", "klar-table__th--select", pinClass ]
                        , Attr.scope "col"
                        , gridPart ctx "columnheader"
                        , systemPinStyle ctx 0
                        ]
                        [ Checkbox.view
                            [ Checkbox.id (ctx.model.id ++ "-select-page")
                            , Checkbox.ariaLabel t.selectPage
                            , Checkbox.checked allOn
                            , Checkbox.indeterminate someOn
                            , Checkbox.disabled
                                ((if isLongClientTable ctx then
                                    ctx.data.total == 0

                                  else
                                    List.isEmpty ctx.pageKeys
                                 )
                                    || ctx.data.status
                                    /= Ready
                                )
                            , Checkbox.readOnly refusesAll
                            , Checkbox.onCheck
                                (\value ->
                                    if refusesAll then
                                        ctx.toMsg SelectionRefused

                                    else if isBlockTable ctx then
                                        -- a server table that scrolls: every matching row, loaded or not
                                        if value then
                                            ctx.toMsg AllMatchingPicked

                                        else
                                            ctx.toMsg (SelectionCleared (ctx.model.id ++ "-select-page"))

                                    else if isLongClientTable ctx then
                                        ctx.toMsg (RowsSelected (selectableKeys ctx) value)

                                    else
                                        ctx.toMsg (RowsSelected ctx.pageKeys value)
                                )
                            ]
                        ]
                    ]

                  else
                    []
                , if ctx.hasExpand then
                    [ Html.th
                        [ Internal.cls [ "klar-table__th", "klar-table__th--expand", pinClass ]
                        , Attr.scope "col"
                        , gridPart ctx "columnheader"
                        , systemPinStyle ctx
                            (if ctx.hasSelect then
                                selectWidth

                             else
                                0
                            )
                        ]
                        [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text t.details ] ]
                    ]

                  else
                    []
                , List.indexedMap (viewHeaderCell ctx) ctx.visible
                , if ctx.hasMenu then
                    [ Html.th [ Internal.cls [ "klar-table__th", "klar-table__th--menu" ], Attr.scope "col", gridPart ctx "columnheader" ]
                        [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text t.actions ] ]
                    ]

                  else
                    []
                ]
            )
        ]


{-| The control that arrow keys move focus to in a column's header: its sort button,
else its filter button, else its resize handle. A column with none is not part of
the roving row.
-}
headTarget : Ctx row msg -> ColumnConfig row msg -> Maybe String
headTarget ctx col =
    if isSortable col then
        Just (sortDomId ctx.model.id col.id)

    else if usableFilter col /= Nothing then
        Just (triggerDomId ctx.model.id (FilterPopup col.id))

    else if ctx.config.resizable then
        Just (resizeDomId ctx.model.id col.id)

    else
        Nothing


{-| The visible columns that have a header control, in the order they are drawn
(pinned columns included), with the DOM id of that control.
-}
headTargets : Ctx row msg -> List ( String, String )
headTargets ctx =
    List.filterMap (\col -> headTarget ctx col |> Maybe.map (Tuple.pair col.id)) ctx.visible


{-| The header row as one roving group: one Tab stop, the current column (the one
that last had focus; the first when it is hidden, removed or has no control).
-}
headGroup : Ctx row msg -> Roving.Roving String
headGroup ctx =
    { ids = List.map Tuple.first (headTargets ctx)
    , current = ctx.model.headStop
    , disabled = always False
    , axis = Roving.Horizontal
    , wrap = False
    }


{-| ArrowLeft, ArrowRight, Home and End on a header control of this column: make
the column current and focus the control of the one it goes to. With the column
menu, Alt+Shift+ArrowLeft and Alt+Shift+ArrowRight move the column as its Move
items do, and the control (`control`, its DOM id) keeps the focus.
-}
headKeys : Ctx row msg -> Int -> String -> String -> List ( String, msg )
headKeys ctx index colId control =
    let
        targets =
            headTargets ctx

        shift offset =
            ctx.toMsg
                (case shiftedOrder ctx index colId offset of
                    Just order ->
                        ColumnShifted colId order control

                    Nothing ->
                        NoOp
                )
    in
    Roving.keys (headGroup ctx)
        (\other ->
            ctx.toMsg
                (HeadMoved other
                    (lookup other targets |> Maybe.withDefault (sortDomId ctx.model.id other))
                )
        )
        colId
        ++ (if ctx.config.columnMenu then
                [ ( "Alt+Shift+ArrowLeft", shift -1 ), ( "Alt+Shift+ArrowRight", shift 1 ) ]

            else
                []
           )


{-| The order of all the columns (hidden ones too) once the column drawn at `index`
has changed places with its visible neighbour `offset` (-1 or 1) away; Nothing at
the edge of the table or of its group: a column moves only among those on its own
side of the pins (pin or unpin to change group). The Move items of the column menu
and Alt+Shift+Arrow both use it.
-}
shiftedOrder : Ctx row msg -> Int -> String -> Int -> Maybe (List String)
shiftedOrder ctx index colId offset =
    if index + offset < 0 || pinSide ctx (index + offset) /= pinSide ctx index then
        Nothing

    else
        List.drop (index + offset) ctx.visible
            |> List.head
            |> Maybe.map
                (\other ->
                    List.map
                        (\id ->
                            if id == colId then
                                other.id

                            else if id == other.id then
                                colId

                            else
                                id
                        )
                        (List.map .id ctx.allColumns)
                )


{-| The ids of the visible columns on the same side of the pins as this one
(start-pinned, scrolling or end-pinned), in the order they are drawn: the columns a
drag of its header moves it among.
-}
dragGroup : Ctx row msg -> String -> List String
dragGroup ctx colId =
    groupOf colId (List.indexedMap (\index col -> ( col.id, pinSide ctx index )) ctx.visible)


{-| The keys with the same side as this key, in order; none when it is not there.
-}
groupOf : String -> List ( String, side ) -> List String
groupOf key sides =
    case lookup key sides of
        Just side ->
            List.filterMap
                (\( other, otherSide ) ->
                    if otherSide == side then
                        Just other

                    else
                        Nothing
                )
                sides

        Nothing ->
            []


{-| The DOM id of the control of a column's header that keeps the focus through a
drag: the one the arrow keys go to, else its menu button.
-}
dragControl : Ctx row msg -> ColumnConfig row msg -> String
dragControl ctx col =
    case headTarget ctx col of
        Just id ->
            id

        Nothing ->
            Menu.triggerId (Menu.init (columnMenuDomId ctx.model.id col.id))


{-| A press of the main mouse button on the sort button or the label of a header:
the start of a drag that is only a drag once the mouse has moved (see
`Klar.Sortable.Session.threshold`). A finger or a pen is left alone, so that it
scrolls the table.
-}
dragPress : Ctx row msg -> ColumnConfig row msg -> Decoder msg
dragPress ctx col =
    let
        group =
            dragGroup ctx col.id

        layout =
            { source = col.id, order = group, fixed = List.map (always False) group, horizontal = True }

        start =
            { control = dragControl ctx col
            , columns = List.map .id ctx.allColumns
            , scrolls = dragScrolls ctx col.id
            , edges = dragEdges ctx
            }
    in
    Decode.map7
        (\kind button primary pageX pageY clientX clientY ->
            if kind == "mouse" && button == 0 && primary && ctx.model.resizing == Nothing then
                Decode.succeed
                    (ctx.toMsg
                        (ColumnDragPressed start
                            (Machine.Press layout Mouse { x = pageX, y = pageY } { x = clientX, y = clientY })
                        )
                    )

            else
                Decode.fail "not a press of the main mouse button"
        )
        (Decode.field "pointerType" Decode.string)
        (Decode.field "button" Decode.int)
        (Decode.oneOf [ Decode.field "isPrimary" Decode.bool, Decode.succeed True ])
        (Decode.field "pageX" Decode.float)
        (Decode.field "pageY" Decode.float)
        (Decode.field "clientX" Decode.float)
        (Decode.field "clientY" Decode.float)
        |> Decode.andThen identity


{-| Does a drag of this column's header scroll the table at the edges? Only a
column that scrolls itself: a pinned one moves among the pinned columns of its side,
which stay where they are whatever the scroll.
-}
dragScrolls : Ctx row msg -> String -> Bool
dragScrolls ctx colId =
    ctx.visible
        |> List.indexedMap (\index col -> ( col.id, pinSide ctx index ))
        |> lookup colId
        |> Maybe.map ((==) Nothing)
        |> Maybe.withDefault False


{-| Where the part of the scroll area that scrolls begins and ends (see
`Types.ColumnDragStart`): the header cells of the innermost pinned column of each
side, which the drag measures, and the sticky row menu column.
-}
dragEdges : Ctx row msg -> { start : Maybe String, end : Maybe String, endInset : Float }
dragEdges ctx =
    let
        cellId index =
            List.drop index ctx.visible
                |> List.head
                |> Maybe.map (\col -> Machine.itemDomId ctx.model.columnDrag.domId col.id)
    in
    { start =
        if ctx.pinStart > 0 then
            cellId (ctx.pinStart - 1)

        else
            Nothing
    , end =
        if ctx.pinEnd > 0 then
            cellId ctx.pinEndFrom

        else
            Nothing
    , endInset =
        if ctx.hasMenu then
            toFloat menuWidth

        else
            0
    }


{-| How a header looks during a drag: whether it is the dragged one, and whether
the drop line is at its start (`Just False`) or its end (`Just True`).
-}
dragLook : Ctx row msg -> String -> { lifted : Bool, marker : Maybe Bool }
dragLook ctx colId =
    case ctx.model.columnDrag.session of
        Just session ->
            if session.lifted then
                { lifted = session.source == colId
                , marker =
                    SortableOrder.indicator session.from session.to
                        |> Maybe.andThen
                            (\line ->
                                if List.head (List.drop line.index session.order) == Just colId then
                                    Just line.after

                                else
                                    Nothing
                            )
                }

            else
                { lifted = False, marker = Nothing }

        Nothing ->
            { lifted = False, marker = Nothing }


viewHeaderCell : Ctx row msg -> Int -> ColumnConfig row msg -> Html msg
viewHeaderCell ctx index col =
    let
        model =
            ctx.model

        movable =
            ctx.config.columnMenu

        look =
            dragLook ctx col.id

        direction =
            lookup col.id model.sort

        sortPosition =
            model.sort
                |> List.indexedMap (\i ( colId, _ ) -> ( colId, i + 1 ))
                |> lookup col.id

        isPrimary =
            sortPosition == Just 1

        sortable =
            isSortable col

        filterOpen =
            model.popup == FilterPopup col.id

        sortIcon =
            Html.span
                [ Internal.cls
                    [ "klar-table__sort-icon"
                    , if direction /= Nothing then
                        "klar-table__sort-icon--active"

                      else
                        ""
                    ]
                , Attr.attribute "aria-hidden" "true"
                ]
                [ Icon.sized Icon.Small
                    (case direction of
                        Just Ascending ->
                            Icon.arrowUp

                        Just Descending ->
                            Icon.arrowDown

                        Nothing ->
                            Icon.chevronsUpDown
                    )
                , case ( sortPosition, List.length model.sort > 1 ) of
                    ( Just position, True ) ->
                        Html.span [ Internal.cls [ "klar-table__sort-order" ] ] [ Html.text (String.fromInt position) ]

                    _ ->
                        Html.text ""
                ]

        titleSpan =
            Html.span
                [ Internal.cls
                    [ "klar-table__title"
                    , if col.controls then
                        "klar-sr-only"

                      else
                        ""
                    ]
                ]
                [ Html.text col.title ]

        heading =
            if sortable then
                Html.button
                    [ Internal.cls [ "klar-table__sort" ]
                    , Attr.type_ "button"
                    , Attr.id (sortDomId model.id col.id)
                    , Attr.tabindex (Roving.tabIndex (headGroup ctx) col.id)
                    , Event.on "focus" (Decode.succeed (ctx.toMsg (HeadFocused col.id)))
                    , Internal.onKeys (headKeys ctx index col.id (sortDomId model.id col.id))
                    , Attr.title
                        (case col.hint of
                            Just value ->
                                value

                            Nothing ->
                                if ctx.config.multiSort then
                                    ctx.t.multiSortHint

                                else
                                    ctx.t.sortHint
                        )
                    , Event.on "click"
                        (Decode.field "shiftKey" Decode.bool
                            |> Decode.map (\shift -> ctx.toMsg (SortClicked col.id (shift && ctx.config.multiSort)))
                        )
                    , Internal.attrIf movable (Event.on "pointerdown" (dragPress ctx col))
                    ]
                    (if col.align == AlignRight then
                        [ sortIcon, titleSpan ]

                     else
                        [ titleSpan, sortIcon ]
                    )

            else
                Html.span
                    [ Internal.cls [ "klar-table__label" ]
                    , Internal.attrMaybe Attr.title col.hint
                    , Internal.attrIf movable (Event.on "pointerdown" (dragPress ctx col))
                    ]
                    [ titleSpan ]

        filterControl =
            case usableFilter col of
                Just _ ->
                    viewFilterButton ctx
                        col
                        filterOpen
                        [ Attr.tabindex (Roving.tabIndex (headGroup ctx) col.id)
                        , Event.on "focus" (Decode.succeed (ctx.toMsg (HeadFocused col.id)))
                        , Internal.onKeys (headKeys ctx index col.id (triggerDomId model.id (FilterPopup col.id)))
                        ]

                Nothing ->
                    Html.text ""

        menuControl =
            Internal.viewIf ctx.config.columnMenu (viewColumnMenu ctx index col)
    in
    Html.th
        [ Internal.cls
            [ "klar-table__th"
            , alignClass "klar-table__th" col.align
            , pinClasses ctx index
            , if filterOpen then
                "klar-table__th--open"

              else
                ""
            , if movable then
                "klar-table__th--movable"

              else
                ""
            , if look.lifted then
                "klar-table__th--lifted"

              else
                ""
            ]
        , Attr.scope "col"
        , gridPart ctx "columnheader"
        , pinStyle ctx index

        -- the drag measures the header cells by this id
        , Internal.attrIf movable (Internal.idAttr (Machine.itemDomId model.columnDrag.domId col.id))
        , case ( direction, isPrimary ) of
            ( Just Ascending, True ) ->
                Attr.attribute "aria-sort" "ascending"

            ( Just Descending, True ) ->
                Attr.attribute "aria-sort" "descending"

            _ ->
                Internal.attrIf sortable (Attr.attribute "aria-sort" "none")
        ]
        [ Html.div [ Internal.cls [ "klar-table__heading", alignClass "klar-table__heading" col.align ] ]
            (if col.align == AlignRight then
                [ menuControl, filterControl, heading ]

             else
                [ heading, filterControl, menuControl ]
            )
        , case look.marker of
            Just after ->
                Html.span
                    [ Internal.cls
                        [ "klar-table__drop-marker"
                        , if after then
                            "klar-table__drop-marker--after"

                          else
                            ""
                        ]
                    , Attr.attribute "aria-hidden" "true"
                    ]
                    []

            Nothing ->
                Html.text ""
        , Internal.viewIf ctx.config.resizable (viewResizeHandle ctx index col)
        ]


{-| The menu of a column's header (`Table.columnMenu`): sort it, move it a place
left or right among the visible columns, or hide it. Only what can be done is
offered.
-}
viewColumnMenu : Ctx row msg -> Int -> ColumnConfig row msg -> Html msg
viewColumnMenu ctx index col =
    let
        t =
            ctx.t

        menuState =
            case ctx.model.columnMenu of
                Just ( openId, state ) ->
                    if openId == col.id then
                        state

                    else
                        Menu.init (columnMenuDomId ctx.model.id col.id)

                Nothing ->
                    Menu.init (columnMenuDomId ctx.model.id col.id)

        neighbour offset =
            List.drop (index + offset) ctx.visible |> List.head |> Maybe.map .id

        -- a column moves only among those on its own side of the pins
        move offset label =
            case shiftedOrder ctx index col.id offset of
                Just order ->
                    [ Menu.item label (ctx.toMsg (ColumnsOrdered order)) ]

                Nothing ->
                    []

        -- what is drawn, not the flags: a column the cap leaves scrolling is not pinned
        side =
            pinSide ctx index

        declaredPin =
            ctx.config.columns
                |> List.filterMap
                    (\(Types.Column declared) ->
                        if declared.id == col.id then
                            Just
                                (if declared.pinned then
                                    Types.PinStart

                                 else if declared.pinnedEnd then
                                    Types.PinEnd

                                 else
                                    Types.Unpinned
                                )

                        else
                            Nothing
                    )
                |> List.head
                |> Maybe.withDefault Types.Unpinned

        pinOrder choice =
            Order.pin choice
                col.id
                (List.map
                    (\other -> { id = other.id, pinned = other.pinned, pinnedEnd = other.pinnedEnd, shown = List.any (\v -> v.id == other.id) ctx.visible })
                    ctx.allColumns
                )

        pinItem choice label =
            Menu.item label
                (ctx.toMsg
                    (ColumnPinned col.id
                        (if choice == declaredPin then
                            Nothing

                         else
                            Just choice
                        )
                        (pinOrder choice)
                    )
                )

        pinItems =
            List.concat
                [ if side == Just PinStart then
                    []

                  else
                    [ pinItem Types.PinStart t.pinStart ]
                , if side == Just PinEnd then
                    []

                  else
                    [ pinItem Types.PinEnd t.pinEnd ]
                , if side /= Nothing then
                    [ pinItem Types.Unpinned t.unpin ]

                  else
                    []
                ]

        items =
            List.concat
                [ if isSortable col then
                    [ Menu.item t.sortAscending (ctx.toMsg (ColumnSorted col.id Ascending))
                    , Menu.item t.sortDescending (ctx.toMsg (ColumnSorted col.id Descending))
                    ]

                  else
                    []
                , move -1 t.moveLeft
                , move 1 t.moveRight
                , pinItems
                , if col.hideable && List.length ctx.visible > 1 then
                    [ Menu.item t.hideColumn
                        (ctx.toMsg
                            (ColumnHidden col.id
                                (case neighbour 1 of
                                    Just next ->
                                        Just next

                                    Nothing ->
                                        neighbour -1
                                )
                            )
                        )
                    ]

                  else
                    []
                ]
    in
    Menu.view (\menuMsg -> ctx.toMsg (ColumnMenu col.id menuMsg))
        [ Menu.kebab (t.columnMenu col.title)
        , Menu.trigger
            [ Button.small
            , Button.htmlAttrs
                [ -- a column whose only control is its menu is no arrow target (the
                  -- trigger's arrows open the menu), so its trigger keeps a stop of its own
                  Attr.tabindex
                    (if headTarget ctx col == Nothing then
                        0

                     else
                        Roving.tabIndex (headGroup ctx) col.id
                    )
                , Event.on "focus" (Decode.succeed (ctx.toMsg (HeadFocused col.id)))
                ]
            ]
        , Menu.items items
        , Menu.settings ctx.config.settings
        ]
        menuState


{-| The handle at the right edge of a resizable column's header: a separator that
the pointer drags and that takes keys. It is in the header cell but not in the sort
button, so a drag does not sort. It is the same element whatever the width, so it
keeps the focus while the keys resize.
-}
viewResizeHandle : Ctx row msg -> Int -> ColumnConfig row msg -> Html msg
viewResizeHandle ctx index col =
    let
        current =
            currentWidth ctx col

        -- the width the browser gave the cell, which a column that shares the space has no other way to tell
        measured =
            Decode.oneOf [ Decode.at [ "target", "parentElement", "offsetWidth" ] Decode.int, Decode.succeed current ]

        -- a column pinned at the end grows to the left: its right edge stays put
        fromStart =
            pinSide ctx index == Just PinEnd

        dragging =
            case ctx.model.resizing of
                Just drag ->
                    drag.column == col.id

                Nothing ->
                    False
    in
    Html.div
        [ Internal.cls
            [ "klar-table__resize"
            , if fromStart then
                "klar-table__resize--start"

              else
                ""
            , if dragging then
                "klar-table__resize--active"

              else
                ""
            ]
        , Attr.id (resizeDomId ctx.model.id col.id)
        , Attr.attribute "role" "separator"
        , Attr.attribute "aria-orientation" "vertical"
        , Attr.tabindex (Roving.tabIndex (headGroup ctx) col.id)
        , Event.on "focus" (Decode.succeed (ctx.toMsg (HeadFocused col.id)))
        , Attr.attribute "aria-label" (ctx.t.resizeColumn col.title)
        , Attr.attribute "aria-valuenow" (String.fromInt current)

        -- A declared width may be narrower than the minimum a user can drag to; the
        -- range still holds the value, so a screen reader never hears it outside.
        , Attr.attribute "aria-valuemin" (String.fromInt (min current (Resize.minimum (resizeFloor col))))
        , Attr.attribute "aria-valuemax" (String.fromInt Resize.maximum)
        , Event.stopPropagationOn "pointerdown" (resizePointerDown ctx col fromStart measured)
        , Event.preventDefaultOn "mousedown" (resizeMouseDown ctx)
        , Event.stopPropagationOn "click" (Decode.succeed ( ctx.toMsg NoOp, True ))
        , Event.on "dblclick" (Decode.succeed (ctx.toMsg (ColumnResized col.id Nothing)))
        , Event.custom "keydown" (resizeKeys ctx col measured)
        ]
        []


{-| A press of the main button, or of a finger or pen.
-}
resizePointerDown : Ctx row msg -> ColumnConfig row msg -> Bool -> Decoder Int -> Decoder ( msg, Bool )
resizePointerDown ctx col fromStart measured =
    Decode.map5
        (\kind button primary x width ->
            if button == 0 && primary then
                Decode.succeed ( ctx.toMsg (ResizeStarted col.id (resizeFloor col) (kind /= "mouse") fromStart x width), True )

            else
                Decode.fail "not the main button"
        )
        (Decode.field "pointerType" Decode.string)
        (Decode.field "button" Decode.int)
        (Decode.oneOf [ Decode.field "isPrimary" Decode.bool, Decode.succeed True ])
        (Decode.field "pageX" Decode.float)
        measured
        |> Decode.andThen identity


{-| Keeps the browser from starting a text selection or a native drag when the main
mouse button goes down on the handle.
-}
resizeMouseDown : Ctx row msg -> Decoder ( msg, Bool )
resizeMouseDown ctx =
    Decode.field "button" Decode.int
        |> Decode.andThen
            (\button ->
                if button == 0 then
                    Decode.succeed ( ctx.toMsg NoOp, True )

                else
                    Decode.fail "not the main button"
            )


{-| The keys of the handle: Left and Right by 16 pixels (64 with Shift), Home and
End to the narrowest and the widest, Enter to go back to the declared width, and
Escape to give up a drag. Keys with Ctrl, Alt or Meta are left alone, and so is
a key of an input method composition.
-}
resizeKeys : Ctx row msg -> ColumnConfig row msg -> Decoder Int -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
resizeKeys ctx col measured =
    Decode.map2 Tuple.pair Internal.keyEvent measured
        |> Decode.andThen
            (\( event, current ) ->
                let
                    handled message =
                        Decode.succeed { message = ctx.toMsg message, stopPropagation = True, preventDefault = True }
                in
                if event.ctrl || event.meta || event.alt then
                    Decode.fail "a key with Ctrl, Cmd or Alt"

                else if event.key == "Escape" && ctx.model.resizing /= Nothing then
                    handled ResizeCancelled

                else
                    case Resize.key { key = event.key, shift = event.shift, minWidth = resizeFloor col, current = current } of
                        Just width ->
                            handled (ColumnResized col.id width)

                        Nothing ->
                            Decode.fail "unhandled key"
            )
