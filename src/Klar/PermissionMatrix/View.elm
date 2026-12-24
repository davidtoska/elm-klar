module Klar.PermissionMatrix.View exposing (..)

{-| The pieces of the grid that are drawn from plain values (so that `Html.Lazy` can skip them):
the header of a role, the group and permission rows, the cells and the refusals. Internal to `Klar.PermissionMatrix`.
-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Lazy as Lazy
import Json.Decode as Decode exposing (Decoder)
import Klar.Checkbox as Checkbox
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.PermissionMatrix.Codes exposing (..)
import Klar.PermissionMatrix.Grid as Grid exposing (ColumnKey(..), RowKey(..))
import Klar.PermissionMatrix.Helpers exposing (..)
import Klar.PermissionMatrix.Keys exposing (..)
import Klar.PermissionMatrix.Text as Text exposing (Texts)
import Klar.PermissionMatrix.Types exposing (..)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme exposing (Density, Size(..))
import Set exposing (Set)


{-| The refused changes under the grid, from plain values so that `Html.Lazy` skips them when
none changed (an arrow key does not draw them again): each refusal as its id, its names and its
reason. The first `refusalLines` are written out; the others are counted in one line and kept,
hidden, because their cells are described by them (a description may name a hidden element).
-}
drawRefusals : Texts -> String -> Html msg
drawRefusals t code =
    let
        go parts acc =
            case parts of
                refusalId :: names :: reason :: rest ->
                    go rest (( refusalId, names, reason ) :: acc)

                _ ->
                    List.reverse acc

        all =
            go (String.split separator code) []

        hiddenCount =
            List.length all - refusalLines

        line visible ( refusalId, names, reason ) =
            -- the id is on the reason alone: it describes a cell that already says its names
            Html.li [ Internal.attrIf (not visible) (Attr.hidden True) ]
                [ Icon.sized Icon.ExtraSmall Icon.warning
                , Html.span []
                    [ Html.text (t.refusedNote names)
                    , Html.span [ Attr.id refusalId ] [ Html.text reason ]
                    ]
                ]
    in
    Html.ul [ Internal.cls [ "klar-permissions__refused-list" ], Attr.attribute "role" "list" ]
        (List.indexedMap (\index refusal -> line (index < refusalLines) refusal) all
            ++ (if hiddenCount > 0 then
                    [ Html.li [ Internal.cls [ "klar-permissions__refused-more" ] ] [ Html.text (t.refusedMore hiddenCount) ] ]

                else
                    []
               )
        )


{-| The id of the reason a role is locked, from the id of the matrix and the token of the role's
column ("r" and the key percent-encoded; of the first role, when several share the reason): the id of the matrix, "/reason/" and the key
percent-encoded.
-}
reasonIdOf : String -> String -> String
reasonIdOf id roleToken =
    id ++ "/reason/" ++ String.dropLeft 1 roleToken


{-| The id of the reason a cell's change was refused, from the id of the matrix, the token of
the permission's row and the token of the role's column: the DOM id of the cell followed by
"/refused", so a drawn cell finds it from its own id.
-}
refusalIdOf : String -> String -> String -> String
refusalIdOf id rowToken roleToken =
    id ++ "/" ++ rowToken ++ "/" ++ roleToken ++ refusalIdSuffix


refusalIdSuffix : String
refusalIdSuffix =
    "/refused"


{-| A row that is not drawn: as high as a row, with one cell that spans it (a row with no
cell may have no height).
-}
emptyRow : Int -> Html msg
emptyRow columns =
    Html.tr [ Internal.cls [ "klar-permissions__row", "klar-permissions__spacer" ], Attr.attribute "aria-hidden" "true" ]
        [ Html.td [ Attr.colspan columns ] [] ]


viewColumns : Int -> Html msg
viewColumns count =
    Html.colgroup []
        (Html.col [ Internal.cls [ "klar-permissions__col-label" ] ] []
            :: List.repeat count (Html.col [ Internal.cls [ "klar-permissions__col-role" ] ] [])
        )


{-| The header of a role column outside the window of columns: an empty sticky header cell
in its place, hidden from screen readers (the drawn cells carry `aria-colindex`). The same
element each time, so the diff skips it.
-}
blankHeader : Html msg
blankHeader =
    Html.th [ Internal.cls [ "klar-permissions__th", "klar-permissions__th--role" ], Attr.attribute "aria-hidden" "true" ] []


{-| A cell outside the window of columns, in a permission row.
-}
blankCell : Html msg
blankCell =
    Html.td [ Internal.cls [ "klar-permissions__cell" ], Attr.attribute "aria-hidden" "true" ] []


{-| A cell outside the window of columns, in a group row.
-}
blankSummary : Html msg
blankSummary =
    Html.td [ Internal.cls [ "klar-permissions__cell", "klar-permissions__cell--summary" ], Attr.attribute "aria-hidden" "true" ] []


{-| The header of a role, from plain values, so that `Html.Lazy` skips it when nothing in it
changed (a key that moves the focus in the body draws no header again): the texts, the start
of the DOM ids of the header row, the token of the role's column, its name, the id of the
reason it is locked ("" when it is not), its column, its flags as bits and how many
permissions its checkbox grants (-1 for all, see `headerShown`).
-}
drawRoleHeader : Texts -> String -> String -> String -> String -> Int -> Int -> Int -> Html Bool
drawRoleHeader t prefix token label reasonId column flags shown =
    let
        hasCheckbox =
            hasFlag headHasCheckbox flags

        isLocked =
            reasonId /= ""

        domId =
            prefix ++ "/" ++ token

        tabIndex =
            if hasFlag headStop flags then
                0

            else
                -1

        checkbox =
            if hasCheckbox then
                Just
                    (Checkbox.view
                        [ Checkbox.ariaLabel
                            (if shown >= 0 then
                                t.grantShownRole shown label

                             else
                                t.grantAllRole label
                            )
                        , Checkbox.size Small
                        , Checkbox.checked (hasFlag headAllGranted flags)
                        , Checkbox.indeterminate (hasFlag headSomeGranted flags)
                        , Checkbox.id domId
                        , Checkbox.tabIndex tabIndex
                        , Checkbox.onCheck identity
                        ]
                    )

            else
                Nothing
    in
    Html.th
        ([ Internal.cls
            [ "klar-permissions__th"
            , "klar-permissions__th--role"
            , if isLocked then
                "klar-permissions__th--locked"

              else
                ""
            ]
         , Attr.attribute "role" "columnheader"
         , Attr.scope "col"

         -- the name of the column is the role: the checkbox in it has a name of its own
         , Attr.attribute "aria-label" label
         , Internal.attrIf isLocked (Attr.attribute "aria-describedby" reasonId)
         ]
            ++ (if hasCheckbox then
                    placeOf 0 column

                else
                    placeOf 0 column ++ [ Internal.idAttr domId, Attr.tabindex tabIndex ]
               )
        )
        [ Internal.viewMaybe identity checkbox
        , Html.span [ Internal.cls [ "klar-permissions__name" ], Attr.title label ] (viewRoleName label)
        , Internal.viewIf isLocked (Html.span [ Internal.cls [ "klar-permissions__lock" ] ] [ Icon.sized Icon.ExtraSmall Icon.lock ])
        ]


{-| A role's name as the parts of its long words (14 letters or more: "Administrator" fits
the narrowest column), each pair with a place for a hyphen between them (`hyphenPlace`).
-}
viewRoleName : String -> List (Html msg)
viewRoleName name =
    List.intersperse hyphenPlace (List.map Html.text (nameParts name))


