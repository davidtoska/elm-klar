module Klar.Table.Body exposing (..)

{-| Loading, empty, failed and data bodies, keyed rows, details and cells.
-}

import Array
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed
import Json.Decode as Decode exposing (Decoder)
import Klar.Button as Button
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.ErrorState.Setup as ErrorStateSetup
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Window as Window
import Klar.Link.Destination as Destination
import Klar.Menu as Menu
import Klar.Overlay.Focus as Focus
import Klar.Remote exposing (Problem)
import Klar.Search as Search
import Klar.Settings as Settings
import Klar.Skeleton as Skeleton
import Klar.Table.Blocks exposing (Slot(..))
import Klar.Table.ColumnLogic exposing (hasFooter)
import Klar.Table.DomIds exposing (detailDomId, rowDomId, rowMenuDomId, scrollDomId)
import Klar.Table.Footer exposing (footerContent)
import Klar.Table.Identity exposing (isJust)
import Klar.Table.Keyboard exposing (groupRowKeys, ignoreControls, rangeKeysTo, rowContextMenu, rowKeys, startsOnControl)
import Klar.Table.Layout exposing (dataCellClasses, gridPart, isFiltered, isTreegrid, pinLeft, pinStyle, selectWidth, systemCells, systemPinStyle)
import Klar.Table.Selection exposing (isPicked, passesLimit, rowIsDisabled)
import Klar.Table.Toolbar exposing (resetFiltersButton)
import Klar.Table.Types exposing (ColumnConfig, Ctx, DataStatus(..), Msg(..), RowInfo, VisualRow(..))
import Klar.Table.Window exposing (virtualWindow)
import Set exposing (Set)


viewBody : Ctx row msg -> Html msg
viewBody ctx =
    Html.Keyed.node "tbody"
        [ Internal.cls [ "klar-table__body" ], rowLeft ctx ]
        (case ctx.data.status of
            Waiting ->
                skeletonRows ctx

            Failed problem ->
                [ ( "state-error"
                  , stateRow ctx
                        -- the click on "Try again" bubbles to the wrapper, which
                        -- keeps focus in the table when the button goes away
                        (Html.div [ Event.on "click" (retryClicked ctx) ]
                            [ ErrorState.view
                                (List.filterMap identity
                                    [ Just ErrorState.compact

                                    -- the table's own status region says the failure
                                    , Just ErrorStateSetup.silent
                                    , Just (ErrorState.settings (Settings.default |> Settings.withLocale ctx.loc))
                                    , Maybe.map ErrorState.onRetry ctx.config.onRetry
                                    ]
                                )
                                problem
                            ]
                        )
                  )
                ]

            Ready ->
                if noRowsDrawn ctx then
                    [ ( "state-empty", stateRow ctx (viewEmpty ctx) ) ]

                else
                    List.concatMap Tuple.second (drawnRows ctx)
        )


rowLeft : Ctx row msg -> Html.Attribute msg
rowLeft ctx =
    Event.on "focusout" (Focus.left (ctx.toMsg RowLeft))


{-| Drawn while the row with the focus is not where it was: new data moved it, which drops
its focus, or took it away.
-}
recoverFocus : Ctx row msg -> Html msg
recoverFocus ctx =
    case ctx.model.focused of
        Just held ->
            let
                place =
                    placeOf ctx held
            in
            if place == Just held.place then
                Html.text ""

            else
                Focus.recover ctx.model.id (RowMoved place >> ctx.toMsg)

        Nothing ->
            Html.text ""


{-| Where the row with the focus is now. Asks for the row at its old place first: that is
nearly always the answer, and a table can have many thousand rows.
-}
placeOf : Ctx row msg -> Focus.Held -> Maybe Int
placeOf ctx held =
    let
        isHeld ( index, row ) =
            rowKey ctx index row == held.key

        find rows =
            case rows of
                first :: rest ->
                    if isHeld first then
                        Just (Tuple.first first)

                    else
                        find rest

                [] ->
                    Nothing

        dataPlaces =
            Array.toIndexedList ctx.data.visual
                |> List.filterMap
                    (\( i, entry ) ->
                        case entry of
                            DataRow _ ->
                                Just (ctx.data.first + i)

                            _ ->
                                Nothing
                    )

        same =
            if ctx.grouped then
                Nothing

            else
                List.drop (held.place - ctx.data.first) ctx.data.pageRows
                    |> List.head
                    |> Maybe.andThen (\row -> find [ ( held.place, row ) ])
    in
    case same of
        Just place ->
            Just place

        Nothing ->
            if ctx.grouped then
                find (List.map2 Tuple.pair dataPlaces ctx.data.pageRows)

            else
                find (List.indexedMap (\i row -> ( ctx.data.first + i, row )) ctx.data.pageRows)


rowKey : Ctx row msg -> Int -> row -> String
rowKey ctx index row =
    -- in a grouped table the place of the row in group order (Data.keyPosition)
    ctx.keyOf (ctx.data.keyPosition (ctx.data.visualOffset + index)) row


isBlockTable : Ctx row msg -> Bool
isBlockTable ctx =
    case ctx.data.blockSlot of
        Just _ ->
            True

        Nothing ->
            False


