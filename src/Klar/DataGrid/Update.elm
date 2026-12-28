module Klar.DataGrid.Update exposing (normal, pinAll, record, stepped, update, writeBlock)

{-| The grid's update: what each message does to the state data. `Klar.DataGrid` wraps
the result in its opaque `State`. Internal; not part of the public API.
-}

import Browser.Dom as Dom
import Dict exposing (Dict)
import Klar.DataGrid.DomIds exposing (inputDomId)
import Klar.DataGrid.Focus exposing (edgeScroll, holdFocus, moveFocus, refocus, reveal)
import Klar.DataGrid.Layout exposing (first)
import Klar.DataGrid.Selection exposing (farCorner)
import Klar.DataGrid.Stroke as Stroke
import Klar.DataGrid.Types exposing (Action(..), Cell, Editing, Hop, KeyPress, Known, Outcome(..), Saying(..), Scope(..), StateData, Target, Write(..), Writes)
import Klar.DataGrid.Values exposing (setTyped, typedText)
import Klar.Internal as Internal
import Process
import Task


{-| One step, counted in `turn` when it changed what the keys do: which cell or text box
takes them, the range around it and the texts in the cells. The browser's own focus on a cell
(`Focused`) is not counted: the keys that follow it are pressed on that cell and name it.

A key pressed before the change is drawn waits for a focus event (`struckLate`). When the focus
stays in its cell none comes (a paste, a cut, another range, an edit ended on its own cell), so
`Woke` looks for such keys once the view is drawn.

-}
update : Action -> StateData -> ( StateData, Cmd Action )
update msg state =
    let
        ( next, cmd ) =
            acted msg state

        counted =
            case msg of
                Focused _ _ ->
                    False

                Struck _ _ ->
                    False

                Resumed _ ->
                    False

                Typed _ ->
                    -- the text box has this text already
                    False

                _ ->
                    place next /= place state || ( next.anchor, next.corner, next.typed ) /= ( state.anchor, state.corner, state.typed )
    in
    if counted then
        if next.cell /= state.cell then
            -- the view and the focus follow in one frame
            ( { next | turn = next.turn + 1, left = Nothing, around = Nothing }, cmd )

        else if next.editing == Nothing then
            ( { next | turn = next.turn + 1 }, Cmd.batch [ cmd, Task.perform (\_ -> Woke) Dom.getViewport ] )

        else
            ( { next | turn = next.turn + 1 }, cmd )

    else
        ( next, cmd )


{-| The cell or the text box that takes the keys.
-}
place : StateData -> ( Maybe Cell, Maybe Cell )
place s =
    ( s.cell, Maybe.map (\e -> { row = e.row, column = e.column }) s.editing )


