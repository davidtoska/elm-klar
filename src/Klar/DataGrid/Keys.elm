module Klar.DataGrid.Keys exposing (blurDecoder, cellKey, cellKeys, dragMove, dragOver, editKeys, editKeysOutsideRange, footKeys, hopFor, keyName, plainPress, pressing, shiftClick)

{-| The keys and the pointer presses of a cell.
-}

import Array
import Json.Decode as Decode exposing (Decoder)
import Klar.DataGrid.Clipboard exposing (clearing, clipping)
import Klar.DataGrid.DomIds exposing (footDomId, proxyDomId)
import Klar.DataGrid.Fill exposing (filling)
import Klar.DataGrid.Layout exposing (indexOf)
import Klar.DataGrid.Selection exposing (columnAt, cycleIn, editableFrom, lookup, positionOf, rangeStart, stopCell, target)
import Klar.DataGrid.Types exposing (Action(..), Env, Hop, Scope(..), Start(..), Write(..))
import Klar.DataGrid.Values exposing (typedText)
import Klar.Internal as Internal


{-| Shift+click extends the range to the cell. The browser's own default (focus, and
selecting the text between the two clicks) is prevented: the message moves the focus.

The second press of a double click (`detail` 2 or more) on an editable cell starts
editing it (`edit`), as its `dblclick` does. The `dblclick` alone is not enough: the
first click can move the cell's row to another chunk of the body (`bodyLayout`), which
draws the cell anew, and when that draw comes between the second press and its release
the browser sends no `click` and no `dblclick` (the press's cell is gone).

-}
shiftClick : Env msg -> Int -> Int -> String -> Maybe msg -> Decoder ( msg, Bool )
shiftClick env ri ci key edit =
    Decode.map3 (\shift button detail -> { shift = shift, button = button, detail = detail })
        (Decode.field "shiftKey" Decode.bool)
        (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.field "detail" Decode.int, Decode.succeed 1 ])
        |> Decode.andThen
            (\{ shift, button, detail } ->
                case ( shift && button == 0, target env ri ci, edit ) of
                    ( False, _, Just started ) ->
                        if button == 0 && detail >= 2 then
                            Decode.succeed ( started, True )

                        else
                            plainPress env shift button

                    ( True, Just t, _ ) ->
                        let
                            here =
                                stopCell env key (columnAt ci env)
                        in
                        Decode.succeed
                            ( env.toMsg (Extended (rangeStart env here) { t | top = Nothing }), True )

                    _ ->
                        plainPress env shift button
            )


plainPress : Env msg -> Bool -> Int -> Decoder ( msg, Bool )
plainPress env shift button =
    if button == 0 && not shift && env.range /= Nothing then
        -- a plain click on the focused cell sends no focus event: end the range here
        Decode.succeed ( env.toMsg Collapsed, False )

    else
        Decode.fail "not a primary click with Shift: the focus event selects the cell"


