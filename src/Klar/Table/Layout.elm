module Klar.Table.Layout exposing (..)

{-| Shared table geometry, column sizing, pinned cells and accessibility attributes.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode exposing (Decoder)
import Klar.Internal as Internal
import Klar.Table.ColumnLogic exposing (isSortable)
import Klar.Table.DomIds exposing (rowDomId, scrollDomId)
import Klar.Table.Identity exposing (isJust)
import Klar.Table.Resize as Resize
import Klar.Table.Types exposing (Align(..), ColumnConfig, Ctx, DataStatus(..), FilterKind(..), Msg(..))
import Klar.Table.Window exposing (defaultVirtualHeight)


selectWidth : Int
selectWidth =
    40


expandWidth : Int
expandWidth =
    36


menuWidth : Int
menuWidth =
    48


{-| The rows drawn: the data rows, and in a grouped table the group rows too.
-}
drawnCount : Ctx row msg -> Int
drawnCount ctx =
    if ctx.grouped then
        Array.length ctx.data.visual

    else
        List.length ctx.data.pageRows


{-| In a table that scrolls: is the row that has the tab stop out of the drawn rows?
-}
activeRowHidden : Ctx row msg -> Bool
activeRowHidden ctx =
    ctx.config.virtual
        && ctx.interactiveRows
        && ctx.data.status
        == Ready
        && ctx.data.rowCount
        > 0
        && (ctx.activeRow < ctx.data.first || ctx.activeRow >= ctx.data.first + drawnCount ctx)


{-| The scroll area itself got the focus (Tab reached it): focus goes on to the row
that has the tab stop, which is scrolled into view first.
-}
activeRowRequested : Ctx row msg -> Decoder msg
activeRowRequested ctx =
    Decode.at [ "target", "id" ] Decode.string
        |> Decode.andThen
            (\targetId ->
                if targetId == scrollDomId ctx.model.id then
                    Decode.succeed (ctx.toMsg (FocusVirtualRow ctx.activeRow (rowDomId ctx.model.id ctx.activeRow) ctx.geometry))

                else
                    Decode.fail "not the scroll area"
            )


{-| Fixed columns keep their width; the others share the rest and each gets
at least the largest of their minimum widths before the table scrolls.
-}
tableMinWidth : Ctx row msg -> Int
tableMinWidth ctx =
    let
        fixed =
            ctx.visible |> List.filterMap (fixedWidth ctx) |> List.sum

        flexibleCount =
            ctx.visible |> List.filter (\col -> fixedWidth ctx col == Nothing) |> List.length

        system =
            (if ctx.hasSelect then
                selectWidth

             else
                0
            )
                + (if ctx.hasExpand then
                    expandWidth

                   else
                    0
                  )
                + (if ctx.hasMenu then
                    menuWidth

                   else
                    0
                  )
    in
    fixed + system + flexibleCount * flexibleShare ctx


{-| Is there a control in the table itself (a sort button, a filter, a row
that can be focused, controls in a cell) for the keyboard to reach?
-}
hasFocusableContent : Ctx row msg -> Bool
hasFocusableContent ctx =
    ctx.interactiveRows
        || List.any (\col -> isSortable col || usableFilter col /= Nothing || col.controls || isJust col.link) ctx.visible


{-| What each column without a fixed width gets when the table is as narrow as
it can be (and therefore scrolls sideways): the largest of their minimum
widths.
-}
flexibleShare : Ctx row msg -> Int
flexibleShare ctx =
    ctx.visible
        |> List.filter (\col -> fixedWidth ctx col == Nothing)
        |> List.map flexibleMinWidth
        |> List.maximum
        |> Maybe.withDefault 0


{-| What the sticky columns cover of the scroll area at the table's narrowest:
the pinned columns at the start with the select and expand columns before them,
and the columns pinned at the end with the row menu after them. Given to the scroll area as scroll padding, so
that the browser moves a control that got focus (Tab, Shift+Tab) clear of
them instead of leaving it underneath.
-}
scrollVars : Ctx row msg -> List ( String, String )
scrollVars ctx =
    let
        coveredWidth index col =
            pinOffset ctx index
                + (case fixedWidth ctx col of
                    Just px ->
                        px

                    Nothing ->
                        flexibleShare ctx
                  )

        coveredLeft =
            case List.drop (ctx.pinStart - 1) ctx.visible of
                inner :: _ ->
                    if ctx.pinStart > 0 then
                        coveredWidth (ctx.pinStart - 1) inner

                    else
                        0

                [] ->
                    0

        coveredRight =
            case List.drop ctx.pinEndFrom ctx.visible of
                inner :: _ ->
                    if ctx.pinEnd > 0 then
                        coveredWidth ctx.pinEndFrom inner

                    else
                        0

                [] ->
                    0
    in
    List.concat
        [ case ctx.config.maxHeight of
            Just px ->
                [ ( "max-height", Internal.px px ) ]

            Nothing ->
                if ctx.config.virtual && not ctx.config.fillHeight then
                    [ ( "max-height", Internal.px defaultVirtualHeight ) ]

                else
                    []
        , if coveredLeft > 0 then
            [ ( "--_pin-w", Internal.px coveredLeft ) ]

          else
            []
        , if ctx.hasMenu then
            [ ( "--_menu-w", Internal.px menuWidth ) ]

          else
            []
        , if coveredRight > 0 then
            [ ( "--_pin-end-w", Internal.px coveredRight ) ]

          else
            []
        ]


viewColgroup : Ctx row msg -> Html msg
viewColgroup ctx =
    let
        fixedCol px =
            Html.col [ Internal.styleVars [ ( "width", Internal.px px ) ] ] []
    in
    Html.colgroup []
        (List.concat
            [ if ctx.hasSelect then
                [ fixedCol selectWidth ]

              else
                []
            , if ctx.hasExpand then
                [ fixedCol expandWidth ]

              else
                []
            , List.map
                (\col ->
                    case fixedWidth ctx col of
                        Just px ->
                            fixedCol px

                        Nothing ->
                            Html.col [] []
                )
                ctx.visible
            , if ctx.hasMenu then
                [ fixedCol menuWidth ]

              else
                []
            ]
        )


{-| The width of a fixed column: the one the user gave it by resizing (kept in the
state, held between the column's minimum and the largest width), else its declared
width, which is never narrower than its header needs.
-}
fixedWidth : Ctx row msg -> ColumnConfig row msg -> Maybe Int
fixedWidth ctx col =
    Resize.drawn (resizeFloor col)
        (Dict.get col.id ctx.model.widths)
        (case col.width of
            Just declared ->
                Just (max (headerWidth col) declared)

            Nothing ->
                if holdsWidth ctx col then
                    Just (flexibleMinWidth col)

                else
                    Nothing
        )


{-| The width a column has now, as far as the table knows: a column that shares
the free space counts as its minimum.
-}
currentWidth : Ctx row msg -> ColumnConfig row msg -> Int
currentWidth ctx col =
    fixedWidth ctx col |> Maybe.withDefault (flexibleMinWidth col)


{-| The narrowest a user can make a column: its `minWidth`, or, for a column declared
narrower than that (a number or a date column is narrower than the default
`minWidth`), what its header needs: making it narrower must never make it wider.
-}
resizeFloor : ColumnConfig row msg -> Int
resizeFloor col =
    case col.width of
        Just declared ->
            if declared < col.minWidth then
                min declared (headerWidth col)

            else
                col.minWidth

        Nothing ->
            col.minWidth


flexibleMinWidth : ColumnConfig row msg -> Int
flexibleMinWidth col =
    max col.minWidth (headerWidth col)


{-| A generous estimate of what the header needs so its title is not cut:
the title (about 7 px per character at the header's 12 px semibold), the
sort icon, the filter button and the cell padding.
-}
headerWidth : ColumnConfig row msg -> Int
headerWidth col =
    24
        + (if col.controls then
            0

           else
            ceiling (toFloat (String.length col.title) * 7.2)
          )
        + (if isSortable col then
            22

           else
            0
          )
        + (case usableFilter col of
            Just _ ->
                26

            Nothing ->
                0
          )


{-| The column's filter, if it can work: a range filter needs numbers.
-}
usableFilter : ColumnConfig row msg -> Maybe FilterKind
usableFilter col =
    case ( col.filter, col.number ) of
        ( Just RangeFilter, Nothing ) ->
            Nothing

        ( kind, _ ) ->
            kind


{-| Left offset of the pinned column: the select and expand columns before it.
-}
pinLeft : Ctx row msg -> Int
pinLeft ctx =
    (if ctx.hasSelect then
        selectWidth

     else
        0
    )
        + (if ctx.hasExpand then
            expandWidth

           else
            0
          )


systemPinStyle : Ctx row msg -> Int -> Html.Attribute msg
systemPinStyle ctx left =
    if ctx.pinStart > 0 then
        Internal.styleVars [ ( "--_pin-left", Internal.px left ) ]

    else
        Internal.noAttr


alignClass : String -> Align -> String
alignClass block align =
    case align of
        AlignLeft ->
            ""

        AlignRight ->
            block ++ "--right"

        AlignCenter ->
            block ++ "--center"


{-| Are rows left out by the search or a filter? In client mode: there are rows
before filtering. In server mode: a search or filter is in effect.
-}
isFiltered : Ctx row msg -> Bool
isFiltered ctx =
    not (String.isEmpty ctx.model.search)
        || not (Dict.isEmpty ctx.model.filters)
        || (ctx.config.externalFilters > 0)
        || (ctx.config.server == Nothing && ctx.data.available > 0)


{-| The select and expand cells, empty, for skeleton and footer rows.
-}
systemCells : Ctx row msg -> (String -> List (Html msg)) -> List (Html msg)
systemCells ctx content =
    let
        pinClass =
            if ctx.pinStart > 0 then
                "klar-table__cell--pinned"

            else
                ""
    in
    List.concat
        [ if ctx.hasSelect then
            [ Html.td [ Internal.cls [ "klar-table__td", "klar-table__td--select", pinClass ], systemPinStyle ctx 0, gridPart ctx "gridcell" ] (content "select") ]

          else
            []
        , if ctx.hasExpand then
            [ Html.td
                [ Internal.cls [ "klar-table__td", "klar-table__td--expand", pinClass ]
                , gridPart ctx "gridcell"
                , systemPinStyle ctx
                    (if ctx.hasSelect then
                        selectWidth

                     else
                        0
                    )
                ]
                (content "expand")
            ]

          else
            []
        ]


dataCellClasses : Ctx row msg -> Int -> ColumnConfig row msg -> List String
dataCellClasses ctx index col =
    [ "klar-table__td"
    , alignClass "klar-table__td" col.align
    , if col.numeric then
        "klar-tabular"

      else
        ""
    , if col.wrap then
        "klar-table__td--wrap"

      else
        ""
    , if col.controls then
        "klar-table__td--controls"

      else
        ""
    , pinClasses ctx index
    ]


{-| The role of a row or cell in the tree grid of a table whose rows expand
(`row`, `columnheader`, `rowheader`, `gridcell`). Every other table is a plain
table, where the elements have their roles already.
-}
gridPart : Ctx row msg -> String -> Html.Attribute msg
gridPart ctx role =
    if isTreegrid ctx then
        Attr.attribute "role" role

    else
        Internal.noAttr


{-| A table whose rows take focus and expand is a `treegrid`, the ARIA pattern
where focus is on rows and ArrowRight and ArrowLeft expand and collapse them, as
here. Rows that only take focus (clickable, selectable, with a menu) keep the
semantics of a plain table: a `grid` would promise arrow keys between cells, and
a screen reader in a grid gives up reading the table cell by cell in browse mode.
-}
isTreegrid : Ctx row msg -> Bool
isTreegrid ctx =
    ctx.interactiveRows && (ctx.hasExpand || ctx.grouped)


{-| Where a data column is pinned, by its index among the visible columns.
-}
pinSide : Ctx row msg -> Int -> Maybe PinSide
pinSide ctx index =
    if index < ctx.pinStart then
        Just PinStart

    else if index >= ctx.pinEndFrom then
        Just PinEnd

    else
        Nothing


type PinSide
    = PinStart
    | PinEnd


{-| How many leading visible columns stay at the start (`pinned`) and how many
trailing ones at the end (`pinnedEnd`). Only an unbroken run counts: a pinned
column after one that scrolls scrolls too. At least one column is left to
scroll: the innermost column of a run that would take them all scrolls.
-}
pinCounts : List (ColumnConfig row msg) -> { start : Int, end : Int }
pinCounts visible =
    let
        count =
            List.length visible

        start =
            if count > 1 then
                min (count - 1) (leadingCount .pinned visible)

            else
                leadingCount .pinned visible

        rest =
            List.drop start visible

        end =
            leadingCount .pinnedEnd (List.reverse rest)
    in
    { start = start
    , end = max 0 (min end (List.length rest - 1))
    }


leadingCount : (a -> Bool) -> List a -> Int
leadingCount test items =
    case items of
        first :: others ->
            if test first then
                1 + leadingCount test others

            else
                0

        [] ->
            0


{-| A pinned column that has another pinned column on its inner side must keep
one width, so that the offset of the next one is exact: the width it is given,
else its minimum. The innermost pinned column of each side may share the free
space as before, since no offset depends on it.
-}
holdsWidth : Ctx row msg -> ColumnConfig row msg -> Bool
holdsWidth ctx col =
    let
        count =
            List.length ctx.visible

        outerStart =
            List.take (ctx.pinStart - 1) ctx.visible

        outerEnd =
            if ctx.pinEnd > 1 then
                List.drop (count - ctx.pinEnd + 1) ctx.visible

            else
                []
    in
    List.any (\other -> other.id == col.id) (outerStart ++ outerEnd)


{-| The offset of a pinned cell from its edge: the system columns and the pinned
columns between it and the edge. Worked out once per view (`pinOffsets`), not for
every cell.
-}
pinOffset : Ctx row msg -> Int -> Int
pinOffset ctx index =
    Array.get index ctx.pinOffsets |> Maybe.withDefault 0


{-| The offset of every visible column from its edge, 0 for those that scroll.
-}
pinOffsets : Ctx row msg -> Array Int
pinOffsets ctx =
    let
        widths =
            List.map (currentWidth ctx) ctx.visible

        fromStart =
            List.take ctx.pinStart widths
                |> List.foldl (\px ( offset, acc ) -> ( offset + px, offset :: acc )) ( pinLeft ctx, [] )
                |> Tuple.second
                |> List.reverse

        menu =
            if ctx.hasMenu then
                menuWidth

            else
                0

        fromEnd =
            List.drop ctx.pinEndFrom widths
                |> List.foldr (\px ( offset, acc ) -> ( offset + px, offset :: acc )) ( menu, [] )
                |> Tuple.second
    in
    Array.fromList (fromStart ++ List.repeat (ctx.pinEndFrom - ctx.pinStart) 0 ++ fromEnd)


pinClasses : Ctx row msg -> Int -> String
pinClasses ctx index =
    case pinSide ctx index of
        Just PinStart ->
            if index == ctx.pinStart - 1 then
                "klar-table__cell--pinned klar-table__cell--pin-edge"

            else
                "klar-table__cell--pinned"

        Just PinEnd ->
            if index == ctx.pinEndFrom then
                "klar-table__cell--pinned-end klar-table__cell--pin-edge-end"

            else
                "klar-table__cell--pinned-end"

        Nothing ->
            ""


pinStyle : Ctx row msg -> Int -> Html.Attribute msg
pinStyle ctx index =
    case pinSide ctx index of
        Just PinStart ->
            Internal.styleVars [ ( "--_pin-left", Internal.px (pinOffset ctx index) ) ]

        Just PinEnd ->
            Internal.styleVars [ ( "--_pin-right", Internal.px (pinOffset ctx index) ) ]

        Nothing ->
            Internal.noAttr
