module Klar.DataGrid.ViewCell exposing (pinClasses, pinEndClass, pinOffset, viewCell, viewProxy)

{-| A cell and its clipboard box.
-}

import Array exposing (Array)
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.DataGrid.Clipboard exposing (boxText, cellTsv, clearing, clipping, copyLimit, proxyInput)
import Klar.DataGrid.DomIds exposing (cellDomId, inputDomId, proxyDomId, saveDomId)
import Klar.DataGrid.Fill exposing (dataPart, fillHandle, fillOver, fillReleaseAt)
import Klar.DataGrid.Keys exposing (arrived, arrivedInText, blurDecoder, cellKeys, dragOver, editKeys, keyName, pressing, shiftClick, strayKeys, struckText, waiting)
import Klar.DataGrid.Selection exposing (rangeSize)
import Klar.DataGrid.Texts exposing (cellCount)
import Klar.DataGrid.Types exposing (Action(..), ColumnData, Env, Kind(..), RowSave(..), Write(..))
import Klar.DataGrid.Values exposing (cellEditable, isNumeric, isSearched, serverProblem, shownOf, typedFor, verdictAt)
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Locale as Locale


{-| Whether a row from `j` to `last` passes the test (stops at the first that does).
-}
anyRowFrom : Int -> Int -> (Int -> Bool) -> Bool
anyRowFrom j last ok =
    j <= last && (ok j || anyRowFrom (j + 1) last ok)


{-| A cell of a row: a cell of data, or the cell of the row's Remove button (`onRemove`,
with its message and name).
-}
viewCell : Env msg -> Int -> String -> row -> (ColumnData row -> row) -> Maybe RowSave -> Maybe { msg : msg, label : String } -> Int -> ColumnData row -> Html msg
viewCell env ri key row seenBy shownRowSave remove ci column =
    case ( column.removes, remove ) of
        ( True, Just removing ) ->
            viewRemoveCell env ri key removing ci column

        _ ->
            viewDataCell env ri key row seenBy shownRowSave ci column