{-| Nothing to draw: no data rows, and in a grouped table no group rows either (a
table whose groups are all collapsed still draws them).
-}
noRowsDrawn : Ctx row msg -> Bool
noRowsDrawn ctx =
    if isBlockTable ctx then
        -- a table over blocks draws a skeleton for a row still to come
        ctx.data.totalKnown && ctx.data.total == 0

    else if ctx.grouped then
        Array.isEmpty ctx.data.visual

    else
        List.isEmpty ctx.data.pageRows


{-| The rows drawn, each with its index among the rows of the table (what the keys
move over): the data rows of the page or the window, and in a grouped table the
group rows between them.
-}
drawnRows : Ctx row msg -> List ( Int, List ( String, Html msg ) )
drawnRows ctx =
    case ctx.data.blockSlot of
        Just slotAt ->
            blockRows ctx slotAt

        Nothing ->
            drawnPageRows ctx


{-| The rows in view of a server table that scrolls over blocks: a loaded row as
any row, a row still to come as a skeleton row, and a row of a block that failed
as an empty row, except the first one of that block in view, which says which rows
could not be loaded and offers Try again (`onRetry`).
-}
blockRows : Ctx row msg -> (Int -> Slot row) -> List ( Int, List ( String, Html msg ) )
blockRows ctx slotAt =
    let
        shown =
            Window.window virtualWindow ctx.geometry ctx.model.scroll

        -- every row is keyed by its position, so a skeleton row that holds the
        -- focus becomes the loaded or failed row in place and keeps it; so all three
        -- draw the row's id as an attribute (Elm removes an `Attr.id` property by
        -- writing "") and can hold the focus
        slotKey index =
            "slot-" ++ String.fromInt index

        draw index =
            case slotAt index of
                Present row ->
                    case viewRowAndDetail ctx index row of
                        ( _, rowHtml ) :: details ->
                            ( index, ( slotKey index, rowHtml ) :: details )

                        [] ->
                            ( index, [] )

                Missing ->
                    ( index, [ ( slotKey index, pendingRow ctx index ) ] )

                Failing block ->
                    ( index
                    , [ ( slotKey index
                        , failedRow ctx index (index == block.first || index == shown.first) block
                        )
                      ]
                    )
    in
    List.map draw (List.range shown.first (min ctx.data.rowCount shown.end - 1))


{-| A row still to come in a server table that scrolls: a skeleton that the keys
move over like a row (it can hold the focus while its block is on its way).
-}
pendingRow : Ctx row msg -> Int -> Html msg
pendingRow ctx index =
    let
        domId =
            rowDomId ctx.model.id index
    in
    Html.tr
        ([ Internal.cls [ "klar-table__row", "klar-table__row--skeleton" ]
         , Attr.attribute "id" domId
         , gridPart ctx "row"
         , rowIndexAttr index
         , Attr.attribute "aria-busy" "true"
         , Attr.attribute "aria-label" ctx.t.loading
         ]
            ++ rowFocusAttrs ctx index "" (rowKeys ctx (inertRowInfo index domId))
        )
        (skeletonCells ctx index)


{-| The `aria-rowindex` of the row at a place among all the rows: the header row
is the first, so it is the place plus 2.
-}
rowIndexAttr : Int -> Html.Attribute msg
rowIndexAttr at =
    Attr.attribute "aria-rowindex" (String.fromInt (at + 2))


trueFalse : Bool -> String
trueFalse flag =
    if flag then
        "true"

    else
        "false"


{-| What a group row and a subtotal row have in common: the classes, the id, the
place among the rows and the grid role.
-}
rowShell : Ctx row msg -> List String -> String -> Int -> List (Html.Attribute msg)
rowShell ctx classes domId at =
    [ Internal.cls classes, Attr.id domId, rowIndexAttr at, gridPart ctx "row" ]


{-| The tab stop of a row (the active one), its focus message and its keys.
-}
rowFocusAttrs : Ctx row msg -> Int -> String -> Decoder ( msg, Bool ) -> List (Html.Attribute msg)
rowFocusAttrs ctx index key keydown =
    [ Attr.tabindex
        (if index == ctx.activeRow then
            0

         else
            -1
        )
    , onRowFocus ctx index key
    , Event.preventDefaultOn "keydown" keydown
    ]


{-| focusin, not focus: it also tells when a control in the row got the focus.
-}
onRowFocus : Ctx row msg -> Int -> String -> Html.Attribute msg
onRowFocus ctx index key =
    let
        held =
            -- the rows of a table that scrolls over blocks keep their places
            if key == "" || isBlockTable ctx then
                Nothing

            else
                Just key
    in
    Event.on "focusin" (Focus.hold (RowFocused index held >> ctx.toMsg))


{-| The facts of a row that cannot be picked, opened or acted on.
-}
inertRowInfo : Int -> String -> RowInfo msg
inertRowInfo index domId =
    { index = index
    , key = ""
    , domId = domId
    , disabled = True
    , selected = False
    , expanded = False
    , click = Nothing
    , menu = Nothing
    , menuTrigger = ""
    , appKeys = []
    }