{-| A soft hyphen, seen only where the browser breaks the line. The stylesheet writes it, so
it is no part of the text that is copied, searched or read; its `hyphens: auto` would need a
dictionary the browser may not have.
-}
hyphenPlace : Html msg
hyphenPlace =
    Html.span [ Internal.cls [ "klar-permissions__hyphen" ] ] []


{-| The name cut where a hyphen may stand: in a long word before each consonant that starts a
syllable, by a rule that does well in English and Norwegian: a vowel follows it, it does not
belong with the consonant before it ("tr", "st"), and there are three letters or more on each
side ("Repre-sen-tative", "Regnskaps-medar-bei-der").
-}
nameParts : String -> List String
nameParts name =
    let
        isVowel letter =
            String.contains (String.fromChar (Char.toLower letter)) "aeiouyæøåäöüéèê"

        startsSyllable before letter next =
            Char.isAlpha letter
                && not (isVowel letter)
                && isVowel next
                && (isVowel before || Char.isAlpha before && not (List.member (String.toLower (String.fromList [ before, letter ])) togetherPairs))

        -- the parts of a word: `part` is the one being read, reversed
        cut rest part parts =
            case ( part, rest ) of
                ( before :: _, letter :: next :: last :: more ) ->
                    if List.length part >= 3 && startsSyllable before letter next then
                        cut (next :: last :: more) [ letter ] (finish part :: parts)

                    else
                        cut (next :: last :: more) (letter :: part) parts

                ( [], letter :: more ) ->
                    cut more [ letter ] parts

                _ ->
                    List.reverse (finish (List.reverse rest ++ part) :: parts)

        finish part =
            String.fromList (List.reverse part)

        -- the words again, with the first part of each after the last of the word before it
        join word acc =
            let
                parts =
                    if String.length word >= 14 then
                        cut (String.toList word) [] []

                    else
                        [ word ]
            in
            case ( acc, parts ) of
                ( last :: before, first :: after ) ->
                    List.reverse after ++ ((last ++ " " ++ first) :: before)

                _ ->
                    List.reverse parts
    in
    List.reverse (List.foldl join [] (String.split " " name))


