module Klar.DataGrid.Keys exposing (arrived, arrivedInText, blurDecoder, cellKeys, dragMove, dragOver, editKeys, footKeys, hopFor, keyName, plainPress, pressing, shiftClick, strayKeys, struckText, waiting)

{-| The keys and the pointer presses of a cell.
-}

import Array
import Json.Decode as Decode exposing (Decoder)
import Klar.DataGrid.Clipboard exposing (clearing, clipping)
import Klar.DataGrid.DomIds exposing (footDomId, proxyDomId)
import Klar.DataGrid.Fill exposing (filling)
import Klar.DataGrid.Layout exposing (indexOf)
import Klar.DataGrid.Selection exposing (columnAt, cycleIn, editableFrom, lookup, positionOf, rangeStart, stopCell, target)
import Klar.DataGrid.Stroke as Stroke
import Klar.DataGrid.Types exposing (Action(..), Env, Hop, Scope(..), Stroke(..), Write(..))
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


{-| A blur of the text box commits the edit, unless the window lost the focus or its own
cell took it (to be scrolled into view: `Klar.DataGrid.Focus.reveal`).
-}
blurDecoder : msg -> { box : String, cell : String } -> Decoder msg
blurDecoder commit ids =
    -- When the window loses focus (the user switches to another application) the
    -- text box gets a blur but stays the document's active element: editing goes on.
    Decode.map2 Tuple.pair
        (Decode.oneOf [ Decode.at [ "target", "ownerDocument", "activeElement", "id" ] Decode.string, Decode.succeed "" ])
        (Decode.oneOf [ Decode.at [ "relatedTarget", "id" ] Decode.string, Decode.succeed "" ])
        |> Decode.andThen
            (\( active, next ) ->
                if active == ids.box then
                    Decode.fail "the window lost focus, not the text box"

                else if next == ids.cell then
                    Decode.fail "the focus comes back from the cell"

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


{-| The message of a key pressed on a cell or in its text box: what it means in this view,
which view this is (`Struck`), and whether Elm draws the state at once (`atOnce`: the caller
stops the propagation then).
-}
struck : Env msg -> Int -> String -> { inText : Bool, atOnce : Bool, turn : Int } -> Internal.KeyEvent -> Action -> Decoder msg
struck env ci key how event meaning =
    Decode.oneOf [ Decode.field "repeat" Decode.bool, Decode.succeed False ]
        |> Decode.map
            (\repeats ->
                env.toMsg
                    (Struck
                        { row = key
                        , column = columnAt ci env
                        , inText = how.inText
                        , turn = how.turn
                        , stroke = Key event
                        , repeats = repeats
                        , around =
                            if how.atOnce then
                                env.around

                            else
                                Nothing
                        }
                        meaning
                    )
            )


{-| The `turn` of a key that is not for this cell as it is drawn: it is always late.
-}
late : Int
late =
    -1


{-| Whether the cell has the focus only until it arrives in another (`StateData.left`), or
holds keys that wait: a Tab pressed on it waits too, and is not the browser's.
-}
waiting : Env msg -> Int -> String -> Bool
waiting env ci key =
    let
        here =
            Just { row = key, column = columnAt ci env }
    in
    env.state.left == here || (env.state.cell == here && env.state.editing == Nothing && not (List.isEmpty env.state.held))


{-| Whether the state is drawn at once after the key (virtual-dom does when a handler stops the
propagation): after one that starts an edit, says that the cell is read-only or makes a range.
The next key may be a Tab, which the browser runs from the page as it is: unless the edit or the
range is drawn, and keeps Tab, the focus leaves the grid and the keys after it are typed into
the next field of the page. The page does not hear such a key; its default is prevented, so no
`Klar.Shortcut` took it before either.
-}
isDrawnAtOnce : Action -> Bool
isDrawnAtOnce action =
    case action of
        Started _ _ ->
            True

        Refused _ ->
            True

        Extended _ _ ->
            True

        Boxed _ ->
            True

        Stretched _ ->
            True

        _ ->
            False


{-| A text that came to a cell without a key name: it starts editing, as a key does, or goes
on in the edit whose text box does not have the focus yet.
-}
struckText : Env msg -> Int -> String -> String -> String -> msg
struckText env ci key own text =
    env.toMsg
        (Struck
            { row = key
            , column = columnAt ci env
            , inText = False
            , turn =
                if env.state.left == Just { row = key, column = columnAt ci env } || env.state.editing /= Nothing then
                    late

                else
                    env.state.turn
            , stroke = Text text
            , repeats = False
            , around = Nothing
            }
            (startedWith env ci key own text)
        )


startedWith : Env msg -> Int -> String -> String -> String -> Action
startedWith env ci key own text =
    Started { row = key, column = columnAt ci env, text = text, own = own } env.outcome


{-| The focus came to a cell. Keys pressed before it did (`held`) are read here, as if
pressed on this cell: the first that means something, since the rest belong to where it
leads. An edit they start is drawn at once (`isDrawnAtOnce`).
-}
arrived : Env msg -> Int -> Int -> String -> Bool -> { shown : String, own : String } -> { message : msg, stopPropagation : Bool, preventDefault : Bool }
arrived env ri ci key editable texts =
    let
        here =
            Focused key (columnAt ci env)

        meaningOf stroke =
            case stroke of
                Key event ->
                    cellKey env ri ci key editable texts event |> Maybe.map Tuple.first

                Text text ->
                    if editable then
                        Just (startedWith env ci key texts.own text)

                    else
                        Just (Refused (columnAt ci env))

        sent atOnce action =
            { message = env.toMsg action, stopPropagation = atOnce, preventDefault = False }

        read count strokes =
            case strokes of
                [] ->
                    sent False (Resumed { reads = env.state.reads, count = count, actions = [ here ], around = Nothing })

                stroke :: rest ->
                    case meaningOf stroke of
                        Just ((Started _ _) as action) ->
                            sent True (Resumed { reads = env.state.reads, count = count + 1, actions = [ here, action ], around = env.around })

                        Just action ->
                            sent False (Resumed { reads = env.state.reads, count = count + 1, actions = [ here, action ], around = Nothing })

                        Nothing ->
                            read (count + 1) rest
    in
    if List.isEmpty env.state.held || env.state.editing /= Nothing || env.state.cell /= Just { row = key, column = columnAt ci env } then
        sent False here

    else
        read 0 env.state.held


{-| The focus came to the text box of the cell being edited: the keys pressed before it
did go on in its text, up to the first that ends the edit. The browser runs no Tab for a
key read here, so one that would leave the grid ends the edit on its own cell.
-}
arrivedInText : Env msg -> Int -> Int -> { shown : String, searched : Bool } -> Decoder msg
arrivedInText env ri ci { shown, searched } =
    let
        read count text strokes =
            case strokes of
                [] ->
                    ( count, typed text )

                stroke :: rest ->
                    case ( Stroke.write stroke text, stroke ) of
                        ( Just written, _ ) ->
                            read (count + 1) written rest

                        ( Nothing, Key event ) ->
                            case editKey env ri ci event of
                                Just ( Committed Nothing outcome, _ ) ->
                                    ( count + 1, typed text ++ [ Committed (target env ri ci) outcome ] )

                                Just ( action, _ ) ->
                                    ( count + 1, typed text ++ [ action ] )

                                Nothing ->
                                    read (count + 1) text rest

                        ( Nothing, Text _ ) ->
                            read (count + 1) text rest

        typed text =
            if text == shown then
                []

            else
                [ Typed { text = text, searched = searched, turn = env.state.turn } ]
    in
    if List.isEmpty env.state.held then
        Decode.fail "no key came before the focus"

    else
        let
            ( count, actions ) =
                read 0 shown env.state.held
        in
        Decode.succeed (env.toMsg (Resumed { reads = env.state.reads, count = count, actions = actions, around = Nothing }))


{-| The keys pressed on the clipboard box of a cell being edited, which holds the focus until
the text box takes it a frame later, or on the cell itself, which has it for a moment when it is
scrolled into view (`Klar.DataGrid.Focus.reveal`): they do what they do in the text box. After a
Tab that leaves the grid the state is drawn at once, so the text box is gone and does not take
the focus back.
-}
strayKeys : Env msg -> Int -> Int -> String -> String -> Decoder { message : msg, stopPropagation : Bool, preventDefault : Bool }
strayKeys env ri ci key cellDomId =
    Decode.at [ "target", "id" ] Decode.string
        |> Decode.andThen
            (\id ->
                if id == cellDomId || id == proxyDomId env.state.id then
                    Internal.keyEvent

                else
                    Decode.fail "the text box has its own keys"
            )
        |> Decode.andThen
            (\event ->
                case ( Stroke.write (Key event) "", editKey env ri ci event ) of
                    ( Just _, _ ) ->
                        -- written into the text the state has, as a key from an older view is
                        struck env ci key { inText = False, atOnce = False, turn = late } event NoOp
                            |> Decode.map (\msg -> { message = msg, stopPropagation = False, preventDefault = True })

                    ( Nothing, Just ( action, prevent ) ) ->
                        let
                            leaves =
                                not prevent && List.isEmpty env.state.held
                        in
                        struck env ci key { inText = False, atOnce = leaves, turn = env.state.turn } event action
                            |> Decode.map (\msg -> { message = msg, stopPropagation = leaves, preventDefault = not leaves })

                    _ ->
                        if isTextBoxKey event then
                            -- nothing here, but it waits when the state has gone on (or keys wait)
                            struck env ci key { inText = False, atOnce = False, turn = env.state.turn } event NoOp
                                |> Decode.map (\msg -> { message = msg, stopPropagation = False, preventDefault = True })

                        else
                            Decode.fail "a key the text box keeps"
            )


{-| A key that moves the caret or changes the text in the text box, and means something on a cell.
-}
isTextBoxKey : Internal.KeyEvent -> Bool
isTextBoxKey event =
    Stroke.write (Key event) "" /= Nothing || List.member event.key [ "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown", "Delete", "F2" ]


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
                    -- the cell the focus is leaving: the key is for the next one, Tab too
                    leaving =
                        env.state.left == Just { row = key, column = columnAt ci env }

                    sent prevent action =
                        let
                            atOnce =
                                isDrawnAtOnce action && not leaving
                        in
                        struck env
                            ci
                            key
                            { inText = False
                            , atOnce = atOnce
                            , turn =
                                if leaving then
                                    late

                                else
                                    env.state.turn
                            }
                            event
                            action
                            |> Decode.map (\msg -> { message = msg, stopPropagation = atOnce, preventDefault = prevent || waiting env ci key })

                    otherKeys =
                        case cellKey env ri ci key editable texts event of
                            Just ( action, prevent ) ->
                                sent prevent action

                            Nothing ->
                                if List.member (keyName event) [ Just "Tab", Just "Shift+Tab", Just "Escape" ] then
                                    -- the browser's on a cell, but the text box's when an edit
                                    -- started that is not drawn yet
                                    sent False NoOp

                                else
                                    Decode.fail "a key the grid leaves alone"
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


{-| What a key does on a cell that is not being edited, and whether the browser's own
default is prevented; `Nothing` for a key the grid leaves alone.
-}
cellKey : Env msg -> Int -> Int -> String -> Bool -> { shown : String, own : String } -> Internal.KeyEvent -> Maybe ( Action, Bool )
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
                Just ( name, startedWith env ci key texts.own value )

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
        Just action ->
            Just ( action, True )

        Nothing ->
            -- Delete and Backspace on a range empty it (its cells are worked out only when the
            -- key comes); Mod+Z, Mod+Y and Mod+Shift+Z are always the grid's on a cell (never
            -- the browser's), also when there is nothing to undo
            if env.range /= Nothing && (pressed == Just "Delete" || pressed == Just "Backspace") then
                Just ( Wrote Clear (clearing env ri ci), True )

            else if List.member pressed [ Just "Mod+d", Just "Mod+D", Just "Mod+r", Just "Mod+R" ] then
                -- fill down or right; always the grid's on a cell (never the browser's
                -- bookmark or reload), also when there is nothing to fill from
                Just
                    ( case filling env (pressed == Just "Mod+d" || pressed == Just "Mod+D") ri ci of
                        Just writes ->
                            Wrote Fill writes

                        Nothing ->
                            NoOp
                    , True
                    )

            else if List.member pressed [ Just "Mod+z", Just "Mod+Z" ] then
                Just ( Undid (hopFor env True), True )

            else if List.member pressed [ Just "Mod+y", Just "Mod+Y", Just "Mod+Shift+z", Just "Mod+Shift+Z" ] then
                Just ( Redid (hopFor env False), True )

            else if event.alt && not (event.ctrl || event.meta) then
                -- Alt alone is the browser's and the system's (Alt+ArrowLeft goes back, Alt+D
                -- to the address bar). A character typed with Option on a Mac reaches the
                -- clipboard box and starts editing from its `input` event (`proxyInput`).
                Nothing

            else if Stroke.textOf (Key event) /= Nothing then
                if editable then
                    -- a printable key starts editing with that key as the text
                    Just ( startedWith env ci key texts.own event.key, True )

                else
                    -- the focus is in the clipboard box: no key may type into it; the
                    -- status line says why the cell does not edit
                    Just ( Refused (columnAt ci env), True )

            else if event.key == "Enter" && (event.ctrl || event.meta) then
                -- Mod+Enter and Mod+Shift+Enter are no key of the grid: they are left to the
                -- page (a save shortcut of `Klar.Shortcut`, which skips a prevented key); in
                -- the clipboard box (a textarea) they type nothing
                Nothing

            else if pressed /= Nothing && pressed /= Just "Shift+Delete" && List.member event.key [ "Enter", "Backspace", "Delete", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Home", "End", "PageUp", "PageDown" ] then
                -- a key that goes nowhere, or does nothing on a read-only cell: in the clipboard
                -- box it would type or move the caret (and lose the selection a copy takes)
                Just ( NoOp, True )

            else
                Nothing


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
row, the last cell to the first; Shift goes back. Otherwise see `editKeyOutsideRange`.

The keys the text box keeps are heard too, and do nothing here: after the Enter that ended
the edit they come from a text box that is on its way out (`Struck`).

-}
editKeys : Env msg -> Int -> Int -> String -> Decoder ( msg, Bool )
editKeys env ri ci key =
    Internal.keyEvent
        |> Decode.andThen
            (\event ->
                case editKey env ri ci event of
                    Just ( action, prevent ) ->
                        struck env ci key { inText = True, atOnce = False, turn = env.state.turn } event action |> Decode.map (\msg -> ( msg, prevent ))

                    Nothing ->
                        if isTextBoxKey event then
                            struck env ci key { inText = True, atOnce = False, turn = env.state.turn } event NoOp |> Decode.map (\msg -> ( msg, False ))

                        else
                            Decode.fail "a key the text box keeps"
            )


