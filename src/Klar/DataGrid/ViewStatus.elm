module Klar.DataGrid.ViewStatus exposing (fresh, viewEmpty, viewSaveProblems, viewSaveStatus, viewSkeleton, viewStatus)

{-| The states around the grid: empty, loading, the status lines and the failed saves.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Button as Button
import Klar.DataGrid.DomIds exposing (saveDomId)
import Klar.DataGrid.Selection exposing (target)
import Klar.DataGrid.Texts exposing (rowNameOf, saidText, saveProblemText)
import Klar.DataGrid.Types exposing (Action(..), Config, Env, Said)
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Skeleton as Skeleton


fresh : Config id row msg -> Freshness.Freshness -> List (Html msg) -> Html msg
fresh config freshness content =
    Freshness.wrap
        { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False }
        [ Internal.cls [ "klar-data-grid__fresh" ] ]
        freshness
        content


viewEmpty : Config id row msg -> Html msg
viewEmpty config =
    Html.p [ Internal.cls [ "klar-data-grid__empty" ] ]
        [ Html.text (Locale.pick config.locale { en = "No rows", nb = "Ingen rader" }) ]


{-| A few placeholder rows, one line per row, hidden from screen readers and marked
`aria-busy` (the status of the root says "Loading", which `aria-busy` on the root would hold back).
-}
viewSkeleton : Config id row msg -> Html msg
viewSkeleton config =
    Html.div [ Internal.cls [ "klar-data-grid__skeleton" ], Attr.attribute "aria-hidden" "true", Attr.attribute "aria-busy" "true" ]
        (List.map
            (\i -> Html.div [ Internal.cls [ "klar-data-grid__skeleton-row" ] ] [ Skeleton.line (60 + modBy 4 (i * 7) * 10) ])
            (List.range 1 (max 3 (min 5 (List.length config.columns))))
        )


viewStatus : Config id row msg -> Maybe Said -> String -> Int -> Html msg
viewStatus config said searchNote problemCount =
    -- always drawn, so it speaks when the count changes (never per keystroke: the count
    -- changes when a cell becomes valid or invalid); the search of a `serverChoice` cell
    -- being edited says how it stands ("Searching…", "No matches", a failure)
    Html.div [ Internal.cls [ "klar-data-grid__status" ], Attr.attribute "role" "status" ]
        [ if searchNote == "" then
            Html.text ""

          else
            Html.span [ Internal.cls [ "klar-data-grid__search-note" ] ] [ Html.text searchNote ]
        , Html.text (saidText config said)
        , if problemCount == 0 then
            Html.text ""

          else
            Html.text
                (Locale.pick config.locale
                    { en =
                        String.fromInt problemCount
                            ++ (if problemCount == 1 then
                                    " cell needs attention"

                                else
                                    " cells need attention"
                               )
                    , nb =
                        String.fromInt problemCount
                            ++ (if problemCount == 1 then
                                    " celle må rettes"

                                else
                                    " celler må rettes"
                               )
                    }
                )
        ]


{-| The polite line that counts the rows' saves (`saves`): "Saving 2 rows. 1 row not
saved." Always drawn (empty without saves), so a change of its text is announced. A
failed row sent again counts as saving. The saved rows are counted only when nothing
is saving: while a batch of rows comes back one by one the line only counts down
("Saving 3 rows"), and "Saved 10 rows" is said once, at the end.
-}
viewSaveStatus : Config id row msg -> { a | saving : Int, failed : Int, saved : Int } -> Html msg
viewSaveStatus config { saving, failed, saved } =
    let
        part n words =
            if n == 0 then
                Nothing

            else
                Just (Locale.pick config.locale (words (String.fromInt n) (n == 1)))

        rows one many isOne =
            if isOne then
                one

            else
                many

        parts =
            List.filterMap identity
                [ part saving (\n isOne -> { en = "Saving " ++ n ++ rows " row" " rows" isOne, nb = "Lagrer " ++ n ++ rows " rad" " rader" isOne })
                , part failed (\n isOne -> { en = n ++ rows " row" " rows" isOne ++ " not saved", nb = n ++ rows " rad" " rader" isOne ++ " ikke lagret" })
                , part
                    (if saving > 0 then
                        0

                     else
                        saved
                    )
                    (\n isOne -> { en = "Saved " ++ n ++ rows " row" " rows" isOne, nb = "Lagret " ++ n ++ rows " rad" " rader" isOne })
                ]
    in
    Html.div [ Internal.cls [ "klar-data-grid__save-status" ], Attr.attribute "role" "status" ]
        [ Html.text
            (if List.isEmpty parts then
                ""

             else
                String.join ". " parts ++ "."
            )
        ]


{-| The rows that were not saved, under the grid: each names its row and the problem
(the description of the row's first cell) and has "Try again" when `onRetrySave` is
given and the problem is retryable. Not a live region (the status line counts).

Try again sends two messages: the button's own click is the application's
`onRetrySave`, and the click bubbles to the line, whose handler (only for a click on
the button, and not while it is busy) sends the grid's `Moved` to the row's first cell.
So the focus goes to the row at once, and is not lost when the line goes away after a
successful save. The grid's `update` cannot send the application's message (it has no
`msg`), and `Msg` holds no functions, so the bubbling click is the way to send both.

-}
viewSaveProblems : Env msg -> Config id row msg -> List { key : String, id : id, row : row, index : Int, problem : Remote.Problem, retrying : Bool } -> Html msg
viewSaveProblems env config failed =
    let
        gridId =
            env.state.id

        item f =
            let
                buttonId =
                    saveDomId gridId f.key ++ "_-_retry"

                rowName =
                    rowNameOf config f.key f.row

                -- the click on the button, or on its label or icon inside it
                -- (every element has an id, "" when it has none, so each level is read)
                idAt path =
                    Decode.oneOf [ Decode.at (path ++ [ "id" ]) Decode.string, Decode.succeed "" ]

                onButton =
                    Decode.map3 (\a b c -> List.member buttonId [ a, b, c ])
                        (idAt [ "target" ])
                        (idAt [ "target", "parentElement" ])
                        (idAt [ "target", "parentElement", "parentElement" ])
                        |> Decode.andThen
                            (\clicked ->
                                case ( clicked, target env f.index 0 ) of
                                    ( True, Just t ) ->
                                        Decode.succeed (env.toMsg (Moved t))

                                    _ ->
                                        Decode.fail "not the button"
                            )

                retry =
                    case ( config.onRetrySave, Remote.isRetryable f.problem ) of
                        ( Just toMsg, True ) ->
                            Just toMsg

                        _ ->
                            Nothing
            in
            ( f.key
            , Html.li
                [ Internal.cls [ "klar-data-grid__save-problem" ]
                , case retry of
                    Just _ ->
                        Internal.attrIf (not f.retrying) (Event.on "click" onButton)

                    Nothing ->
                        Internal.attrIf False (Event.on "click" onButton)
                ]
                [ Icon.view Icon.errorCircle
                , Html.span [ Internal.cls [ "klar-data-grid__save-text" ], Attr.id (saveDomId gridId f.key) ] [ Html.text (saveProblemText config f.key f.row f.problem) ]
                , case retry of
                    Just toMsg ->
                        Button.view
                            [ Button.small
                            , Button.secondary
                            , Button.id buttonId
                            , Button.loading f.retrying
                            , Button.onClick (toMsg f.id)

                            -- the buttons of several rows are told apart by name
                            , Button.ariaLabel (Locale.pick config.locale { en = "Try again: ", nb = "Prøv igjen: " } ++ rowName)
                            , Button.htmlAttrs [ Attr.attribute "aria-describedby" (saveDomId gridId f.key) ]
                            ]
                            (Locale.pick config.locale { en = "Try again", nb = "Prøv igjen" })

                    Nothing ->
                        Html.text ""
                ]
            )
    in
    if List.isEmpty failed then
        Html.text ""

    else
        Keyed.ul
            [ Internal.cls [ "klar-data-grid__save-problems" ]
            , Attr.attribute "aria-label" (Locale.pick config.locale { en = "Rows not saved", nb = "Rader som ikke er lagret" })
            ]
            (List.map item failed)