togetherPairs : List String
togetherPairs =
    [ "bl", "br", "ch", "dr", "fl", "fr", "gl", "gr", "kj", "kl", "kr", "ph", "pl", "pr", "sh", "sj", "sk", "sp", "st", "th", "tr" ]


{-| A group row, from plain values, so that `Html.Lazy` skips it when nothing in it changed:
the texts, the roles as `rolesCode` writes them, the start of the DOM ids of the row, the name
of the group, the row number, the number of members times two plus one when the group is open,
the column of the tab stop in this row (-1 when it is in another row) and how many members each
role is granted, joined with commas.
-}
drawGroupRow : Texts -> String -> String -> String -> Int -> Int -> Int -> String -> Html msg
drawGroupRow t codedRoles prefix name rowNumber packed stopColumn grantedCode =
    let
        total =
            packed // 2

        open =
            modBy 2 packed == 1

        expanded =
            if open then
                "true"

            else
                "false"

        summary r yes =
            Html.td
                (Internal.cls [ "klar-permissions__cell", "klar-permissions__cell--summary" ]
                    :: Attr.attribute "role" "gridcell"
                    :: Attr.attribute "aria-label" (t.groupSummary name (roleLabel r) yes total)
                    :: Attr.attribute "aria-expanded" expanded
                    :: stopAttrsAt prefix r.idSuffix rowNumber r.column stopColumn
                )
                [ Html.span [ Internal.cls [ "klar-permissions__content", "klar-tabular" ] ]
                    [ Html.text (String.fromInt yes ++ "/" ++ String.fromInt total) ]
                ]

        counts =
            grantedCode
                |> String.split ","
                |> List.map (\text -> String.toInt text |> Maybe.withDefault 0)

        coded =
            decodeRoles codedRoles
    in
    Html.tr
        [ Attr.attribute "role" "row"
        , Attr.attribute "aria-rowindex" (String.fromInt (rowNumber + 1))
        , Internal.cls [ "klar-permissions__row", "klar-permissions__row--group" ]
        ]
        (Lazy.lazy6 drawGroupLabel t prefix name rowNumber packed (labelStop stopColumn)
            :: placeColumns coded.count blankSummary summary coded.roles counts
        )