{-| A pointer pressed on a cell. A mouse with its main button starts a drag that
extends a range (from the cell, or with Shift from where the range starts, as
Shift+click); the focus and Shift+click are still the `focus` and `mousedown` events'.
A touch or a pen (which pans the page as a finger does) on the cell that already has the
focus (the clipboard box in it is the page's active element) marks it for its `click`,
which starts editing: a first tap only focuses, and a touch that becomes a scroll sends
`pointercancel`, which drops the mark. A touch or a pen starts no drag.
-}
pressing : Env msg -> Int -> Int -> String -> Bool -> Decoder msg
pressing env ri ci key here =
    Decode.map4
        (\pointer button shift active ->
            let
                cell =
                    { row = key, column = columnAt ci env }
            in
            if button /= 0 then
                env.toMsg (Pressed { drag = Nothing, tap = Nothing })

            else if pointer /= "mouse" then
                env.toMsg
                    (Pressed
                        { drag = Nothing
                        , tap =
                            if here && active == proxyDomId env.state.id then
                                Just cell

                            else
                                Nothing
                        }
                    )

            else
                env.toMsg
                    (Pressed
                        { drag =
                            if shift then
                                Just (rangeStart env (stopCell env key (columnAt ci env)))

                            else
                                Just cell
                        , tap = Nothing
                        }
                    )
        )
        (Decode.oneOf [ Decode.field "pointerType" Decode.string, Decode.succeed "mouse" ])
        (Decode.oneOf [ Decode.field "button" Decode.int, Decode.succeed 0 ])
        (Decode.oneOf [ Decode.field "shiftKey" Decode.bool, Decode.succeed False ])
        (Decode.oneOf [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string, Decode.succeed "" ])


{-| The pointer of a drag entered a cell: the range goes from where the drag started to
this cell (the focus follows, as with Shift+click, without scrolling a `virtual` grid).
A pointer with no button held (it was let go outside the grid), or a grid that does not
hold the focus (the button was pressed outside it, selecting text on the page), ends
the drag instead.
-}
dragOver : Env msg -> Int -> Int -> Decoder msg
dragOver env ri ci =
    Decode.map2 Tuple.pair
        (Decode.oneOf [ Decode.field "buttons" Decode.int, Decode.succeed 1 ])
        (Decode.oneOf [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string, Decode.succeed "" ])
        |> Decode.map
            (\( buttons, active ) ->
                case ( env.state.drag, target env ri ci ) of
                    ( Just from, Just t ) ->
                        -- the clipboard box, or a cell just pressed (the box takes the
                        -- focus a frame later)
                        if modBy 2 buttons == 1 && (active == proxyDomId env.state.id || String.startsWith (env.state.id ++ "_-_c_-_") active) then
                            env.toMsg (Extended from { t | top = Nothing })

                        else
                            env.toMsg Released

                    _ ->
                        env.toMsg Released
            )


{-| A mouse moving with its main button held during a range drag: where it is, for
`edgeScroll`. Only a mouse drags a range (a touch or a pen pans the page).
-}
dragMove : Env msg -> Decoder msg
dragMove env =
    Decode.map4
        (\pointer pageX pageY clientY ->
            if pointer == "mouse" then
                Decode.succeed (env.toMsg (DragNearEdge { pageX = pageX, pageY = pageY, clientY = clientY }))

            else
                Decode.fail "only a mouse drags a range"
        )
        (Decode.oneOf [ Decode.field "pointerType" Decode.string, Decode.succeed "mouse" ])
        (Decode.field "pageX" Decode.float)
        (Decode.field "pageY" Decode.float)
        (Decode.field "clientY" Decode.float)
        |> Decode.andThen identity


{-| A blur of the text box commits the edit, unless the window lost the focus.
-}
blurDecoder : msg -> String -> Decoder msg
blurDecoder commit boxId =
    -- When the window loses focus (the user switches to another application) the
    -- text box gets a blur but stays the document's active element: editing goes on.
    Decode.oneOf [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string, Decode.succeed "" ]
        |> Decode.andThen
            (\active ->
                if active == boxId then
                    Decode.fail "the window lost focus, not the text box"

                else
                    Decode.succeed commit
            )


{-| The name of a key press as the bindings below spell it: `Mod+` for Ctrl or Meta,
then `Shift+`, then the key. A key with Alt is not bound.
-}
keyName : Internal.KeyEvent -> Maybe String
keyName event =
    if event.alt then
        Nothing

    else
        Just
            ((if event.ctrl || event.meta then
                "Mod+"

              else
                ""
             )
                ++ (if event.shift then
                        "Shift+"

                    else
                        ""
                   )
                ++ event.key
            )


{-| The keys of a cell that is not being edited: moves (each with the cell it goes
to; a key that would go nowhere is left to the browser) and the keys that start
editing.
-}
cellKeys : Env msg -> Int -> Int -> String -> Bool -> { shown : String, own : String } -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
cellKeys env ri ci key editable texts =
    -- The targets are worked out when a key is pressed, not on every view: a view
    -- of 10 000 rows draws each cell with this decoder.
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                let
                    otherKeys =
                        cellKey env ri ci key editable texts event
                            |> Decode.map (\( msg, prevent ) -> { message = msg, stopPropagation = False, preventDefault = prevent })
                in
                -- a copy or cut key on a range puts the range in the clipboard box first
                -- (`clipping`); the browser then copies (its default is not prevented)
                if List.member (keyName event) (List.map Just [ "Mod+c", "Mod+C", "Mod+x", "Mod+X", "Mod+Insert", "Shift+Delete" ]) then
                    Decode.oneOf [ clipping env, otherKeys ]

                else
                    otherKeys
            )


