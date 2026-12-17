module Klar.DataGrid.ViewTable exposing (hasFooter, viewTable)

{-| The table: the header, the rows drawn and the pointer events of the grid.
-}

import Array exposing (Array)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.DataGrid.Chunks as Chunks
import Klar.DataGrid.DomIds exposing (footDomId, gridDomId)
import Klar.DataGrid.Fill exposing (fillRelease)
import Klar.DataGrid.Keys exposing (dragMove, footKeys)
import Klar.DataGrid.Layout exposing (room, rowPx, spacer)
import Klar.DataGrid.Types exposing (Action(..), Config, Env, StateData)
import Klar.DataGrid.Values exposing (draftOf, editedCells, isNumeric, pinCount, shownOf, shownSave, totalOf)
import Klar.DataGrid.ViewCell exposing (pinClasses, pinEndClass, pinOffset, viewCell)
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale


{-| Whether a column has a total, so the grid draws a footer row.
-}
hasFooter : Config id row msg -> Bool
hasFooter config =
    List.any (\c -> c.total /= Nothing) config.columns


viewTable : Env msg -> Config id row msg -> Array ( String, row ) -> Chunks.Layout -> Int -> Int -> Html msg
viewTable env config rows layout rowCount colCount =
    let
        noRowId =
            case config.toId of
                Nothing ->
                    True

                Just _ ->
                    False

        s =
            env.state

        footed =
            hasFooter config

        -- a `computed` column draws the row as it is being edited
        live =
            List.any .live config.columns

        pins =
            pinCount config

        -- the Remove button of a row (`onRemove`): its message and its name
        removing =
            case ( config.onRemove, config.toId ) of
                ( Just toMsg, Just toId ) ->
                    \ri key row ->
                        let
                            -- the row's name as the user sees it (typed text included); a row
                            -- with an empty first cell is named by its number
                            shown =
                                case config.columns of
                                    first :: _ ->
                                        if first.removes then
                                            ""

                                        else
                                            String.trim (shownOf config.locale first (draftOf config env.state key row))

                                    [] ->
                                        ""
                        in
                        Just
                            { msg = toMsg (toId row)
                            , label =
                                if shown == "" then
                                    Locale.pick config.locale { en = "Remove row ", nb = "Fjern rad " } ++ String.fromInt (ri + 1)

                                else
                                    Locale.pick config.locale { en = "Remove row: ", nb = "Fjern rad: " } ++ shown
                            }

                _ ->
                    \_ _ _ -> Nothing

        -- the columns that share the room left beside the pinned ones and the narrow
        -- column of Remove buttons
        free =
            List.length (List.filter (\c -> not c.removes) config.columns) - pins

        removable =
            List.any .removes config.columns && free > 0
    in
    Html.div
        [ Internal.cls
            [ "klar-data-grid__table"
            , if config.virtual then
                "klar-data-grid__table--virtual"

              else
                ""
            , if footed then
                "klar-data-grid__table--footed"

              else
                ""
            , if s.drag /= Nothing || s.fill /= Nothing then
                "klar-data-grid__table--dragging"

              else
                ""
            , if s.fill /= Nothing then
                "klar-data-grid__table--filling"

              else
                ""
            , if pins > 0 then
                "klar-data-grid__table--pinned"

              else
                ""
            , if removable then
                "klar-data-grid__table--removable"

              else
                ""
            ]
        , Internal.attrIf (pins > 0 || removable)
            (Internal.styleVars
                (List.filter (\( _, value ) -> value /= "")
                    [ ( "--klar-data-grid-pins"
                      , if pins > 0 then
                            String.fromInt pins

                        else
                            ""
                      )
                    , ( "--klar-data-grid-free"
                      , if removable then
                            String.fromInt free

                        else
                            ""
                      )
                    ]
                )
            )

        -- a drag ends where the button is let go (outside the grid: at the next cell the
        -- pointer enters, which sees no button held); a fill drag fills there (a touch's
        -- `pointerup` comes from the handle, which holds the pointer, and bubbles here)
        -- (always attached: a fast click lets go before the view that follows the press)
        , Event.on "pointerup"
            (if s.fill /= Nothing then
                fillRelease env

             else
                Decode.succeed (env.toMsg Released)
            )

        -- a mouse dragging a range near the edge of the grid's scroll area (or of the
        -- window) scrolls it, as long as the pointer moves (`edgeScroll`)
        , Internal.attrIf (s.drag /= Nothing) (Event.on "pointermove" (dragMove env))

        -- a touch that became a scroll sends no click: its tap mark goes too
        , Event.on "pointercancel" (Decode.succeed (env.toMsg (Pressed { drag = Nothing, tap = Nothing })))

        -- the focus leaving the grid ends a drag or a fill drag going on (a button let go
        -- outside the grid is never heard; no cell entered later may then select or fill).
        -- A range drag moves the clipboard box to the cell it enters: Chromium blurs the
        -- box it takes out with no `relatedTarget`, so during a range drag a focusout to
        -- nowhere is not the focus leaving (the button is held, so nothing outside the
        -- grid was clicked); without this the drag ended at the first cell it entered
        , Internal.attrIf (s.drag /= Nothing || s.fill /= Nothing)
            (Event.on "focusout"
                (Decode.oneOf
                    [ Decode.field "relatedTarget" (Decode.nullable (Decode.oneOf [ Decode.field "id" Decode.string, Decode.succeed "" ]))
                    , Decode.succeed (Just "")
                    ]
                    |> Decode.andThen
                        (\next ->
                            case next of
                                Nothing ->
                                    if s.fill == Nothing then
                                        Decode.fail "the clipboard box moved with the range drag"

                                    else
                                        Decode.succeed (env.toMsg (Pressed { drag = Nothing, tap = Nothing }))

                                Just id ->
                                    if String.startsWith (s.id ++ "_-_") id then
                                        Decode.fail "the focus stays in the grid"

                                    else
                                        Decode.succeed (env.toMsg (Pressed { drag = Nothing, tap = Nothing }))
                        )
                )
            )
        , Internal.attrIf config.virtual (Event.on "scroll" (Decode.map (env.toMsg << Scrolled) (Decode.at [ "target", "scrollTop" ] Decode.float)))
        , Attr.id (gridDomId s.id)
        , Attr.attribute "role" "grid"
        , Internal.attrIf (config.ariaLabel /= "") (Attr.attribute "aria-label" config.ariaLabel)
        , Attr.attribute "aria-rowcount"
            (String.fromInt
                (rowCount
                    + (if footed then
                        2

                       else
                        1
                      )
                )
            )
        , Attr.attribute "aria-colcount" (String.fromInt colCount)
        , Attr.attribute "aria-multiselectable" "true"
        , Internal.attrIf noRowId (Attr.attribute "aria-readonly" "true")
        , Internal.attrIf noRowId (Attr.attribute "data-klar-problem" "no-row-id")
        ]
        [ Html.div [ Internal.cls [ "klar-data-grid__head" ], Attr.attribute "role" "rowgroup" ]
            [ Html.div [ Internal.cls [ "klar-data-grid__row" ], Attr.attribute "role" "row", Attr.attribute "aria-rowindex" "1" ]
                (List.indexedMap
                    (\ci c ->
                        Html.div
                            [ Internal.cls ("klar-data-grid__header" :: pinEndClass c.removes :: pinClasses pins ci)
                            , pinOffset pins ci
                            , Attr.attribute "role" "columnheader"
                            , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))

                            -- a grid with no cell keeps a Tab stop on its first header
                            , Internal.attrIf (env.stop == Nothing && ci == 0) (Attr.tabindex 0)
                            ]
                            (if c.removes then
                                -- the column of Remove buttons: its name is said, not shown
                                [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text c.header ] ]

                             else if c.editable then
                                [ Html.text c.header ]

                             else
                                -- a lock, a shape and not a colour alone; screen readers hear
                                -- "read only" from the cells' aria-readonly, so the header
                                -- has no hidden word of its own (it would be said twice). The
                                -- lock stays on the line of the header's last word.
                                let
                                    ( leading, lastWord ) =
                                        case List.head (List.reverse (String.indexes " " c.header)) of
                                            Just at ->
                                                ( String.left (at + 1) c.header, String.dropLeft (at + 1) c.header )

                                            Nothing ->
                                                ( "", c.header )
                                in
                                [ Html.text leading
                                , Html.span [ Internal.cls [ "klar-data-grid__header-end" ] ]
                                    [ Html.text lastWord
                                    , Html.span [ Internal.cls [ "klar-data-grid__read-only-mark" ] ] [ Icon.sized Icon.Small Icon.lock ]
                                    ]
                                ]
                            )
                    )
                    config.columns
                )
            ]
        , Keyed.node "div"
            [ Internal.cls [ "klar-data-grid__body" ], Attr.attribute "role" "rowgroup" ]
            (let
                all =
                    rows

                -- a row, or (outside the window, in the chunk of the Tab stop's row) its
                -- room; keyed by the row either way, so a room the window reaches is
                -- filled in place
                viewSlot ( ri, drawn ) =
                    case Array.get ri all of
                        Just ( key, row ) ->
                            if drawn then
                                ( key
                                , Html.div
                                    [ Internal.cls
                                        [ "klar-data-grid__row"
                                        , if ri == rowCount - 1 then
                                            "klar-data-grid__row--last"

                                          else
                                            ""
                                        ]
                                    , Attr.attribute "role" "row"
                                    , Attr.attribute "aria-rowindex" (String.fromInt (ri + 2))
                                    ]
                                    -- the row's save is read for drawn rows only
                                    (List.indexedMap
                                        (viewCell env
                                            ri
                                            key
                                            row
                                            (if live then
                                                draftOf config env.state key row

                                             else
                                                row
                                            )
                                            (shownSave config (not (List.isEmpty (editedCells config env.state key row))) row |> Maybe.map Tuple.second)
                                            (removing ri key row)
                                        )
                                        config.columns
                                    )
                                )

                            else
                                ( key, room rowPx )

                        Nothing ->
                            ( String.fromInt ri, Html.text "" )

                viewChunk chunk =
                    ( "chunk-" ++ String.fromInt chunk.number
                    , Keyed.node "div" presentation (List.map viewSlot chunk.rows)
                    )

                presentation =
                    [ Internal.cls [ "klar-data-grid__chunk" ], Attr.attribute "role" "presentation" ]
             in
             -- fixed keys around the stop's chunk: however far the window moves, the
             -- focused row is not taken out of the page (Klar.DataGrid.Chunks)
             [ spacer "top" (layout.top * rowPx)
             , ( "above", Keyed.node "div" presentation (List.map viewChunk layout.above) )
             , spacer "gap-above" (layout.gapAbove * rowPx)
             ]
                ++ (case layout.stop of
                        Just chunk ->
                            [ viewChunk chunk ]

                        Nothing ->
                            []
                   )
                ++ [ spacer "gap-below" (layout.gapBelow * rowPx)
                   , ( "below", Keyed.node "div" presentation (List.map viewChunk layout.below) )
                   , spacer "end" (layout.end * rowPx)
                   ]
            )
        , if footed then
            viewFooter env config (Array.toList rows) rowCount

          else
            Html.text ""
        ]


