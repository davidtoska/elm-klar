module Klar.Diff.ViewLines exposing (viewLines)

{-| The table of a text diff: the changed lines with the unchanged lines around
them, and the folds that open and close runs of unchanged lines.
-}

import Array
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Klar.Diff.Chrome exposing (scrollArea)
import Klar.Diff.Env as Env exposing (Ctx, ariaHidden, foldDomId, linesScroll, revealedBefore, rowStep, visibleChanges)
import Klar.Diff.Lines as Lines
import Klar.Diff.Rows exposing (contextRows, splitHunkRows, unifiedHunkRows)
import Klar.Icon as Icon
import Klar.Internal as Internal


type Block
    = ContextBlock { oldStart : Int, newStart : Int, count : Int }
    | FoldBlock { key : String, oldStart : Int, newStart : Int, hidden : Int, revealed : Int }
    | HunkBlock Lines.Hunk


viewLines : Ctx msg -> String -> Lines.Compared -> Html msg
viewLines ctx label compared =
    let
        state =
            ctx.state

        interactive =
            ctx.interactive

        split =
            interactive && state.split

        limit =
            visibleChanges ctx

        blockList =
            blocks ctx.config.context state.folds limit compared.segments

        digits =
            String.length (String.fromInt (max (Array.length compared.old) (Array.length compared.new)))

        t =
            ctx.t

        head =
            if split then
                [ t.oldLine, t.oldChange, t.oldText, t.newLine, t.newChange, t.newText ]

            else
                [ t.oldLine, t.newLine, t.changeColumn, t.textColumn ]
    in
    scrollArea ctx
        label
        (linesScroll ctx.interactive ctx.config)
        [ Keyed.node "table"
            [ Internal.cls
                [ "klar-diff__table"
                , if split then
                    "klar-diff__table--split"

                  else
                    "klar-diff__table--unified"
                ]
            , Internal.styleVars [ ( "--_digits", String.fromInt digits ) ]
            ]
            (( "head"
             , Html.thead [ Internal.cls [ "klar-diff__head" ] ]
                [ Html.tr []
                    (List.map
                        (\name ->
                            Html.th [ Attr.scope "col" ] [ Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text name ] ]
                        )
                        head
                    )
                ]
             )
                :: List.map (viewBlock ctx split compared) blockList
            )
        ]


{-| The blocks that are drawn: the changes up to the limit with some unchanged
lines around each, and the rest of the unchanged lines folded away.
-}
blocks : Int -> Dict String Int -> Int -> List Lines.Segment -> List Block
blocks around folds limit segments =
    let
        go remaining drawn built =
            case remaining of
                [] ->
                    List.reverse built

                (Lines.Equal run) :: rest ->
                    let
                        hasBefore =
                            drawn > 0

                        hasAfter =
                            not (List.isEmpty rest) && drawn < limit

                        atEnd =
                            List.isEmpty rest
                    in
                    go rest drawn (List.reverse (equalBlocks around folds run hasBefore hasAfter atEnd) ++ built)

                (Lines.Changed hunk) :: rest ->
                    if drawn >= limit then
                        List.reverse built

                    else
                        go rest (drawn + 1) (HunkBlock hunk :: built)
    in
    go segments 0 []


equalBlocks : Int -> Dict String Int -> { oldStart : Int, newStart : Int, count : Int } -> Bool -> Bool -> Bool -> List Block
equalBlocks around folds run hasBefore hasAfter atEnd =
    let
        contextBlock start count =
            if count <= 0 then
                []

            else
                [ ContextBlock { oldStart = run.oldStart + start, newStart = run.newStart + start, count = count } ]

        fold start hidden =
            if hidden <= 0 then
                []

            else
                let
                    key =
                        "f" ++ String.fromInt (run.oldStart + start + 1)
                in
                [ FoldBlock
                    { key = key
                    , oldStart = run.oldStart + start
                    , newStart = run.newStart + start
                    , hidden = hidden
                    , revealed = clamp 0 hidden (Dict.get key folds |> Maybe.withDefault 0)
                    }
                ]
    in
    if hasBefore && hasAfter then
        if run.count - 2 * around <= 1 then
            contextBlock 0 run.count

        else
            contextBlock 0 around ++ fold around (run.count - 2 * around) ++ contextBlock (run.count - around) around

    else if hasBefore then
        -- after the last change that is drawn: the run is folded only when it is
        -- the end of the text; otherwise more changes follow that are not drawn
        if atEnd then
            if run.count - around <= 1 then
                contextBlock 0 run.count

            else
                contextBlock 0 around ++ fold around (run.count - around)

        else
            contextBlock 0 (min around run.count)

    else if hasAfter then
        if run.count - around <= 1 then
            contextBlock 0 run.count

        else
            fold 0 (run.count - around) ++ contextBlock (run.count - around) around

    else
        []