{-| The keys of a cell of the footer row of totals (read, not edited; no Tab stop):
ArrowLeft, ArrowRight, Home and End move along the footer; ArrowUp goes to the last
row, Mod+ArrowUp to the first, PageUp a screenful up and Mod+Home to the first cell,
as moves of the grid (the state's focused cell follows). ArrowDown and PageDown go
nowhere (and do not scroll the page); every other key is left to the browser.
-}
footKeys : Env msg -> Int -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
footKeys env ci =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                let
                    foot name c =
                        if c >= 0 && c <= env.lastCol && c /= ci then
                            Just ( name, ToFoot (footDomId env.state.id (columnAt c env)) )

                        else
                            Nothing

                    up name r c =
                        target env r c |> Maybe.map (\t -> ( name, Moved t ))

                    bindings =
                        List.filterMap identity
                            [ foot "ArrowLeft" (ci - 1)
                            , foot "ArrowRight" (ci + 1)
                            , foot "Home" 0
                            , foot "End" env.lastCol
                            , up "ArrowUp" env.lastRow ci
                            , up "Mod+ArrowUp" 0 ci
                            , up "PageUp" (max 0 (env.lastRow + 1 - env.pageRows)) ci
                            , up "Mod+Home" 0 0
                            ]

                    pressed =
                        keyName event
                in
                case pressed |> Maybe.andThen (\n -> lookup n bindings) of
                    Just msg ->
                        Decode.succeed { message = env.toMsg msg, stopPropagation = True, preventDefault = True }

                    Nothing ->
                        if List.member event.key [ "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown" ] then
                            Decode.succeed { message = env.toMsg NoOp, stopPropagation = True, preventDefault = True }

                        else
                            Decode.fail "a key the footer leaves alone"
            )


