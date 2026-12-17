module Klar.Diff.Rows exposing (RowKind(..), contextRows, splitHunkRows, unifiedHunkRows, viewPartsWith)

{-| The rows and cells of a text diff, and the text inside them.
-}

import Array
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Diff.Env exposing (Ctx, ariaHidden, changeDomId, rowDomId, rowStep)
import Klar.Diff.Lines as Lines
import Klar.Diff.Types exposing (Part)
import Klar.Internal as Internal


type RowKind
    = ContextRow
    | AddedRow
    | RemovedRow


{-| The rows of unchanged lines `from` to `from + count` of a run that starts at the
given lines.
-}
contextRows : Ctx msg -> Bool -> Lines.Compared -> Maybe String -> Int -> Int -> Int -> Int -> List (Html msg)
contextRows ctx split compared opened oldStart newStart from count =
    List.range from (from + count - 1)
        |> List.map
            (\offset ->
                let
                    newIndex =
                        newStart + offset

                    oldNumber =
                        oldStart + offset + 1

                    newNumber =
                        newIndex + 1

                    text =
                        Array.get newIndex compared.new |> Maybe.withDefault ""

                    missing =
                        compared.newMissingNewline && newNumber == Array.length compared.new
                in
                if split then
                    let
                        -- with ignoreWhitespace or ignoreCase an unchanged line can still be
                        -- written differently: the old column shows the old text
                        oldText =
                            Array.get (oldNumber - 1) compared.old |> Maybe.withDefault text

                        oldMissing =
                            compared.oldMissingNewline && oldNumber == Array.length compared.old
                    in
                    Html.tr (Internal.cls [ "klar-diff__row" ] :: openedRowAttributes ctx opened offset)
                        (sideCells ctx ContextRow (Just oldNumber) [ { text = oldText, changed = False } ] oldMissing Nothing False
                            ++ sideCells ctx ContextRow (Just newNumber) [ { text = text, changed = False } ] missing Nothing (oldText == text && oldMissing == missing)
                        )

                else
                    Html.tr (Internal.cls [ "klar-diff__row" ] :: openedRowAttributes ctx opened offset)
                        [ numberCell [] ContextRow (Just oldNumber)
                        , numberCell [] ContextRow (Just newNumber)
                        , markCell [] ctx ContextRow Nothing
                        , codeCell [] ctx ContextRow [ { text = text, changed = False } ] missing
                        ]
            )


{-| The id that the focus goes to when a run of lines or a hunk is opened further: the
row where the next rows begin, and only such a row, has one.
-}
openedRowAttributes : Ctx msg -> Maybe String -> Int -> List (Html.Attribute msg)
openedRowAttributes ctx opened index =
    case opened of
        Just key ->
            if ctx.interactive && index > 0 && modBy rowStep index == 0 then
                [ Internal.idAttr (rowDomId ctx.state.id key index), Attr.tabindex -1 ]

            else
                []

        Nothing ->
            []


{-| The class that colors a cell by the kind of line it belongs to.
-}
kindClass : RowKind -> String
kindClass kind =
    case kind of
        ContextRow ->
            "klar-diff__cell--context"

        AddedRow ->
            "klar-diff__cell--added"

        RemovedRow ->
            "klar-diff__cell--removed"


numberCell : List (Html.Attribute msg) -> RowKind -> Maybe Int -> Html msg
numberCell extra kind number =
    Html.td
        (Internal.cls [ "klar-diff__num", "klar-tabular", kindClass kind ] :: extra)
        [ Html.text (number |> Maybe.map String.fromInt |> Maybe.withDefault "") ]


{-| The cell that says what kind of change the row is, in a sign for the eye and in
words for a screen reader. The first row of a change is where the focus goes when
the user steps to the change, so it has an id and says "Change 3 of 12".
-}
markCell : List (Html.Attribute msg) -> Ctx msg -> RowKind -> Maybe ( String, String ) -> Html msg
markCell extra ctx kind focus =
    let
        t =
            ctx.t

        ( sign, word ) =
            case kind of
                ContextRow ->
                    ( "", "" )

                AddedRow ->
                    ( "+", t.addedWord )

                RemovedRow ->
                    ( "−", t.removedWord )
    in
    Html.td
        (Internal.cls [ "klar-diff__mark", kindClass kind ]
            :: (case focus of
                    Just ( domId, _ ) ->
                        [ Internal.idAttr domId, Attr.tabindex -1 ]

                    Nothing ->
                        []
               )
            ++ extra
        )
        [ case focus of
            Just ( _, announcement ) ->
                Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (announcement ++ ": ") ]

            Nothing ->
                Html.text ""
        , Html.span [ ariaHidden ] [ Html.text sign ]
        , if word == "" then
            Html.text ""

          else
            Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text word ]
        ]


codeCell : List (Html.Attribute msg) -> Ctx msg -> RowKind -> List Part -> Bool -> Html msg
codeCell extra ctx kind parts missingNewline =
    Html.td
        (Internal.cls [ "klar-diff__code", kindClass kind ] :: extra)
        [ Html.span [ Internal.cls [ "klar-diff__text" ] ] (viewParts kind parts)
        , if missingNewline then
            Html.span [ Internal.cls [ "klar-diff__noeol" ] ] [ Html.text ctx.t.missingNewline ]

          else
            Html.text ""
        ]


{-| The side of a row that has no line: three empty cells. They stay in the table for
screen readers, so every row has the six columns of the heading.
-}
fillerCells : List (Html msg)
fillerCells =
    List.repeat 3 (Html.td [ Internal.cls [ "klar-diff__filler" ] ] [])