viewBlock : Ctx msg -> Bool -> Lines.Compared -> Block -> ( String, Html msg )
viewBlock ctx split compared block =
    case block of
        ContextBlock run ->
            ( "context-" ++ String.fromInt run.oldStart
            , Html.tbody [ Internal.cls [ "klar-diff__context" ] ] (contextRows ctx split compared Nothing run.oldStart run.newStart 0 run.count)
            )

        FoldBlock fold ->
            ( "fold-" ++ fold.key, viewFold ctx split compared fold )

        HunkBlock hunk ->
            let
                state =
                    ctx.state

                isCurrent =
                    ctx.current == Just hunk.index

                key =
                    hunkRowsKey hunk

                -- a hunk of thousands of lines is cut, and says so
                allowed =
                    if ctx.interactive then
                        revealedBefore key state.folds

                    else
                        rowStep

                total =
                    if split then
                        max (List.length hunk.removed) (List.length hunk.added)

                    else
                        List.length hunk.removed + List.length hunk.added
            in
            ( "hunk-" ++ String.fromInt hunk.index
            , Html.tbody
                [ Internal.cls
                    [ "klar-diff__hunk"
                    , if isCurrent then
                        "klar-diff__hunk--current"

                      else
                        ""
                    ]
                ]
                ((if split then
                    splitHunkRows ctx key allowed hunk

                  else
                    unifiedHunkRows ctx key allowed hunk
                 )
                    ++ (if total > allowed then
                            [ viewMoreRows ctx split key allowed total ]

                        else
                            []
                       )
                )
            )


{-| The key of the rows of a hunk that are shown, in the state of the viewer: where the
hunk starts, so that it is remembered for the same diff and forgotten for another.
-}
hunkRowsKey : Lines.Hunk -> String
hunkRowsKey hunk =
    "h" ++ String.fromInt (hunk.oldStart + 1) ++ "/" ++ String.fromInt (hunk.newStart + 1)


{-| The row that tells that the rest of a hunk is not drawn, with the button that draws
more of it (a static view cannot).
-}
viewMoreRows : Ctx msg -> Bool -> String -> Int -> Int -> Html msg
viewMoreRows ctx split key shown total =
    let
        t =
            ctx.t

        left =
            total - shown

        step =
            min left rowStep
    in
    Html.tr [ Internal.cls [ "klar-diff__fold-row" ] ]
        [ Html.td [ Internal.cls [ "klar-diff__fold-cell", "klar-diff__fold-cell--more" ], Attr.colspan (columnCount split) ]
            (Html.span [ Internal.cls [ "klar-diff__fold-note", "klar-tabular" ] ] [ Html.text (t.changedLinesShown shown total) ]
                :: (case ctx.toMsg of
                        Just toMsg ->
                            [ Html.button
                                [ Internal.cls [ "klar-diff__fold-button" ]
                                , Attr.type_ "button"
                                , Events.onClick (toMsg (Env.Reveal key (shown + step)))
                                ]
                                [ Html.text (t.showMoreChanged step left) ]
                            ]

                        Nothing ->
                            []
                   )
            )
        ]


columnCount : Bool -> Int
columnCount split =
    if split then
        6

    else
        4


viewFold : Ctx msg -> Bool -> Lines.Compared -> { key : String, oldStart : Int, newStart : Int, hidden : Int, revealed : Int } -> Html msg
viewFold ctx split compared fold =
    let
        t =
            ctx.t

        state =
            ctx.state

        span =
            columnCount split

        domId =
            foldDomId state.id fold.key

        foldRow content =
            Html.tr [ Internal.cls [ "klar-diff__fold-row" ] ]
                [ Html.td [ Internal.cls [ "klar-diff__fold-cell" ], Attr.colspan span ] [ content ] ]

        label count =
            Html.span [ Internal.cls [ "klar-diff__fold-label" ] ]
                [ Html.span [ Internal.cls [ "klar-diff__fold-icon" ], ariaHidden ] [ Icon.sized Icon.ExtraSmall Icon.chevronRight ]
                , Html.text (t.unchangedLines count)
                ]

        toggle expanded message text =
            case ctx.toMsg of
                Just toMsg ->
                    Html.button
                        [ Internal.cls [ "klar-diff__fold-button" ]
                        , Attr.type_ "button"
                        , Attr.id domId
                        , Attr.attribute "aria-expanded"
                            (if expanded then
                                "true"

                             else
                                "false"
                            )
                        , Events.onClick (toMsg message)
                        ]
                        [ text ]

                Nothing ->
                    Html.span [ Internal.cls [ "klar-diff__fold-button", "klar-diff__fold-button--static" ] ] [ text ]
    in
    if fold.revealed == 0 then
        Html.tbody [ Internal.cls [ "klar-diff__fold" ] ]
            [ foldRow (toggle False (Env.Reveal fold.key (min fold.hidden rowStep)) (label fold.hidden)) ]

    else
        let
            left =
                fold.hidden - fold.revealed
        in
        Html.tbody [ Internal.cls [ "klar-diff__fold", "klar-diff__fold--open" ] ]
            (foldRow
                (toggle True
                    (Env.Hide fold.key)
                    (Html.span [ Internal.cls [ "klar-diff__fold-label" ] ]
                        [ Html.span [ Internal.cls [ "klar-diff__fold-icon" ], ariaHidden ] [ Icon.sized Icon.ExtraSmall Icon.chevronDown ]
                        , Html.text (t.hideUnchanged fold.hidden)
                        ]
                    )
                )
                :: contextRows ctx split compared (Just fold.key) fold.oldStart fold.newStart 0 fold.revealed
                ++ (if left > 0 then
                        [ foldRow
                            (case ctx.toMsg of
                                Just toMsg ->
                                    Html.button
                                        [ Internal.cls [ "klar-diff__fold-button" ]
                                        , Attr.type_ "button"
                                        , Events.onClick (toMsg (Env.Reveal fold.key (fold.revealed + min left rowStep)))
                                        ]
                                        [ Html.text (t.showMoreUnchanged (min left rowStep) left) ]

                                Nothing ->
                                    Html.text ""
                            )
                        ]

                    else
                        []
                   )
            )