{-| What a key does in the text box of a cell being edited, and whether the browser's own
default is prevented; `Nothing` for a key the text box keeps.
-}
editKey : Env msg -> Int -> Int -> Internal.KeyEvent -> Maybe ( Action, Bool )
editKey env ri ci event =
    let
        -- a range with no other cell to go to ends the edit on its own cell
        inRange maybeTarget =
            case maybeTarget of
                Just t ->
                    ( Cycled t env.outcome, True )

                Nothing ->
                    ( Committed Nothing env.outcome, True )
    in
    case ( env.range, keyName event ) of
        ( _, Nothing ) ->
            -- Alt+ArrowDown after a failed search asks for it again (`Retried`)
            if env.searchFailed && event.key == "ArrowDown" && not (event.ctrl || event.meta || event.shift) then
                Just ( Retried, True )

            else
                Nothing

        ( Just r, Just "Enter" ) ->
            Just (inRange (cycleIn env r True 1 ri ci))

        ( Just r, Just "Shift+Enter" ) ->
            Just (inRange (cycleIn env r True -1 ri ci))

        ( Just r, Just "Tab" ) ->
            Just (inRange (cycleIn env r False 1 ri ci))

        ( Just r, Just "Shift+Tab" ) ->
            Just (inRange (cycleIn env r False -1 ri ci))

        ( _, Just pressed ) ->
            editKeyOutsideRange env ri ci pressed