{-| The text of a line: what changed inside it is an `ins` or a `del`, and the white
space at the end of a changed line is marked, because nobody can see it otherwise.
-}
viewParts : RowKind -> List Part -> List (Html msg)
viewParts kind parts =
    viewPartsWith kind (kind /= ContextRow) parts


viewPartsWith : RowKind -> Bool -> List Part -> List (Html msg)
viewPartsWith kind markTrailing parts =
    let
        ( body, trailing ) =
            if markTrailing then
                splitTrailing parts

            else
                ( parts, "" )

        piece part =
            if part.text == "" then
                Html.text ""

            else if part.changed then
                case kind of
                    AddedRow ->
                        Html.ins [ Internal.cls [ "klar-diff__ins" ] ] [ Html.text part.text ]

                    RemovedRow ->
                        Html.del [ Internal.cls [ "klar-diff__del" ] ] [ Html.text part.text ]

                    ContextRow ->
                        Html.text part.text

            else
                Html.text part.text
    in
    List.map piece body
        ++ (if trailing == "" then
                []

            else
                [ Html.span [ Internal.cls [ "klar-diff__trailing" ] ] [ Html.text trailing ] ]
           )


splitTrailing : List Part -> ( List Part, String )
splitTrailing parts =
    case List.reverse parts of
        [] ->
            ( [], "" )

        last :: before ->
            let
                trimmed =
                    String.trimRight last.text
            in
            ( List.reverse ({ last | text = trimmed } :: before)
            , String.dropLeft (String.length trimmed) last.text
            )


{-| The id of the first row of a change and what it says, when the viewer can be
steered; a static view has neither.
-}
focusTarget : Ctx msg -> Int -> Maybe ( String, String )
focusTarget ctx index =
    if ctx.interactive then
        Just ( changeDomId ctx.state.id index, ctx.t.changeOf (index + 1) ctx.changeCount )

    else
        Nothing


unifiedHunkRows : Ctx msg -> String -> Int -> Lines.Hunk -> List (Html msg)
unifiedHunkRows ctx key allowed hunk =
    let
        target =
            focusTarget ctx hunk.index

        row index kind oldNumber newNumber line focus =
            Html.tr (Internal.cls [ "klar-diff__row" ] :: openedRowAttributes ctx (Just key) index)
                [ numberCell [] kind oldNumber
                , numberCell [] kind newNumber
                , markCell [] ctx kind focus
                , codeCell [] ctx kind line.parts line.missingNewline
                ]

        removed =
            List.take allowed hunk.removed

        added =
            List.take (allowed - List.length removed) hunk.added
    in
    List.indexedMap
        (\i line ->
            row i
                RemovedRow
                (Just line.number)
                Nothing
                line
                (if i == 0 then
                    target

                 else
                    Nothing
                )
        )
        removed
        ++ List.indexedMap
            (\i line ->
                row (List.length removed + i)
                    AddedRow
                    Nothing
                    (Just line.number)
                    line
                    (if i == 0 && List.isEmpty removed then
                        target

                     else
                        Nothing
                    )
            )
            added


splitHunkRows : Ctx msg -> String -> Int -> Lines.Hunk -> List (Html msg)
splitHunkRows ctx key allowed hunk =
    let
        target =
            focusTarget ctx hunk.index

        removed =
            Array.fromList (List.take allowed hunk.removed)

        added =
            Array.fromList (List.take allowed hunk.added)

        count =
            max (Array.length removed) (Array.length added)

        side kind line focus =
            case line of
                Just found ->
                    sideCells ctx kind (Just found.number) found.parts found.missingNewline focus False

                Nothing ->
                    fillerCells
    in
    List.range 0 (count - 1)
        |> List.map
            (\j ->
                let
                    left =
                        Array.get j removed

                    right =
                        Array.get j added

                    leftFocus =
                        if j == 0 && left /= Nothing then
                            target

                        else
                            Nothing

                    rightFocus =
                        if j == 0 && left == Nothing then
                            target

                        else
                            Nothing
                in
                Html.tr (Internal.cls [ "klar-diff__row" ] :: openedRowAttributes ctx (Just key) j)
                    (side RemovedRow left leftFocus ++ side AddedRow right rightFocus)
            )


{-| The three cells of one side of a row in the side-by-side layout. When the
other side has the same text (an unchanged line) this side is hidden from screen
readers, so the line is read once.
-}
sideCells : Ctx msg -> RowKind -> Maybe Int -> List Part -> Bool -> Maybe ( String, String ) -> Bool -> List (Html msg)
sideCells ctx kind number parts missingNewline focus duplicate =
    if duplicate then
        -- the same text as the other side: a screen reader hears it once, and the cells
        -- stay in the table so that every row has the columns of the heading
        [ numberCell [] kind number
        , markCell [] ctx kind focus
        , Html.td [ Internal.cls [ "klar-diff__code", kindClass kind ] ]
            [ Html.span [ Internal.cls [ "klar-diff__text" ], ariaHidden ] (viewParts kind parts)
            , if missingNewline then
                Html.span [ Internal.cls [ "klar-diff__noeol" ], ariaHidden ] [ Html.text ctx.t.missingNewline ]

              else
                Html.text ""
            ]
        ]

    else
        [ numberCell [] kind number
        , markCell [] ctx kind focus
        , codeCell [] ctx kind parts missingNewline
        ]
