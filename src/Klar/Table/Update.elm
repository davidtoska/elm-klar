module Klar.Table.Update exposing (..)

{-| Table state transitions and their focus, debounce, scrolling and download commands.
-}

import Browser.Dom as Dom
import Dict exposing (Dict)
import File.Download as Download
import Klar.Internal as Internal
import Klar.Internal.KeyBindings as KeyBindings
import Klar.Internal.Window as Window
import Klar.Menu as Menu
import Klar.Menu.Core as MenuCore
import Klar.Overlay.Focus as Focus
import Klar.Sortable.Machine as Machine
import Klar.Sortable.Order as SortableOrder
import Klar.Sortable.Session as Session
import Klar.Table.DomIds exposing (bulkDomId, columnMenuDomId, filterInputId, popupDomId, resizeDomId, rowDomId, scrollDomId, triggerDomId)
import Klar.Table.Filter exposing (activeDrafts, choicesOf, toFilter)
import Klar.Table.Identity exposing (lookup, toggled)
import Klar.Table.Resize as Resize
import Klar.Table.Selection exposing (dropAllMatchingOf, pick, selection)
import Klar.Table.State exposing (density, filters, page, pageSize, search, sort)
import Klar.Table.Types exposing (Addressed(..), Bound(..), ColumnDragStart, Direction(..), Draft(..), Model, Msg(..), Picked(..), Popup(..), State(..))
import Process
import Set exposing (Set)
import Task


{-| The control in a row that had the focus, by its id. A row has the id of its place, so
after a move that id is another row's: the view finds the row itself by its key.
-}
movedControl : String -> String -> List String
movedControl tableId element =
    if element == "" || String.startsWith (tableId ++ "-row-") element then
        []

    else
        [ element ]


{-| Focuses the first of these that is on the page; nothing happens when none is (the row
has left the table, and the application says where the focus goes).
-}
focusAgain : List String -> Task.Task Dom.Error ()
focusAgain ids =
    case ids of
        first :: rest ->
            Dom.focus first |> Task.onError (\_ -> focusAgain rest)

        [] ->
            Task.succeed ()


focus : State id -> Cmd Msg
focus (State model) =
    Internal.focus (scrollDomId model.id) NoOp


{-| The public `update`: a message with the id of this table goes to `update`, and
its commands come back with the same id; any other is dropped with no change. A
message of another table, of an older table on the same page, or of another
component that elm/virtual-dom routed here (see `Types.Addressed`) does nothing.
-}
receive : Addressed -> State id -> ( State id, Cmd Addressed )
receive (Addressed tableId msg) ((State model) as state) =
    -- The order matters: `==` compiles to _Utils_eq(x, y), which walks x. x must be
    -- the known string; a foreign value's first field (a function, a nested object,
    -- a Dict) would make _Utils_eq throw. A foreign value whose first field is
    -- exactly this id still gets through: the guard is best-effort.
    if model.id == tableId then
        update msg state |> Tuple.mapSecond (address model.id)

    else
        ( state, Cmd.none )


{-| The commands of a table, with its id on their messages.
-}
address : String -> Cmd Msg -> Cmd Addressed
address tableId =
    Cmd.map (Addressed tableId)


update : Msg -> State id -> ( State id, Cmd Msg )
update msg (State model) =
    let
        ( next, cmd ) =
            step msg model
    in
    -- sorting and searching start at the top of a table that scrolls
    if model.scroll > 0 && next.scroll == 0 then
        ( State next, Cmd.batch [ cmd, scrollTo model.id 0 ] )

    else
        ( State next, cmd )


{-| A refusal against the selection the model has now, counted on from the last.
-}
refusedNow : Model -> Maybe { against : Picked, round : Int }
refusedNow model =
    Just
        { against = model.selection
        , round =
            case model.refusal of
                Just last ->
                    last.round + 1

                Nothing ->
                    0
        }


{-| The number of picked rows; after "select all matching" more than any limit.
-}
pickedCount : Picked -> Int
pickedCount picked =
    case picked of
        Picked keys ->
            Set.size keys

        AllPicked _ ->
            maxInt


maxInt : Int
maxInt =
    2147483647


{-| Scrolls the scroll area to this offset, and then focuses the row. In that order:
focus in a row that is out of view makes the browser scroll, and the window of
drawn rows then moves a second time while the row has the focus. The row is drawn
already (the offset is in the model), and when it gets the focus it is in view.
-}
scrollThenFocus : String -> Float -> String -> Cmd Msg
scrollThenFocus tableId top rowDomIdValue =
    Dom.getViewportOf (scrollDomId tableId)
        |> Task.andThen (\viewport -> Dom.setViewportOf (scrollDomId tableId) viewport.viewport.x top)
        |> Task.andThen (\_ -> Dom.focus rowDomIdValue |> Task.onError (\_ -> Dom.focus (scrollDomId tableId)))
        |> Task.attempt (\_ -> NoOp)