{-| The keys of the text box of a cell being edited. Tab and Shift+Tab at the ends
of the grid keep the text and leave the grid (the browser's Tab is not prevented).
With a range, Enter, Tab and their Shift keys keep the text and move inside the range
(`editKey`).
-}
editKeyOutsideRange : Env msg -> Int -> Int -> String -> Maybe ( Action, Bool )
editKeyOutsideRange env ri ci pressed =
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
                    ( Committed (Just t) env.outcome, True )

                Nothing ->
                    ( Committed Nothing env.outcome, True )

        next =
            editableFrom env 1 (ri * (lastCol + 1) + ci + 1)

        previous =
            editableFrom env -1 (ri * (lastCol + 1) + ci - 1)
    in
    case pressed of
        "Enter" ->
            Just (commitTo (orHere (target env (ri + 1) ci)))

        "Shift+Enter" ->
            Just (commitTo (orHere (target env (ri - 1) ci)))

        "Tab" ->
            Just
                (case next of
                    Just t ->
                        ( Committed (Just t) env.outcome, True )

                    Nothing ->
                        ( Committed Nothing env.outcome, False )
                )

        "Shift+Tab" ->
            Just
                (case previous of
                    Just t ->
                        ( Committed (Just t) env.outcome, True )

                    Nothing ->
                        ( Committed Nothing env.outcome, False )
                )

        "Escape" ->
            Just ( Cancelled, True )

        _ ->
            Nothing
