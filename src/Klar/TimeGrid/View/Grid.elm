module Klar.TimeGrid.View.Grid exposing (..)

{-| The slot grid of `Klar.TimeGrid.View`: the head, the all-day row and the slot rows. Not exposed.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Lazy as Lazy
import Json.Decode as Decode exposing (Decoder)
import Klar.Date as Date exposing (Date)
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale exposing (Locale)
import Klar.TimeGrid.Core as Core exposing (Event(..), Msg(..), Placement(..), State(..))
import Klar.TimeGrid.View.Data exposing (..)
import Klar.TimeGrid.View.Events exposing (..)
import Klar.TimeGrid.View.Pointer exposing (..)


viewGrid : Frame id msg -> Html msg
viewGrid frame =
    let
        model =
            frame.model

        label =
            if String.isEmpty (String.trim frame.config.ariaLabel) then
                frame.t.schedule

            else
                frame.config.ariaLabel
    in
    Html.div
        [ Attr.attribute "id" (Core.gridId model.id)
        , Attr.attribute "role" "grid"
        , Attr.attribute "aria-label" label
        , Attr.attribute "aria-rowcount"
            (String.fromInt
                (2
                    + List.length frame.rows
                    + (if frame.split then
                        1

                       else
                        0
                      )
                )
            )
        , Attr.attribute "aria-colcount" (String.fromInt (1 + List.length frame.columns))
        , Attr.attribute "aria-describedby" (Core.helpId model.id)
        , Internal.attrIf frame.config.readOnly (Attr.attribute "aria-readonly" "true")
        , Internal.cls [ "klar-time-grid__grid" ]
        , Event.on "focusin" (focusedCell frame |> Decode.map frame.toMsg)
        , -- Tab, or a click on another control, drops a keyboard selection: it is
          -- not drawn on after the focus left, and a later Enter does not create it.
          -- Focus that leaves the window (no related target) keeps it.
          Internal.attrIf (model.selection /= Nothing && not (dragging model))
            (focusLeft (Core.gridId model.id) (frame.toMsg (SlotMsg Core.SlotCancel)))
        ]
        (viewHead frame :: viewAllDayRow frame :: viewRows frame)


{-| The cell that got the focus, from its data attributes: one handler for the grid.
-}
focusedCell : Frame id msg -> Decoder Msg
focusedCell frame =
    Decode.map2 Tuple.pair
        (Decode.at [ "target", "dataset", "column" ] Decode.string)
        (Decode.at [ "target", "dataset", "minute" ] Decode.string)
        |> Decode.andThen
            (\( column, minute ) ->
                case ( Maybe.andThen (\c -> List.drop c frame.columns |> List.head) (String.toInt column), String.toInt minute ) of
                    ( Just col, Just m ) ->
                        Decode.succeed (SlotMsg (Core.SlotFocus { date = col.date, resource = col.resource, minute = m }))

                    _ ->
                        Decode.fail "not a slot cell"
            )


viewHead : Frame id msg -> Html msg
viewHead frame =
    if frame.split then
        viewSplitHead frame

    else
        viewOneRowHead frame


{-| The header of resources over more than one day: a sticky `rowgroup` of two rows,
the days (each a `columnheader` with `aria-colspan` over its resources, and
`aria-colindex` so the columns line up for a screen reader) over the resources (one
`columnheader` per column, `aria-colindex` from 2). The corner spans both rows
(`aria-rowspan`). A day's first column is marked, so the days stand apart.
-}
viewSplitHead : Frame id msg -> Html msg
viewSplitHead frame =
    let
        perDay =
            max 1 (List.length frame.config.resources)
    in
    Html.div
        [ Attr.attribute "role" "rowgroup"
        , Attr.attribute "id" (Core.headId frame.model.id)
        , Internal.cls [ "klar-time-grid__head", "klar-time-grid__head--split" ]
        ]
        [ Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__head-row", "klar-time-grid__head-row--days" ] ]
            (Html.div
                [ Attr.attribute "id" (Core.cornerId frame.model.id)
                , Attr.attribute "role" "columnheader"
                , Attr.attribute "aria-colindex" "1"
                , Attr.attribute "aria-rowspan" "2"
                , Internal.cls [ "klar-time-grid__corner" ]
                ]
                [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text frame.t.time ] ]
                :: List.indexedMap
                    (\d date ->
                        let
                            isToday =
                                frame.today == Just date

                            dayParts =
                                [ Html.span [ Internal.cls [ "klar-time-grid__day-name" ], Attr.attribute "aria-hidden" "true" ]
                                    [ Html.text (Locale.weekdayShort frame.locale (Date.weekday date)) ]
                                , Html.span [ Internal.cls [ "klar-time-grid__day-number" ], Attr.attribute "aria-hidden" "true" ]
                                    [ Html.text (String.fromInt (Date.day date)) ]
                                ]

                            dayName =
                                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (Core.dayLabel frame.locale date) ]

                            ( name, content ) =
                                case openDayButton frame.config frame.t { date = date, visible = visibleDay frame date, classes = [ "klar-time-grid__day-open" ], attributes = [], content = dayParts } of
                                    Just button ->
                                        -- the header's own name for the cells under it, not the button's;
                                        -- the button alone says the day in browse mode
                                        ( Attr.attribute "aria-label" (Core.dayLabel frame.locale date), [ button ] )

                                    Nothing ->
                                        ( Internal.noAttr, dayParts ++ [ dayName ] )
                        in
                        Html.div
                            [ Attr.attribute "role" "columnheader"
                            , Attr.attribute "aria-colindex" (String.fromInt (2 + d * perDay))
                            , Attr.attribute "aria-colspan" (String.fromInt perDay)
                            , Internal.cls
                                [ "klar-time-grid__day"
                                , "klar-time-grid__day--span"
                                , flag isToday "klar-time-grid__day--today"
                                ]
                            , Internal.styleVars [ ( "grid-column", "span " ++ String.fromInt perDay ) ]
                            , Internal.attrIf isToday (Attr.attribute "aria-current" "date")
                            , name
                            ]
                            content
                    )
                    frame.days
            )
        , Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__head-row", "klar-time-grid__head-row--resources" ] ]
            (List.indexedMap
                (\c col ->
                    Html.div
                        [ Attr.attribute "role" "columnheader"
                        , Attr.attribute "aria-colindex" (String.fromInt (2 + c))
                        , Internal.cls
                            [ "klar-time-grid__resource-head"
                            , flag (c > 0 && modBy perDay c == 0) "klar-time-grid__resource-head--day-start"
                            , flag (frame.today == Just col.date) "klar-time-grid__resource-head--today"
                            ]
                        ]
                        -- the day too, for header navigation that skips aria-colspan
                        [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (Core.dayLabel frame.locale col.date ++ ", ") ]
                        , Html.text (Maybe.withDefault "" col.label)
                        ]
                )
                frame.columns
            )
        ]