{-| Scrolls the table's scroll area to this offset from the top, keeping its
horizontal position.
-}
scrollTo : String -> Float -> Cmd Msg
scrollTo tableId top =
    Dom.getViewportOf (scrollDomId tableId)
        |> Task.andThen (\viewport -> Dom.setViewportOf (scrollDomId tableId) viewport.viewport.x top)
        |> Task.attempt (\_ -> NoOp)


step : Msg -> Model -> ( Model, Cmd Msg )
step msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        SortsPruned sortable inner ->
            step inner { model | sort = List.filter (\( colId, _ ) -> List.member colId sortable) model.sort }

        SelectionLimited most inner ->
            -- One check for every way to select (a checkbox, Space, Shift ranges,
            -- Ctrl+A, the header checkbox): a change that adds rows past the limit
            -- is refused as a whole, and the rest of the message (focus, the row
            -- that has the tab stop) still happens.
            let
                ( next, cmd ) =
                    step inner model

                refused =
                    case next.selection of
                        Picked keys ->
                            Set.size keys > most && Set.size keys > pickedCount model.selection

                        AllPicked _ ->
                            next.selection /= model.selection
            in
            ( if refused then
                { next | selection = model.selection, anchor = model.anchor, refusal = refusedNow model }

              else
                next
            , Cmd.map (SelectionLimited most) cmd
            )

        SelectionRefused ->
            ( { model | refusal = refusedNow model }, Cmd.none )

        SortClicked colId multi ->
            ( { model | sort = nextSort multi colId model.sort, page = 1, activeRow = 0, scroll = 0, settled = 0 }, Cmd.none )

        PageChanged n ->
            ( { model | page = max 1 n, activeRow = 0, scroll = 0, settled = 0, rowMenu = Nothing }, Cmd.none )

        PageSizeChanged size ->
            let
                newSize =
                    max 1 size

                firstIndex =
                    (max 1 model.page - 1) * model.pageSize
            in
            ( { model | pageSize = newSize, page = firstIndex // newSize + 1, activeRow = 0, scroll = 0, settled = 0 }, Cmd.none )

        SearchChanged value delay ->
            schedule delay { model | searchInput = value }

        FilterTextChanged colId value delay ->
            schedule delay { model | inputs = Dict.insert colId (TextDraft value) model.inputs }

        FilterRangeChanged colId isFrom lang value delay ->
            let
                ( from, to ) =
                    case Dict.get colId model.inputs of
                        Just (RangeDraft a b) ->
                            ( a, b )

                        _ ->
                            ( Typed lang "", Typed lang "" )

                next =
                    if isFrom then
                        RangeDraft (Typed lang value) to

                    else
                        RangeDraft from (Typed lang value)
            in
            schedule delay { model | inputs = Dict.insert colId next model.inputs }

        FilterChoiceToggled colId value checked ->
            let
                current =
                    choicesOf colId model.inputs

                next =
                    if checked then
                        Set.insert value current

                    else
                        Set.remove value current
            in
            ( commit { model | inputs = Dict.insert colId (ChoiceDraft next) model.inputs }, Cmd.none )

        FilterChoicesSet colId values ->
            -- "Select all" and "Clear" disable themselves: focus moves into the list
            ( commit { model | inputs = Dict.insert colId (ChoiceDraft (Set.fromList values)) model.inputs }
            , focusFirst [ filterInputId model.id colId "search", filterInputId model.id colId "option-0" ]
            )

        OptionQueryChanged value ->
            ( { model | optionQuery = value }, Cmd.none )

        FilterCleared colId ->
            afterClear (Just colId) model (commit { model | inputs = Dict.remove colId model.inputs })

        FiltersCleared ->
            afterClear Nothing model (commit { model | inputs = Dict.empty })

        AllCleared ->
            afterClear Nothing model (commit { model | inputs = Dict.empty, searchInput = "" })

        Debounced n ->
            if n == model.debounce then
                ( commit model, Cmd.none )

            else
                ( model, Cmd.none )

        PopupOpened popup focusIds ->
            ( { model | popup = popup, optionQuery = "" }
            , focusFirst (focusIds ++ [ popupDomId model.id popup ])
            )

        PopupClosed ->
            ( { model | popup = NoPopup }
            , if model.popup == NoPopup then
                Cmd.none

              else
                Internal.focus (triggerDomId model.id model.popup) NoOp
            )

        PopupLeft ->
            ( { model | popup = NoPopup }, Cmd.none )

        RowMenu key menuId fallback menuMsg ->
            let
                current =
                    case model.rowMenu of
                        Just ( openKey, menu ) ->
                            if openKey == key then
                                menu

                            else
                                Menu.init menuId

                        Nothing ->
                            Menu.init menuId

                ( next, cmd ) =
                    Menu.update menuMsg current

                closed =
                    Menu.isOpen current && not (Menu.isOpen next)
            in
            ( { model
                | rowMenu =
                    if Menu.isOpen next then
                        Just ( key, next )

                    else
                        Nothing
              }
            , Cmd.batch
                [ Cmd.map (RowMenu key menuId fallback) cmd

                -- The menu gives focus back to its button. When the action
                -- removed the row (a delete, a status that no longer matches
                -- the filter) the button is gone: the row that took its place,
                -- or the table, gets focus instead of the page.
                , if closed then
                    focusFirst fallback

                  else
                    Cmd.none
                ]
            )

        ColumnMenu colId menuMsg ->
            let
                current =
                    case model.columnMenu of
                        Just ( openId, menu ) ->
                            if openId == colId then
                                menu

                            else
                                Menu.init (columnMenuDomId model.id colId)

                        Nothing ->
                            Menu.init (columnMenuDomId model.id colId)

                ( next, cmd ) =
                    Menu.update menuMsg current
            in
            ( { model
                | columnMenu =
                    if Menu.isOpen next then
                        Just ( colId, next )

                    else
                        Nothing
              }
            , Cmd.map (ColumnMenu colId) cmd
            )

        ColumnSorted colId direction ->
            ( { model | sort = [ ( colId, direction ) ], page = 1, activeRow = 0, scroll = 0, settled = 0 }, Cmd.none )

        ColumnsOrdered order ->
            ( { model | order = order }, Cmd.none )

        ColumnShifted colId order domId ->
            -- the header cells are not keyed: focus the control of the moved column again
            ( { model | order = order, headStop = Just colId, movedColumn = Just colId }
            , Internal.focus domId NoOp
            )

        ColumnDragPressed start machineMsg ->
            if model.resizing /= Nothing then
                ( model, Cmd.none )

            else
                let
                    ( drag, cmd ) =
                        Machine.update machineMsg model.columnDrag
                in
                ( { model | columnDrag = drag, dragStart = Just start, edgeLoop = Nothing }, Cmd.map ColumnDrag cmd )

        ColumnDrag machineMsg ->
            columnDragged machineMsg model

        ColumnEdgeTick serial ->
            edgeTicked serial model

        ColumnEdgeScrolled serial moved ->
            edgeScrolled serial moved model

        ColumnPinned colId choice order ->
            -- pinning moves the column, and its menu button goes with it: it keeps the focus
            ( { model
                | pins =
                    -- a pin like the declared one is no override
                    case choice of
                        Just pin ->
                            Dict.insert colId pin model.pins

                        Nothing ->
                            Dict.remove colId model.pins
                , order = order
                , columnMenu = Nothing
              }
            , Internal.focus (Menu.triggerId (Menu.init (columnMenuDomId model.id colId))) NoOp
            )

        ColumnHidden colId next ->
            -- the column's menu button goes with it: the next column's takes the focus
            ( { model | visibility = Dict.insert colId False model.visibility, columnMenu = Nothing }
            , case next of
                Just nextId ->
                    Internal.focus (Menu.triggerId (Menu.init (columnMenuDomId model.id nextId))) NoOp

                Nothing ->
                    Internal.focus (scrollDomId model.id) NoOp
            )

        RowMenuOpened key menuId fallback ->
            -- Shift+F10 or the menu key on a row: the same as its "more" button.
            -- The focused row is in view, so the menu opens on its first item
            -- without first focusing the trigger (Menu.open's reveal would
            -- scroll a wide table sideways to the sticky actions column).
            let
                ( opened, cmd ) =
                    MenuCore.openWith MenuCore.FirstItem (Menu.init menuId)
            in
            ( { model | rowMenu = Just ( key, opened ) }
            , Cmd.map (RowMenu key menuId fallback) cmd
            )

        RowSelected key checked ->
            ( { model | selection = pick [ key ] checked model.selection, anchor = Just key }, Cmd.none )

        RangeSelected keys checked target ->
            -- Shift: the rows from the anchor to this one get the state of this one
            ( { model | selection = pick keys checked model.selection, anchor = Just target }, Cmd.none )

        SelectionExtended extension focusMsg ->
            step focusMsg
                { model
                    | selection = pick extension.select True (pick extension.deselect False model.selection)
                    , anchor = Just extension.anchor
                }

        RowsSelected keys checked ->
            ( { model | selection = pick keys checked model.selection }, Cmd.none )

        MatchingSelected keys ->
            -- "Select all N matching" is replaced by a note: focus goes to the bar
            ( { model | selection = pick keys True model.selection }, Internal.focus (bulkDomId model.id) NoOp )

        AllMatchingPicked ->
            ( { model | selection = AllPicked Set.empty }, Internal.focus (bulkDomId model.id) NoOp )

        SelectionCleared focusId ->
            ( { model | selection = Picked Set.empty }, Internal.focus focusId NoOp )

        ExpandToggled key ->
            ( { model | expanded = toggled key model.expanded }, Cmd.none )

        GroupToggled key ->
            -- activeRow is kept: a toggle from the keyboard comes from the group row
            -- itself, and rows below it come and go (the table falls back to the first
            -- row when the index is past the end)
            ( { model | collapsedGroups = toggled key model.collapsedGroups }, Cmd.none )

        GroupCollapsedAway target ->
            ( { model
                | collapsedGroups = Set.insert target.key model.collapsedGroups
                , page = max 1 target.page
                , activeRow = max 0 target.row
                , scroll = 0
                , settled = 0
                , rowMenu = Nothing
              }
            , Internal.focus (rowDomId model.id (max 0 target.row)) NoOp
            )

        DensityChanged value ->
            ( { model | density = value }, Cmd.none )

        ColumnToggled colId visible ->
            ( { model | visibility = Dict.insert colId visible model.visibility }, Cmd.none )

        ColumnsReset ->
            ( { model | visibility = Dict.empty }, Cmd.none )

        ResizeStarted colId minWidth touch fromStart x width ->
            ( { model
                | resizing =
                    Just
                        { column = colId
                        , startX = x
                        , startWidth = width
                        , minWidth = minWidth
                        , touch = touch
                        , fromStart = fromStart
                        , moved = False
                        , before = Dict.get colId model.widths
                        }
              }
            , Internal.focus (resizeDomId model.id colId) NoOp
            )

        ResizeMoved x ->
            case model.resizing of
                Just drag ->
                    ( { model
                        | widths =
                            Dict.insert drag.column
                                (Resize.dragged drag.minWidth
                                    drag.startWidth
                                    (if drag.fromStart then
                                        drag.startX - x

                                     else
                                        x - drag.startX
                                    )
                                )
                                model.widths
                        , resizing = Just { drag | moved = True }
                      }
                    , Cmd.none
                    )

                Nothing ->
                    ( model, Cmd.none )

        ResizeEnded ->
            ( { model | resizing = Nothing }, Cmd.none )

        ResizeCancelled ->
            case model.resizing of
                Just drag ->
                    ( { model | widths = Resize.setWidth drag.column drag.before model.widths, resizing = Nothing }, Cmd.none )

                Nothing ->
                    ( model, Cmd.none )

        ColumnResized colId value ->
            ( { model | widths = Resize.setWidth colId value model.widths }, Cmd.none )

        RowFocused index key ->
            if index == model.activeRow then
                ( { model | focusedKey = key }, Cmd.none )

            else
                ( { model | activeRow = index, focusedKey = key, recentKeys = KeyBindings.nothingRecent }, Cmd.none )

        FocusTaken element ->
            -- New data moved the row, and the browser takes the focus from an element that is
            -- moved. Look first, as `Klar.WorkQueue` does: focus that the application or a
            -- closing menu sent somewhere in the same update stays there.
            ( { model | moved = Just element }
            , Focus.look model.id (focusAgain (movedControl model.id element)) NoOp
            )

        FocusOnNothing row ->
            case model.moved of
                Just element ->
                    ( { model | moved = Nothing }
                    , Task.attempt (\_ -> NoOp)
                        (focusAgain (movedControl model.id element ++ List.filterMap identity [ row ]))
                    )

                Nothing ->
                    ( model, Cmd.none )

        KeysHeard recent ->
            ( { model | recentKeys = recent }, Cmd.none )

        HeadFocused colId ->
            if model.headStop == Just colId then
                ( model, Cmd.none )

            else
                ( { model | headStop = Just colId }, Cmd.none )

        HeadMoved colId domId ->
            ( { model | headStop = Just colId }, Internal.focus domId NoOp )

        FocusRow index domId ->
            ( { model | activeRow = index, recentKeys = KeyBindings.nothingRecent }, Internal.focus domId NoOp )

        FocusVirtualRow index domId geometry ->
            -- the row may not be drawn yet: scroll first, so that it is when focus arrives
            let
                top =
                    Window.scrollToRow geometry model.scroll index
            in
            ( { model | activeRow = index, scroll = top, recentKeys = KeyBindings.nothingRecent }
            , scrollThenFocus model.id top domId
            )

        Scrolled top ->
            ( { model | scroll = max 0 top }, Cmd.none )

        BlockScrolled top height ->
            -- the blocks are asked when scrolling comes to rest, not for every offset
            -- the thumb passes on its way
            let
                timer =
                    model.settleTimer + 1
            in
            ( { model | scroll = max 0 top, viewport = max 0 height, settleTimer = timer }
            , Process.sleep 120 |> Task.perform (\_ -> ScrollSettled timer)
            )

        ScrollSettled timer ->
            if timer == model.settleTimer then
                ( { model | settled = model.scroll }, Cmd.none )

            else
                ( model, Cmd.none )

        RetryClicked ->
            -- "Try again" is replaced by skeleton rows while the answer is on
            -- its way: focus waits on the table instead of falling to the page
            ( model, Internal.focus (scrollDomId model.id) NoOp )

        FirstPageClicked ->
            -- the same for "Go to the first page" in the empty page: rows replace it
            ( { model | page = 1, activeRow = 0, scroll = 0, settled = 0, rowMenu = Nothing }, Internal.focus (scrollDomId model.id) NoOp )

        ExportClicked filename csv ->
            -- a byte order mark first, so that Excel reads æ, ø and å as UTF-8
            ( { model | popup = NoPopup }
            , Cmd.batch
                [ Download.string filename "text/csv;charset=utf-8" ("\u{FEFF}" ++ csv)
                , if model.popup == NoPopup then
                    Cmd.none

                  else
                    Internal.focus (triggerDomId model.id model.popup) NoOp
                ]
            )


{-| A step of a header drag. When the press becomes a drag the column's header
control takes the focus (Escape is read on the table, and a press on a label leaves
the focus nowhere). A drop that moved the column writes the new order, makes the
column the Tab stop of the header row, says where it is now (the live text of
Alt+Shift+Arrow) and focuses its control again: the header cells are not keyed, so
the element that had the focus now shows another column.
-}
columnDragged : Machine.Msg -> Model -> ( Model, Cmd Msg )
columnDragged machineMsg model =
    let
        ( drag, cmd ) =
            Machine.update machineMsg model.columnDrag

        control =
            Maybe.map .control model.dragStart |> Maybe.withDefault ""

        lifted state =
            Maybe.map .lifted state.session |> Maybe.withDefault False

        kept =
            if drag.session == Nothing then
                Nothing

            else
                model.dragStart
    in
    case ( drag.drops > model.columnDrag.drops, drag.last, model.dragStart ) of
        ( True, Just landing, Just start ) ->
            ( { model
                | columnDrag = drag
                , dragStart = Nothing
                , order = droppedOrder landing start.columns
                , headStop = Just landing.key
                , movedColumn = Just landing.key
                , edgeLoop = Nothing
              }
            , Cmd.batch [ Cmd.map ColumnDrag cmd, Internal.focus control NoOp ]
            )

        _ ->
            let
                starts =
                    autoScrollStarts machineMsg drag kept model.edgeLoop

                next =
                    { model
                        | columnDrag = drag
                        , dragStart = kept
                        , edgeLoop =
                            if starts then
                                Maybe.map .serial drag.session

                            else if drag.session == Nothing then
                                Nothing

                            else
                                model.edgeLoop
                        , edgeIdle =
                            case machineMsg of
                                Machine.PointerMoved _ ->
                                    0

                                _ ->
                                    model.edgeIdle
                    }
            in
            ( next
            , Cmd.batch
                [ if lifted drag && not (lifted model.columnDrag) then
                    Cmd.batch [ Cmd.map ColumnDrag cmd, Internal.focus control NoOp ]

                  else
                    Cmd.map ColumnDrag cmd
                , if starts then
                    edgeFrame next

                  else
                    Cmd.none
                ]
            )


{-| A frame of the edge auto-scroll loop is due: run it while the loop is still the
one of the drag going on, else end the loop.
-}
edgeTicked : Int -> Model -> ( Model, Cmd Msg )
edgeTicked serial model =
    if edgeLoopAlive serial model then
        ( model, edgeFrame model )

    else
        ( stopEdgeLoop serial model, Cmd.none )


{-| A frame of the loop is done. When it scrolled, the boxes of the header cells
(measured at the press) move with the content by the same pixels, so the drop target
follows the pointer without measuring every cell again, and the next frame comes in
`edgeFrameMs`. When it did not (the pointer is out of the strips, the content is at
its end), the drag is over, or no pointer sample has come for `edgeIdleFrames`
frames (the window lost the pointer), the loop ends; the next pointer move in a
strip starts it again.
-}
edgeScrolled : Int -> Maybe Float -> Model -> ( Model, Cmd Msg )
edgeScrolled serial scrolled model =
    case scrolled of
        Just delta ->
            if edgeLoopAlive serial model then
                let
                    ( drag, cmd ) =
                        shiftHeaders delta model.columnDrag

                    idle =
                        model.edgeIdle + 1

                    next =
                        { model | columnDrag = drag, edgeIdle = idle }
                in
                if idle >= edgeIdleFrames then
                    ( stopEdgeLoop serial next, Cmd.map ColumnDrag cmd )

                else
                    ( next
                    , Cmd.batch
                        [ Cmd.map ColumnDrag cmd
                        , Process.sleep edgeFrameMs |> Task.perform (\_ -> ColumnEdgeTick serial)
                        ]
                    )

            else
                ( stopEdgeLoop serial model, Cmd.none )

        Nothing ->
            ( stopEdgeLoop serial model, Cmd.none )


{-| How many frames the loop runs on with no pointer sample before it ends: about
2 seconds at `edgeFrameMs` (more, as a frame takes longer than its sleep). A mouse
held still in a strip scrolls for that long; a nudge of the pointer goes on.
-}
edgeIdleFrames : Int
edgeIdleFrames =
    125


{-| The width of the strip along each side of the scroll area where a dragged
header scrolls the table sideways, in pixels.
-}
autoScrollZone : Float
autoScrollZone =
    40


{-| The largest step of one frame, in pixels, at the very edge (about 1200 pixels a
second).
-}
autoScrollMax : Float
autoScrollMax =
    20


{-| The time between two frames of the loop, in milliseconds (about one animation
frame). `Process.sleep` and not `Browser.Events.onAnimationFrame`: the table has no
subscriptions, and a loop of commands needs none.
-}
edgeFrameMs : Float
edgeFrameMs =
    16


{-| Does this step of a header drag start the edge loop? A pointer move of a lifted
mouse drag of a column that scrolls (not a pinned one) does, unless the loop of this
drag is running already. The loop then scrolls a step a frame for as long as the
pointer stays in a strip, also when it holds still, up to `edgeIdleFrames` frames
after the last pointer sample.
-}
autoScrollStarts : Machine.Msg -> Machine.State -> Maybe ColumnDragStart -> Maybe Int -> Bool
autoScrollStarts machineMsg drag start edgeLoop =
    case ( machineMsg, drag.session, start ) of
        ( Machine.PointerMoved _, Just session, Just pressed ) ->
            session.lifted
                && pressed.scrolls
                && (pointerPage session /= Nothing)
                && (edgeLoop /= Just session.serial)

        _ ->
            False


{-| Is the loop of this serial still the loop of the drag going on: the session is
the same, lifted and following the pointer, and the column scrolls?
-}
edgeLoopAlive : Int -> Model -> Bool
edgeLoopAlive serial model =
    case ( model.columnDrag.session, model.dragStart ) of
        ( Just session, Just start ) ->
            model.edgeLoop
                == Just serial
                && session.serial
                == serial
                && session.lifted
                && start.scrolls
                && (pointerPage session /= Nothing)

        _ ->
            False


{-| Ends the loop of this serial; a frame of an older loop changes nothing.
-}
stopEdgeLoop : Int -> Model -> Model
stopEdgeLoop serial model =
    if model.edgeLoop == Just serial then
        { model | edgeLoop = Nothing }

    else
        model


{-| How far the scroll area moves for a pointer at this page x: negative in the
strip along its left edge, positive along its right edge, 0 in the middle. The
step grows from 1 pixel at the inner border of the strip to `autoScrollMax` at
the edge, and further out (the pointer is outside the area) stays at the maximum.
-}
edgeDelta : { left : Float, width : Float } -> Float -> Float
edgeDelta area pointerX =
    let
        zone =
            min autoScrollZone (area.width / 3)

        fromLeft =
            pointerX - area.left

        fromRight =
            area.left + area.width - pointerX

        strength distance =
            1 + (autoScrollMax - 1) * clamp 0 1 ((zone - distance) / zone)
    in
    if zone <= 0 then
        0

    else if fromLeft < zone then
        -(strength fromLeft)

    else if fromRight < zone then
        strength fromRight

    else
        0


{-| The scroll offset one step of auto-scroll leads to, kept inside the content.
-}
scrolledTo : { scrollLeft : Float, maxLeft : Float } -> Float -> Float
scrolledTo { scrollLeft, maxLeft } delta =
    clamp 0 (max 0 maxLeft) (scrollLeft + delta)


{-| The part of the scroll area that scrolls, in page pixels: the area less the
sticky cells over its sides. `start` is where the innermost column pinned at the
start ends, `end` where the innermost column pinned at the end begins; without one
the side is the area's own (less `endInset`, the sticky row menu column, at the
end). The strips of `edgeDelta` lie inside it, so a pointer over a pinned column
scrolls at the full step.
-}
scrollingPart : { left : Float, width : Float } -> { start : Maybe Float, end : Maybe Float, endInset : Float } -> { left : Float, width : Float }
scrollingPart area edges =
    let
        right =
            area.left + area.width

        from =
            clamp area.left right (Maybe.withDefault area.left edges.start)

        to =
            clamp from right (Maybe.withDefault (right - edges.endInset) edges.end)
    in
    { left = from, width = to - from }


{-| The scroll offset one frame sets, or Nothing when the loop stops: the pointer is
out of the strips, or the content is already at its end on that side.
-}
autoScrollTarget : { left : Float, width : Float } -> { scrollLeft : Float, maxLeft : Float } -> Float -> Maybe Float
autoScrollTarget part offset pointerX =
    let
        delta =
            edgeDelta part pointerX

        target =
            scrolledTo offset delta
    in
    if delta == 0 || target == offset.scrollLeft then
        Nothing

    else
        Just target


{-| One frame of the loop: measure the scroll area (and the innermost pinned header
cells, which bound the part that scrolls), scroll it a step toward the pointer when
the pointer is in a strip, and say by how much it moved (`ColumnEdgeScrolled`).
-}
edgeFrame : Model -> Cmd Msg
edgeFrame model =
    case ( model.columnDrag.session, model.dragStart ) of
        ( Just session, Just start ) ->
            case pointerPage session of
                Just pointerX ->
                    let
                        areaId =
                            scrollDomId model.id

                        cellEdge toEdge cellId =
                            case cellId of
                                Just id ->
                                    Dom.getElement id
                                        |> Task.map (\found -> Just (toEdge found.element))
                                        |> Task.onError (\_ -> Task.succeed Nothing)

                                Nothing ->
                                    Task.succeed Nothing
                    in
                    Task.map4
                        (\area viewport startEdge endEdge ->
                            { x = viewport.viewport.x
                            , y = viewport.viewport.y
                            , target =
                                autoScrollTarget
                                    (scrollingPart
                                        { left = area.element.x, width = viewport.viewport.width }
                                        { start = startEdge, end = endEdge, endInset = start.edges.endInset }
                                    )
                                    { scrollLeft = viewport.viewport.x
                                    , maxLeft = viewport.scene.width - viewport.viewport.width
                                    }
                                    pointerX
                            }
                        )
                        (Dom.getElement areaId)
                        (Dom.getViewportOf areaId)
                        (cellEdge (\box -> box.x + box.width) start.edges.start)
                        (cellEdge .x start.edges.end)
                        |> Task.andThen
                            (\frame ->
                                case frame.target of
                                    Just x ->
                                        -- the offset the browser took (it may round it),
                                        -- so the boxes move by what the content moved
                                        Dom.setViewportOf areaId x frame.y
                                            |> Task.andThen (\_ -> Dom.getViewportOf areaId)
                                            |> Task.map (\after -> scrolledBy frame.x after.viewport.x)

                                    Nothing ->
                                        Task.succeed Nothing
                            )
                        |> Task.attempt (\result -> ColumnEdgeScrolled session.serial (Result.withDefault Nothing result))

                Nothing ->
                    Cmd.none

        _ ->
            Cmd.none


{-| How far a frame moved the content: Nothing when it did not move at all (the
loop has nothing more to do there).
-}
scrolledBy : Float -> Float -> Maybe Float
scrolledBy before after =
    if after == before then
        Nothing

    else
        Just (after - before)


{-| Moves the boxes of the header cells (measured at the press) with the content
after a frame scrolled it by `delta` pixels: the cells go the other way on the page
by as much, so the drop target follows the pointer. The dragged group holds only
columns that scroll (a pinned column's drag never loops), so all of them move. One
`Machine.Measured` a cell, in place of a `getElement` of every cell every frame.
-}
shiftHeaders : Float -> Machine.State -> ( Machine.State, Cmd Machine.Msg )
shiftHeaders delta drag =
    case drag.session of
        Just session ->
            case session.input of
                Session.Pointing pointing ->
                    Dict.foldl
                        (\key rect ( state, cmds ) ->
                            let
                                ( next, cmd ) =
                                    Machine.update (Machine.Measured session.serial key (Ok { rect | x = rect.x - delta })) state
                            in
                            ( next, cmd :: cmds )
                        )
                        ( drag, [] )
                        pointing.rects
                        |> Tuple.mapSecond Cmd.batch

                Session.Keyboard ->
                    ( drag, Cmd.none )

        Nothing ->
            ( drag, Cmd.none )


pointerPage : Session.Session -> Maybe Float
pointerPage session =
    case session.input of
        Session.Pointing pointing ->
            Just pointing.page.x

        Session.Keyboard ->
            Nothing


{-| The order of all the columns (hidden ones too) after a drop: the dropped column
goes right behind its new left neighbour among the drawn columns of its group (in
front of its right one when it is first), and the columns that were not dragged
over keep their places.
-}
droppedOrder : Machine.Landing -> List String -> List String
droppedOrder landing columns =
    SortableOrder.place identity landing.key landing.to landing.placed columns


{-| Where focus goes after a filter was removed. The control that removed it
is often gone or disabled now (a chip, "Reset", the reset button next to
"N filters active", the empty state), and without a new target focus would
fall back to the page, where Escape no longer closes anything. A summary
popover with no filters left is closed, so it does not open by itself with
the next filter.
-}
afterClear : Maybe String -> Model -> Model -> ( Model, Cmd Msg )
afterClear removed before after =
    let
        -- Every target takes focus when it is there: the search box, "N filters
        -- active", the filter button in the header of a column whose filter was
        -- removed, and last the scroll area, which can take focus whenever the
        -- table has a filter button. A row is not on the list: it cannot take
        -- focus unless the rows are interactive, and focus would fall to the page.
        clearedColumns =
            Maybe.withDefault [] (Maybe.map List.singleton removed)
                ++ List.map Tuple.first (activeDrafts before)

        outside =
            [ after.id ++ "-search", triggerDomId after.id FiltersPopup ]
                ++ List.map (\colId -> triggerDomId after.id (FilterPopup colId)) clearedColumns
                ++ [ scrollDomId after.id ]

        lastChip =
            activeDrafts before |> List.reverse |> List.head |> Maybe.map Tuple.first
    in
    case after.popup of
        FilterPopup colId ->
            ( after
            , focusFirst
                ([ "text", "from", "search", "option-0" ]
                    |> List.map (filterInputId after.id colId)
                    |> (\inputs -> inputs ++ [ popupDomId after.id after.popup ])
                )
            )

        FiltersPopup ->
            if List.isEmpty (activeDrafts after) then
                ( { after | popup = NoPopup }, focusFirst (triggerDomId after.id FiltersPopup :: outside) )

            else if removed == Nothing || removed == lastChip then
                -- the chips after a removed one move up and keep the focus; the last has nothing after it
                ( after, focusFirst [ popupDomId after.id FiltersPopup ] )

            else
                ( after, Cmd.none )

        _ ->
            ( after, focusFirst outside )


{-| Focus the first of these elements that exists.
-}
focusFirst : List String -> Cmd Msg
focusFirst ids =
    ids
        |> List.foldr (\domId fallback -> Dom.focus domId |> Task.onError (\_ -> fallback)) (Task.succeed ())
        |> Task.attempt (\_ -> NoOp)


{-| Plain click: sort by this column only, cycling ascending, descending,
unsorted. Shift-click (multi-sort): add the column, or cycle it in place.
-}
nextSort : Bool -> String -> List ( String, Direction ) -> List ( String, Direction )
nextSort multi colId current =
    let
        existing =
            lookup colId current

        cycled =
            case existing of
                Nothing ->
                    Just Ascending

                Just Ascending ->
                    Just Descending

                Just Descending ->
                    Nothing
    in
    if multi then
        case ( existing, cycled ) of
            ( Nothing, Just direction ) ->
                current ++ [ ( colId, direction ) ]

            ( Just _, Just direction ) ->
                List.map
                    (\( other, d ) ->
                        if other == colId then
                            ( other, direction )

                        else
                            ( other, d )
                    )
                    current

            ( _, Nothing ) ->
                List.filter (\( other, _ ) -> other /= colId) current

    else if List.length current == 1 && existing /= Nothing then
        case cycled of
            Just direction ->
                [ ( colId, direction ) ]

            Nothing ->
                []

    else
        [ ( colId, Ascending ) ]


{-| Typing is committed at once (`delay` 0) or after a pause; a newer key
press makes older timers stale.
-}
schedule : Int -> Model -> ( Model, Cmd Msg )
schedule delay model =
    if delay <= 0 then
        ( commit model, Cmd.none )

    else
        let
            n =
                model.debounce + 1
        in
        ( { model | debounce = n }
        , Process.sleep (toFloat delay) |> Task.perform (\_ -> Debounced n)
        )


{-| Turns the inputs into the search and filters in effect. A changed search
or filter goes back to page 1, and "all matching" no longer means the same
rows, so that selection is dropped.
-}
commit : Model -> Model
commit model =
    let
        newFilters =
            model.inputs
                |> Dict.toList
                |> List.filterMap (\( colId, draft ) -> Maybe.map (Tuple.pair colId) (toFilter draft))
                |> Dict.fromList

        newSearch =
            String.trim model.searchInput

        changed =
            Dict.toList newFilters /= Dict.toList model.filters || newSearch /= model.search
    in
    if changed then
        { model
            | filters = newFilters
            , search = newSearch
            , page = 1
            , activeRow = 0
            , scroll = 0
            , settled = 0
            , selection = dropAllMatchingOf model.selection
        }

    else
        model