{-| The label cell of a group row (its name, its chevron and how many members it has), with
`Html.Lazy` of its own, as `drawPermissionHeader`. `stopColumn` is `labelStop` of the row's stop.
-}
drawGroupLabel : Texts -> String -> String -> Int -> Int -> Int -> Html msg
drawGroupLabel t prefix name rowNumber packed stopColumn =
    let
        total =
            packed // 2

        open =
            modBy 2 packed == 1

        expanded =
            if open then
                "true"

            else
                "false"
    in
    Html.th
        (Internal.cls [ "klar-permissions__th", "klar-permissions__th--group" ]
            :: Attr.attribute "role" "rowheader"
            :: Attr.scope "row"
            :: Attr.attribute "aria-expanded" expanded
            :: Attr.attribute "aria-label" (t.groupName name total)
            :: stopAttrsAt prefix labelIdSuffix rowNumber 0 stopColumn
        )
        [ Html.span [ Internal.cls [ "klar-permissions__chevron" ], Attr.attribute "aria-hidden" "true" ]
            [ Icon.sized Icon.Small
                (if open then
                    Icon.chevronDown

                 else
                    Icon.chevronRight
                )
            ]
        , Html.span [ Internal.cls [ "klar-permissions__content", "klar-permissions__group-name" ] ] [ Html.text name ]
        , Html.span [ Internal.cls [ "klar-permissions__content", "klar-permissions__count", "klar-tabular" ] ] [ Html.text (String.fromInt total) ]
        ]


{-| A permission row, from plain values, so that `Html.Lazy` skips it when nothing in it
changed (a key that moves the focus draws the one or two rows it touches, not every row): the
texts, the roles as `rolesCode` writes them, the start of the DOM ids of the row, the name of
the permission, the row number, the facts of the row as bits, the column of the tab stop in
this row (-1 when it is in another row) and the cells as the pass of `prepare` writes them: for
each drawn role a character for its flags (all but the tab stop), then where it inherits from.
Each cell is drawn with `Html.Lazy` again, so a row that is drawn again draws only the cells
that changed; a role column outside the window of columns is an empty cell (`blankCell`).
-}
drawPermissionRow : Texts -> String -> String -> String -> Int -> Int -> Int -> String -> Html Bool
drawPermissionRow t codedRoles prefix label rowNumber rowFlags stopColumn codedCells =
    let
        drawOne r segment =
            let
                column =
                    r.column

                ( flags, source ) =
                    case String.uncons segment of
                        Just ( first, rest ) ->
                            ( Char.toCode first - codeBase, rest )

                        Nothing ->
                            ( 0, "" )
            in
            Lazy.lazy8 drawCell
                t
                (prefix ++ r.idSuffix)
                rowNumber
                column
                (r.labelPrefix ++ label)
                (flags + bitOf (column == stopColumn) * flagStop)
                source
                r.reasonId

        coded =
            decodeRoles codedRoles
    in
    Html.tr [ Attr.attribute "role" "row", Attr.attribute "aria-rowindex" (String.fromInt (rowNumber + 1)), Internal.cls [ "klar-permissions__row" ] ]
        (Lazy.lazy6 drawPermissionHeader t prefix label rowNumber rowFlags (labelStop stopColumn)
            :: placeColumns coded.count blankCell drawOne coded.roles (String.split separator codedCells)
        )


{-| The column of the tab stop as the label cell of a row sees it: 0 when the stop is the
label, -1 when it is elsewhere (in this row or another), so that the lazy label cell is
not drawn again when the stop moves among the cells of its row.
-}
labelStop : Int -> Int
labelStop stopColumn =
    if stopColumn == 0 then
        0

    else
        -1


{-| The label cell of a permission row (its name and the checkbox that grants it to every
role), with `Html.Lazy` of its own: when the row is drawn again because other cells changed
or the window of columns moved, the label (and its checkbox) is skipped. `stopColumn` is
`labelStop` of the row's stop.
-}
drawPermissionHeader : Texts -> String -> String -> Int -> Int -> Int -> Html Bool
drawPermissionHeader t prefix label rowNumber rowFlags stopColumn =
    let
        hasCheckbox =
            hasFlag rowHasCheckbox rowFlags

        checkbox =
            if hasCheckbox then
                Just
                    (Checkbox.view
                        [ Checkbox.ariaLabel (t.grantRowToAll label)
                        , Checkbox.size Small
                        , Checkbox.checked (hasFlag rowAllGranted rowFlags)
                        , Checkbox.indeterminate (hasFlag rowSomeGranted rowFlags)
                        , Checkbox.id (prefix ++ labelIdSuffix)
                        , Checkbox.tabIndex
                            (if stopColumn == 0 then
                                0

                             else
                                -1
                            )
                        , Checkbox.onCheck identity
                        ]
                    )

            else
                Nothing
    in
    Html.th
        (Internal.cls
            [ "klar-permissions__th"
            , "klar-permissions__th--permission"
            , if hasFlag rowIndented rowFlags then
                "klar-permissions__th--indented"

              else
                ""
            ]
            :: Attr.attribute "role" "rowheader"
            :: Attr.scope "row"
            :: Internal.attrIf hasCheckbox (Attr.attribute "aria-label" label)
            :: (if hasCheckbox then
                    placeOf rowNumber 0

                else
                    stopAttrsAt prefix labelIdSuffix rowNumber 0 stopColumn
               )
        )
        [ Internal.viewMaybe identity checkbox
        , Html.span [ Internal.cls [ "klar-permissions__name" ], Attr.title label ] [ Html.text label ]
        ]


