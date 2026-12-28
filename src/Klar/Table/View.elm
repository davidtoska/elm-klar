module Klar.Table.View exposing (view)

{-| Composition of the table toolbar, frame, rows and footer behind Klar.Table.
-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed
import Json.Decode as Decode
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Internal.KeyBindings as KeyBindings
import Klar.Pagination as Pagination
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Sortable.Machine as Machine
import Klar.Table.Body exposing (recoverFocus, retryClicked, viewBodies)
import Klar.Table.ColumnLogic exposing (findColumn, groupColumn, isSortable, visibleColumns)
import Klar.Table.Config exposing (configure, onRetry, settings)
import Klar.Table.DomIds exposing (scrollDomId)
import Klar.Table.Footer exposing (viewFoot, viewFooter)
import Klar.Table.Header exposing (dragGroup, viewHead)
import Klar.Table.Identity exposing (isJust)
import Klar.Table.Keyboard exposing (reservedSteps)
import Klar.Table.Layout exposing (activeRowHidden, activeRowRequested, fixedWidth, hasFocusableContent, isTreegrid, pinCounts, pinOffsets, scrollVars, tableMinWidth, viewColgroup)
import Klar.Table.Order as Order
import Klar.Table.Processing exposing (process)
import Klar.Table.Selection exposing (selectionText, selectionTotal)
import Klar.Table.State exposing (page, pageSize)
import Klar.Table.Texts as Texts exposing (Texts)
import Klar.Table.Toolbar exposing (viewToolbar)
import Klar.Table.Types exposing (Attribute(..), Column(..), Ctx, DataStatus(..), Direction(..), Msg(..), State(..), VisualRow(..))
import Klar.Table.Window exposing (virtualGeometry)


view : (Msg -> msg) -> List (Attribute id row msg) -> State id -> Html msg
view toMsg attributes (State stored) =
    let
        config =
            configure attributes

        allColumns =
            List.map (\(Column col) -> col) config.columns
                |> Order.arrange stored.order
                |> Order.applyPins stored.pins

        -- The effective sort: only the sorts on columns that sort. A sort on any other
        -- column (from `setQuery` or `setSort`) is never drawn, announced or applied:
        -- everything below reads this `model`; `SortsPruned` cleans the stored state.
        sortable =
            List.filter isSortable allColumns |> List.map .id

        pruneSorts =
            List.any (\( colId, _ ) -> not (List.member colId sortable)) stored.sort

        model =
            if pruneSorts then
                { stored | sort = List.filter (\( colId, _ ) -> List.member colId sortable) stored.sort }

            else
                stored

        visible =
            visibleColumns (groupColumn config.server config.groupBy allColumns) model allColumns
                |> Order.applyPins model.pins

        pins =
            pinCounts visible

        data =
            process config model allColumns visible

        loc =
            config.locale

        keyOf index row =
            case config.rowId of
                Just toId ->
                    toId row

                Nothing ->
                    String.fromInt index

        labelOf row =
            case config.rowLabel of
                Just toLabel ->
                    toLabel row

                Nothing ->
                    case visible of
                        first :: _ ->
                            first.value loc row

                        [] ->
                            ""

        -- Selection and open rows are kept by row id. Without `rowId` they would
        -- be kept by position and follow the place, not the row, after a sort or
        -- a filter (and a bulk action would act on other rows), so the table
        -- draws no checkboxes and no details at all: the mistake shows at once.
        hasSelect =
            config.selectable && isJust config.rowId

        hasExpand =
            isJust config.expandedRow && isJust config.rowId

        hasMenu =
            isJust config.rowActions

        rowCount =
            data.rowCount

        isDisabled row =
            case config.rowDisabled of
                Just test ->
                    test row

                Nothing ->
                    False

        -- the place each row of the page is known by (see Data.keyPosition)
        places =
            if Array.isEmpty data.visual then
                List.indexedMap (\i _ -> data.offset + i) data.pageAll

            else
                data.visual
                    |> Array.toIndexedList
                    |> List.filterMap
                        (\( i, item ) ->
                            case item of
                                DataRow _ ->
                                    Just (data.keyPosition (data.visualOffset + i))

                                _ ->
                                    Nothing
                        )

        pageKeys =
            List.map2 Tuple.pair places data.pageAll
                |> List.map (\( place, row ) -> ( keyOf place row, isDisabled row ))
                |> List.filter (\( _, disabled ) -> not disabled)
                |> List.map Tuple.first

        ctx =
            { unpinned | pinOffsets = pinOffsets unpinned }

        appKeys =
            KeyBindings.usable reservedSteps config.rowKeys

        -- the next message of the table drops a sort that does not apply from the
        -- stored state, so it leaves `query` too
        pruned =
            if pruneSorts then
                SortsPruned sortable >> toMsg

            else
                toMsg

        unpinned =
            { toMsg =
                -- `maxSelection`: every message of the table is checked against the
                -- limit; without one the function is passed on as it is
                case config.maxSelection of
                    Just most ->
                        SelectionLimited most >> pruned

                    Nothing ->
                        pruned
            , config = config
            , model = model
            , t = Texts.texts loc
            , loc = loc
            , allColumns = allColumns
            , visible = visible
            , data = data
            , keyOf = keyOf
            , labelOf = labelOf
            , delay =
                case config.searchDebounce of
                    Just ms ->
                        ms

                    Nothing ->
                        if config.server /= Nothing then
                            350

                        else
                            0
            , hasSelect = hasSelect
            , hasExpand = hasExpand
            , hasMenu = hasMenu
            , pinStart = pins.start
            , pinEnd = pins.end
            , pinEndFrom = List.length visible - pins.end
            , pinOffsets = Array.empty
            , colCount =
                List.length visible
                    + (if hasSelect then
                        1

                       else
                        0
                      )
                    + (if hasExpand then
                        1

                       else
                        0
                      )
                    + (if hasMenu then
                        1

                       else
                        0
                      )
            , interactiveRows = isJust config.onRowClick || hasSelect || hasExpand || hasMenu || not (Array.isEmpty data.visual) || not (List.isEmpty appKeys)
            , grouped = not (Array.isEmpty data.visual)
            , appKeys = appKeys
            , keyShortcuts = KeyBindings.ariaKeyShortcuts { mac = Settings.platform config.settings == Settings.mac } reservedSteps config.rowKeys
            , activeRow =
                if model.activeRow < rowCount then
                    model.activeRow

                else
                    0
            , rowCount = rowCount
            , pageKeys = pageKeys
            , geometry = virtualGeometry config model rowCount
            }
    in
    Html.div
        ([ Internal.cls
            [ "klar-table"
            , "klar-table--" ++ Internal.densitySuffix model.density
            , if config.zebra then
                "klar-table--zebra"

              else
                ""
            , if config.refreshing && data.status == Ready then
                "klar-table--refreshing"

              else
                ""
            , if config.fillHeight then
                "klar-table--fill"

              else
                ""
            , if ctx.pinStart > 0 then
                "klar-table--pinned"

              else
                ""
            , if ctx.pinEnd > 0 then
                "klar-table--pinned-end"

              else
                ""
            , if config.virtual then
                "klar-table--virtual"

              else
                ""
            , if model.resizing /= Nothing then
                "klar-table--resizing"

              else
                ""
            , if columnLifted model.columnDrag then
                "klar-table--moving"

              else
                ""
            ]
         , Attr.id model.id
         , Internal.attrIf config.virtual (Internal.styleVars [ ( "--_row-h", Internal.px ctx.geometry.rowHeight ) ])
         ]
            ++ resizeTracking ctx
            ++ dragTracking ctx
        )
        [ viewToolbar ctx

        -- The slot of the marker is there in every state, so its live region is
        -- not inserted together with its text (which screen readers may miss).
        -- The retry button goes away when the data is fresh: focus waits on the table.
        , Html.div [ Internal.cls [ "klar-table__notice" ], Event.on "click" (retryClicked ctx) ]
            [ -- klar-rules: verified the div around it is drawn in every state
              Freshness.notice
                { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False }
                config.freshness
            ]
        , viewFrame ctx
        , viewFooter ctx
        , Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status", Attr.attribute "aria-live" "polite" ]
            [ Html.span [] [ Html.text (liveSummary ctx) ]

            -- where the column moved by Alt+Shift+Arrow is now (a text of its own, so
            -- that a move does not say the summary again)
            , Html.span [] [ Html.text (movedNote ctx) ]
            ]
        , resizeLayer ctx
        , recoverFocus ctx
        , Internal.viewIf (columnLifted model.columnDrag)
            (Html.div [ Internal.cls [ "klar-table__layer", "klar-table__layer--move" ] ] [])

        -- "3 selected" when the selection changes; always there, so that the first
        -- selection is announced too, and empty when nothing is selected
        -- klar-live: verified hasSelect is set by the table configuration and does not change while the table is on screen
        , Internal.viewIf hasSelect
            (Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "aria-live" "polite", Attr.id (model.id ++ "-selection-status") ]
                [ Html.text
                    (if selectionTotal ctx > 0 then
                        selectionText ctx ++ limitNote ctx

                     else
                        String.trimLeft (limitNote ctx)
                    )
                ]
            )
        ]