{-| The footer row of the totals (`footerSum`, `footerAverage`, `footerCount`): a
rowgroup of one row after the body, its cells read-only gridcells with no Tab stop
(focused by ArrowDown from the last row and Mod+End, `footKeys`), each with its label
and value.
-}
viewFooter : Env msg -> Config id row msg -> List ( String, row ) -> Int -> Html msg
viewFooter env config rows rowCount =
    Html.div [ Internal.cls [ "klar-data-grid__foot" ], Attr.attribute "role" "rowgroup" ]
        [ Html.div
            [ Internal.cls [ "klar-data-grid__row", "klar-data-grid__row--foot" ]
            , Attr.attribute "role" "row"
            , Attr.attribute "aria-rowindex" (String.fromInt (rowCount + 2))
            ]
            (List.indexedMap
                (\ci c ->
                    Html.div
                        [ Internal.cls
                            ([ "klar-data-grid__total"
                             , if isNumeric c && c.total /= Nothing then
                                "klar-data-grid__total--numeric"

                               else
                                ""
                             ]
                                ++ pinEndClass c.removes
                                :: pinClasses env.pins ci
                            )
                        , pinOffset env.pins ci
                        , Attr.id (footDomId env.state.id c.id)
                        , Attr.attribute "role" "gridcell"
                        , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))
                        , Attr.attribute "aria-readonly" "true"
                        , Attr.tabindex -1
                        , Event.custom "keydown" (footKeys env ci)
                        ]
                        (case totalOf config env.state rows c of
                            Just total ->
                                [ Html.span [ Internal.cls [ "klar-data-grid__total-label" ] ] [ Html.text total.label ]
                                , Html.text " "
                                , Html.span [ Internal.cls [ "klar-data-grid__total-value" ] ] [ Html.text total.value ]
                                ]

                            Nothing ->
                                []
                        )
                )
                config.columns
            )
        ]