cellKey : Env msg -> Int -> Int -> String -> Bool -> { shown : String, own : String } -> Internal.KeyEvent -> Decoder ( msg, Bool )
cellKey env ri ci key editable texts event =
    let
        lastRow =
            env.lastRow

        lastCol =
            env.lastCol

        go name r c =
            if r == ri && c == ci then
                Nothing

            else
                target env r c |> Maybe.map (\t -> ( name, Moved t ))

        here =
            { row = key, column = columnAt ci env }

        -- With the focus inside the range (Tab or Enter put it there) the Shift moves start
        -- from the range's far corner: the anchor's and the corner's row and column.
        inside =
            case ( env.range, env.state.anchor, env.state.corner ) of
                ( Just _, Just a, Just far ) ->
                    Maybe.map2 (\( ar, ac ) ( fr, fc ) -> { ar = ar, ac = ac, fr = fr, fc = fc }) (positionOf env a) (positionOf env far)

                _ ->
                    Nothing

        ( br, bc ) =
            case inside of
                Just p ->
                    ( p.fr, p.fc )

                Nothing ->
                    ( ri, ci )

        -- the same move, extending the range; from inside it the far corner moves and the
        -- focus stays, while the new box still holds the focused cell
        extend name r c =
            if r == br && c == bc then
                Nothing

            else
                target env r c
                    |> Maybe.map
                        (\t ->
                            case inside of
                                Just p ->
                                    if ri >= min p.ar r && ri <= max p.ar r && ci >= min p.ac c && ci <= max p.ac c then
                                        ( name, Stretched { row = t.row, column = t.column } )

                                    else
                                        ( name, Extended (rangeStart env here) t )

                                Nothing ->
                                    ( name, Extended (rangeStart env here) t )
                        )

        -- a whole box by one key: the focus stays on its cell, which is inside the box
        box name r1 c1 r2 c2 =
            Maybe.map2
                (\a far ->
                    ( name
                    , Boxed
                        { anchor = { row = a.row, column = a.column }
                        , far = { row = far.row, column = far.column }
                        , at = here
                        , count = (r2 - r1 + 1) * max 0 (min c2 (env.dataCols - 1) - c1 + 1)
                        }
                    )
                )
                (target env r1 c1)
                (target env r2 c2)

        -- Mod+A selects every cell
        selectAll name =
            box name 0 0 lastRow lastCol

        -- a key that would edit a read-only cell says why nothing happens
        start name value =
            if editable then
                Just ( name, Started WithText { row = key, column = columnAt ci env, text = value, own = texts.own } env.outcome )

            else
                Just ( name, Refused (columnAt ci env) )

        -- Shift+Space selects the row, Mod+Space the column
        selectRow name =
            box name ri 0 ri lastCol

        selectColumn name =
            box name 0 ci lastRow ci

        -- the footer row of totals (`footed`): ArrowDown from the last row and Mod+End
        toFoot name c =
            if env.footed then
                Just ( name, ToFoot (footDomId env.state.id (columnAt c env)) )

            else
                Nothing

        bindings =
            List.filterMap identity
                [ if ri == lastRow then
                    toFoot "ArrowDown" ci

                  else
                    Nothing
                , toFoot "Mod+End" lastCol
                , go "ArrowUp" (ri - 1) ci
                , go "ArrowDown" (ri + 1) ci
                , go "ArrowLeft" ri (ci - 1)
                , go "ArrowRight" ri (ci + 1)
                , go "Home" ri 0
                , go "End" ri lastCol
                , go "Mod+Home" 0 0
                , go "Mod+End" lastRow lastCol
                , go "PageUp" (max 0 (ri - env.pageRows)) ci
                , go "PageDown" (min lastRow (ri + env.pageRows)) ci
                , go "Mod+ArrowUp" 0 ci
                , go "Mod+ArrowDown" lastRow ci
                , go "Mod+ArrowLeft" ri 0
                , go "Mod+ArrowRight" ri lastCol
                , extend "Shift+ArrowUp" (br - 1) bc
                , extend "Shift+ArrowDown" (br + 1) bc
                , extend "Shift+ArrowLeft" br (bc - 1)
                , extend "Shift+ArrowRight" br (bc + 1)
                , extend "Shift+Home" br 0
                , extend "Shift+End" br lastCol
                , extend "Mod+Shift+Home" 0 0
                , extend "Mod+Shift+End" lastRow lastCol
                , extend "Shift+PageUp" (max 0 (br - env.pageRows)) bc
                , extend "Shift+PageDown" (min lastRow (br + env.pageRows)) bc
                , extend "Mod+Shift+ArrowUp" 0 bc
                , extend "Mod+Shift+ArrowDown" lastRow bc
                , extend "Mod+Shift+ArrowLeft" br 0
                , extend "Mod+Shift+ArrowRight" br lastCol
                , selectAll "Mod+a"
                , selectAll "Mod+A"
                , selectAll "Mod+Shift+ "
                , selectRow "Shift+ "
                , selectColumn "Mod+ "
                , if env.state.fill /= Nothing then
                    -- Escape cancels a fill drag; the range stays
                    Just ( "Escape", Filled Nothing )

                  else if env.state.anchor /= Nothing || env.state.drag /= Nothing then
                    Just ( "Escape", Escaped )

                  else
                    Nothing

                -- with a range Tab and Shift+Tab move inside it, row by row (without one,
                -- Tab leaves the grid: one Tab stop)
                , env.range |> Maybe.andThen (\r -> cycleIn env r False 1 ri ci) |> Maybe.map (\t -> ( "Tab", Cycled t env.outcome ))
                , env.range |> Maybe.andThen (\r -> cycleIn env r False -1 ri ci) |> Maybe.map (\t -> ( "Shift+Tab", Cycled t env.outcome ))

                -- with a range Enter and Shift+Enter move inside it too, down the columns
                -- (F2 or typing edits the focused cell); without one Enter edits
                , env.range |> Maybe.andThen (\r -> cycleIn env r True 1 ri ci) |> Maybe.map (\t -> ( "Enter", Cycled t env.outcome ))
                , env.range |> Maybe.andThen (\r -> cycleIn env r True -1 ri ci) |> Maybe.map (\t -> ( "Shift+Enter", Cycled t env.outcome ))
                , start "Enter" texts.shown
                , start "F2" texts.shown

                -- on a range they empty the range (below)
                , if env.range /= Nothing then
                    Nothing

                  else
                    start "Backspace" ""
                , if env.range /= Nothing then
                    Nothing

                  else if editable then
                    Just ( "Delete", Cleared { row = key, column = columnAt ci env, own = texts.own } )

                  else
                    Just ( "Delete", Refused (columnAt ci env) )
                ]

        pressed =
            keyName event
    in
    case pressed |> Maybe.andThen (\n -> lookup n bindings) of
        Just msg ->
            Decode.succeed ( env.toMsg msg, True )

        Nothing ->
            -- Delete and Backspace on a range empty it (its cells are worked out only when the
            -- key comes); Mod+Z, Mod+Y and Mod+Shift+Z are always the grid's on a cell (never
            -- the browser's), also when there is nothing to undo
            if env.range /= Nothing && (pressed == Just "Delete" || pressed == Just "Backspace") then
                Decode.succeed ( env.toMsg (Wrote Clear (clearing env ri ci)), True )

            else if List.member pressed [ Just "Mod+d", Just "Mod+D", Just "Mod+r", Just "Mod+R" ] then
                -- fill down or right; always the grid's on a cell (never the browser's
                -- bookmark or reload), also when there is nothing to fill from
                Decode.succeed
                    ( case filling env (pressed == Just "Mod+d" || pressed == Just "Mod+D") ri ci of
                        Just writes ->
                            env.toMsg (Wrote Fill writes)

                        Nothing ->
                            env.toMsg NoOp
                    , True
                    )

            else if List.member pressed [ Just "Mod+z", Just "Mod+Z" ] then
                Decode.succeed ( env.toMsg (Undid (hopFor env True)), True )

            else if List.member pressed [ Just "Mod+y", Just "Mod+Y", Just "Mod+Shift+z", Just "Mod+Shift+Z" ] then
                Decode.succeed ( env.toMsg (Redid (hopFor env False)), True )

            else if event.alt && not (event.ctrl || event.meta) then
                -- Alt alone is the browser's and the system's (Alt+ArrowLeft goes back, Alt+D
                -- to the address bar). A character typed with Option on a Mac reaches the
                -- clipboard box and starts editing from its `input` event (`proxyInput`).
                Decode.fail "an Alt key the grid leaves alone"

            else if String.length event.key == 1 && not ((event.ctrl || event.meta) && not event.alt) then
                if editable then
                    -- a printable key starts editing with that key as the text
                    Decode.succeed ( env.toMsg (Started WithKey { row = key, column = columnAt ci env, text = event.key, own = texts.own } env.outcome), True )

                else
                    -- the focus is in the clipboard box: no key may type into it; the
                    -- status line says why the cell does not edit
                    Decode.succeed ( env.toMsg (Refused (columnAt ci env)), True )

            else if event.key == "Enter" && (event.ctrl || event.meta) then
                -- Mod+Enter and Mod+Shift+Enter are no key of the grid: they are left to the
                -- page (a save shortcut of `Klar.Shortcut`, which skips a prevented key); in
                -- the clipboard box (a textarea) they type nothing
                Decode.fail "a modified Enter the grid leaves to the page"

            else if pressed /= Nothing && pressed /= Just "Shift+Delete" && List.member event.key [ "Enter", "Backspace", "Delete", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown" ] then
                -- a key that goes nowhere, or does nothing on a read-only cell: in the clipboard
                -- box it would type or move the caret (and lose the selection a copy takes)
                Decode.succeed ( env.toMsg NoOp, True )

            else
                Decode.fail "a key the grid leaves alone"


{-| The first undo (or redo) step whose row is still in the grid, with the cell to focus: the
step's own cell, or for a reverted row the first column (in the grid's order) the step
changes. Steps before it are for rows that are gone and are dropped.
-}
hopFor : Env msg -> Bool -> Maybe Hop
hopFor env undoing =
    let
        keys =
            Array.toList env.keys

        columnList =
            Array.toList env.columnIds

        steps =
            if undoing then
                env.state.past

            else
                env.state.future

        column step =
            if step.scope == WholeRow then
                List.indexedMap Tuple.pair columnList
                    |> List.filter (\( _, c ) -> typedText step.cell.row c step.typed /= typedText step.cell.row c env.state.typed)
                    |> List.head
                    |> Maybe.map Tuple.first
                    |> Maybe.withDefault 0

            else
                max 0 (indexOf step.cell.column columnList)

        go n list =
            case list of
                [] ->
                    Nothing

                step :: rest ->
                    let
                        r =
                            indexOf step.cell.row keys
                    in
                    if r < 0 then
                        go (n + 1) rest

                    else
                        case target env r (column step) of
                            Just t ->
                                Just { skip = n, target = t }

                            Nothing ->
                                go (n + 1) rest
    in
    go 0 steps


