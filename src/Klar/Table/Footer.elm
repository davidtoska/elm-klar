module Klar.Table.Footer exposing (..)

{-| Column aggregates, range announcements and pagination controls.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Internal.Pagination as PaginationCore
import Klar.Internal.Window as Window
import Klar.Money as Money exposing (Money)
import Klar.Pagination as Pagination
import Klar.Settings as Settings
import Klar.Spinner as Spinner
import Klar.Table.ColumnLogic exposing (hasFooter)
import Klar.Table.Layout exposing (currentWidth, dataCellClasses, gridPart, isFiltered, pinStyle, systemCells)
import Klar.Table.Numeric exposing (formatNumber, moneyExtremes, moneyTotals, percentFloor)
import Klar.Table.State exposing (page, pageSize)
import Klar.Table.Types exposing (ColumnConfig, Ctx, DataStatus(..), Footer(..), Msg(..))
import Klar.Theme as Theme


viewFoot : Ctx row msg -> Html msg
viewFoot ctx =
    if ctx.data.status /= Ready || not (List.any hasFooter ctx.visible) || ctx.data.total == 0 then
        Html.text ""

    else
        let
            matched =
                ctx.data.matchingRows
        in
        Html.tfoot [ Internal.cls [ "klar-table__foot" ] ]
            [ Html.tr [ gridPart ctx "row" ]
                (List.concat
                    [ systemCells ctx (\_ -> [])
                    , List.indexedMap
                        (\index col ->
                            Html.td [ Internal.cls (dataCellClasses ctx index col), pinStyle ctx index, gridPart ctx "gridcell" ]
                                [ Html.div [ Internal.cls [ "klar-table__cell" ] ] (footerContent ctx matched index col) ]
                        )
                        ctx.visible
                    , if ctx.hasMenu then
                        [ Html.td [ Internal.cls [ "klar-table__td", "klar-table__td--menu" ], gridPart ctx "gridcell" ] [] ]

                      else
                        []
                    ]
                )
            ]


footerContent : Ctx row msg -> (() -> List row) -> Int -> ColumnConfig row msg -> List (Html msg)
footerContent ctx matched index col =
    let
        t =
            ctx.t

        numbers () =
            case col.number of
                Just toNumber ->
                    List.filterMap toNumber (matched ())

                Nothing ->
                    []

        -- the sum and the count, kept by prepared rows while no row is left out
        totals () =
            case ctx.data.totals col.id of
                Just kept ->
                    kept

                Nothing ->
                    let
                        values =
                            numbers ()
                    in
                    { sum = List.sum values, count = List.length values }

        aggregate name value =
            [ Html.span [ Internal.cls [ "klar-table__aggregate-label" ] ] [ Html.text name ]
            , aggregateSpace
            , Html.span [ Internal.cls [ "klar-table__aggregate" ] ] [ Html.text value ]
            ]

        amountText =
            Money.toString ctx.loc >> breakableIn (currentWidth ctx col)

        -- a money column: exact totals, one for each currency (kept by prepared
        -- rows while no row is left out, so that a scroll adds up nothing again)
        moneyAggregate name toValue toMoney =
            case
                ctx.data.moneyTotals col.id
                    |> Maybe.withDefault (moneyTotals toMoney (matched ()))
            of
                [] ->
                    aggregate name "–"

                groups ->
                    aggregate name
                        (groups
                            |> List.map (\group -> Maybe.withDefault "–" (Maybe.map amountText (Maybe.andThen (toValue group.count) group.total)))
                            |> String.join " · "
                        )

        -- the smallest or largest amount of each currency, compared exactly
        moneyExtreme name wanted toMoney =
            case moneyExtremes wanted toMoney (matched ()) of
                [] ->
                    aggregate name "–"

                amounts ->
                    aggregate name (amounts |> List.map amountText |> String.join " · ")

        numberExtreme name pick =
            case pick (numbers ()) of
                Just value ->
                    aggregate name
                        (if col.percent then
                            percentFloor ctx.loc value

                         else
                            formatNumber ctx.loc col.decimals value
                        )

                Nothing ->
                    aggregate name "–"
    in
    case ( col.footer, col.money ) of
        ( Just FooterSum, Just toMoney ) ->
            moneyAggregate t.sum (\_ total -> Just total) toMoney

        ( Just FooterAverage, Just toMoney ) ->
            moneyAggregate t.average (\count total -> Result.toMaybe (Money.fraction 1 count total)) toMoney

        ( Just FooterSum, Nothing ) ->
            -- the sum of percentages means nothing: a progress column ignores it
            if col.percent then
                []

            else
                aggregate t.sum (formatNumber ctx.loc col.decimals (totals ()).sum)

        ( Just FooterAverage, Nothing ) ->
            let
                kept =
                    totals ()
            in
            if kept.count == 0 then
                aggregate t.average "–"

            else
                aggregate t.average
                    (if col.percent then
                        Format.percent ctx.loc 1 (kept.sum / toFloat kept.count / 100)

                     else
                        Format.decimal ctx.loc (max 1 col.decimals) (kept.sum / toFloat kept.count)
                    )

        ( Just FooterCount, _ ) ->
            let
                count =
                    case ( col.money, col.number ) of
                        ( Just _, _ ) ->
                            List.length (matched ())

                        ( Nothing, Just _ ) ->
                            List.length (numbers ())

                        ( Nothing, Nothing ) ->
                            matched ()
                                |> List.filter (\row -> col.value ctx.loc row /= "")
                                |> List.length
            in
            aggregate t.count (Format.int ctx.loc count)

        ( Just FooterMin, Just toMoney ) ->
            moneyExtreme t.min LT toMoney

        ( Just FooterMax, Just toMoney ) ->
            moneyExtreme t.max GT toMoney

        ( Just FooterMin, Nothing ) ->
            numberExtreme t.min List.minimum

        ( Just FooterMax, Nothing ) ->
            numberExtreme t.max List.maximum

        ( Just (FooterCustom summarize), _ ) ->
            [ Html.span [ Internal.cls [ "klar-table__aggregate" ] ] [ Html.text (summarize (matched ())) ] ]

        ( Nothing, _ ) ->
            if index == 0 then
                [ Html.span [ Internal.cls [ "klar-table__aggregate-label" ] ] [ Html.text t.total ] ]

            else
                []


{-| The space between the word and the value ("Sum NOK 12.00"): what is copied and
read out has it, also where the layout sets its own gap and drops the text.
-}
aggregateSpace : Html msg
aggregateSpace =
    Html.text " "


{-| An amount that may be wider than a column of this width (about 7 pixels a character
and the cell padding) gets an ordinary space between the currency code and the number
instead of the one that never breaks, so it goes on two lines there and not in the
middle of the number. Every other amount is the text of `Money.toString`, unchanged.
-}
breakableIn : Int -> String -> String
breakableIn width value =
    if String.length value * 7 + 32 > width then
        breakable value

    else
        value


breakable : String -> String
breakable value =
    let
        noBreak =
            '\u{00A0}'

        next char ( before, acc ) =
            ( Just char, ( before, char ) :: acc )

        -- each character with the one after it (folded from the end)
        pairs =
            String.foldr next ( Nothing, [] ) value |> Tuple.second

        step ( after, char ) ( before, acc ) =
            ( char
            , (if char == noBreak && (Char.isAlpha before || Maybe.withDefault False (Maybe.map Char.isAlpha after)) then
                ' '

               else
                char
              )
                :: acc
            )
    in
    List.foldl step ( '0', [] ) pairs |> Tuple.second |> List.reverse |> String.fromList


{-| The pagination, in every state of a server-mode table once a total is known.
A page that is loading or failed must not take the pagination away: the user
is often on one of its controls (the page they just asked for, the page size),
and a control that disappears drops keyboard focus to the page. The range
("1–25 of 3,000") is not shown then, because it describes rows that are not
on screen; the other pages can still be tried.
-}
viewFooter : Ctx row msg -> Html msg
viewFooter ctx =
    if not ctx.config.paged then
        if ctx.config.virtual then
            viewRange ctx

        else
            Html.text ""

    else
        let
            totalKnown =
                ctx.config.server /= Nothing && ctx.data.total > 0
        in
        case ctx.data.status of
            Failed _ ->
                if totalKnown then
                    viewPagination ctx (Just [])

                else
                    Html.text ""

            Waiting ->
                let
                    loading =
                        -- announced by the table's own live region, so hidden here
                        Html.span [ Internal.cls [ "klar-table__footer-loading" ], Attr.attribute "aria-hidden" "true" ]
                            [ Spinner.view [ Spinner.size Theme.Small ]
                            , Html.text ctx.t.loading
                            ]
                in
                if totalKnown then
                    viewPagination ctx (Just [ loading ])

                else
                    Html.div [ Internal.cls [ "klar-table__footer" ] ] [ loading ]

            Ready ->
                if ctx.data.total == 0 && not (isFiltered ctx) then
                    -- nothing at all: no pagination to show
                    Html.text ""

                else if ctx.data.total > 0 && ctx.data.pagedTotal == 0 then
                    -- every group collapsed: the group rows are on one page
                    Html.text ""

                else
                    viewPagination ctx Nothing


{-| The rows in view of a long table, "Showing 1-24 of 50,000 rows". It is
for the eye only: the live region of the table does not repeat it while the
user scrolls, and every row says its place (`aria-rowindex`).
-}
viewRange : Ctx row msg -> Html msg
viewRange ctx =
    if ctx.data.status /= Ready || ctx.data.pagedTotal == 0 then
        Html.text ""

    else
        let
            top =
                Window.rowSpace ctx.geometry ctx.model.scroll

            -- the rows that are in view in full, as positions among all the rows
            -- (group rows counted), then said as data rows (group rows not counted)
            fromRow =
                clamp 0 ctx.data.allRows (ceiling (top / toFloat ctx.geometry.rowHeight))

            toRow =
                clamp fromRow ctx.data.allRows (floor ((top + toFloat ctx.geometry.viewport) / toFloat ctx.geometry.rowHeight))

            total =
                ctx.data.pagedTotal

            first =
                clamp 1 total (ctx.data.dataBefore fromRow + 1)

            last =
                clamp first total (ctx.data.dataBefore toRow)
        in
        Html.div [ Internal.cls [ "klar-table__footer" ], Attr.attribute "aria-hidden" "true" ]
            [ Html.span [ Internal.cls [ "klar-table__footer-range", "klar-tabular" ] ]
                [ Html.text
                    (if ctx.data.totalKnown then
                        Maybe.withDefault ctx.t.summary ctx.config.rangeText first last total

                     else
                        -- rows of a server table that scrolls, before the server said how many
                        ctx.t.summaryAtLeast first last total
                    )
                ]
            ]


{-| `summary` replaces the range text (a loading message, or nothing).
-}
viewPagination : Ctx row msg -> Maybe (List (Html msg)) -> Html msg
viewPagination ctx summary =
    Html.div [ Internal.cls [ "klar-table__footer" ] ]
        [ Pagination.view
            (List.filterMap identity
                [ Just (Pagination.id (ctx.model.id ++ "-pagination"))
                , Just (Pagination.onPage (\n -> ctx.toMsg (PageChanged n)))
                , Just (Pagination.onPageSize (\n -> ctx.toMsg (PageSizeChanged n)))
                , Just (Pagination.pageSizes ctx.config.pageSizes)
                , Just Pagination.jumpToPage
                , Just (Pagination.settings (Settings.default |> Settings.withLocale ctx.loc))
                , Maybe.map Pagination.rangeText ctx.config.rangeText
                , if ctx.data.totalKnown then
                    Nothing

                  else
                    -- a server that did not count: the total is the rows so far plus one, so
                    -- "1–50 of more than 50", no last page and no maximum to "Go to page"
                    Just PaginationCore.lowerBound
                , -- the landmark is named after the table, so that two tables on a page are told apart
                  Maybe.map (\name -> Pagination.ariaLabel (ctx.t.pagination name)) (Internal.nonEmpty (Maybe.withDefault "" ctx.config.label))
                , Maybe.map Pagination.summary summary
                ]
            )
            { page = ctx.data.page, pageSize = ctx.model.pageSize, total = ctx.data.pagedTotal }
        ]