{-| The cell of a row's Remove button (`onRemove`): a read-only gridcell in the arrow path
whose button holds the focus when the cell has it, in place of the clipboard box (the
button has the box's DOM id then, so every move, `focus` and the Tab stop land on it).
Enter on it sends the message (its default, a click, is prevented, so it is sent once;
a held Enter's repeats send nothing, so holding it does not remove row after row);
Space is left to the button, whose click sends it. A click with a modifier key (Shift
extends the range; Mod+Enter is the page's) removes nothing.

With a range of cells the focused Remove cell draws the clipboard box, as any cell, and
its button is out of the focus: Enter moves inside the range, and copy, cut and paste
work on the range (the column itself is never copied, written or counted). Every other
key is the cell's (`cellKeys`): without a range a key that would edit says "Enter
removes the row"; with one a printable key does nothing.

-}
viewRemoveCell : Env msg -> Int -> String -> { msg : msg, label : String } -> Int -> ColumnData row -> Html msg
viewRemoveCell env ri key removing ci c =
    let
        s =
            env.state

        here =
            env.stop == Just ( key, c.id )

        selected =
            case env.range of
                Just r ->
                    ri >= r.top && ri <= r.bottom && ci >= r.start && ci <= r.end

                Nothing ->
                    False

        edge name on =
            if selected && on then
                "klar-data-grid__cell--selected-" ++ name

            else
                ""

        ranged =
            here && env.range /= Nothing

        removeKeys =
            Decode.map2 Tuple.pair
                Internal.keyEvent
                (Decode.oneOf [ Decode.field "repeat" Decode.bool, Decode.succeed False ])
                |> Decode.andThen
                    (\( event, repeat ) ->
                        if waiting env ci key then
                            Decode.fail "the key waits for the cell the focus goes to"

                        else if env.range /= Nothing then
                            if String.length event.key == 1 && not (event.ctrl || event.meta || event.alt) then
                                -- typing on a range: not "Enter removes the row", which moves inside it
                                Decode.succeed { message = env.toMsg NoOp, stopPropagation = False, preventDefault = True }

                            else
                                Decode.fail "with a range Enter moves inside it"

                        else
                            case ( keyName event, repeat ) of
                                ( Just "Enter", False ) ->
                                    Decode.succeed { message = removing.msg, stopPropagation = False, preventDefault = True }

                                ( Just "Enter", True ) ->
                                    -- a held Enter removes one row, not row after row
                                    Decode.succeed { message = env.toMsg NoOp, stopPropagation = False, preventDefault = True }

                                ( Just " ", _ ) ->
                                    Decode.succeed { message = env.toMsg NoOp, stopPropagation = False, preventDefault = False }

                                _ ->
                                    Decode.fail "a key of the cell"
                    )

        rangeHintId =
            proxyDomId s.id ++ "_-_range"
    in
    Html.div
        [ Internal.cls
            ([ "klar-data-grid__cell"
             , "klar-data-grid__cell--remove"
             , pinEndClass True
             , if selected then
                "klar-data-grid__cell--selected"

               else
                ""
             , edge "top" (Maybe.map .top env.range == Just ri)
             , edge "bottom" (Maybe.map .bottom env.range == Just ri)
             , edge "start" (Maybe.map .start env.range == Just ci)
             , edge "end" (Maybe.map .end env.range == Just ci)
             ]
                ++ pinClasses env.pins ci
            )
        , pinOffset env.pinOffsets ci
        , Attr.id (cellDomId s.id key c.id)
        , Attr.attribute "role" "gridcell"
        , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))
        , Attr.attribute "aria-selected"
            (if selected then
                "true"

             else
                "false"
            )
        , Attr.attribute "aria-readonly" "true"
        , Attr.tabindex -1
        , Event.custom "focus" (Decode.succeed (arrived env ri ci key False { shown = "", own = "" }))
        , Event.preventDefaultOn "mousedown" (shiftClick env ri ci key Nothing)
        , Event.on "pointerdown" (pressing env ri ci key here)
        , if s.fill /= Nothing then
            Event.on "pointerenter" (fillOver env ri ci)

          else
            Internal.attrIf (s.drag /= Nothing) (Event.on "pointerenter" (dragOver env ri ci))
        , Internal.attrIf (s.fill /= Nothing)
            (Event.stopPropagationOn "pointerup" (Decode.map (\message -> ( message, True )) (fillReleaseAt env { row = key, column = c.id })))
        , Event.custom "keydown" (Decode.oneOf [ removeKeys, cellKeys env ri ci key False { shown = "", own = "" } ])
        ]
        [ Html.button
            [ Internal.cls [ "klar-data-grid__remove" ]
            , Attr.type_ "button"
            , if here && not ranged then
                Attr.id (proxyDomId s.id)

              else
                Internal.noAttr
            , Attr.tabindex
                (if here && not ranged then
                    0

                 else
                    -1
                )
            , Attr.attribute "aria-label" removing.label
            , Event.custom "focus" (Decode.succeed (arrived env ri ci key False { shown = "", own = "" }))
            , Event.on "click"
                (Decode.map4 (\a b c_ d -> a || b || c_ || d) (modifierHeld "shiftKey") (modifierHeld "ctrlKey") (modifierHeld "metaKey") (modifierHeld "altKey")
                    |> Decode.andThen
                        (\modified ->
                            if modified then
                                Decode.fail "Shift+click extends the range; Mod+Enter is the page's"

                            else
                                Decode.succeed removing.msg
                        )
                )
            ]
            [ Icon.view Icon.trash ]
        , if ranged || s.left == Just { row = key, column = c.id } then
            viewProxy env ri ci key c { shown = "", own = "", described = [ rangeHintId ], invalid = False }

          else
            Html.text ""
        , if ranged then
            Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id rangeHintId, Attr.attribute "aria-hidden" "true" ]
                [ Html.text (Locale.pick env.locale { en = "Escape ends the range.", nb = "Escape avslutter utvalget." }) ]

          else
            Html.text ""
        ]


modifierHeld : String -> Decode.Decoder Bool
modifierHeld field =
    Decode.oneOf [ Decode.field field Decode.bool, Decode.succeed False ]