{-| " At most 4 rows can be selected." after the count, while the selection is
the one `maxSelection` last refused a tick against (so a refused click or Space is
heard); empty otherwise, also after any change of the selection.
-}
limitNote : Ctx row msg -> String
limitNote ctx =
    case ctx.config.maxSelection of
        Just most ->
            case ctx.model.refusal of
                Just refusal ->
                    if refusal.against == ctx.model.selection then
                        " "
                            ++ ctx.t.selectionLimit most
                            -- every other refusal differs, so it is announced again
                            ++ (if modBy 2 refusal.round == 1 then
                                    "\u{00A0}"

                                else
                                    ""
                               )

                    else
                        ""

                Nothing ->
                    ""

        Nothing ->
            ""


{-| "Customer moved to column 3 of 7." for the column last moved with
Alt+Shift+Arrow or a drag of its header, while it is shown; empty otherwise.
-}
movedNote : Ctx row msg -> String
movedNote ctx =
    case ctx.model.movedColumn of
        Just colId ->
            ctx.visible
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, col ) -> col.id == colId)
                |> List.head
                |> Maybe.map (\( index, col ) -> " " ++ ctx.t.columnMoved col.title (index + 1) (List.length ctx.visible))
                |> Maybe.withDefault ""

        Nothing ->
            ""