{-| The keys of the text box of a cell being edited. With a range (the edit began in
it), Enter and Tab keep the text and move inside the range (`cycleIn`): Enter down the
column, wrapping to the top of the next column, Tab along the row, wrapping to the next
row, the last cell to the first; Shift goes back. Otherwise see `editKeysOutsideRange`.
-}
editKeys : Env msg -> Int -> Int -> Decoder ( msg, Bool )
editKeys env ri ci =
    let
        -- a range with no other cell to go to ends the edit on its own cell
        inRange maybeTarget =
            case maybeTarget of
                Just t ->
                    ( env.toMsg (Cycled t env.outcome), True )

                Nothing ->
                    ( env.toMsg (Committed Nothing env.outcome), True )

        noRange =
            editKeysOutsideRange env ri ci
    in
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                case ( env.range, keyName event ) of
                    ( _, Nothing ) ->
                        -- Alt+ArrowDown after a failed search asks for it again (`Retried`)
                        if env.searchFailed && event.key == "ArrowDown" && not (event.ctrl || event.meta || event.shift) then
                            Decode.succeed ( env.toMsg Retried, True )

                        else
                            noRange Nothing

                    ( Just r, Just "Enter" ) ->
                        Decode.succeed (inRange (cycleIn env r True 1 ri ci))

                    ( Just r, Just "Shift+Enter" ) ->
                        Decode.succeed (inRange (cycleIn env r True -1 ri ci))

                    ( Just r, Just "Tab" ) ->
                        Decode.succeed (inRange (cycleIn env r False 1 ri ci))

                    ( Just r, Just "Shift+Tab" ) ->
                        Decode.succeed (inRange (cycleIn env r False -1 ri ci))

                    ( _, pressed ) ->
                        noRange pressed
            )