{-| The text a day header shows, "Mo 14": the start of its button's name (`onOpenDay`).
-}
visibleDay : Frame id msg -> Date -> String
visibleDay frame date =
    Locale.weekdayShort frame.locale (Date.weekday date) ++ " " ++ String.fromInt (Date.day date)


viewOneRowHead : Frame id msg -> Html msg
viewOneRowHead frame =
    Html.div [ Attr.attribute "id" (Core.headId frame.model.id), Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__head" ] ]
        (Html.div [ Attr.attribute "id" (Core.cornerId frame.model.id), Attr.attribute "role" "columnheader", Internal.cls [ "klar-time-grid__corner" ] ]
            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text frame.t.time ] ]
            :: List.map
                (\col ->
                    let
                        isToday =
                            frame.today == Just col.date

                        dayParts =
                            [ Html.span [ Internal.cls [ "klar-time-grid__day-name" ], Attr.attribute "aria-hidden" "true" ]
                                [ Html.text (Locale.weekdayShort frame.locale (Date.weekday col.date)) ]
                            , Html.span [ Internal.cls [ "klar-time-grid__day-number" ], Attr.attribute "aria-hidden" "true" ]
                                [ Html.text (String.fromInt (Date.day col.date)) ]
                            ]

                        rest =
                            [ case col.label of
                                Just name ->
                                    Html.span [ Internal.cls [ "klar-time-grid__resource" ], Attr.attribute "aria-hidden" "true" ] [ Html.text name ]

                                Nothing ->
                                    Html.text ""
                            , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (columnLabel frame col) ]
                            ]
                    in
                    case openDayButton frame.config frame.t { date = col.date, visible = visibleDay frame col.date, classes = [ "klar-time-grid__day-open" ], attributes = [], content = dayParts } of
                        Just button ->
                            -- the header's own name for the cells under it, not the button's;
                            -- in browse mode the button says the day and the resource follows it
                            Html.div
                                [ Attr.attribute "role" "columnheader"
                                , Attr.attribute "aria-label" (columnLabel frame col)
                                , Internal.cls
                                    [ "klar-time-grid__day"
                                    , flag isToday "klar-time-grid__day--today"
                                    ]
                                , Internal.attrIf isToday (Attr.attribute "aria-current" "date")
                                ]
                                (button
                                    :: (case col.label of
                                            Just name ->
                                                [ Html.span [ Internal.cls [ "klar-time-grid__resource" ] ] [ Html.text name ] ]

                                            Nothing ->
                                                []
                                       )
                                )

                        Nothing ->
                            Html.div
                                [ Attr.attribute "role" "columnheader"
                                , Internal.cls
                                    [ "klar-time-grid__day"
                                    , flag isToday "klar-time-grid__day--today"
                                    ]
                                , Internal.attrIf isToday (Attr.attribute "aria-current" "date")
                                ]
                                (dayParts ++ rest)
                )
                frame.columns
        )