viewDataCell : Env msg -> Int -> String -> row -> (ColumnData row -> row) -> Maybe RowSave -> Int -> ColumnData row -> Html msg
viewDataCell env ri key row seenBy shownRowSave ci column =
    let
        -- a cell of a row that `readOnlyWhen` locks is drawn as a cell of a read-only column
        c =
            { column | editable = cellEditable column row }

        s =
            env.state

        here =
            env.stop == Just ( key, c.id )

        -- the focus is on its way from this cell to another: its clipboard box keeps it
        leaving =
            s.left == Just { row = key, column = c.id }

        -- a `computed` column shows the row as it is being edited, and `moneyIn` reads its
        -- currency there
        seen =
            seenBy column

        own =
            shownOf env.locale c seen

        -- none in a cell `readOnlyWhen` locks: it shows the row's own value
        typed =
            typedFor column key row s.typed

        unreadableEntry =
            if typed == Nothing then
                Dict.get key s.unreadable |> Maybe.andThen (Dict.get c.id)

            else
                Nothing

        shown =
            case typed of
                Just v ->
                    v

                Nothing ->
                    unreadableEntry |> Maybe.map .text |> Maybe.withDefault own

        changed =
            c.editable && typed /= Nothing && typed /= Just own

        isEditing =
            c.editable
                && (case s.editing of
                        Just e ->
                            e.row == key && e.column == c.id

                        Nothing ->
                            False
                   )

        domId =
            cellDomId s.id key c.id

        selected =
            case env.range of
                Just r ->
                    ri >= r.top && ri <= r.bottom && ci >= r.start && ci <= r.end

                Nothing ->
                    False

        edge name on =
            if selected && on then
                "klar-data-grid__cell--selected-" ++ name

            else
                ""

        -- the column's rules first, else a problem the server found (`rejected`): both
        -- are drawn, described and counted the same way
        problem =
            case typed of
                Just value ->
                    if changed then
                        case verdictAt env key c seen value of
                            Err text_ ->
                                -- a text being searched for is not called wrong before
                                -- its answer comes
                                if isEditing && env.searchWaiting then
                                    Nothing

                                else
                                    Just text_

                            Ok _ ->
                                serverProblem env s key row seen c

                    else
                        serverProblem env s key row seen c

                Nothing ->
                    case unreadableEntry of
                        Just entry ->
                            Just entry.problem

                        Nothing ->
                            serverProblem env s key row seen c

        problemId =
            domId ++ "_-_problem"

        changedId =
            domId ++ "_-_changed"

        rangeHintId =
            proxyDomId s.id ++ "_-_range"

        choices =
            case c.kind of
                ChoiceKind k ->
                    Just k.labels

                _ ->
                    Nothing

        problemView =
            case problem of
                Just text_ ->
                    -- hidden from the cell's content: it is read once, as the description
                    Html.span [ Internal.cls [ "klar-data-grid__problem" ], Attr.id problemId, Attr.attribute "aria-hidden" "true" ] [ Html.text text_ ]

                Nothing ->
                    Html.text ""

        -- the row's save, marked on its first cell: an icon, a hidden word and, when it
        -- was not saved, the line under the grid that says why as its description
        rowSave =
            if ci == 0 then
                shownRowSave

            else
                Nothing

        saveMarkId =
            domId ++ "_-_save"

        saveWhy =
            case rowSave of
                Just (NotSaved _) ->
                    [ saveDomId s.id key ]

                _ ->
                    []

        saveMark =
            case rowSave of
                Just save ->
                    let
                        ( modifier, icon, word ) =
                            case save of
                                Saving ->
                                    ( "saving", Icon.clock, { en = "saving", nb = "lagrer" } )

                                Saved ->
                                    ( "saved", Icon.checkCircle, { en = "saved", nb = "lagret" } )

                                NotSaved _ ->
                                    ( "not-saved", Icon.errorCircle, { en = "not saved", nb = "ikke lagret" } )
                    in
                    { icon = [ Html.span [ Internal.cls [ "klar-data-grid__save-mark", "klar-data-grid__save-mark--" ++ modifier ] ] [ Icon.view icon ] ]
                    , word = Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id saveMarkId, Internal.attrIf here (Attr.attribute "aria-hidden" "true") ] [ Html.text (" (" ++ Locale.pick env.locale word ++ ")") ]
                    , ids = saveMarkId :: saveWhy
                    }

                Nothing ->
                    { icon = [], word = Html.text "", ids = [] }

        -- the cells a fill drag would fill: a dashed line on the outer edges of their box
        fillTarget =
            case env.fill of
                Just { box } ->
                    if ri >= box.top && ri <= box.bottom && ci >= box.start && ci <= box.end then
                        Html.span
                            [ Internal.cls
                                [ "klar-data-grid__fill-target"
                                , edgeIf "top" (ri == box.top)
                                , edgeIf "bottom" (ri == box.bottom)
                                , edgeIf "start" (ci == box.start)
                                , edgeIf "end" (ci == box.end)
                                ]
                            , Attr.attribute "aria-hidden" "true"
                            ]
                            []

                    else
                        Html.text ""

                Nothing ->
                    Html.text ""

        edgeIf name on =
            if on then
                "klar-data-grid__fill-target--" ++ name

            else
                ""

        -- the fill handle, on the last cell of the source box (the range's, else the
        -- focused cell's), while no cell is being edited and the box has an editable cell
        hasHandle =
            s.editing
                == Nothing
                && (case env.range of
                        Just range ->
                            -- on the last column of data in the range: a range that ends in
                            -- the column of Remove buttons (Shift+End) has its handle beside
                            -- it; a column that is read-only as a whole is passed over before
                            -- its rows are looked at
                            case dataPart env range of
                                Just r ->
                                    ri == r.bottom && ci == r.end && List.any (\i -> Array.get i env.columnsEditable == Just True && anyRowFrom r.top r.bottom (\j -> env.editable j i)) (List.range r.start r.end)

                                Nothing ->
                                    False

                        Nothing ->
                            here && c.editable
                   )

        describedBy =
            List.filterMap identity [ Maybe.map (\_ -> problemId) problem ] ++ saveWhy

        invalidAttributes =
            Internal.attrIf (problem /= Nothing) (Attr.attribute "aria-invalid" "true")
                :: (if List.isEmpty describedBy then
                        []

                    else
                        [ Attr.attribute "aria-describedby" (String.join " " describedBy) ]
                   )
    in
    Html.div
        ([ Internal.cls
            ([ "klar-data-grid__cell"
             , if changed then
                "klar-data-grid__cell--changed"

               else
                ""
             , if isEditing then
                "klar-data-grid__cell--editing"

               else
                ""
             , if problem /= Nothing then
                "klar-data-grid__cell--invalid"

               else
                ""
             , if c.wrap then
                "klar-data-grid__cell--wrap"

               else
                ""
             , if isNumeric c then
                "klar-data-grid__cell--numeric"

               else
                ""
             , if c.editable then
                ""

               else
                "klar-data-grid__cell--read-only"
             , if selected then
                "klar-data-grid__cell--selected"

               else
                ""
             , edge "top" (Maybe.map .top env.range == Just ri)
             , edge "bottom" (Maybe.map .bottom env.range == Just ri)
             , edge "start" (Maybe.map .start env.range == Just ci)
             , edge "end" (Maybe.map .end env.range == Just ci)
             ]
                ++ pinClasses env.pins ci
            )
         , pinOffset env.pinOffsets ci
         , Attr.id domId
         , Internal.attrIf (not isEditing && not c.wrap && shown /= "") (Attr.title shown)
         , Attr.attribute "role" "gridcell"
         , Attr.attribute "aria-colindex" (String.fromInt (ci + 1))
         , Attr.attribute "aria-selected"
            (if selected then
                "true"

             else
                "false"
            )
         , Internal.attrIf (not c.editable) (Attr.attribute "aria-readonly" "true")

         -- the Tab stop is the clipboard box inside the focused cell (viewProxy)
         , Attr.tabindex -1
         , Event.custom "focus" (Decode.succeed (arrived env ri ci key c.editable { shown = shown, own = own }))
         , Internal.attrIf (c.editable && not isEditing) (Event.on "dblclick" (Decode.succeed (env.toMsg (Started { row = key, column = c.id, text = shown, own = own } env.outcome))))
         , Internal.attrIf (not isEditing)
            (Event.preventDefaultOn "mousedown"
                (shiftClick env
                    ri
                    ci
                    key
                    (if c.editable then
                        Just (env.toMsg (Started { row = key, column = c.id, text = shown, own = own } env.outcome))

                     else
                        Nothing
                    )
                )
            )
         , Internal.attrIf (not isEditing) (Event.on "pointerdown" (pressing env ri ci key here))
         , if isEditing then
            Internal.noAttr

           else if s.fill /= Nothing then
            Event.on "pointerenter" (fillOver env ri ci)

           else
            Internal.attrIf (s.drag /= Nothing) (Event.on "pointerenter" (dragOver env ri ci))

         -- a mouse let go on a cell fills to that cell (not to the cell of the last view,
         -- which a release in the same frame as the last move has not drawn yet)
         , Internal.attrIf (s.fill /= Nothing && not isEditing)
            (Event.stopPropagationOn "pointerup" (Decode.map (\message -> ( message, True )) (fillReleaseAt env { row = key, column = c.id })))

         -- a second tap on the focused cell (`tap`, from its touch `pointerdown`) edits it
         , Internal.attrIf (s.tap == Just { row = key, column = c.id } && not isEditing)
            (Event.on "click"
                (Decode.succeed
                    (env.toMsg
                        (if c.editable then
                            Started { row = key, column = c.id, text = shown, own = own } env.outcome

                         else
                            Refused c.id
                        )
                    )
                )
            )
         , if isEditing then
            Event.custom "keydown" (strayKeys env ri ci key domId)

           else
            Event.custom "keydown" (cellKeys env ri ci key c.editable { shown = shown, own = own })
         ]
            -- the problem is on one element: the text box while editing, the clipboard box
            -- in the focused cell, else the cell
            ++ (if isEditing || here then
                    []

                else
                    invalidAttributes
               )
        )
        (if isEditing then
            -- the clipboard box is at the same place in the cell as below, so it keeps the focus
            -- until the text box takes it (the stylesheet hides it then)
            List.map (\_ -> Html.text "") saveMark.icon
                ++ [ Html.input
                        ([ Internal.cls [ "klar-data-grid__input" ]
                         , Attr.id (inputDomId s.id key c.id)
                         , Attr.type_ "text"
                         , Attr.value shown
                         , Attr.attribute "aria-label" c.header
                         , Event.on "input" (Decode.map (\value -> env.toMsg (Typed { text = value, searched = isSearched c, turn = s.turn })) (Decode.at [ "target", "value" ] Decode.string))
                         , Event.on "focus" (arrivedInText env ri ci { shown = shown, searched = isSearched c })
                         , Event.onBlur (blurDecoder (env.toMsg (Committed Nothing env.outcome)) { box = inputDomId s.id key c.id, cell = domId })
                         , Event.preventDefaultOn "keydown" (editKeys env ri ci key)
                         ]
                            ++ invalidAttributes
                            ++ (case choices of
                                    Just _ ->
                                        [ Attr.list (inputDomId s.id key c.id ++ "_-_options") ]

                                    Nothing ->
                                        []
                               )
                        )
                        []
                   , case choices of
                        Just labels ->
                            Html.datalist [ Attr.id (inputDomId s.id key c.id ++ "_-_options") ]
                                (List.map (\label -> Html.option [ Attr.value label ] []) labels)

                        Nothing ->
                            Html.text ""
                   , Html.text ""
                   , problemView
                   , viewProxy env ri ci key c { shown = shown, own = own, described = [], invalid = False }
                   ]

         else
            -- the save mark comes first only when there is one: the cell's first child is
            -- its text otherwise
            saveMark.icon
                ++ [ -- in the focused cell the clipboard box speaks for the cell (its value
                     -- is the text, its description the changed mark, the problem and the
                     -- row's save), so they are read once
                     if here then
                        Html.span [ Attr.attribute "aria-hidden" "true" ] [ Html.text shown ]

                     else
                        Html.text shown
                   , if changed then
                        Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id changedId, Internal.attrIf here (Attr.attribute "aria-hidden" "true") ] [ Html.text (" (" ++ env.changedText ++ ")") ]

                     else
                        Html.text ""
                   , saveMark.word
                   , problemView
                   , if here || leaving then
                        viewProxy env
                            ri
                            ci
                            key
                            c
                            { shown = shown
                            , own = own
                            , described =
                                List.filterMap identity
                                    [ if changed then
                                        Just changedId

                                      else
                                        Nothing
                                    , Maybe.map (\_ -> problemId) problem
                                    ]
                                    ++ saveMark.ids
                                    ++ (if env.range /= Nothing then
                                            [ rangeHintId ]

                                        else
                                            []
                                       )
                            , invalid = problem /= Nothing
                            }

                     else
                        Html.text ""

                   -- with a range Tab stays inside it: the box's description says how out
                   , if here && env.range /= Nothing then
                        Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id rangeHintId, Attr.attribute "aria-hidden" "true" ]
                            [ Html.text (Locale.pick env.locale { en = "Escape ends the range.", nb = "Escape avslutter utvalget." }) ]

                     else
                        Html.text ""
                   , fillTarget
                   , if hasHandle then
                        fillHandle env ri ci { row = key, column = c.id }

                     else
                        Html.text ""
                   ]
        )