{-| A row of a block that could not be loaded. The first one in view says which
rows and has the Try again button; the others keep the room. Like a skeleton row
it has the row's id and the keys move over it, so a skeleton row that held the
focus keeps it when its block fails.
-}
failedRow : Ctx row msg -> Int -> Bool -> { problem : Problem, first : Int, last : Int } -> Html msg
failedRow ctx index first block =
    let
        domId =
            rowDomId ctx.model.id index
    in
    Html.tr
        ([ Internal.cls [ "klar-table__row", "klar-table__row--failed" ]
         , Attr.attribute "id" domId
         , gridPart ctx "row"
         , rowIndexAttr index
         ]
            ++ rowFocusAttrs ctx index "" (rowKeys ctx (inertRowInfo index domId))
        )
        [ Html.td [ Internal.cls [ "klar-table__td", "klar-table__failed-cell" ], Attr.colspan ctx.colCount, gridPart ctx "gridcell" ]
            (if first then
                [ Html.span [ Internal.cls [ "klar-table__failed-text" ] ] [ Html.text (ctx.t.blockFailed (block.first + 1) (block.last + 1)) ]
                , case ctx.config.onRetry of
                    Just retry ->
                        Button.view [ Button.small, Button.onClick retry ] ctx.t.tryAgain

                    Nothing ->
                        Html.text ""
                ]

             else
                []
            )
        ]


drawnPageRows : Ctx row msg -> List ( Int, List ( String, Html msg ) )
drawnPageRows ctx =
    if ctx.grouped then
        let
            step entry ( index, rows, acc ) =
                case ( entry, rows ) of
                    ( GroupRow group, _ ) ->
                        ( index + 1, rows, ( index, [ viewGroupRow ctx index group ] ) :: acc )

                    ( SubtotalRow subtotal, _ ) ->
                        ( index + 1, rows, ( index, [ viewSubtotalRow ctx index subtotal ] ) :: acc )

                    ( DataRow _, row :: rest ) ->
                        ( index + 1, rest, ( index, viewRowAndDetail ctx index row ) :: acc )

                    ( DataRow _, [] ) ->
                        ( index, rows, acc )

            ( _, _, drawn ) =
                Array.foldl step ( ctx.data.first, ctx.data.pageRows, [] ) ctx.data.visual
        in
        List.reverse drawn

    else
        List.indexedMap (\i row -> ( ctx.data.first + i, viewRowAndDetail ctx (ctx.data.first + i) row )) ctx.data.pageRows


{-| The row of a group: its name and number of rows, with a button that collapses
and expands it. In the tree grid it is a row of level 1 that says whether it is
expanded; the data rows under it are of level 2. ArrowRight and ArrowLeft, Enter and
Space expand and collapse it.
-}
viewGroupRow : Ctx row msg -> Int -> { key : String, title : String, count : Int, collapsed : Bool, repeatedFrom : Maybe Int } -> ( String, Html msg )
viewGroupRow ctx index group =
    let
        domId =
            rowDomId ctx.model.id index

        -- the place of the group row among all the rows (a repeated one: its own)
        at =
            Maybe.withDefault (ctx.data.visualOffset + index) group.repeatedFrom

        toggle =
            let
                -- once collapsed, a group row lives on the page of the data rows
                -- before it; when that is an earlier page (the row is repeated, or
                -- it starts this page), go there with it and keep it focused
                before =
                    ctx.data.dataBefore at

                targetPage =
                    if before == 0 then
                        1

                    else
                        (before - 1) // max 1 ctx.model.pageSize + 1
            in
            if not group.collapsed && ctx.config.paged && not ctx.config.virtual && targetPage < ctx.data.page then
                ctx.toMsg (GroupCollapsedAway { key = group.key, page = targetPage, row = at - ctx.data.pageStartOf targetPage })

            else
                ctx.toMsg (GroupToggled group.key)

        title =
            if String.isEmpty (String.trim group.title) then
                "–"

            else
                group.title
    in
    ( "group-" ++ group.key
    , Html.tr
        (rowShell ctx
            [ "klar-table__row"
            , "klar-table__group-row"
            , if group.collapsed then
                "klar-table__group-row--collapsed"

              else
                ""
            ]
            domId
            at
            ++ [ Attr.attribute "aria-level" "1"
               , Attr.attribute "aria-expanded" (trueFalse (not group.collapsed))
               ]
            ++ rowFocusAttrs ctx index "" (groupRowKeys ctx index domId (not group.collapsed) toggle)
            ++ [ Event.on "click" (ignoreControls toggle) ]
        )
        (groupCells ctx
            group.key
            -- with subtotal rows an open group says its aggregates once, at its end
            (group.collapsed || not (subtotalsDrawn ctx))
            [ Html.button
                [ Internal.cls [ "klar-table__group-toggle" ]
                , Attr.type_ "button"
                , Attr.tabindex -1
                , Attr.attribute "aria-label"
                    (if group.collapsed then
                        ctx.t.expandGroup title

                     else
                        ctx.t.collapseGroup title
                    )
                , Event.on "click" (Decode.succeed toggle)
                ]
                [ Icon.sized Icon.Small Icon.chevronRight ]
            , Html.span [ Internal.cls [ "klar-table__group-title" ] ] [ Html.text title ]
            , Html.span [ Internal.cls [ "klar-table__group-count" ] ] [ Html.text (ctx.t.groupRows group.count) ]
            ]
        )
    )


{-| Does a grouped table draw a subtotal row at the end of each open group? With
`groupSubtotals` and a visible column with a footer: the same test as
`Processing.processClient`, which puts the `SubtotalRow`s among the visual rows.
-}
subtotalsDrawn : Ctx row msg -> Bool
subtotalsDrawn ctx =
    ctx.config.groupSubtotals && List.any hasFooter ctx.visible