{-| The all-day row of the grid: a row header and one empty cell per column, under
the all-day bars of the events layer. The cells are not focusable: the arrows never
reach them, so a click must not leave the focus on a cell with no name and no keys.
-}
viewAllDayRow : Frame id msg -> Html msg
viewAllDayRow frame =
    Html.div [ Attr.attribute "role" "row", Internal.cls [ "klar-time-grid__row", "klar-time-grid__row--all-day" ] ]
        (Html.div [ Attr.attribute "role" "rowheader", Internal.cls [ "klar-time-grid__time", "klar-time-grid__time--all-day" ] ]
            [ Html.text frame.t.allDay ]
            :: List.indexedMap
                (\c col ->
                    Html.div
                        [ Attr.attribute "role" "gridcell"
                        , Internal.cls
                            [ "klar-time-grid__cell"
                            , "klar-time-grid__cell--all-day"
                            , flag (frame.today == Just col.date) "klar-time-grid__cell--today"
                            , flag (frame.split && c > 0 && modBy (max 1 (List.length frame.config.resources)) c == 0) "klar-time-grid__cell--day-start"
                            ]
                        ]
                        []
                )
                frame.columns
        )


{-| The slot rows, each drawn lazily from plain values only (`slotRow`): the grid's
id, the columns as one text (`columnsKey`), the words of a cell that does not exist,
the row's minute, the column of a selection that covers it and the column of the Tab
stop with its label. So a pointer move, the events' data or a gesture on the events
draws none of the (up to 3 000) cells again: a row is drawn again only when one of
those values changes. The row of the Tab stop also takes the stop's keys, which are
new on every view, so it is always drawn again. Every row is the same kind of node (a
lazy one), so a row that gets or loses the Tab stop is patched, not replaced, and the
focused cell keeps the focus.
-}
viewRows : Frame id msg -> List (Html msg)
viewRows frame =
    let
        model =
            frame.model

        columnsKey =
            columnsKeyOf frame

        indexOf cell =
            frame.columns
                |> List.indexedMap Tuple.pair
                |> List.filter (\( _, col ) -> col.date == cell.date && col.resource == cell.resource)
                |> List.head
                |> Maybe.map Tuple.first

        selection =
            model.selection
                |> Maybe.andThen
                    (\s ->
                        indexOf s.anchor
                            |> Maybe.map
                                (\c ->
                                    { column = c
                                    , from = min s.anchor.minute s.end.minute
                                    , to = max s.anchor.minute s.end.minute
                                    }
                                )
                    )

        stop =
            frame.slotStop
                |> Maybe.andThen (\cell -> indexOf cell |> Maybe.map (\c -> ( c, cell )))

        plain minute selectedColumn =
            Lazy.lazy8 slotRow [] model.id columnsKey frame.t.doesNotExist minute selectedColumn -1 ""
    in
    List.map
        (\minute ->
            let
                selectedColumn =
                    case selection of
                        Just s ->
                            if s.from <= minute && minute <= s.to then
                                s.column

                            else
                                -1

                        Nothing ->
                            -1
            in
            case stop of
                Just ( c, cell ) ->
                    if cell.minute == minute then
                        let
                            -- Shift+Enter opens the day (`onOpenDay`), not while an event is being made
                            dayKeys =
                                if model.selection == Nothing then
                                    openDayKeys frame.config cell.date

                                else
                                    []
                        in
                        Lazy.lazy8 slotRow
                            (onVisualKeys (List.map (Tuple.mapSecond frame.toMsg) (Core.slotKeys frame.context model cell) ++ dayKeys)
                                :: (if List.isEmpty dayKeys then
                                        []

                                    else
                                        [ Attr.attribute "aria-keyshortcuts" "Shift+Enter" ]
                                   )
                            )
                            model.id
                            columnsKey
                            frame.t.doesNotExist
                            minute
                            selectedColumn
                            c
                            (cellLabel frame c cell)

                    else
                        plain minute selectedColumn

                Nothing ->
                    plain minute selectedColumn
        )
        frame.rows