{-| The clipboard box: a hidden text box in the focused cell that holds the focus (while the
cell is edited, only until its text box has it; and in the cell the focus is leaving, until it has
arrived in the next: `StateData.left`), because Elm can neither read nor write the clipboard (no ports).

  - **Paste**: the browser pastes into the focused box (Mod+V, Shift+Insert, the menu) and
    its `input` event (`insertFromPaste`) gives the whole text, which `pasting` reads as
    tab-separated cells.
  - **Text that no key sent** (a dead key such as ´ then e, an input method, Option+key on a
    Mac, a keyboard that sends `Unidentified`): on an editable cell it starts editing with
    that text, from `insertText` or, for a composition, from `compositionend` (the
    composition's own `input` events are left alone, or putting the box back would break
    it). On a read-only cell, and for any other change (a cut), the box is put back.
  - **Copy and cut**: the box holds the text of the focused cell, all of it selected, so the
    browser's own copy takes it. For a range the text of the range is worked out only when
    a copy or cut comes: Mod+C, Mod+X, Mod+Insert and Shift+Delete on the cell, and
    `beforecopy` and `beforecut` (the Edit menu, in Chromium and Safari), send `Copying` with
    it and stop the event's propagation, which makes Elm draw the view at once
    (virtual-dom draws synchronously when a handler stops propagation), so the box holds
    the range, selected, before the browser copies. The next message drops it (`clip`).
    A range over `copyLimit` cells is refused at `copy` and `cut` (the default is
    prevented: the clipboard keeps what it had) and the status line says why.
  - **Keys** bubble to the cell's `keydown` (`cellKeys`), which prevents every key it
    handles, so typing never reaches the box.

The selection is set with the properties `selectionEnd` and `selectionStart`, after
`value` (virtual-dom applies them in this order). Setting the value moves the caret to the
end, so `selectionStart` must be set again whenever the value is set: Elm sets a
property only when it differs from the last view, and `value` is always compared with the
box itself. `selectionStart` is therefore given a text that changes with the value (the
short text of the cell, or only "clip" and `rounds` for the range, which is never compared)
and with `rounds` (a paste or cut changed the box behind Elm's back): the browser reads a
text that is not a number as 0 (WebIDL `unsigned long`).

What a screen reader says: the box is named by the column header and, with a range, the
number of cells in it ("Price, 6 cells selected"); its value is the focused cell's text
(short, never the range); the changed mark, the problem of the cell and, with a range,
"Escape ends the range." (Tab stays inside a range) describe it, and
`viewCell` hides them and the text from the cell around it, so each is read once. The
cells of the range keep `aria-selected`.

On a touch screen the box asks for no keyboard (`inputmode="none"`: a tap only selects a
cell; a second tap starts editing, whose text box has the keyboard, see `pressing`), and its font is at least 16px so that iOS does not zoom.

-}
viewProxy : Env msg -> Int -> Int -> String -> ColumnData row -> { shown : String, own : String, described : List String, invalid : Bool } -> Html msg
viewProxy env ri ci key c { shown, own, described, invalid } =
    let
        count =
            Maybe.map (rangeSize env) env.range |> Maybe.withDefault 1

        ( value, signature ) =
            case env.state.clip of
                Just text_ ->
                    ( text_, "clip" )

                Nothing ->
                    let
                        short =
                            boxText (cellTsv shown)
                    in
                    ( short, short )

        label =
            case env.range of
                Just _ ->
                    c.header
                        ++ ", "
                        ++ cellCount env.locale count
                        ++ Locale.pick env.locale { en = " selected", nb = " valgt" }

                Nothing ->
                    c.header

        leaving =
            env.state.left == Just { row = key, column = c.id }

        startWith text_ =
            if c.editable then
                struckText env ci key own text_

            else
                env.toMsg Restored
    in
    Html.textarea
        [ Internal.cls
            [ if leaving then
                "klar-data-grid__clipboard-left"

              else
                "klar-data-grid__clipboard"
            ]
        , Attr.id
            (if leaving then
                proxyDomId env.state.id ++ "_-_left"

             else
                proxyDomId env.state.id
            )
        , Attr.tabindex
            (if leaving then
                -1

             else
                0
            )
        , Attr.attribute "aria-label" label
        , Internal.attrIf (not c.editable) (Attr.attribute "aria-readonly" "true")
        , Internal.attrIf invalid (Attr.attribute "aria-invalid" "true")
        , Internal.attrIf (described /= []) (Attr.attribute "aria-describedby" (String.join " " described))
        , Attr.attribute "autocomplete" "off"
        , Attr.attribute "autocapitalize" "off"
        , Attr.attribute "inputmode" "none"
        , Attr.spellcheck False
        , Attr.rows 1
        , Attr.value value
        , Attr.property "selectionEnd" (Encode.int (String.length value))
        , Attr.property "selectionStart" (Encode.string ("start " ++ String.fromInt env.state.rounds ++ " " ++ signature))
        , Event.custom "focus" (Decode.succeed (arrived env ri ci key c.editable { shown = shown, own = own }))
        , Event.on "input" (proxyInput env ri ci startWith)
        , Event.on "compositionend"
            (Decode.oneOf [ Decode.field "data" Decode.string, Decode.succeed "" ]
                |> Decode.map
                    (\data ->
                        if data == "" then
                            env.toMsg Restored

                        else
                            startWith data
                    )
            )
        , Event.custom "beforecopy" (clipping env)
        , Event.custom "beforecut" (clipping env)
        , Event.preventDefaultOn "copy"
            (Decode.succeed
                (if count == 0 then
                    -- a range of Remove buttons only (`onRemove`): nothing to copy
                    ( env.toMsg NoOp, True )

                 else if count > copyLimit then
                    ( env.toMsg (TooMany count), True )

                 else
                    ( env.toMsg (Copied count), False )
                )
            )
        , Event.preventDefaultOn "cut"
            (Decode.lazy
                (\_ ->
                    Decode.succeed
                        (if count == 0 then
                            ( env.toMsg NoOp, True )

                         else if count > copyLimit then
                            ( env.toMsg (TooMany count), True )

                         else
                            ( env.toMsg (Wrote Cut (clearing env ri ci)), False )
                        )
                )
            )
        ]
        []


{-| The classes of a cell (a header, a body or a footer cell) in column `ci` when the
grid's first `pins` columns are `pinned`: it is pinned, and the last pinned column
draws the line at the edge.
-}
pinClasses : Int -> Int -> List String
pinClasses pins ci =
    if ci < pins then
        [ "klar-data-grid__cell--pinned"
        , if ci == pins - 1 then
            "klar-data-grid__cell--pin-edge"

          else
            ""
        ]

    else
        []


{-| The class of a cell of the column of Remove buttons (`onRemove`), its header and its
footer cell: pinned to the end, as the actions column of AG Grid and MUI X, so a grid
wider than its box keeps its Remove buttons in view while it scrolls sideways.
-}
pinEndClass : Bool -> String
pinEndClass removes =
    if removes then
        "klar-data-grid__cell--pinned-end"

    else
        ""


{-| How far from the start a pinned cell sticks: the widths of the pinned columns before
it (`Klar.DataGrid.Layout.pinOffsets`).
-}
pinOffset : Array String -> Int -> Html.Attribute msg
pinOffset offsets ci =
    Internal.attrMaybe (\at -> Internal.styleVars [ ( "--klar-data-grid-pin-at", at ) ]) (Array.get ci offsets)