acted : Action -> StateData -> ( StateData, Cmd Action )
acted msg state =
    let
        -- the text of the range lives for one view only (`clip`)
        s =
            case msg of
                Copying _ ->
                    state

                _ ->
                    { state | clip = Nothing }
    in
    case msg of
        Struck struck meaning ->
            (if struck.turn /= s.turn then
                struckLate struck meaning s

             else if struck.inText || List.isEmpty s.held then
                update meaning { s | held = [] }

             else
                -- other keys still wait: this one comes after them
                ( { s | held = s.held ++ [ struck.stroke ] }, refocus s )
            )
                |> Tuple.mapFirst (drawnAtOnce struck)

        Resumed reading ->
            -- the keys that waited, read by the view that has the focus now: they do what
            -- they do when pressed there, in their order
            if reading.reads /= s.reads then
                -- read already: a second focus event of the same view
                ( s, Cmd.none )

            else
                let
                    ( done, cmds ) =
                        List.foldl
                            (\action ( acc, before_ ) ->
                                update action acc |> Tuple.mapSecond (\cmd -> cmd :: before_)
                            )
                            ( { s | held = List.drop reading.count s.held, reads = s.reads + 1 }, [] )
                            reading.actions

                    next =
                        case reading.around of
                            Just _ ->
                                { done | around = reading.around }

                            Nothing ->
                                done
                in
                if place next /= place s then
                    ( next, Cmd.batch cmds )

                else if not (List.isEmpty next.held) then
                    -- the focus stays, so no event would read the rest: it comes again
                    ( next, Cmd.batch (refocus next :: cmds) )

                else if next.typed /= s.typed && next.turn == s.turn then
                    -- the text box holds the text only when it is drawn again
                    ( { next | turn = next.turn + 1 }, Cmd.batch cmds )

                else
                    ( next, Cmd.batch cmds )

        Woke ->
            if List.isEmpty s.held then
                ( s, Cmd.none )

            else
                ( s, refocus s )

        Reveal t arrival ->
            if s.cell == Just { row = t.row, column = t.column } then
                ( s, reveal s.id (Maybe.map (\e -> inputDomId s.id e.row e.column) s.editing) t arrival )

            else
                ( s, Cmd.none )

        Focused row column ->
            -- Another cell taking the focus ends an edit whose text box is gone (its
            -- row was filtered away; not every browser sends a blur for a removed box).
            case s.editing of
                Just e ->
                    if e.row == row && e.column == column then
                        -- the cell around the text box took the focus (`reveal`)
                        ( { s | cell = Just { row = row, column = column }, left = Nothing }, Internal.focus (inputDomId s.id row column) NoOp )

                    else
                        ( record OneCell e.row e.column (before e s.typed) (settle s.unreadable e s.typed) { s | cell = Just { row = row, column = column }, anchor = Nothing, editing = Nothing, held = [], left = Nothing, around = Nothing }, holdFocus s.id )

                Nothing ->
                    -- the focus that follows a Shift key or click already is the cell: the range stays
                    if s.cell == Just { row = row, column = column } then
                        -- the rows may be laid out around it now: the box, taken out and put back,
                        -- gets the focus in the same frame
                        ( { s | left = Nothing, around = Nothing }, holdFocus s.id )

                    else
                        ( { s | cell = Just { row = row, column = column }, anchor = Nothing, said = Nothing, held = [], left = Nothing, around = Nothing }, holdFocus s.id )

        Moved t ->
            let
                moved =
                    { s | cell = Just { row = t.row, column = t.column }, anchor = Nothing, said = Nothing, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) }
            in
            -- a move comes from a cell that is not being edited: an edit still open lost
            -- its text box with no blur (its row became read-only, `readOnlyWhen`), so it
            -- ends here as a blur would end it
            ( case s.editing of
                Just e ->
                    record OneCell e.row e.column (before e s.typed) (settle s.unreadable e s.typed) { moved | editing = Nothing }

                Nothing ->
                    moved
            , moveFocus s.id t
            )

        Extended from t ->
            ( { s
                | cell = Just { row = t.row, column = t.column }
                , anchor = Just from
                , corner = Nothing
                , said = Nothing
                , scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top)
              }
            , moveFocus s.id t
            )

        Boxed box ->
            -- the focus stays on its cell (inside the box), so nothing scrolls; the far
            -- corner is kept, as after Tab inside a range, and the status line says the size
            ( { s
                | cell = Just box.at
                , anchor = Just box.anchor
                , corner = Just box.far
                , said = Just { what = SaidSelected box.count, flip = nextFlip s }
              }
            , Cmd.none
            )

        DragNearEdge pointer ->
            case s.drag of
                Just _ ->
                    ( s, edgeScroll s.id pointer )

                Nothing ->
                    ( s, Cmd.none )

        Collapsed ->
            ( { s | anchor = Nothing }, Cmd.none )

        Escaped ->
            -- Escape ends the range and a drag going on (or the next cell entered would
            -- make the range again); a plain click's `Collapsed` comes after its own press
            -- and keeps the drag that press began
            ( { s | anchor = Nothing, drag = Nothing, fill = Nothing }, Cmd.none )

        Stretched far ->
            -- Shift+Arrow while Tab or Enter has put the focus inside the range: the far
            -- corner moves and the focus stays (the view sends this only when the new box
            -- still holds the focused cell)
            ( { s | corner = Just far, said = Nothing }, Cmd.none )

        Cycled t outcome ->
            -- Tab or Enter inside a range: the focus moves, the box stays (its far corner
            -- is kept); an edit on the way is committed, as Tab and Enter commit
            let
                moved =
                    { s
                        | cell = Just { row = t.row, column = t.column }
                        , corner = farCorner s
                        , said = Nothing
                        , scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top)
                    }
            in
            ( case s.editing of
                Just e ->
                    commitEdit outcome e moved

                Nothing ->
                    moved
            , moveFocus s.id t
            )

        Pressed press ->
            -- a new press (or a touch that became a scroll) ends a fill drag too
            ( { s | drag = press.drag, tap = press.tap, fill = Nothing, held = [] }, Cmd.none )

        Released ->
            ( { s | drag = Nothing }, Cmd.none )

        FillPressed at ->
            -- the status line keeps what it said until the fill is done
            ( { s | fill = Just at, drag = Nothing, tap = Nothing }, Cmd.none )

        FillOver over ->
            case s.fill of
                Just _ ->
                    ( { s | fill = Just over }, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        Filled result ->
            -- the drag let go (`Just`: the cells it fills) or cancelled (Escape: `Nothing`)
            case ( s.fill, s.editing, result ) of
                ( Just _, Nothing, Just f ) ->
                    let
                        done =
                            writeBlock Fill f.writes { s | fill = Nothing }
                    in
                    ( { done | anchor = Just f.anchor, corner = Just f.corner }, Cmd.none )

                _ ->
                    ( { s | fill = Nothing }, Cmd.none )

        FilledDown result ->
            -- a double click on the fill handle (no drag: the clicks' own presses started
            -- and ended one, or left it to the next press); `Nothing`: nothing beside it
            case ( s.editing, result ) of
                ( Nothing, Just f ) ->
                    let
                        done =
                            writeBlock Fill f.writes { s | fill = Nothing }
                    in
                    ( { done | anchor = Just f.anchor, corner = Just f.corner }, Cmd.none )

                _ ->
                    ( { s | fill = Nothing }, Cmd.none )

        Scrolled top ->
            ( { s | scroll = max 0 top }, Cmd.none )

        Started start outcome ->
            let
                { row, column, own } =
                    start
            in
            case s.editing of
                Just e ->
                    if e.row == row && e.column == column then
                        -- a second start of the same edit (a double click is two): it goes on
                        ( s, Cmd.none )

                    else
                        -- the open edit lost its text box without a blur (its row went
                        -- away): it is done, as a blur would have done it, and one undo step
                        beginEdit row column start.text own (commitEdit outcome e s)

                Nothing ->
                    -- a cell still searched after its edit ended keeps the option the
                    -- answer gave it before the new edit takes the search
                    beginEdit row column start.text own (pinOutcome outcome s)

        Typed typed ->
            case ( s.editing, typed.turn == s.turn ) of
                ( Just e, True ) ->
                    if typed.searched then
                        ( { s | typed = setTyped e.row e.column (Just typed.text) s.typed, wait = s.wait + 1 }, pause (s.wait + 1) )

                    else
                        ( { s | typed = setTyped e.row e.column (Just typed.text) s.typed }, Cmd.none )

                _ ->
                    -- a text box on its way out, or one that does not hold the keys that
                    -- waited yet: the key itself was heard (`struckLate`)
                    ( s, Cmd.none )

        Settle n ->
            case s.editing of
                Just e ->
                    if n == s.wait then
                        ( { s | searched = Just { row = e.row, column = e.column, text = Maybe.withDefault "" (typedText e.row e.column s.typed) } }, Cmd.none )

                    else
                        ( s, Cmd.none )

                Nothing ->
                    ( s, Cmd.none )

        Retried ->
            -- the search is asked for again: `query` goes away for one update and comes
            -- back with the same text, so the application sees it change
            case s.editing of
                Just _ ->
                    ( { s | searched = Nothing, wait = s.wait + 1 }, Task.perform (\_ -> Settle (s.wait + 1)) (Task.succeed ()) )

                Nothing ->
                    ( s, Cmd.none )

        Committed destination outcome ->
            case ( s.editing, destination ) of
                ( Nothing, _ ) ->
                    ( s, Cmd.none )

                ( Just e, Just t ) ->
                    ( commitEdit outcome e { s | anchor = Nothing, cell = Just { row = t.row, column = t.column }, scroll = Maybe.withDefault s.scroll (Maybe.map .offset t.top) }
                    , moveFocus s.id t
                    )

                ( Just e, Nothing ) ->
                    ( commitEdit outcome e s, Cmd.none )

        Cancelled ->
            case s.editing of
                Just e ->
                    ( { s | editing = Nothing, typed = setTyped e.row e.column e.before s.typed, searched = Nothing }
                    , holdFocus s.id
                    )

                Nothing ->
                    ( s, Cmd.none )

        Cleared cell ->
            ( record OneCell
                cell.row
                cell.column
                s.typed
                (setTyped cell.row
                    cell.column
                    (if cell.own == "" then
                        Nothing

                     else
                        Just ""
                    )
                    s.typed
                )
                (leftEmpty [ cell ] { s | cell = Just { row = cell.row, column = cell.column }, anchor = Nothing })
            , Cmd.none
            )

        Undid hop ->
            hopped True hop s

        Redid hop ->
            hopped False hop s

        Wrote how writes ->
            case s.editing of
                Just _ ->
                    ( s, Cmd.none )

                Nothing ->
                    ( writeBlock how
                        writes
                        (if how == Clear then
                            leftEmpty writes.cells s

                         else
                            s
                        )
                    , Cmd.none
                    )

        Copying rangeText ->
            ( { s | clip = Just rangeText, rounds = s.rounds + 1 }, Cmd.none )

        Copied cells ->
            ( { s | said = Just { what = SaidCopy cells, flip = nextFlip s } }, Cmd.none )

        TooMany cells ->
            ( { s | said = Just { what = SaidTooMany cells, flip = nextFlip s } }, Cmd.none )

        Refused column ->
            ( { s | said = Just { what = SaidReadOnly column, flip = nextFlip s }, tap = Nothing }, Cmd.none )

        Restored ->
            ( { s | rounds = s.rounds + 1 }, Cmd.none )

        ToFoot domId ->
            -- the footer is no part of the state: the focused cell (the Tab stop) stays,
            -- and ArrowUp there goes back to the last row
            ( { s | anchor = Nothing, said = Nothing }, Internal.focus domId NoOp )

        NoOp ->
            ( s, Cmd.none )


{-| A key pressed on a view older than the state: the user typed on before the page was
drawn. In the cell whose edit just started, text (and Backspace) goes on in the text, as
it would in the text box; every other key waits until the focus has arrived, where the
view reads it as if it was pressed there (`Resumed`), so Enter ends the edit and the
digits after it land in the next cell. A held-down arrow does not queue up: its repeats
are dropped.
-}
struckLate : KeyPress -> Action -> StateData -> ( StateData, Cmd Action )
struckLate struck meaning s =
    let
        inTheEdit =
            List.isEmpty s.held && Maybe.map (\e -> { row = e.row, column = e.column }) s.editing == Just { row = struck.row, column = struck.column }

        writing =
            if inTheEdit then
                Stroke.write struck.stroke (Maybe.withDefault "" (typedText struck.row struck.column s.typed))

            else
                Nothing
    in
    case writing of
        Just written ->
            ( { s | typed = setTyped struck.row struck.column (Just written) s.typed, wait = s.wait + 1 }
            , pause (s.wait + 1)
            )

        Nothing ->
            if inTheEdit && struck.inText then
                -- its text box is drawn and has the focus: only the text in it is behind
                update meaning s

            else if struck.repeats && Stroke.textOf struck.stroke == Nothing then
                ( s, Cmd.none )

            else
                ( { s | held = s.held ++ [ struck.stroke ] }, Cmd.none )


{-| A key drawn at once (`KeyPress.around`) may have found the state gone on to another cell, or
sent it there, while the focus is still where the key was pressed: that cell keeps it, and the
rows their places, until the focus follows.
-}
drawnAtOnce : KeyPress -> StateData -> StateData
drawnAtOnce struck s =
    let
        here =
            { row = struck.row, column = struck.column }
    in
    if struck.around == Nothing || s.cell == Nothing || (s.cell == Just here && struck.around == Just struck.row) then
        s

    else if s.cell == Just here then
        { s | around = struck.around }

    else
        { s | left = Just here, around = struck.around }


{-| A block of cells written at once (a paste, a cut, a range emptied, a fill), as one
undo step, and the status line says how many.
-}
writeBlock : Write -> Writes -> StateData -> StateData
writeBlock how writes s =
    let
        next =
            List.foldl (\c acc -> setTyped c.row c.column c.text acc) s.typed writes.cells

        -- the `serverChoice` cells written keep the option their text named
        recorded =
            record (Cells how writes.done) writes.at.row writes.at.column s.typed next (pinAll writes.pins { s | rounds = s.rounds + 1 })
    in
    { recorded | said = Just { what = SaidWrite how { done = writes.done, total = writes.total }, flip = nextFlip s } }


{-| Emptying a cell answers a problem the server found in it (`rejected`) also when the
cell was empty already, as the cells of an import that hold an unread text are: the user
says that it is to be empty. Such a problem would otherwise show for as long as the cell is.
-}
leftEmpty : List { a | row : String, column : String } -> StateData -> StateData
leftEmpty cells s =
    let
        forget cell =
            Dict.update cell.row (Maybe.map (Dict.filter (\column found -> column /= cell.column || found.shown /= "")))
    in
    if Dict.isEmpty s.server then
        s

    else
        { s | server = List.foldl forget s.server cells }


{-| Every other announcement ends differently, so the same words are read again.
-}
nextFlip : StateData -> Bool
nextFlip s =
    not (Maybe.map .flip s.said |> Maybe.withDefault False)


{-| The typed text as it was when the edit began.
-}
before : Editing -> Dict String (Dict String String) -> Dict String (Dict String String)
before e typed =
    setTyped e.row e.column e.before typed


{-| Write `next` as the typed text and, if it differs from `previous`, keep `previous` as a
step that touched this cell. A new step forgets what could be redone.
-}
record : Scope -> String -> String -> Dict String (Dict String String) -> Dict String (Dict String String) -> StateData -> StateData
record scope row column previous next s =
    if previous == next then
        { s | typed = next }

    else
        { s | typed = next, past = List.take historyLimit ({ typed = previous, cell = { row = row, column = column }, scope = scope } :: s.past), future = [], said = Nothing }


historyLimit : Int
historyLimit =
    100


hopped : Bool -> Maybe Hop -> StateData -> ( StateData, Cmd Action )
hopped undoing hop s =
    case hop of
        Just h ->
            stepped undoing h.skip (Just h.target) s

        Nothing ->
            ( s, Cmd.none )


{-| Undo (`True`) or redo one step, after dropping `skip` steps (their row is gone), and
move the focus to the cell it changed. Nothing to do, or a cell being edited (the text box
has its own undo), changes nothing.
-}
stepped : Bool -> Int -> Maybe Target -> StateData -> ( StateData, Cmd Action )
stepped undoing skip maybeTarget s =
    let
        ( from, to ) =
            if undoing then
                ( List.drop skip s.past, s.future )

            else
                ( List.drop skip s.future, s.past )
    in
    case ( s.editing, from ) of
        ( Nothing, step :: rest ) ->
            let
                other =
                    { typed = s.typed, cell = step.cell, scope = step.scope }

                next =
                    if undoing then
                        { s | past = rest, future = other :: to }

                    else
                        { s | future = rest, past = other :: to }

                cell =
                    case maybeTarget of
                        Just t ->
                            { row = t.row, column = t.column }

                        Nothing ->
                            step.cell
            in
            ( { next
                | typed = step.typed
                , cell = Just cell
                , anchor = Nothing
                , said = Just { what = SaidStep { undone = undoing, cell = cell, scope = step.scope }, flip = nextFlip s }
              }
            , case maybeTarget of
                Just t ->
                    moveFocus s.id t

                Nothing ->
                    Cmd.none
            )

        _ ->
            ( s, Cmd.none )


beginEdit : String -> String -> String -> String -> StateData -> ( StateData, Cmd Action )
beginEdit row column startText own s =
    ( { s
        | cell = Just { row = row, column = column }

        -- an edit of the focused cell keeps the range: its Enter and Tab move inside it
        , anchor =
            if s.cell == Just { row = row, column = column } then
                s.anchor

            else
                Nothing
        , tap = Nothing
        , editing = Just { row = row, column = column, before = typedText row column s.typed, own = own }
        , said = Nothing
        , typed = setTyped row column (Just startText) s.typed

        -- the search follows the text the edit starts with at once (`query`)
        , searched = Just { row = row, column = column, text = startText }
        , wait = s.wait + 1
      }
    , Internal.focus (inputDomId s.id row column) NoOp
    )


{-| An edit ends with its text kept (Enter, Tab, a move inside a range, leaving the
text box): one undo step. A `serverChoice` cell keeps the option its text named as a
pin; a text no option named yet stays searched (`query`) until the next edit starts,
so a text committed before the pause is still searched for.
-}
commitEdit : Outcome -> Editing -> StateData -> StateData
commitEdit outcome e s =
    let
        typed =
            settle s.unreadable e s.typed

        final =
            typedText e.row e.column typed

        -- the outcome was worked out by the last view, which may be older than the
        -- last typed text (a fast Enter right after typing): an option picked for
        -- another text does not count, the cell stays searched with its final text
        current =
            case outcome of
                Picked k ->
                    if Maybe.map normal final == Just (normal k.text) then
                        outcome

                    else
                        Unpicked

                _ ->
                    outcome

        searched =
            case current of
                Unpicked ->
                    final |> Maybe.map (\written -> { row = e.row, column = e.column, text = written })

                _ ->
                    Nothing

        ended =
            pinOutcome current { s | editing = Nothing }
    in
    record OneCell e.row e.column (before e s.typed) typed { ended | searched = searched }


pinOutcome : Outcome -> StateData -> StateData
pinOutcome outcome s =
    case outcome of
        Picked k ->
            pinAll [ k ] s

        _ ->
            s


{-| How long the text of a cell being edited must stay still before `query` follows
it (as `Autocomplete.query`).
-}
pause : Int -> Cmd Action
pause n =
    Process.sleep 300 |> Task.perform (\_ -> Settle n)


{-| An edit that ends with the row's own text leaves nothing typed: the cell shows
the row's value again, and follows it when the application refreshes the row.
-}
settle : Dict String (Dict String { text : String, problem : String }) -> Editing -> Dict String (Dict String String) -> Dict String (Dict String String)
settle unreadable e typed =
    let
        hasUnreadable =
            (Dict.get e.row unreadable |> Maybe.andThen (Dict.get e.column)) /= Nothing
    in
    if not hasUnreadable && typedText e.row e.column typed == Just e.own then
        setTyped e.row e.column Nothing typed

    else
        typed


{-| Keeps the options these cells were resolved to.
-}
pinAll : List Known -> StateData -> StateData
pinAll known s =
    { s
        | pins =
            List.foldl
                (\k pins ->
                    Dict.insert k.row
                        (Dict.insert k.column { text = k.text, key = k.key, label = k.label } (Maybe.withDefault Dict.empty (Dict.get k.row pins)))
                        pins
                )
                s.pins
                known
    }


normal : String -> String
normal value =
    String.toLower (String.trim value)