{-| The columns as one plain text for the lazy rows, a word per column: the part of
a cell id that names it (`Core.columnIdPart`, with no space, comma, colon or slash),
`1` when it is today, the stretches of its day that do not exist
(`from:to/from:to`), `1` when it is the first column of a day after another in a split
header, the working stretches of its day and resource (`*` when nothing is shaded,
`workingOn`), and the slot length, separated by commas.
-}
columnsKeyOf : Frame id msg -> String
columnsKeyOf frame =
    let
        perDay =
            max 1 (List.length frame.config.resources)
    in
    frame.columns
        |> List.indexedMap
            (\c col ->
                Core.columnIdPart col.date col.resource
                    ++ ","
                    ++ (if frame.today == Just col.date then
                            "1"

                        else
                            "0"
                       )
                    ++ ","
                    ++ stretches (Dict.get c frame.skippedRanges |> Maybe.withDefault [])
                    ++ ","
                    ++ (if frame.split && c > 0 && modBy perDay c == 0 then
                            "1"

                        else
                            "0"
                       )
                    ++ ","
                    ++ (case workingOn frame.config col.resource col.date of
                            Just working ->
                                stretches working

                            Nothing ->
                                "*"
                       )
                    ++ ","
                    ++ String.fromInt frame.slot
            )
        |> String.join " "


{-| Stretches of minutes as plain text for `columnsKeyOf`: `from:to/from:to`.
-}
stretches : List { from : Int, to : Int } -> String
stretches list =
    list
        |> List.map (\r -> String.fromInt r.from ++ ":" ++ String.fromInt r.to)
        |> String.join "/"