{-| The keys of the text box of a cell being edited. Tab and Shift+Tab at the ends
of the grid keep the text and leave the grid (the browser's Tab is not prevented).
With a range, Enter, Tab and their Shift keys keep the text and move inside the range
(`editKeys`).
-}
editKeysOutsideRange : Env msg -> Int -> Int -> Maybe String -> Decoder ( msg, Bool )
editKeysOutsideRange env ri ci pressed =
    let
        lastCol =
            env.lastCol

        -- at the edge of the grid the edit ends on its own cell, which keeps the focus
        orHere maybeTarget =
            case maybeTarget of
                Just t ->
                    Just t

                Nothing ->
                    target env ri ci

        commitTo maybeTarget =
            case maybeTarget of
                Just t ->
                    ( env.toMsg (Committed (Just t) env.outcome), True )

                Nothing ->
                    ( env.toMsg (Committed Nothing env.outcome), True )

        next =
            editableFrom env 1 (ri * (lastCol + 1) + ci + 1)

        previous =
            editableFrom env -1 (ri * (lastCol + 1) + ci - 1)
    in
    case pressed of
        Just "Enter" ->
            Decode.succeed (commitTo (orHere (target env (ri + 1) ci)))

        Just "Shift+Enter" ->
            Decode.succeed (commitTo (orHere (target env (ri - 1) ci)))

        Just "Tab" ->
            Decode.succeed
                (case next of
                    Just t ->
                        ( env.toMsg (Committed (Just t) env.outcome), True )

                    Nothing ->
                        ( env.toMsg (Committed Nothing env.outcome), False )
                )

        Just "Shift+Tab" ->
            Decode.succeed
                (case previous of
                    Just t ->
                        ( env.toMsg (Committed (Just t) env.outcome), True )

                    Nothing ->
                        ( env.toMsg (Committed Nothing env.outcome), False )
                )

        Just "Escape" ->
            Decode.succeed ( env.toMsg Cancelled, True )

        _ ->
            Decode.fail "a key the text box keeps"