liveSummary : Ctx row msg -> String
liveSummary ctx =
    case ctx.data.status of
        Waiting ->
            ctx.t.loading

        Failed problem ->
            Remote.title ctx.loc problem

        Ready ->
            if ctx.config.refreshing then
                ctx.t.refreshing

            else
                let
                    -- the pages count the data rows of open groups (pagedTotal)
                    ( first, last ) =
                        if ctx.config.paged then
                            Pagination.range { page = ctx.data.page, pageSize = ctx.model.pageSize, total = ctx.data.pagedTotal }

                        else
                            ( min 1 ctx.data.pagedTotal, ctx.data.pagedTotal )

                    counted =
                        if ctx.data.total == 0 then
                            ctx.t.noRows

                        else if not ctx.data.totalKnown && ctx.config.paged then
                            -- a paged server that did not count: the same words as the pager
                            ctx.t.summaryMoreThan first last

                        else if not ctx.data.totalKnown then
                            -- a server table that scrolls, before the server said how many
                            ctx.t.summaryAtLeast first last ctx.data.pagedTotal

                        else if ctx.data.pagedTotal == 0 then
                            -- every group collapsed: no range to say
                            ctx.t.groupRows ctx.data.total ++ "."

                        else
                            ctx.t.summary first last ctx.data.pagedTotal

                    -- every sort key, in order: "Sorted by City, ascending, then by Total, descending."
                    sorted =
                        case
                            List.filterMap
                                (\( colId, direction ) ->
                                    findColumn colId ctx.allColumns
                                        |> Maybe.andThen
                                            (\col ->
                                                -- a column that does not sort is never said to
                                                if isSortable col then
                                                    Just ( col.title, direction == Descending )

                                                else
                                                    Nothing
                                            )
                                )
                                ctx.model.sort
                        of
                            [] ->
                                ""

                            keys ->
                                " " ++ ctx.t.sortedBy keys
                in
                counted ++ sorted