{-| The subtotal row at the end of an open group (`groupSubtotals`): "Subtotal"
and the group's name, then the aggregates of the footers for the rows of the
group, under their columns, as on the group row. In the tree grid it is a row of
level 2, a sibling of the group's rows; the keys move over it as over any row, and
ArrowLeft goes to the row of its group. It cannot be selected, opened or expanded.
-}
viewSubtotalRow : Ctx row msg -> Int -> { key : String, title : String, count : Int } -> ( String, Html msg )
viewSubtotalRow ctx index subtotal =
    let
        domId =
            rowDomId ctx.model.id index

        title =
            if String.isEmpty (String.trim subtotal.title) then
                "–"

            else
                subtotal.title
    in
    ( "subtotal-" ++ subtotal.key
    , Html.tr
        (rowShell ctx [ "klar-table__row", "klar-table__subtotal-row" ] domId (ctx.data.visualOffset + index)
            ++ Internal.attrIf (isTreegrid ctx) (Attr.attribute "aria-level" "2")
            :: (if ctx.interactiveRows then
                    rowFocusAttrs ctx index "" (rowKeys ctx (inertRowInfo index domId))

                else
                    []
               )
        )
        (groupCells ctx
            subtotal.key
            True
            [ Html.span [ Internal.cls [ "klar-table__group-title" ] ] [ Html.text (ctx.t.subtotal title) ] ]
        )
    )


{-| The cells of a group row or a subtotal row. Without column footers one cell
across the row. With them, the aggregates of the footers stand under their columns
for the rows of the group (as the footer of the table does for all the rows), and
the name of the group spans the columns before the first one with a footer. When
the first column has a footer itself, the name takes the first column (and the
cells of the checkbox and the toggle before it) and the aggregate of that column
follows the name at the end of the same cell. Without `withAggregates` the cells
are there, empty (an open group whose subtotal row says them).
-}
groupCells : Ctx row msg -> String -> Bool -> List (Html msg) -> List (Html msg)
groupCells ctx key withAggregates title =
    let
        nameCell span content =
            Html.td
                [ Internal.cls [ "klar-table__td", "klar-table__group" ]
                , gridPart ctx "gridcell"
                , Attr.colspan span
                ]
                [ Html.div [ Internal.cls [ "klar-table__group-inner" ] ] content ]
    in
    if List.any hasFooter ctx.visible then
        let
            leading =
                List.length (takeWhileNoFooter ctx.visible)

            system =
                List.length (systemCells ctx (\_ -> []))

            -- the rows of the group alone: no totals kept for all the rows
            data =
                ctx.data

            groupCtx =
                { ctx | data = { data | totals = \_ -> Nothing, moneyTotals = \_ -> Nothing } }

            rows () =
                ctx.data.groupRows key

            aggregate index col =
                if withAggregates && hasFooter col then
                    footerContent groupCtx rows index col

                else
                    []

            aggregateCell index col =
                Html.td [ Internal.cls (dataCellClasses ctx index col), pinStyle ctx index, gridPart ctx "gridcell" ]
                    [ Html.div [ Internal.cls [ "klar-table__cell", "klar-table__group-aggregate" ] ]
                        (aggregate index col)
                    ]

            -- the first column has a footer: its aggregate goes into the name cell
            -- (nothing at all without one, so that the name keeps the whole cell)
            first =
                case ( leading, ctx.visible ) of
                    ( 0, col :: _ ) ->
                        case aggregate 0 col of
                            [] ->
                                []

                            content ->
                                [ Html.span [ Internal.cls [ "klar-table__group-aggregate", "klar-table__group-aggregate--inline" ] ] content ]

                    _ ->
                        []
        in
        List.concat
            [ [ nameCell (system + max 1 leading) (title ++ first) ]
            , List.indexedMap aggregateCell ctx.visible |> List.drop (max 1 leading)
            , if ctx.hasMenu then
                [ Html.td [ Internal.cls [ "klar-table__td", "klar-table__td--menu" ], gridPart ctx "gridcell" ] [] ]

              else
                []
            ]

    else
        [ nameCell ctx.colCount title ]


takeWhileNoFooter : List (ColumnConfig row msg) -> List (ColumnConfig row msg)
takeWhileNoFooter columns =
    case columns of
        col :: rest ->
            if hasFooter col then
                []

            else
                col :: takeWhileNoFooter rest

        [] ->
            []