{-| "/" and the token of the column of the labels: the end of the DOM id of a row's label.
-}
labelIdSuffix : String
labelIdSuffix =
    "/" ++ Grid.columnToken LabelKey


placeOf : Int -> Int -> List (Html.Attribute msg)
placeOf row column =
    [ Attr.attribute "data-r" (String.fromInt row)
    , Attr.attribute "data-c" (String.fromInt column)
    , Attr.attribute "aria-colindex" (String.fromInt (column + 1))
    ]


{-| The attributes of a stop of a lazy row, from the start of the row's DOM ids, "/" and the
token of its column, and the column of the tab stop in the row.
-}
stopAttrsAt : String -> String -> Int -> Int -> Int -> List (Html.Attribute msg)
stopAttrsAt prefix idSuffix row column stopColumn =
    placeOf row column
        ++ [ Attr.id (prefix ++ idSuffix)
           , Attr.tabindex
                (if column == stopColumn then
                    0

                 else
                    -1
                )
           ]


{-| One cell, from its plain values: the texts, its DOM id, its place, "Role, Permission",
the facts as bits, where it inherits from ("" for nowhere) and the id of the reason of a
locked role ("" when the role is not locked).
-}
drawCell : Texts -> String -> Int -> Int -> String -> Int -> String -> String -> Html msg
drawCell t domId rowNumber column names flags segment lockReasonId =
    let
        is flag =
            hasFlag flag flags

        -- where it inherits from, then the reason a change was refused when it was
        ( sourceText, refusal ) =
            if is flagRefused then
                case String.split refusalMark segment of
                    source :: reason :: _ ->
                        ( source, Just reason )

                    _ ->
                        ( segment, Just t.refusedDefault )

            else
                ( segment, Nothing )

        describedBy =
            [ lockReasonId
            , if refusal == Nothing then
                ""

              else
                domId ++ refusalIdSuffix
            ]
                |> List.filter (\part -> part /= "")
                |> String.join " "

        overriding =
            is flagOverriding

        facts =
            { granted = is flagGranted
            , inheriting = is flagInheriting
            , overriding = overriding
            , source = Internal.nonEmpty sourceText
            , inheritedAccess =
                if overriding then
                    Just (is flagInheritedGranted)

                else
                    Nothing
            }

        isLocked =
            is flagLocked

        changed =
            is flagChanged

        editableCell =
            is flagEditable

        -- the role has an access of its own over an inherited one, and may go back to inheriting
        canInheritAgain =
            editableCell && not isLocked && facts.overriding

        name =
            cellName t names facts isLocked changed
                ++ (if refusal == Nothing then
                        ""

                    else
                        ", " ++ t.refusedWord
                   )

        word =
            if facts.inheriting then
                Just (Maybe.withDefault t.inheritedWord facts.source)

            else if editableCell then
                Nothing

            else
                Just (t.accessTitle facts.granted)

        glyph =
            if facts.granted then
                Icon.sized Icon.ExtraSmall Icon.check

            else if editableCell then
                Html.text ""

            else
                Icon.sized Icon.ExtraSmall Icon.minus

        -- a cell that can change names its keys: Space and Enter, and Delete where it can inherit again
        keys =
            if editableCell && not isLocked then
                Just
                    (if canInheritAgain then
                        "Space Enter Delete Backspace"

                     else
                        "Space Enter"
                    )

            else
                Nothing
    in
    Html.td
        [ Internal.cls
            [ "klar-permissions__cell"
            , "klar-permissions__cell--" ++ accessSuffix facts.granted
            , if facts.inheriting then
                "klar-permissions__cell--inherited"

              else
                ""
            , if facts.overriding then
                "klar-permissions__cell--override"

              else
                ""
            , if isLocked then
                "klar-permissions__cell--locked"

              else
                ""
            , if changed then
                "klar-permissions__cell--changed"

              else
                ""
            , if editableCell && not isLocked then
                "klar-permissions__cell--editable"

              else
                ""
            , if refusal == Nothing then
                ""

              else
                "klar-permissions__cell--refused"
            ]
        , Attr.attribute "role" "gridcell"
        , Attr.attribute "aria-label" name

        -- the cell can be focused and read, but not changed: that is "read-only", not "disabled"
        , Internal.attrIf isLocked (Attr.attribute "aria-readonly" "true")
        , Internal.attrMaybe (Attr.attribute "aria-keyshortcuts") keys
        , Internal.attrMaybe (Attr.attribute "aria-describedby") (Internal.nonEmpty describedBy)

        -- the reason under the pointer; the keyboard has it as the description, and under the grid
        , Internal.attrMaybe Attr.title refusal
        , Attr.attribute "data-r" (String.fromInt rowNumber)
        , Attr.attribute "data-c" (String.fromInt column)
        , Attr.attribute "aria-colindex" (String.fromInt (column + 1))
        , Attr.id domId
        , Attr.tabindex
            (if is flagStop then
                0

             else
                -1
            )
        ]
        [ Html.span [ Internal.cls [ "klar-permissions__content" ], Attr.attribute "aria-hidden" "true" ]
            [ Html.span [ Internal.cls [ "klar-permissions__mark" ] ] [ glyph ]
            , case word of
                Just text ->
                    Html.span [ Internal.cls [ "klar-permissions__word" ], Attr.title text ] [ Html.text text ]

                Nothing ->
                    Html.text ""
            ]
        , Internal.viewIf changed (Html.span [ Internal.cls [ "klar-permissions__dot", "klar-permissions__dot--cell" ], Attr.attribute "aria-hidden" "true" ] [])
        , Internal.viewIf (refusal /= Nothing) (Html.span [ Internal.cls [ "klar-permissions__refused-mark" ], Attr.attribute "aria-hidden" "true" ] [ Icon.sized Icon.ExtraSmall Icon.warning ])

        -- for the pointer; the keyboard has Delete and Backspace, named in aria-keyshortcuts
        , Internal.viewIf canInheritAgain
            (Html.span
                [ Internal.cls [ "klar-permissions__reset" ]
                , Attr.attribute "data-r" (String.fromInt rowNumber)
                , Attr.attribute "data-c" (String.fromInt column)
                , Attr.attribute "data-reset" "1"
                , Attr.title t.inheritAgain
                , Attr.attribute "aria-hidden" "true"
                ]
                [ Icon.sized Icon.ExtraSmall Icon.undo ]
            )
        ]


accessSuffix : Bool -> String
accessSuffix isGranted =
    if isGranted then
        "granted"

    else
        "denied"


{-| "Supervisor, Cancel orders, granted", with what else is true of the cell.
-}
cellName :
    Texts
    -> String
    -> { c | granted : Bool, inheriting : Bool, overriding : Bool, source : Maybe String, inheritedAccess : Maybe Bool }
    -> Bool
    -> Bool
    -> String
cellName t names facts isLocked changed =
    [ Just names
    , Just (t.access facts.granted)
    , if facts.inheriting then
        Just (Maybe.withDefault t.inheritedPlain (Maybe.map t.inheritedFrom facts.source))

      else
        Nothing
    , case ( facts.overriding, facts.inheritedAccess ) of
        ( True, Just fallback ) ->
            Just (t.overrides (t.access fallback) facts.source)

        _ ->
            Nothing
    , if isLocked then
        Just t.lockedWord

      else
        Nothing
    , if changed then
        Just t.changedWord

      else
        Nothing
    ]
        |> List.filterMap identity
        |> String.join ", "