-- TOOLBAR


viewFrame : Ctx row msg -> Html msg
viewFrame ctx =
    let
        config =
            ctx.config

        busy =
            ctx.data.status == Waiting || (config.refreshing && ctx.data.status == Ready)
    in
    Html.div [ Internal.cls [ "klar-table__frame" ] ]
        [ Html.div
            ([ Internal.cls [ "klar-table__scroll" ]
             , Attr.id (scrollDomId ctx.model.id)

             -- Not a tab stop: only a place for focus to wait (see RetryClicked).
             -- A table with nothing to focus in it is left alone: Chrome makes
             -- such a scroll area focusable, so it can be scrolled with the keys.
             -- One that scrolls is a tab stop while the row that Tab should reach
             -- is not drawn, and hands the focus to that row. With onResetFilters
             -- it can always take focus: it is where focus goes after "Reset
             -- filters" when the table has no search box or filter button.
             , Internal.attrIf (hasFocusableContent ctx || isJust config.onResetFilters)
                (Attr.tabindex
                    (if activeRowHidden ctx then
                        0

                     else
                        -1
                    )
                )
             , Internal.attrIf (config.virtual && activeRowHidden ctx) (Event.on "focus" (activeRowRequested ctx))
             , Internal.attrIf config.virtual
                (Event.on "scroll"
                    (if config.blocks == Nothing then
                        Decode.map (Scrolled >> ctx.toMsg) (Decode.at [ "target", "scrollTop" ] Decode.float)

                     else
                        -- a table over server blocks also learns the height of the area
                        Decode.map2 (\top height -> ctx.toMsg (BlockScrolled top height))
                            (Decode.at [ "target", "scrollTop" ] Decode.float)
                            (Decode.at [ "target", "clientHeight" ] Decode.int)
                    )
                )
             , case scrollVars ctx of
                [] ->
                    Internal.noAttr

                vars ->
                    Internal.styleVars vars
             ]
                ++ (case config.label of
                        Just name ->
                            [ Attr.attribute "role" "region", Attr.attribute "aria-label" name ]

                        Nothing ->
                            []
                   )
            )
            [ let
                tableAttributes =
                    [ Internal.cls [ "klar-table__table" ]
                    , Internal.styleVars
                        (( "min-width", Internal.px (tableMinWidth ctx) )
                            -- When every column of a resizable table has a width, the table is
                            -- as wide as they are: at 100% the browser would share the rest out
                            -- among them, and a dragged edge would drift from the pointer.
                            :: (if ctx.config.resizable && List.all (\col -> fixedWidth ctx col /= Nothing) ctx.visible then
                                    [ ( "width", Internal.px (tableMinWidth ctx) ) ]

                                else
                                    []
                               )
                        )

                    -- Rows that expand make a tree grid (see isTreegrid): screen
                    -- readers then leave the arrow keys to the rows. Every other
                    -- table, also one whose rows take focus, stays a table.
                    , Internal.attrIf (isTreegrid ctx) (Attr.attribute "role" "treegrid")
                    , Internal.attrIf (isTreegrid ctx && ctx.hasSelect) (Attr.attribute "aria-multiselectable" "true")
                    , Internal.attrMaybe (Attr.attribute "aria-label") config.label
                    , Attr.attribute "aria-rowcount"
                        (if ctx.data.status == Ready && ctx.data.totalKnown then
                            String.fromInt (ctx.data.allRows + 1)

                         else
                            "-1"
                        )
                    , Attr.attribute "aria-colcount" (String.fromInt ctx.colCount)
                    , Internal.attrIf busy (Attr.attribute "aria-busy" "true")
                    ]

                parts =
                    List.concat
                        [ [ ( "colgroup", viewColgroup ctx ), ( "head", viewHead ctx ) ]
                        , viewBodies ctx
                        , [ ( "foot", viewFoot ctx ) ]
                        ]
              in
              if config.virtual then
                -- the chunks of rows come and go at the ends, and keys keep the others where they are
                Html.Keyed.node "table" tableAttributes parts

              else
                Html.table tableAttributes (List.map Tuple.second parts)
            ]
        , Html.div [ Internal.cls [ "klar-table__edge", "klar-table__edge--start" ], Attr.attribute "aria-hidden" "true" ] []
        , Html.div [ Internal.cls [ "klar-table__edge", "klar-table__edge--end" ], Attr.attribute "aria-hidden" "true" ] []
        , Internal.viewIf (config.refreshing && ctx.data.status == Ready)
            (Html.div [ Internal.cls [ "klar-table__progress" ], Attr.attribute "aria-hidden" "true" ] [])
        ]