{-| The bodies of the table: one, or for a table that scrolls the empty room
above the rows in view, the rows in chunks of a `tbody` each, and the empty room
below them.
-}
viewBodies : Ctx row msg -> List ( String, Html msg )
viewBodies ctx =
    if ctx.config.virtual && ctx.data.status == Ready && not (noRowsDrawn ctx) then
        let
            drawn =
                drawnRows ctx

            height =
                ctx.geometry.rowHeight

            -- the room above and below the drawn rows, in pixels: the rows' own
            -- height, or less when a million rows are scaled into Window.maxHeight
            shown =
                Window.window virtualWindow ctx.geometry ctx.model.scroll

            above =
                max 0 (shown.before + (ctx.data.first - shown.first) * height)

            below =
                max 0 (Window.scrolledHeight ctx.geometry - above - List.length drawn * height)

            chunk =
                virtualWindow.chunk

            chunks =
                drawn
                    |> List.foldr
                        (\( index, row ) groups ->
                            case groups of
                                ( number, members ) :: rest ->
                                    if number == index // chunk then
                                        ( number, ( index, row ) :: members ) :: rest

                                    else
                                        ( index // chunk, [ ( index, row ) ] ) :: groups

                                [] ->
                                    [ ( index // chunk, [ ( index, row ) ] ) ]
                        )
                        []
        in
        List.concat
            [ spacerBody ctx "top" above
            , List.map
                (\( number, members ) ->
                    ( "chunk-" ++ String.fromInt number
                    , Html.Keyed.node "tbody"
                        [ Internal.cls [ "klar-table__body" ], rowLeft ctx ]
                        (List.concatMap Tuple.second members)
                    )
                )
                chunks
            , spacerBody ctx "bottom" below
            ]

    else
        [ ( "body", viewBody ctx ) ]


{-| The room, in pixels, of the rows of a table that scrolls that are not drawn.
-}
spacerBody : Ctx row msg -> String -> Int -> List ( String, Html msg )
spacerBody ctx place pixels =
    if pixels <= 0 then
        []

    else
        [ ( "spacer-" ++ place
          , Html.tbody [ Internal.cls [ "klar-table__spacer-body" ], Attr.attribute "aria-hidden" "true" ]
                [ Html.tr [ Internal.styleVars [ ( "height", Internal.px pixels ) ] ]
                    [ Html.td [ Attr.colspan ctx.colCount ] [] ]
                ]
          )
        ]


{-| A click on the retry button (the error state has no other control).
-}
retryClicked : Ctx row msg -> Decoder msg
retryClicked ctx =
    Decode.field "target" (startsOnControl 0)
        |> Decode.andThen
            (\onControl ->
                if onControl then
                    Decode.succeed (ctx.toMsg RetryClicked)

                else
                    Decode.fail "not the retry button"
            )


stateRow : Ctx row msg -> Html msg -> Html msg
stateRow ctx content =
    Html.tr [ Internal.cls [ "klar-table__state-row" ], gridPart ctx "row" ]
        [ Html.td [ Internal.cls [ "klar-table__state-cell" ], Attr.colspan ctx.colCount, gridPart ctx "gridcell" ]
            [ Html.div [ Internal.cls [ "klar-table__state" ] ] [ content ] ]
        ]


viewEmpty : Ctx row msg -> Html msg
viewEmpty ctx =
    let
        t =
            ctx.t

        filtered =
            isFiltered ctx
    in
    if ctx.data.total > 0 then
        EmptyState.view
            [ EmptyState.compact
            , EmptyState.icon Icon.fileText
            , EmptyState.title t.emptyPage
            , EmptyState.description t.emptyPageDescription
            , EmptyState.actions [ Button.view [ Button.onClick (ctx.toMsg FirstPageClicked) ] t.firstPage ]
            ]

    else if filtered then
        EmptyState.view
            ([ EmptyState.compact
             , EmptyState.icon Icon.search
             , EmptyState.title t.noMatches
             , EmptyState.description t.noMatchesDescription
             ]
                -- only noMatchState words it: an emptyState ("No orders yet",
                -- "Create your first order") is not true while rows are hidden
                ++ ctx.config.noMatchState
                -- after the application's attributes: the way back to the rows always stays
                ++ [ EmptyState.actions [ resetFiltersButton ctx [] t.clearSearchAndFilters AllCleared ] ]
            )

    else
        EmptyState.view
            ([ EmptyState.compact
             , EmptyState.icon Icon.inbox
             , EmptyState.title t.noData
             , EmptyState.description t.noDataDescription
             ]
                ++ ctx.config.emptyState
            )


skeletonRows : Ctx row msg -> List ( String, Html msg )
skeletonRows ctx =
    let
        count =
            if ctx.config.paged then
                clamp 1 100 ctx.model.pageSize

            else
                8
    in
    List.range 0 (count - 1)
        |> List.map (\i -> ( "skeleton-" ++ String.fromInt i, skeletonRow ctx i ))


skeletonRow : Ctx row msg -> Int -> Html msg
skeletonRow ctx i =
    Html.tr [ Internal.cls [ "klar-table__row", "klar-table__row--skeleton" ], Attr.attribute "aria-hidden" "true" ]
        (skeletonCells ctx i)


skeletonCells : Ctx row msg -> Int -> List (Html msg)
skeletonCells ctx i =
    let
        widthFor j col =
            let
                spread =
                    modBy 41 ((i * 37 + j * 61 + 17) * 13)
            in
            if col.numeric then
                30 + modBy 25 spread

            else
                45 + spread
    in
    List.concat
        [ systemCells ctx (\_ -> [])
        , List.indexedMap
            (\j col ->
                Html.td [ Internal.cls (dataCellClasses ctx j col), pinStyle ctx j ]
                    [ if col.controls then
                        Html.text ""

                      else
                        Skeleton.line (widthFor j col)
                    ]
            )
            ctx.visible
        , if ctx.hasMenu then
            [ Html.td [ Internal.cls [ "klar-table__td", "klar-table__td--menu" ] ] [] ]

          else
            []
        ]


viewRowAndDetail : Ctx row msg -> Int -> row -> List ( String, Html msg )
viewRowAndDetail ctx index row =
    let
        key =
            rowKey ctx index row

        expanded =
            ctx.hasExpand && Set.member key ctx.model.expanded

        rowHtml =
            viewRow ctx index row key expanded
    in
    case ( expanded, ctx.config.expandedRow ) of
        ( True, Just render ) ->
            [ ( "row-" ++ key, rowHtml )
            , ( "detail-" ++ key
              , Html.tr
                    [ Internal.cls [ "klar-table__detail-row" ]
                    , Attr.id (detailDomId ctx.model.id index)
                    , gridPart ctx "row"

                    -- in the tree grid the details are the child of their row
                    , Internal.attrIf (isTreegrid ctx)
                        (Attr.attribute "aria-level"
                            (if ctx.grouped then
                                "3"

                             else
                                "2"
                            )
                        )
                    ]
                    [ Html.td
                        [ Internal.cls [ "klar-table__detail" ]
                        , gridPart ctx "gridcell"
                        , Attr.colspan ctx.colCount
                        , Internal.styleVars [ ( "--_indent", Internal.px (pinLeft ctx) ) ]
                        ]
                        [ Html.div [ Internal.cls [ "klar-table__detail-inner" ] ] [ render row ] ]
                    ]
              )
            ]

        _ ->
            [ ( "row-" ++ key, rowHtml ) ]


viewRow : Ctx row msg -> Int -> row -> String -> Bool -> Html msg
viewRow ctx index row key expanded =
    let
        config =
            ctx.config

        model =
            ctx.model

        t =
            ctx.t

        disabled =
            rowIsDisabled config row

        selected =
            ctx.hasSelect && isPicked model.selection key

        current =
            case config.currentRow of
                Just isCurrent ->
                    isCurrent row

                Nothing ->
                    False

        tone =
            config.rowTone |> Maybe.andThen (\toTone -> toTone row)

        domId =
            rowDomId model.id index

        name =
            ctx.labelOf row

        clickMsg =
            if disabled then
                Nothing

            else
                case config.onRowClick of
                    Just toMsg ->
                        Just (toMsg row)

                    Nothing ->
                        if ctx.hasExpand then
                            Just (ctx.toMsg (ExpandToggled key))

                        else
                            Nothing

        menuItems =
            case config.rowActions of
                Just toItems ->
                    toItems row

                Nothing ->
                    []

        menuId =
            rowMenuDomId model.id key

        -- where focus goes if the menu's own button is gone when it closes
        -- (the action removed the row)
        fallback =
            (menuId ++ "-trigger")
                :: (if ctx.interactiveRows then
                        [ domId ]

                    else
                        []
                   )
                ++ [ scrollDomId model.id ]

        -- One tab stop for the rows: the row that has (or last had) the focus
        -- keeps the tab stops of its own controls, the checkbox and the menu
        -- button. The other rows are reached with the arrow keys, instead of
        -- making a keyboard user tab through 25 or 50 checkboxes and menus.
        tabStop =
            if ctx.interactiveRows && index /= ctx.activeRow then
                Just -1

            else
                Nothing

        info =
            { index = index
            , key = key
            , domId = domId
            , disabled = disabled
            , selected = selected
            , expanded = expanded
            , click = clickMsg
            , menu =
                -- a disabled row has a menu button that cannot be used, and no
                -- key opens its menu either
                if disabled || List.isEmpty menuItems then
                    Nothing

                else
                    Just (ctx.toMsg (RowMenuOpened key menuId fallback))
            , menuTrigger = menuId ++ "-trigger"
            , appKeys =
                -- as `onRowClick`: a disabled row sends none of them
                if disabled then
                    []

                else
                    List.map (\{ step, binding } -> ( step, binding.onPress row )) ctx.appKeys
            }

        -- named on the row that has the tab stop only, as `WorkQueue` names them on
        -- its selected row: the keys move it, and a disabled row has none
        keyShortcuts =
            if disabled || index /= ctx.activeRow then
                ""

            else
                ctx.keyShortcuts

        pinClass =
            if ctx.pinStart > 0 then
                "klar-table__cell--pinned"

            else
                ""

        -- `maxSelection` is reached: the box of a row that is not selected cannot
        -- be ticked
        refusesTick =
            not selected && not disabled && passesLimit ctx [ key ]

        selectCell =
            if ctx.hasSelect then
                [ Html.td
                    [ Internal.cls [ "klar-table__td", "klar-table__td--select", "klar-table__td--control", pinClass ]
                    , systemPinStyle ctx 0
                    , gridPart ctx "gridcell"
                    , if disabled then
                        Internal.noAttr

                      else
                        rangeClick ctx key selected
                    ]
                    [ Checkbox.view
                        (List.filterMap identity
                            [ Just (Checkbox.ariaLabel (t.selectRow name))
                            , Just (Checkbox.checked selected)
                            , Just (Checkbox.disabled disabled)
                            , if disabled then
                                Nothing

                              else if refusesTick then
                                -- read only, so it keeps the focus and its click is
                                -- cancelled; the tick is refused and announced
                                Just (Checkbox.onCheck (\_ -> ctx.toMsg SelectionRefused))

                              else
                                Just (Checkbox.onCheck (\value -> ctx.toMsg (RowSelected key value)))
                            , Just (Checkbox.readOnly refusesTick)
                            , Maybe.map Checkbox.tabIndex tabStop
                            ]
                        )
                    ]
                ]

            else
                []

        expandCell =
            if ctx.hasExpand then
                [ Html.td
                    [ Internal.cls [ "klar-table__td", "klar-table__td--expand", "klar-table__td--control", pinClass ]
                    , gridPart ctx "gridcell"
                    , systemPinStyle ctx
                        (if ctx.hasSelect then
                            selectWidth

                         else
                            0
                        )
                    ]
                    [ Html.button
                        [ Internal.cls
                            [ "klar-table__expand"
                            , if expanded then
                                "klar-table__expand--open"

                              else
                                ""
                            ]
                        , Attr.type_ "button"
                        , Attr.tabindex -1
                        , Attr.disabled disabled

                        -- as on the row: a disabled row cannot open its details, so
                        -- its button does not say they are closed (only that they are open)
                        , Internal.attrIf (expanded || not disabled)
                            (Attr.attribute "aria-expanded"
                                (if expanded then
                                    "true"

                                 else
                                    "false"
                                )
                            )
                        , Internal.attrIf expanded (Attr.attribute "aria-controls" (detailDomId model.id index))
                        , Attr.attribute "aria-label"
                            (if expanded then
                                t.hideDetails name

                             else
                                t.showDetails name
                            )
                        , Attr.title
                            (if expanded then
                                t.hideDetails name

                             else
                                t.showDetails name
                            )
                        , Internal.attrIf (not disabled) (Events.onClick (ctx.toMsg (ExpandToggled key)))
                        ]
                        [ Icon.sized Icon.Small Icon.chevronRight ]
                    ]
                ]

            else
                []

        menuCell =
            case config.rowActions of
                Just _ ->
                    let
                        -- the menu of a disabled row stays closed, also when it
                        -- was open when the row became disabled
                        menuState =
                            case model.rowMenu of
                                Just ( openKey, state ) ->
                                    if openKey == key && not disabled then
                                        state

                                    else
                                        Menu.init menuId

                                Nothing ->
                                    Menu.init menuId

                        tabIndexAttrs =
                            case tabStop of
                                Just n ->
                                    [ Attr.tabindex n ]

                                Nothing ->
                                    []
                    in
                    [ Html.td [ Internal.cls [ "klar-table__td", "klar-table__td--menu", "klar-table__td--control" ], gridPart ctx "gridcell" ]
                        [ if List.isEmpty menuItems then
                            Html.text ""

                          else if disabled then
                            -- The trigger of a menu tells only when it is clicked whether it
                            -- is unavailable. A disabled row gets the same button without the
                            -- menu: disabled, it sends nothing and has nothing to open.
                            Html.div [ Internal.cls [ "klar-anchor", "klar-menu" ] ]
                                [ Button.iconOnly
                                    (Button.ghost
                                        :: Button.small
                                        :: Button.disabled True
                                        :: Button.id (Menu.triggerId menuState)
                                        :: Button.htmlAttrs (Attr.attribute "aria-haspopup" "menu" :: tabIndexAttrs)
                                        :: []
                                    )
                                    Icon.moreVertical
                                    (t.rowActions name)
                                ]

                          else
                            Menu.view (\menuMsg -> ctx.toMsg (RowMenu key menuId fallback menuMsg))
                                [ Menu.kebab (t.rowActions name)
                                , Menu.alignEnd
                                , Menu.trigger [ Button.small, Button.htmlAttrs tabIndexAttrs ]
                                , Menu.items menuItems
                                , Menu.settings config.settings
                                ]
                                menuState
                        ]
                    ]

                Nothing ->
                    []

        rowAttributes =
            List.concat
                [ [ Internal.cls
                        [ "klar-table__row"
                        , if ctx.config.zebra && modBy 2 index == 1 then
                            "klar-table__row--alt"

                          else
                            ""
                        , if selected then
                            "klar-table__row--selected"

                          else
                            ""
                        , if disabled then
                            "klar-table__row--disabled"

                          else
                            ""
                        , if isJust clickMsg then
                            "klar-table__row--clickable"

                          else
                            ""
                        , if expanded then
                            "klar-table__row--expanded"

                          else
                            ""
                        , if current then
                            "klar-table__row--current"

                          else
                            ""
                        , case tone of
                            Just value ->
                                "klar-table__row--tone klar-table__row--" ++ Internal.toneSuffix value

                            Nothing ->
                                ""
                        ]
                  , Attr.attribute "id" domId
                  , rowIndexAttr (ctx.data.visualOffset + index)
                  , Internal.attrIf ctx.hasSelect
                        (Attr.attribute "aria-selected"
                            (if selected then
                                "true"

                             else
                                "false"
                            )
                        )
                  , Internal.attrIf disabled (Attr.attribute "aria-disabled" "true")
                  , Internal.attrIf current (Attr.attribute "aria-current" "true")
                  , Internal.attrIf (keyShortcuts /= "") (Attr.attribute "aria-keyshortcuts" keyShortcuts)
                  , gridPart ctx "row"

                  -- a tree grid tells on the row whether its details are open; a
                  -- disabled row cannot open them, so it says nothing (unless they are open)
                  , Internal.attrIf (isTreegrid ctx)
                        (Attr.attribute "aria-level"
                            (if ctx.grouped then
                                "2"

                             else
                                "1"
                            )
                        )
                  , Internal.attrIf (isTreegrid ctx && ctx.hasExpand && (expanded || not disabled))
                        (Attr.attribute "aria-expanded"
                            (if expanded then
                                "true"

                             else
                                "false"
                            )
                        )
                  ]
                , if ctx.interactiveRows then
                    rowFocusAttrs ctx index key (rowKeys ctx info) ++ [ Event.preventDefaultOn "contextmenu" (rowContextMenu info) ]

                  else
                    [ onRowFocus ctx index key ]
                , case clickMsg of
                    Just msg ->
                        [ Event.on "click" (ignoreControls msg) ]

                    Nothing ->
                        []
                ]
    in
    Html.tr rowAttributes
        (List.concat
            [ selectCell
            , expandCell
            , List.indexedMap (viewCell ctx tabStop row) ctx.visible
            , menuCell
            ]
        )


{-| A data cell. `tabStop` is the row's (`Just -1` on a row that is not the
table's tab stop): the link of a `Table.link` column takes it, as the checkbox
and the menu button do, so the rows stay one tab stop.
-}
viewCell : Ctx row msg -> Maybe Int -> row -> Int -> ColumnConfig row msg -> Html msg
viewCell ctx tabStop row index col =
    let
        value =
            col.value ctx.loc row

        blank =
            String.isEmpty (String.trim value)

        shown =
            if col.searchable && not (String.isEmpty ctx.model.search) then
                Search.highlight ctx.model.search value

            else
                [ Html.text value ]

        content =
            case col.cell of
                Just render ->
                    [ render ctx.loc row ]

                Nothing ->
                    if blank then
                        [ Html.span [ Internal.cls [ "klar-table__empty" ] ] [ Html.text "–" ] ]

                    else
                        case col.link of
                            Just toTarget ->
                                [ viewLink ctx tabStop (toTarget row) shown ]

                            Nothing ->
                                shown
    in
    Html.td
        [ Internal.cls (dataCellClasses ctx index col)
        , pinStyle ctx index
        , gridPart ctx
            (if index == 0 then
                "rowheader"

             else
                "gridcell"
            )
        , Internal.attrIf (col.tooltip && not blank && not (isJust col.cell)) (Attr.title value)
        ]
        [ Html.div [ Internal.cls [ "klar-table__cell" ] ] content ]


{-| The link of a `Table.link` cell, drawn as `Link.view [ Link.standalone ]` draws
a link (the same classes, `href` attribute, new tab for a page on the web with its
`target`, `rel`, arrow icon and the "(opens in a new tab)" text for screen readers,
`download` for a file), but with the text as the table shows it (a search match
in a `<mark>`) and the row's tab stop. `data-klar-row-control` lets the row's keys
know the link (see `Keyboard.isRowControl`).
-}
viewLink : Ctx row msg -> Maybe Int -> Destination.Target -> List (Html msg) -> Html msg
viewLink ctx tabStop target shown =
    let
        newTab =
            Destination.opensInNewTab target

        file =
            Destination.fileName target
    in
    Html.a
        [ Internal.cls [ "klar-link", "klar-link--standalone", "klar-table__link" ]
        , Destination.hrefAttribute target
        , Internal.attrIf newTab (Attr.attribute "target" "_blank")
        , Internal.attrIf newTab (Attr.attribute "rel" "noopener noreferrer")
        , Maybe.withDefault Internal.noAttr (Maybe.map (Attr.attribute "download") file)
        , Attr.attribute "data-klar-row-control" "link"
        , Maybe.withDefault Internal.noAttr (Maybe.map Attr.tabindex tabStop)
        ]
        [ Html.span [ Internal.cls [ "klar-link__text" ] ]
            (shown
                ++ [ Internal.viewIf newTab
                        (Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (" " ++ ctx.t.opensInNewTab) ])
                   ]
            )
        , Internal.viewIf newTab
            (Html.span [ Internal.cls [ "klar-link__external" ] ] [ Icon.sized Icon.Small Icon.externalLink ])
        ]


{-| Shift+click on the checkbox of a row (or its cell): the rows from the anchor
to this one take the state this one is about to get. The checkbox itself sends the
same state for its own row right after. A range that `maxSelection` refuses is
refused here, and the click is cancelled, so the box is not ticked and sends
nothing of its own (its own tick alone could fit under the limit).
-}
rangeClick : Ctx row msg -> String -> Bool -> Html.Attribute msg
rangeClick ctx key selected =
    if ctx.model.anchor == Nothing || ctx.model.anchor == Just key then
        Internal.noAttr

    else
        Event.preventDefaultOn "click"
            (Decode.field "shiftKey" Decode.bool
                |> Decode.andThen
                    (\shift ->
                        if shift then
                            case rangeKeysTo ctx key of
                                Just keys ->
                                    if not selected && passesLimit ctx keys then
                                        Decode.succeed ( ctx.toMsg SelectionRefused, True )

                                    else
                                        Decode.succeed ( ctx.toMsg (RangeSelected keys (not selected) key), False )

                                Nothing ->
                                    Decode.fail "the anchor is not among these rows"

                        else
                            Decode.fail "not a range"
                    )
            )