{-| The stretches of `stretches` read back; text that is not one is left out.
-}
readStretches : String -> List { from : Int, to : Int }
readStretches text =
    text
        |> String.split "/"
        |> List.filterMap
            (\stretch ->
                case List.map String.toInt (String.split ":" stretch) of
                    [ Just from, Just to ] ->
                        Just { from = from, to = to }

                    _ ->
                        Nothing
            )


{-| A slot row from plain values (see `viewRows`): `keys` are the key handler (and
`aria-keyshortcuts`) of the Tab stop when it is in this row (`[]` in the others), in column `stopColumn` with its label; `selectedColumn` is
the column whose cell in this row is selected (`-1` for none). The cells have no
handlers of their own: focus is followed by the grid's `focusin` and a press by the
body's `pointerdown`.
-}
slotRow : List (Html.Attribute msg) -> String -> String -> String -> Int -> Int -> Int -> String -> Html msg
slotRow keys gridDomId columnsKey doesNotExist minute selectedColumn stopColumn stopLabel =
    let
        hour =
            modBy 60 minute == 0

        columns =
            if String.isEmpty columnsKey then
                []

            else
                String.split " " columnsKey
    in
    Html.div
        [ Attr.attribute "role" "row"
        , Attr.attribute "id" (Core.rowId gridDomId minute)
        , Internal.cls [ "klar-time-grid__row", flag hour "klar-time-grid__row--hour" ]
        ]
        (Html.div [ Attr.attribute "role" "rowheader", Internal.cls [ "klar-time-grid__time", flag (not hour) "klar-time-grid__time--minor" ] ]
            [ if hour then
                Html.text (clock minute)

              else
                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (clock minute) ]
            ]
            :: List.indexedMap
                (\c word ->
                    let
                        parts =
                            String.split "," word

                        part i =
                            List.drop i parts |> List.head |> Maybe.withDefault ""

                        skipped =
                            List.any (\r -> r.from <= minute && minute < r.to) (readStretches (part 2))

                        off =
                            if part 4 == "*" then
                                Working

                            else
                                offOf (Just (readStretches (part 4))) minute (Maybe.withDefault 30 (String.toInt (part 5)))

                        stop =
                            c == stopColumn

                        selected =
                            c == selectedColumn
                    in
                    Html.div
                        ([ Attr.attribute "role" "gridcell"
                         , Attr.attribute "id" (Core.cellIdOf gridDomId (part 0) minute)
                         , Internal.cls
                            [ "klar-time-grid__cell"
                            , flag skipped "klar-time-grid__cell--skipped"
                            , flag selected "klar-time-grid__cell--selected"
                            , flag (part 1 == "1") "klar-time-grid__cell--today"
                            , flag (part 3 == "1") "klar-time-grid__cell--day-start"
                            , flag (off == AllOff) "klar-time-grid__cell--off-hours"
                            , case off of
                                PartlyOff _ ->
                                    "klar-time-grid__cell--off-part"

                                _ ->
                                    ""
                            ]
                         , case off of
                            PartlyOff outside ->
                                Internal.styleVars [ ( "--klar-time-grid-off-band", offBand minute (Maybe.withDefault 30 (String.toInt (part 5))) outside ) ]

                            _ ->
                                Internal.noAttr
                         , Attr.tabindex
                            (if stop then
                                0

                             else
                                -1
                            )
                         , Attr.attribute "data-column" (String.fromInt c)
                         , Attr.attribute "data-minute" (String.fromInt minute)
                         , Internal.attrIf skipped (Attr.attribute "aria-disabled" "true")
                         , Internal.attrIf selected (Attr.attribute "aria-selected" "true")
                         ]
                            ++ (if stop then
                                    Attr.attribute "aria-label" stopLabel :: keys

                                else
                                    []
                               )
                        )
                        (if skipped then
                            [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text doesNotExist ] ]

                         else
                            []
                        )
                )
                columns
        )