{-| While a column is being resized the table itself follows the pointer: a mouse
reports on the table (and on the layer over the window), a finger or pen reports
the pointer events. Nothing is attached otherwise, and no subscription is needed.
-}
resizeTracking : Ctx row msg -> List (Html.Attribute msg)
resizeTracking ctx =
    case ctx.model.resizing of
        Nothing ->
            []

        Just drag ->
            let
                x =
                    Decode.field "pageX" Decode.float

                buttons =
                    Decode.oneOf [ Decode.field "buttons" Decode.int, Decode.succeed 1 ]

                moved =
                    Decode.map2
                        (\pageX pressed ->
                            if pressed == 0 then
                                ctx.toMsg ResizeEnded

                            else
                                ctx.toMsg (ResizeMoved pageX)
                        )
                        x
                        buttons
            in
            if drag.touch then
                -- A move with nothing pressed, or a lost capture, ends the drag: the
                -- pointerup may have landed outside the table.
                [ Event.on "pointermove" moved
                , Event.on "pointerup" (Decode.succeed (ctx.toMsg ResizeEnded))
                , Event.on "lostpointercapture" (Decode.succeed (ctx.toMsg ResizeEnded))
                , Event.on "pointercancel" (Decode.succeed (ctx.toMsg ResizeCancelled))
                ]

            else
                [ Event.on "mousemove" moved
                , Event.on "mouseup" (Decode.succeed (ctx.toMsg ResizeEnded))
                ]


{-| Is a header being dragged (past the press)?
-}
columnLifted : Machine.State -> Bool
columnLifted drag =
    Maybe.map .lifted drag.session |> Maybe.withDefault False


{-| While a header is pressed or dragged (`Table.columnMenu`) the table follows the
mouse, as for a resize: it moves the drop line, the button let go drops the column
among the visible columns on its side of the pins, and Escape puts it back. Once
the press is a drag a layer covers the window (`klar-table__layer--move`): the
button is let go over the layer and not over the header, so the click that follows
does not sort. A press let go without moving is a click like any other.
-}
dragTracking : Ctx row msg -> List (Html.Attribute msg)
dragTracking ctx =
    case ctx.model.columnDrag.session of
        Nothing ->
            []

        Just session ->
            let
                point x y =
                    Decode.map2 (\px py -> { x = px, y = py }) (Decode.field x Decode.float) (Decode.field y Decode.float)

                sample =
                    Decode.map3 (\page client buttons -> ctx.toMsg (ColumnDrag (Machine.PointerMoved { page = page, client = client, buttons = buttons })))
                        (point "pageX" "pageY")
                        (point "clientX" "clientY")
                        (Decode.oneOf [ Decode.field "buttons" Decode.int, Decode.succeed 1 ])
            in
            [ Event.on "mousemove" sample
            , Event.on "mouseup" (Decode.succeed (ctx.toMsg (ColumnDrag (Machine.Drop (dragGroup ctx session.source)))))
            , Internal.onKeys [ ( "Escape", ctx.toMsg (ColumnDrag Machine.Cancel) ) ]
            ]


{-| A transparent layer over the window once the mouse has moved: it keeps the
cursor and the text selection while the pointer leaves the table.
-}
resizeLayer : Ctx row msg -> Html msg
resizeLayer ctx =
    case ctx.model.resizing of
        Just drag ->
            if drag.moved && not drag.touch then
                Html.div [ Internal.cls [ "klar-table__layer" ] ] []

            else
                Html.text ""

        Nothing ->
            Html.text ""
