module Klar.Kanban exposing
    ( view
    , Column, column, remoteColumn, cards, Limit, limit, withLimit
    , State, init, Msg, update, focusCard, collapsedIds, setCollapsedIds
    , Move, move, cardId, source, target, position, applyMove, Problem, problemText
    , Attribute, onOpen, disabled, headingLevel, onRetry, onRetryColumn, saves, onRetrySave, settings
    )

{-| A dense board of ordered work columns, with explicit card moves, work-in-progress
limits and keyboard operation that does not depend on dragging.

Use when: work moves between stages and the order inside a stage matters.
Do not use when: one list only needs reordering; use `Klar.Sortable`, or `Klar.WorkQueue` for reviewing one record beside its details.
Quick path: `column`, `init`, `update`, `move`, `applyMove`, `view`

    import Klar.Kanban as Kanban

    -- model: board : Kanban.State, columns : List (Kanban.Column StageId Order)
    --        moveProblem : Maybe Kanban.Problem
    -- init: Kanban.init "orders-board"
    BoardMsg inner ->
        let
            ( board, cmd ) =
                Kanban.update inner model.board

            next =
                { model | board = board }
        in
        case Kanban.move orderIds stageIds model.board board of
            Just change ->
                case Kanban.applyMove orderIds stageIds .id change model.columns of
                    Ok columns ->
                        ( { next | columns = columns, moveProblem = Nothing }, Cmd.map BoardMsg cmd )

                    Err problem ->
                        ( { next | moveProblem = Just problem }, Cmd.map BoardMsg cmd )

            Nothing ->
                ( next, Cmd.map BoardMsg cmd )

    -- view:
    Kanban.view BoardMsg []
        { label = "Order fulfilment", columns = Remote.Loaded model.columns
        , columnIds = stageIds, cardIds = orderIds, cardId = .id
        , title = .number, content = viewOrderSummary
        }
        model.board

Make columns with `column`; `limit` validates a non-negative capacity and `withLimit`
attaches it. A full column refuses incoming cards, while cards already there may
be reordered or moved out, even if a server update put the count over the limit.
The board never truncates or silently removes cards.

Press a card's move button, then use Up/Down or Home/End to choose its position and
Left/Right to choose the next available column. Enter or Space confirms; Escape or Tab
cancels. Pointer and touch users use the same button and the native destination/position
selectors: this "Move to…" panel is the whole interaction, so there is no long-press or
drag gesture to learn. A move is a request: only the application applies or persists it.
Confirming the place the card started from is not a move: `move` returns `Nothing`.
A polite status region says each step in words: the card and its place when picked
(stage, "position 2 of 5"), each proposed place, any full stage that Left/Right passed
over, the request, and on Escape or Tab the place the card stays in.
`applyMove` rejects a request when column order, card ids/order or limits changed
since the move began. Editing only card content does not invalidate a move.
Show a rejected move with `problemText` in the page; do not silently discard an `Err`.

Column ids must be unique; card ids must be unique across the whole board. Bad data
is still shown, with a warning and all movement disabled. Unknown ids or stale
requests produce an explicit `Problem`, never a guessed destination. There is no drag
gesture or swimlane model; all operations have ordinary controls.

Dense boards: every column header has a collapse button (`aria-expanded`); a collapsed
column is a narrow strip with its title and count, and its button expands it again. The
board keeps this in its `State`, so nothing needs wiring; read it with `collapsedIds` to
save it and start from it with `setCollapsedIds`. A collapsed column is still a
destination: Left/Right and the "Move to…" panel reach it, and after a move into it focus
goes to its button. A column with more than 50 cards shows the first 50 and a
"Show 50 more" button; each press reveals 50 more and moves focus to the first newly shown
card; the polite status also says the count, which focus alone does not. The collapse
buttons and "Show more" are a view preference, not a move, so they stay enabled when the
board is `disabled`, stale or refreshing (only the open column of a card being moved
cannot be collapsed). The card being moved and the last moved card are always drawn. Cards are never
dropped from the data, only from the drawing: the count stays the whole column.

    -- Start with the finished stage folded away:
    Kanban.init "orders-board" |> Kanban.setCollapsedIds stageIds [ Shipped ]

Keep the command from `update`: it restores focus to the moved card after a local
move. For a server-confirmed move, call `focusCard` after applying the answer.
For an optimistic move, apply it at once, keep the columns and the `Move` from before,
and put the columns back if the server refuses. Give the board the save of each card
with `saves` (the same [Klar.Remote](Klar-Remote) `()` as `DataGrid.saves`): the card
shows "saving", then "not saved" with the server's problem and "Try again"
(`onRetrySave`), and a polite line counts the cards. Applying the kept `Move` again
works, as the columns are back to what it was made against. If the board changed in
the meantime (a refresh, another move), `applyMove` returns a `Problem`: do not retry;
drop the kept move and its save (`NotAsked`), keep the columns the refresh gave, and
show `problemText` instead of trying again:

    -- model: before : List (Kanban.Column StageId Order), pending : Maybe (Kanban.Move OrderId StageId)
    --        moveSave : Remote ()
    -- Ok columns from applyMove:
    ( { next | columns = columns, before = model.columns, pending = Just change, moveSave = Remote.Loading }, saveMove change )

    -- SavedMove result: on Err, the card goes back to where it was, marked "not saved"
    ( { model
        | columns =
            if result == Ok () then
                model.columns

            else
                model.before
        , moveSave = Remote.settle model.moveSave result
      }
    , Cmd.none
    )

    -- RetryMove _: apply model.pending to model.columns again and send it, with
    -- moveSave = Remote.refresh model.moveSave (the line stays, its button busy)
    -- view:
    Kanban.saves
        (\id ->
            if Maybe.map Kanban.cardId model.pending == Just id then
                model.moveSave

            else
                Remote.NotAsked
        )

    Kanban.onRetrySave RetryMove

Use the root id from `init` with `Klar.focus` in a retry handler. Every `Remote`
state is drawn; stale or refreshing data remains visible but cannot be moved.

Columns that load on their own: make them with `remoteColumn` and a `Remote` of the
cards, and give `onRetryColumn` the message that loads one column again. A loading
column shows placeholder cards and says once, politely, that it is loading; a failed
one shows the problem and "Try again"; a refreshing or old one keeps its cards, dimmed,
with the old-data marker. Its count shows only what is known: no count and never "full"
before the cards are there. Cards cannot be moved into or out of a column that is not
loaded, refreshing or old; the arrow keys pass over it and say so, and the "Move to…"
panel shows it disabled with its state. A column that finishes loading during a move
does not cancel it: it becomes a destination. A column that loses its cards while one
of them is being moved ends that move ("The board changed") and focus goes to the
column. After "Try again" the board puts the focus on the column's body, so nothing
needs wiring for focus. A collapsed failed column shows "Try again" on its strip.

    -- model: received : List Order, shipped : Remote (List Order)
    Kanban.view BoardMsg
        [ Kanban.onRetryColumn stageIds LoadStage ]
        { label = "Order fulfilment"
        , columns =
            Remote.Loaded
                [ Kanban.column Received "Received" model.received
                , Kanban.remoteColumn Shipped "Shipped" model.shipped
                ]
        , columnIds = stageIds, cardIds = orderIds, cardId = .id
        , title = .number, content = viewOrderSummary
        }
        model.board

    -- update: LoadStage Shipped -> ( { model | shipped = Remote.Loading }, fetchShipped )

@docs view


# Columns

@docs Column, column, remoteColumn, cards, Limit, limit, withLimit


# State

@docs State, init, Msg, update, focusCard, collapsedIds, setCollapsedIds


# Move requests

@docs Move, move, cardId, source, target, position, applyMove, Problem, problemText


# Attributes

@docs Attribute, onOpen, disabled, headingLevel, onRetry, onRetryColumn, saves, onRetrySave, settings

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Internal.Collection as Collection
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Set


{-| One stage, containing your records in their displayed order.
-}
type Column columnId card
    = Column { id : columnId, title : String, cards : Remote (List card), limit : Maybe Int }


{-| Creates a stage without a WIP limit. The label is your text; empty stages stay visible.
-}
column : columnId -> String -> List card -> Column columnId card
column columnId_ title items =
    Column { id = columnId_, title = title, cards = Remote.Loaded items, limit = Nothing }


{-| Creates a stage whose cards load on their own, as `column` with a `Remote` of the
cards. `Loading` and `NotAsked` draw placeholder cards, `Failed` the problem with
"Try again" (sent by `onRetryColumn`), `Loaded` the cards or "No cards", and `Kept`
the cards dimmed with the old-data marker. Only a loaded column that is not being
refreshed takes part in moves. `withLimit` works the same; the limit is shown, but a
column without cards is never "full".

    Kanban.remoteColumn Shipped "Shipped" model.shipped

-}
remoteColumn : columnId -> String -> Remote (List card) -> Column columnId card
remoteColumn columnId_ title items =
    Column { id = columnId_, title = title, cards = items, limit = Nothing }


{-| Records in a stage, in order. The application owns these values. A `remoteColumn`
whose cards are not there yet (loading or failed) has none.
-}
cards : Column columnId card -> List card
cards (Column data) =
    cardList data


cardList : { a | cards : Remote (List card) } -> List card
cardList data =
    Remote.toMaybe data.cards |> Maybe.withDefault []


{-| Whether a stage can take part in a move now: `Ready` is loaded and fresh. The others
keep cards out (and in), each with its own reason. `Waiting` and `Broken` have no cards.
-}
type Readiness
    = Ready
    | Waiting
    | Broken
    | Busy
    | Old


readiness : Remote a -> Readiness
readiness remote =
    case remote of
        Remote.NotAsked ->
            Waiting

        Remote.Loading ->
            Waiting

        Remote.Failed _ ->
            Broken

        _ ->
            if Remote.isStale remote then
                Old

            else if Remote.isRefreshing remote then
                Busy

            else
                Ready


hasData : Readiness -> Bool
hasData ready =
    ready /= Waiting && ready /= Broken


{-| A validated maximum number of cards permitted to enter a stage.
-}
type Limit
    = Limit Int


{-| Validates a capacity. Zero accepts no incoming cards; negatives return `Nothing`.
-}
limit : Int -> Maybe Limit
limit count =
    if count >= 0 then
        Just (Limit count)

    else
        Nothing


{-| Attaches a capacity to a stage. Existing cards are never removed or hidden.
-}
withLimit : Limit -> Column columnId card -> Column columnId card
withLimit (Limit maximum) (Column data) =
    Column { data | limit = Just maximum }


type alias Stage =
    { key : String, cards : List String, limit : Maybe Int, ready : Readiness }


type alias Snapshot =
    List Stage


type alias Session =
    { card : String, source : String, target : String, position : Int, origin : Int, title : String, snapshot : Snapshot }


{-| What the polite status region says after the last interaction. Every note names the
stage and the place in words, so a screen reader user hears the same as a sighted one
sees (the dnd-kit announcement model: picked up, over, dropped, cancelled).
-}
type Note
    = Quiet
    | Picked Session
    | Placed { target : String, at : Int, total : Int, skipped : List String, unready : List String }
    | Submitted String String Int
    | Returned String
    | Cancelled Session
    | Full String
    | Unavailable String Readiness
    | EndOfStages (List String) (List String)
    | Changed
    | Revealed String Int


{-| Interaction state only: the current move proposal, which columns are collapsed and
how many cards long columns show; never your application records.
-}
type State
    = State
        { id : String
        , session : Maybe Session
        , serial : Int
        , last : Maybe Session
        , note : Note
        , collapsed : Set.Set String
        , shown : Dict String Int
        }


{-| Creates a board with no card being moved, every column expanded and long columns
showing their first 50 cards. The DOM id must be unique on the page.
-}
init : String -> State
init domId =
    State { id = domId, session = Nothing, serial = 0, last = Nothing, note = Quiet, collapsed = Set.empty, shown = Dict.empty }


{-| How many cards a long column shows at first, and how many more each "Show more" adds.
-}
pageSize : Int
pageSize =
    50


{-| The columns the person has collapsed, in no particular order; save them to restore
the board later with `setCollapsedIds`. Keys that `Ids` cannot read back are left out.
-}
collapsedIds : Ids columnId -> State -> List columnId
collapsedIds columnIds (State state) =
    Set.toList state.collapsed |> List.filterMap (Ids.fromKey columnIds)


{-| Collapses exactly these columns and expands every other one. Use it with `init` to
start a board with finished stages folded away, or to restore a saved layout. An id that
is not on the board is kept, returned by `collapsedIds`, and collapses that column if it
appears later. A column holding the card being moved is drawn open
until the move ends.
-}
setCollapsedIds : Ids columnId -> List columnId -> State -> State
setCollapsedIds columnIds values (State state) =
    State { state | collapsed = Set.fromList (List.map (Ids.toKey columnIds) values) }


{-| Internal move controls. Route every message through `update`.
-}
type Msg
    = Begin Session
    | SelectColumn String Snapshot
    | SelectPosition Int
    | StepColumn Int Snapshot
    | StepPosition Int
    | First
    | Last
    | Commit Snapshot
    | Cancel
    | Leave
    | Toggle String
    | ShowMore String Int String
    | Retried String
    | RetriedSave String
    | SourceLost String
    | NoOp


findStage : String -> Snapshot -> Maybe Stage
findStage key stages =
    stages |> List.filter (.key >> (==) key) |> List.head


{-| The revision guard of a move: the same stages in the same order, and every stage
that had cards then and has cards now has the same cards and limit. A stage without
cards on either side (loading or failed) is not compared, so a column that finishes
loading (or starts again) during a move does not cancel it; such a column takes no
part in the move until it is `Ready`, which `accepts` checks.
-}
sourceHasData : Session -> Snapshot -> Bool
sourceHasData session current =
    findStage session.source current |> Maybe.map (.ready >> hasData) |> Maybe.withDefault True


{-| The move can go on against the board as it is now: `sameBoard`, and the moving
card's own column still has its cards.
-}
intact : Session -> Snapshot -> Bool
intact session current =
    sameBoard session.snapshot current && sourceHasData session current


sameBoard : Snapshot -> Snapshot -> Bool
sameBoard before now =
    List.map .key before
        == List.map .key now
        && List.all identity
            (List.map2
                (\was is ->
                    if hasData was.ready && hasData is.ready then
                        was.cards == is.cards && was.limit == is.limit

                    else
                        True
                )
                before
                now
            )


sizeWithout : Session -> Stage -> Int
sizeWithout session stage =
    List.length stage.cards
        - (if stage.key == session.source then
            1

           else
            0
          )


{-| Room for the card: its own stage, or one under its limit. Readiness aside.
-}
fits : Session -> Stage -> Bool
fits session stage =
    stage.key == session.source || (stage.limit |> Maybe.map (\maximum -> List.length stage.cards < maximum) |> Maybe.withDefault True)


{-| A stage the card may be proposed into now: loaded, fresh and with room.
-}
accepts : Session -> Stage -> Bool
accepts session stage =
    stage.ready == Ready && fits session stage


regionId : String -> String -> String
regionId domId key =
    domId ++ "-stage-" ++ Internal.percentEncode key


retryId : String -> String -> String
retryId domId key =
    domId ++ "-retry-" ++ Internal.percentEncode key


takeWhile : (a -> Bool) -> List a -> List a
takeWhile keep items =
    case items of
        item :: rest ->
            if keep item then
                item :: takeWhile keep rest

            else
                []

        [] ->
            []


handleId : String -> String -> String
handleId domId key =
    domId ++ "-move-" ++ Internal.percentEncode key


toggleId : String -> String -> String
toggleId domId key =
    domId ++ "-toggle-" ++ Internal.percentEncode key


moreId : String -> String -> String
moreId domId key =
    domId ++ "-more-" ++ Internal.percentEncode key


{-| Changes only the proposal until confirmation, then records one request and
restores focus to the card's move button. The application still decides what to save.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State state) =
    let
        quiet updated =
            ( State updated, Cmd.none )

        placed skipped unready next stage =
            Placed { target = next.target, at = next.position + 1, total = sizeWithout next stage + 1, skipped = skipped, unready = unready }

        refused stage =
            if stage.ready == Ready then
                Full stage.key

            else
                Unavailable stage.key stage.ready

        preview skipped unready wanted session =
            case findStage wanted session.snapshot of
                Just stage ->
                    if accepts session stage then
                        let
                            next =
                                { session | target = wanted, position = min session.position (sizeWithout session stage) }
                        in
                        quiet { state | session = Just next, note = placed skipped unready next stage }

                    else
                        quiet { state | session = Just session, note = refused stage }

                Nothing ->
                    quiet { state | note = Changed }

        -- The view sends the board as drawn; a move survives columns that loaded since
        -- it began (`sameBoard`) and from then on sees them as they are now.
        -- The position is clamped again to the destination as it is now, in case it
        -- reloaded with other cards while it had none.
        adopt current session continue =
            if not (sourceHasData session current) then
                endLost session.source

            else if sameBoard session.snapshot current then
                continue
                    { session
                        | snapshot = current
                        , position =
                            case findStage session.target current of
                                Just stage ->
                                    clamp 0 (sizeWithout session stage) session.position

                                Nothing ->
                                    session.position
                    }

            else
                quiet { state | note = Changed }

        -- The moving card's own column lost its cards (it loads again or failed): the
        -- card and its button are gone, so the move ends and focus goes to that column.
        endLost key =
            ( State { state | session = Nothing, note = Changed }
            , Internal.focusFirst [ regionId state.id key, toggleId state.id key, state.id ] NoOp
            )

        positionAt wanted session =
            case findStage session.target session.snapshot of
                Just stage ->
                    let
                        next =
                            { session | position = clamp 0 (sizeWithout session stage) wanted }
                    in
                    quiet { state | session = Just next, note = placed [] [] next stage }

                Nothing ->
                    quiet { state | note = Changed }

        stepColumn delta session =
            let
                current =
                    session.snapshot |> List.indexedMap (\index stage -> ( index, stage )) |> List.filter (Tuple.second >> .key >> (==) session.target) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 0

                candidates =
                    session.snapshot
                        |> List.indexedMap Tuple.pair
                        |> List.filter
                            (\( index, _ ) ->
                                if delta < 0 then
                                    index < current

                                else
                                    index > current
                            )
                        |> (if delta < 0 then
                                List.reverse

                            else
                                identity
                           )
                        |> List.map Tuple.second

                -- Stages on the way that cannot take the card are passed over and named,
                -- never silently: full ones, and ones that are not loaded or not fresh.
                passed =
                    takeWhile (accepts session >> not) candidates

                skipped =
                    passed |> List.filter (.ready >> (==) Ready) |> List.map .key

                unready =
                    passed |> List.filter (.ready >> (/=) Ready) |> List.map .key
            in
            case candidates |> List.filter (accepts session) |> List.head of
                Just stage ->
                    preview skipped unready stage.key session

                Nothing ->
                    quiet { state | session = Just session, note = EndOfStages skipped unready }
    in
    case msg of
        Begin session ->
            ( State { state | session = Just session, note = Picked session }, Internal.focusFirst [ handleId state.id session.card, state.id ] NoOp )

        Cancel ->
            case state.session of
                Just session ->
                    ( State { state | session = Nothing, note = Cancelled session }, Internal.focusFirst [ handleId state.id session.card, regionId state.id session.source, state.id ] NoOp )

                Nothing ->
                    quiet state

        Leave ->
            case state.session of
                Just session ->
                    quiet { state | session = Nothing, note = Cancelled session }

                Nothing ->
                    quiet state

        Toggle key ->
            if Maybe.map .source state.session == Just key then
                -- The moving card's column stays open until the move ends.
                quiet state

            else
                ( State
                    { state
                        | collapsed =
                            if Set.member key state.collapsed then
                                Set.remove key state.collapsed

                            else
                                Set.insert key state.collapsed
                    }
                  -- The strip and the open header draw the button with the same id.
                , Internal.focus (toggleId state.id key) NoOp
                )

        ShowMore key drawn focusId ->
            -- The view picks the focus target: the first new card's move button when it can
            -- take focus, else this button while more remain, else the board.
            ( State { state | shown = Dict.insert key (drawn + pageSize) state.shown, note = Revealed key (drawn + pageSize) }
            , Internal.focusFirst [ focusId, state.id ] NoOp
            )

        RetriedSave key ->
            -- A card's "Try again" goes away once the save succeeds (and the card may move
            -- to another stage when the application applies the move again): its move
            -- button keeps its id wherever the card is drawn. In a collapsed stage it has no
            -- button: then the expand button of the stage it was last moved to, as `focusCard`.
            ( State state, Internal.focusFirst (cardFocusIds state key) NoOp )

        Retried key ->
            -- Try again goes away with the failure; the column's body is there in every state
            -- of an open column, its expand button in a collapsed one.
            ( State state, Internal.focusFirst [ regionId state.id key, toggleId state.id key, state.id ] NoOp )

        SourceLost key ->
            if Maybe.map .source state.session == Just key then
                endLost key

            else
                quiet state

        NoOp ->
            quiet state

        _ ->
            case state.session of
                Nothing ->
                    quiet state

                Just session ->
                    case msg of
                        SelectColumn wanted current ->
                            adopt current session (preview [] [] wanted)

                        SelectPosition wanted ->
                            positionAt wanted session

                        StepPosition delta ->
                            positionAt (session.position + delta) session

                        First ->
                            positionAt 0 session

                        Last ->
                            case findStage session.target session.snapshot of
                                Just stage ->
                                    positionAt (sizeWithout session stage) session

                                Nothing ->
                                    quiet { state | note = Changed }

                        StepColumn delta board ->
                            adopt board session (stepColumn delta)

                        Commit current ->
                            case findStage session.target current of
                                Just stage ->
                                    if session.target == session.source && session.position == session.origin then
                                        -- Dropped back where it started: no request, nothing to save.
                                        ( State { state | session = Nothing, note = Returned session.title }
                                        , Internal.focusFirst [ handleId state.id session.card, state.id ] NoOp
                                        )

                                    else if not (sameBoard session.snapshot current) then
                                        quiet { state | note = Changed }

                                    else if not (sourceHasData session current) then
                                        endLost session.source

                                    else if Maybe.map .ready (findStage session.source current) /= Just Ready then
                                        quiet { state | note = Changed }

                                    else if not (accepts session stage) then
                                        quiet { state | session = Just { session | snapshot = current }, note = refused stage }

                                    else
                                        let
                                            sent =
                                                { session | snapshot = current }
                                        in
                                        ( State { state | session = Nothing, serial = state.serial + 1, last = Just sent, note = Submitted session.title session.target (session.position + 1) }
                                          -- A card moved into a collapsed column has no button: its column's has.
                                        , Internal.focusFirst [ handleId state.id session.card, toggleId state.id session.target, state.id ] NoOp
                                        )

                                Nothing ->
                                    quiet { state | note = Changed }

                        _ ->
                            quiet state


{-| Restores focus after an asynchronous server answer moves a card. Map the command
with the same message constructor used for `update`. When the card is in a collapsed
column, focus goes to that column's expand button when the card is the one last moved on
this board, else to the board itself.
-}
focusCard : Ids cardId -> cardId -> State -> Cmd Msg
focusCard ids value (State state) =
    Internal.focusFirst (cardFocusIds state (Ids.toKey ids value)) NoOp


{-| Where the focus goes for a card: its move button, else (in a collapsed stage) the
expand button of the stage it was last moved to on this board, else the board.
-}
cardFocusIds : { a | id : String, last : Maybe Session } -> String -> List String
cardFocusIds state key =
    let
        toggle =
            case state.last of
                Just last ->
                    if last.card == key then
                        [ toggleId state.id last.target ]

                    else
                        []

                Nothing ->
                    []
    in
    [ handleId state.id key ] ++ toggle ++ [ state.id ]


{-| A request tied to the exact board order and limits the person reviewed.
-}
type Move cardId columnId
    = Move { card : cardId, source : columnId, target : columnId, position : Int, snapshot : Snapshot }


{-| Reads a confirmation from the states immediately before and after one `update`.
The same pair cannot describe multiple moves; unknown keys return `Nothing`.
-}
move : Ids cardId -> Ids columnId -> State -> State -> Maybe (Move cardId columnId)
move cardIds columnIds (State before) (State after) =
    if after.serial /= before.serial + 1 then
        Nothing

    else
        after.last
            |> Maybe.andThen
                (\session ->
                    Maybe.map3 (\card source_ target_ -> Move { card = card, source = source_, target = target_, position = session.position, snapshot = session.snapshot })
                        (Ids.fromKey cardIds session.card)
                        (Ids.fromKey columnIds session.source)
                        (Ids.fromKey columnIds session.target)
                )


{-| Application id of the card that should move.
-}
cardId : Move cardId columnId -> cardId
cardId (Move change) =
    change.card


{-| Application id of the stage the card came from.
-}
source : Move cardId columnId -> columnId
source (Move change) =
    change.source


{-| Application id of the destination stage.
-}
target : Move cardId columnId -> columnId
target (Move change) =
    change.target


{-| Zero-based insertion index in the destination after removing the card from its
source. A move within one stage uses this same rule and never counts the card twice.
-}
position : Move cardId columnId -> Int
position (Move change) =
    change.position


{-| A rejected request. Read its localised explanation with `problemText`.
-}
type Problem
    = InvalidBoard
    | BoardChanged
    | ColumnFull
    | InvalidMove


{-| A human explanation of an invalid board, changed snapshot, full stage or unknown
destination. No application data is changed when `applyMove` returns a problem.
-}
problemText : Locale -> Problem -> String
problemText loc problem =
    let
        pick en nb =
            Locale.pick loc { en = en, nb = nb }
    in
    case problem of
        InvalidBoard ->
            pick "Column and card ids must be unique. Moving is disabled." "Kolonne- og kort-ID-er må være unike. Flytting er deaktivert."

        BoardChanged ->
            pick "The board changed. Cancel this move and choose again." "Tavlen ble endret. Avbryt flyttingen og velg på nytt."

        ColumnFull ->
            pick "The destination has reached its work-in-progress limit." "Målet har nådd grensen for pågående arbeid."

        InvalidMove ->
            pick "The card or destination is no longer available." "Kortet eller målet er ikke lenger tilgjengelig."


snapshot : Ids cardId -> Ids columnId -> (card -> cardId) -> List (Column columnId card) -> Snapshot
snapshot cardIds columnIds toId columns =
    List.map (stageOf cardIds columnIds toId) columns


stageOf : Ids cardId -> Ids columnId -> (card -> cardId) -> Column columnId card -> Stage
stageOf cardIds columnIds toId (Column data) =
    { key = Ids.toKey columnIds data.id, cards = List.map (toId >> Ids.toKey cardIds) (cardList data), limit = data.limit, ready = readiness data.cards }


valid : Snapshot -> Bool
valid stages =
    let
        keys =
            List.map .key stages

        allCards =
            List.concatMap .cards stages

        unique values =
            Set.size (Set.fromList values) == List.length values
    in
    unique keys && unique allCards


{-| Applies one request to current application data, or returns a problem without
changing it. Uses exact ids/order/limits as a revision guard; card content may change.
Reordering an already over-limit stage is allowed because it does not increase WIP.
Only columns that have cards on both sides are compared, so a `remoteColumn` that
loaded since the move does not reject it; a source or destination whose cards are not
there (loading or failed) is a problem ("The card or destination is no longer
available."). A column's `Remote` state is kept:
a refreshing column stays refreshing with the card in it.
-}
applyMove : Ids cardId -> Ids columnId -> (card -> cardId) -> Move cardId columnId -> List (Column columnId card) -> Result Problem (List (Column columnId card))
applyMove cardIds columnIds toId (Move change) columns =
    let
        current =
            snapshot cardIds columnIds toId columns

        cardKey =
            Ids.toKey cardIds change.card

        sourceKey =
            Ids.toKey columnIds change.source

        targetKey =
            Ids.toKey columnIds change.target

        found =
            columns |> List.filter (\(Column data) -> Ids.toKey columnIds data.id == sourceKey) |> List.concatMap cards |> List.filter (toId >> Ids.toKey cardIds >> (==) cardKey) |> List.head

        session =
            { card = cardKey, source = sourceKey, target = targetKey, position = change.position, origin = change.position, title = "", snapshot = current }
    in
    if not (valid current) then
        Err InvalidBoard

    else if not (sameBoard change.snapshot current) then
        Err BoardChanged

    else
        case ( found, findStage targetKey current ) of
            ( Just item, Just stage ) ->
                if not (hasData stage.ready) then
                    Err InvalidMove

                else if not (fits session stage) then
                    Err ColumnFull

                else if change.position < 0 || change.position > sizeWithout session stage then
                    Err InvalidMove

                else
                    Ok
                        (List.map
                            (\(Column data) ->
                                let
                                    key =
                                        Ids.toKey columnIds data.id

                                    without =
                                        if key == sourceKey then
                                            List.filter (toId >> Ids.toKey cardIds >> (/=) cardKey) (cardList data)

                                        else
                                            cardList data

                                    next =
                                        if key == targetKey then
                                            List.take change.position without ++ [ item ] ++ List.drop change.position without

                                        else
                                            without
                                in
                                if key == sourceKey || key == targetKey then
                                    Column { data | cards = Remote.map (always next) data.cards }

                                else
                                    Column data
                            )
                            columns
                        )

            _ ->
                Err InvalidMove


{-| Optional board behaviour. Later attributes win; the board is movable by default.
-}
type Attribute cardId msg
    = Attribute (Config cardId msg -> Config cardId msg)


type alias Config cardId msg =
    { onOpen : Maybe (cardId -> msg), disabled : Bool, headingLevel : Int, onRetry : Maybe msg, onRetryColumn : Maybe (String -> Maybe msg), saves : Maybe (cardId -> Remote ()), onRetrySave : Maybe (cardId -> msg), locale : Locale, settings : Settings }


{-| Turns card titles into buttons sending their application id. Absent by default.
-}
onOpen : (cardId -> msg) -> Attribute cardId msg
onOpen toMsg =
    Attribute (\c -> { c | onOpen = Just toMsg })


{-| Prevents new moves and confirmation. Existing cards remain readable. Defaults to `False`.
-}
disabled : Bool -> Attribute cardId msg
disabled value =
    Attribute (\c -> { c | disabled = value })


{-| Level of column headings, from 1 through 6. Defaults to 3; other values use 3.
-}
headingLevel : Int -> Attribute cardId msg
headingLevel value =
    Attribute (\c -> { c | headingLevel = value })


{-| Retry message for initial errors and failed refreshes. Absent by default.
-}
onRetry : msg -> Attribute cardId msg
onRetry msg =
    Attribute (\c -> { c | onRetry = Just msg })


{-| The message that loads one `remoteColumn` again, given its id: sent by "Try again"
in a failed column (also on its strip when it is collapsed) and by the old-data marker of
a column whose refresh failed. Set the column to `Loading` (or `Remote.refresh` it) and
fetch it; either way the board moves the focus to the column's body (to its expand
button when collapsed), so it does not fall to the page when the button goes away. The
button is shown only when the problem is worth retrying (`Remote.isRetryable`). Absent by
default (no button). `onRetry` stays the retry of the whole board.

The `Ids` are the board's `columnIds`: the board reads the column's id back from them.
Other components' retries (`Tree.onRetryChildren`) take only the message, but here
neither `Column` (it has no `msg` type) nor `Attribute` (it has no `columnId` type) can
carry one.

    Kanban.onRetryColumn stageIds LoadStage

-}
onRetryColumn : Ids columnId -> (columnId -> msg) -> Attribute cardId msg
onRetryColumn columnIds toMsg =
    Attribute (\c -> { c | onRetryColumn = Just (Ids.fromKey columnIds >> Maybe.map toMsg) })


{-| The save of each card, for an application that saves moves (or any change of a
card) on a server: the same [Klar.Remote](Klar-Remote) vocabulary and the same meaning as
`DataGrid.saves`, given a card's id. A card whose save is `NotAsked` (the default for
every card) shows nothing.

  - `Loading`, or `Remote.refresh` of an earlier save: **saving**. A clock beside the
    card's title, and "(saving)" for a screen reader.
  - `Loaded ()` (and a fresh `Kept`): **saved**, a check mark and "(saved)".
  - `Failed problem` (and a `Kept` whose last save failed): **not saved**. A warning
    mark, and a line in the card with "Not saved." and the problem's `Remote.title` and
    `Remote.detail` (the server's message, from `Remote.withDetail`); the card's move
    button is described by it. "Try again" (named "Try again: ORD-1042", the card's
    title) sends `onRetrySave` and moves the focus to the card's move button, so it is
    not lost when the line goes away, also when the card moves to another stage (to
    that stage's expand button when it is collapsed, as with `focusCard`).
    The button is left out when `Remote.isRetryable` says the same request would fail
    the same way (a conflict, a validation problem), and while the board is `disabled`
    (the move buttons are disabled then and could not take the focus).
    `Remote.refresh` of the failure keeps the line, with its button busy, while the
    save is sent again.

A card with a save (saving, saved or not saved) is always drawn, also past the 50
cards a long column shows (with the cards before it), so a saved card does not vanish
under the focus; it goes back into the page once its save is `NotAsked`. A polite line
under the help text counts the cards of the whole board: "Saving 1 card", "1 card not
saved", "Saved 2 cards" (a failed card sent again counts as saving; the saved ones only
once nothing is saving). A card in a collapsed column is counted there, and shown
when the column is opened. The board keeps no copy: start a save with `Remote.Loading` (or
`Remote.refresh`), end it with `Remote.settle`, and drop it (`NotAsked`) when it no
longer matters. Whether the card stays in its new stage or goes back is the
application's choice (see the module documentation).

    Kanban.saves (\id -> Dict.get (Ids.toKey orderIds id) model.moveSaves |> Maybe.withDefault Remote.NotAsked)

-}
saves : (cardId -> Remote ()) -> Attribute cardId msg
saves saveOf =
    Attribute (\c -> { c | saves = Just saveOf })


{-| The message of "Try again" on a card that was not saved (see `saves`), with the
card's id. Without it a card that was not saved shows its problem and no button.
-}
onRetrySave : (cardId -> msg) -> Attribute cardId msg
onRetrySave toMsg =
    Attribute (\c -> { c | onRetrySave = Just toMsg })


{-| Where a card's save stands, read from its `Remote ()` (see `saves`).
-}
type CardSave
    = Saving
    | Saved
    | NotSaved { problem : Remote.Problem, retrying : Bool }


cardSaveOf : Remote () -> Maybe CardSave
cardSaveOf save =
    case save of
        Remote.NotAsked ->
            Nothing

        Remote.Loading ->
            Just Saving

        Remote.Loaded () ->
            Just Saved

        Remote.Failed problem ->
            Just (NotSaved { problem = problem, retrying = Remote.isRefreshing save })

        Remote.Kept _ ->
            case Remote.staleProblem save of
                Just problem ->
                    Just (NotSaved { problem = problem, retrying = Remote.isRefreshing save })

                Nothing ->
                    if Remote.isRefreshing save then
                        Just Saving

                    else
                        Just Saved


{-| A card that must stay drawn past the page of a long column: it has a save. A saved
one too, so the move button that has the focus after "Try again" is not taken away when
the save succeeds; the application drops the save (`NotAsked`) when it no longer matters.
-}
holdsSave : Maybe CardSave -> Bool
holdsSave save =
    save /= Nothing


{-| The DOM id of the line in a card that says why it was not saved.
-}
saveId : String -> String -> String
saveId domId key =
    domId ++ "-save-" ++ Internal.percentEncode key


saveRetryId : String -> String -> String
saveRetryId domId key =
    domId ++ "-save-retry-" ++ Internal.percentEncode key


{-| Built-in text language and formatting of retained-data timestamps in the application's zone. Defaults to
`Settings.default`: English, explicitly UTC.
-}
settings : Settings -> Attribute cardId msg
settings value =
    Attribute (\c -> { c | settings = value, locale = Settings.locale value })


{-| Draws the supplied stages and records without truncation. Ids are your types;
`title` names each card and `content` supplies its body without wrapping its actions.
Stale and refreshing boards cannot be moved; inspect or retry them first.
-}
view : (Msg -> msg) -> List (Attribute cardId msg) -> { label : String, columns : Remote (List (Column columnId card)), columnIds : Ids columnId, cardIds : Ids cardId, cardId : card -> cardId, title : card -> String, content : card -> Html msg } -> State -> Html msg
view toMsg attributes data (State state) =
    let
        c =
            List.foldl (\(Attribute change) acc -> change acc) { onOpen = Nothing, disabled = False, headingLevel = 3, onRetry = Nothing, onRetryColumn = Nothing, saves = Nothing, onRetrySave = Nothing, locale = Locale.default, settings = Settings.default } attributes

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        helpId =
            state.id ++ "-help"

        saveOfCard card =
            c.saves |> Maybe.andThen (\saveOf -> cardSaveOf (saveOf (data.cardId card)))

        -- The polite line that counts the cards' saves (`saves`), drawn always (empty
        -- without saves) so a change of its text is announced. The saved cards are
        -- counted only when nothing is saving, so a batch is said as it starts and ends.
        saveStatus =
            case c.saves of
                Nothing ->
                    ""

                Just _ ->
                    let
                        found =
                            Remote.toMaybe data.columns |> Maybe.withDefault [] |> List.concatMap cards |> List.filterMap saveOfCard

                        countOf wanted =
                            List.length (List.filter wanted found)

                        saving =
                            countOf
                                (\save ->
                                    case save of
                                        Saving ->
                                            True

                                        NotSaved f ->
                                            -- A failed card sent again counts as saving.
                                            f.retrying

                                        Saved ->
                                            False
                                )

                        failed =
                            countOf
                                (\save ->
                                    case save of
                                        NotSaved f ->
                                            not f.retrying

                                        _ ->
                                            False
                                )

                        saved =
                            if saving > 0 then
                                0

                            else
                                countOf ((==) Saved)

                        cardsWord n =
                            if n == 1 then
                                pick " card" " kort"

                            else
                                pick " cards" " kort"

                        part n words =
                            if n == 0 then
                                Nothing

                            else
                                Just (words (number n ++ cardsWord n))

                        parts =
                            List.filterMap identity
                                [ part saving (\n -> pick "Saving " "Lagrer " ++ n)
                                , part failed (\n -> n ++ pick " not saved" " ikke lagret")
                                , part saved (\n -> pick "Saved " "Lagret " ++ n)
                                ]
                    in
                    if List.isEmpty parts then
                        ""

                    else
                        String.join ". " parts ++ "."

        number =
            Format.int c.locale

        stageName key =
            Remote.toMaybe data.columns
                |> Maybe.withDefault []
                |> List.filterMap
                    (\(Column col) ->
                        if Ids.toKey data.columnIds col.id == key then
                            Just col.title

                        else
                            Nothing
                    )
                |> List.head
                |> Maybe.withDefault (pick "Unavailable stage" "Utilgjengelig kolonne")

        place key at total =
            stageName key ++ pick ", position " ", plassering " ++ number at ++ pick " of " " av " ++ number total

        skippedText skipped unready =
            (if List.isEmpty skipped then
                ""

             else
                pick " Skipped full stages: " " Hoppet over fulle kolonner: " ++ String.join ", " (List.map stageName skipped) ++ "."
            )
                ++ (if List.isEmpty unready then
                        ""

                    else
                        pick " Skipped stages that are not ready: " " Hoppet over kolonner som ikke er klare: " ++ String.join ", " (List.map stageName unready) ++ "."
                   )

        -- The state of a column that is not ready, in a word or two (badges, options).
        readinessWord ready =
            case ready of
                Waiting ->
                    pick "loading" "laster"

                Broken ->
                    pick "not loaded" "ikke lastet"

                Busy ->
                    pick "refreshing" "oppdateres"

                Old ->
                    pick "old data" "gamle data"

                Ready ->
                    ""

        limitText cap =
            pick "limit " "grense " ++ number cap

        -- Why a stage takes no cards now, after its name.
        unavailableText ready =
            case ready of
                Waiting ->
                    pick " is still loading. Cards cannot be moved there yet." " lastes fortsatt inn. Kort kan ikke flyttes dit ennå."

                Broken ->
                    pick " could not be loaded. Cards cannot be moved there." " kunne ikke lastes inn. Kort kan ikke flyttes dit."

                Busy ->
                    pick " is being refreshed. Cards cannot be moved there until it is done." " oppdateres. Kort kan ikke flyttes dit før det er ferdig."

                Old ->
                    pick " shows old data. Cards cannot be moved there until it is refreshed." " viser gamle data. Kort kan ikke flyttes dit før den er oppdatert."

                Ready ->
                    ""

        announce =
            case state.note of
                Quiet ->
                    ""

                Picked session ->
                    session.title
                        ++ pick " selected for moving from " " er valgt for flytting fra "
                        ++ place session.source (session.origin + 1) (findStage session.source session.snapshot |> Maybe.map (.cards >> List.length) |> Maybe.withDefault 1)
                        ++ pick ". Arrow keys choose the stage and position, Enter confirms, Escape cancels." ". Piltastene velger kolonne og plassering, Enter bekrefter, Escape avbryter."

                Placed proposal ->
                    pick "Proposed: " "Foreslått: "
                        ++ place proposal.target proposal.at proposal.total
                        ++ "."
                        ++ skippedText proposal.skipped proposal.unready

                Submitted title destination at ->
                    title ++ pick ": move requested to " ": flytting forespurt til " ++ stageName destination ++ pick ", position " ", plassering " ++ number at

                Returned title ->
                    title ++ pick " stays where it was. Nothing was moved." " blir der det var. Ingenting ble flyttet."

                Cancelled session ->
                    pick "Move cancelled. " "Flytting avbrutt. "
                        ++ session.title
                        ++ pick " stays in " " blir i "
                        ++ place session.source (session.origin + 1) (findStage session.source session.snapshot |> Maybe.map (.cards >> List.length) |> Maybe.withDefault 1)
                        ++ "."

                Full key ->
                    stageName key ++ ": " ++ problemText c.locale ColumnFull

                Unavailable key ready ->
                    stageName key ++ unavailableText ready

                EndOfStages skipped unready ->
                    pick "No available stage in that direction." "Ingen tilgjengelig kolonne i den retningen." ++ skippedText skipped unready

                Changed ->
                    problemText c.locale BoardChanged

                Revealed key drawn ->
                    let
                        total =
                            Remote.toMaybe data.columns
                                |> Maybe.withDefault []
                                |> List.filterMap
                                    (\(Column col) ->
                                        if Ids.toKey data.columnIds col.id == key then
                                            Just (List.length (cardList col))

                                        else
                                            Nothing
                                    )
                                |> List.head
                                |> Maybe.withDefault 0
                    in
                    pick "Showing " "Viser "
                        ++ number (min drawn total)
                        ++ pick " of " " av "
                        ++ number total
                        ++ pick " cards in " " kort i "
                        ++ stageName key
                        ++ "."

        -- What the always-drawn alert says: the board is not valid, or the board changed under
        -- a move in progress. Empty text while there is nothing to say (or no board yet).
        boardAlert =
            case Remote.toMaybe data.columns of
                Nothing ->
                    ""

                Just columns ->
                    let
                        current =
                            snapshot data.cardIds data.columnIds data.cardId columns
                    in
                    if not (valid current) then
                        problemText c.locale InvalidBoard

                    else
                        case state.session of
                            Just session ->
                                if not (intact session current) then
                                    problemText c.locale BoardChanged

                                else
                                    ""

                            Nothing ->
                                ""

        render columns =
            let
                current =
                    snapshot data.cardIds data.columnIds data.cardId columns

                good =
                    valid current

                available =
                    not c.disabled && not (Remote.isRefreshing data.columns) && not (Remote.isStale data.columns) && good

                -- Once per view: it compares every card id of the board, so a card must not
                -- ask for it (200 drawn cards x 8000 ids took 750 ms per keystroke).
                sessionIntact =
                    state.session |> Maybe.map (\moving -> intact moving current) |> Maybe.withDefault False

                stageLabel key =
                    columns
                        |> List.filterMap
                            (\(Column col) ->
                                if Ids.toKey data.columnIds col.id == key then
                                    Just col.title

                                else
                                    Nothing
                            )
                        |> List.head
                        |> Maybe.withDefault ""

                panel =
                    case state.session of
                        Nothing ->
                            Html.text ""

                        Just session ->
                            let
                                unchanged =
                                    sessionIntact

                                destination =
                                    findStage session.target current

                                maximum =
                                    destination |> Maybe.map (sizeWithout session) |> Maybe.withDefault 0

                                safe =
                                    available && unchanged
                            in
                            Html.div [ Internal.cls [ "klar-kanban__move" ], Attr.attribute "role" "group", Attr.attribute "aria-label" (pick "Move " "Flytt " ++ session.title) ]
                                [ Html.strong [] [ Html.text (pick "Moving: " "Flytter: " ++ session.title) ]
                                , if unchanged then
                                    Html.text ""

                                  else
                                    Html.p [] [ Html.text (problemText c.locale BoardChanged) ]
                                , Html.label [ Internal.cls [ "klar-kanban__control" ] ]
                                    [ Html.span [] [ Html.text (pick "Destination" "Mål") ]
                                    , Html.select [ Attr.value session.target, Attr.disabled (not safe), Events.onInput (\key -> toMsg (SelectColumn key current)) ]
                                        (List.map
                                            (\(Column col) ->
                                                let
                                                    stage =
                                                        stageOf data.cardIds data.columnIds data.cardId (Column col)

                                                    key =
                                                        stage.key

                                                    open =
                                                        accepts session stage

                                                    capText =
                                                        col.limit |> Maybe.map (\cap -> " / " ++ number cap) |> Maybe.withDefault ""

                                                    -- A column without cards gets no invented count: its limit and its state.
                                                    facts =
                                                        if hasData stage.ready then
                                                            number (List.length stage.cards)
                                                                ++ capText
                                                                ++ (if stage.ready /= Ready then
                                                                        ", " ++ readinessWord stage.ready

                                                                    else if open then
                                                                        ""

                                                                    else
                                                                        pick ", full" ", full"
                                                                   )

                                                        else
                                                            (col.limit |> Maybe.map (\cap -> limitText cap ++ ", ") |> Maybe.withDefault "")
                                                                ++ readinessWord stage.ready
                                                in
                                                Html.option [ Attr.value key, Attr.selected (key == session.target), Attr.disabled (not open) ]
                                                    [ Html.text (col.title ++ " (" ++ facts ++ ")") ]
                                            )
                                            columns
                                        )
                                    ]
                                , Html.label [ Internal.cls [ "klar-kanban__control" ] ]
                                    [ Html.span [] [ Html.text (pick "Position" "Plassering") ]
                                    , Html.select [ Attr.value (String.fromInt session.position), Attr.disabled (not safe), Events.onInput (String.toInt >> Maybe.map SelectPosition >> Maybe.withDefault NoOp >> toMsg) ]
                                        (List.range 0 maximum |> List.map (\index -> Html.option [ Attr.value (String.fromInt index), Attr.selected (session.position == index) ] [ Html.text (number (index + 1) ++ pick " of " " av " ++ number (maximum + 1)) ]))
                                    ]
                                , Button.view [ Button.small, Button.primary, Button.disabled (not safe), Button.onClick (toMsg (Commit current)) ] (pick "Move here" "Flytt hit")
                                , Button.view [ Button.small, Button.onClick (toMsg Cancel) ] (pick "Cancel" "Avbryt")
                                , Html.span [ Internal.cls [ "klar-kanban__destination" ] ] [ Html.text (stageLabel session.target ++ " · " ++ pick "position " "plassering " ++ number (session.position + 1)) ]
                                ]

                drawColumn columnIndex (Column col) =
                    let
                        colKey =
                            Ids.toKey data.columnIds col.id

                        titleId =
                            state.id ++ "-column-" ++ String.fromInt columnIndex

                        items =
                            cardList col

                        ready =
                            readiness col.cards

                        count =
                            List.length items

                        -- A column without cards is never full: its count is not known.
                        full =
                            hasData ready && (col.limit |> Maybe.map (\maximum -> count >= maximum) |> Maybe.withDefault False)

                        movable =
                            available && ready == Ready

                        holdsMoving =
                            Maybe.map .source state.session == Just colKey

                        collapsedNow =
                            Set.member colKey state.collapsed && not holdsMoving

                        -- Only what is known: the count once there are cards, else the limit alone.
                        countBadge strip =
                            let
                                state_ =
                                    if strip && ready /= Ready then
                                        [ Html.span [ Internal.cls [ "klar-kanban__state" ] ] [ Html.text (readinessWord ready) ] ]

                                    else
                                        []
                            in
                            if hasData ready then
                                Html.span [ Internal.classes [ ( "klar-kanban__count", True ), ( "klar-kanban__count--full", full ) ] ]
                                    ([ Html.text (number count ++ (col.limit |> Maybe.map (\cap -> " / " ++ number cap) |> Maybe.withDefault ""))
                                     , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (pick " cards" " kort") ]
                                     ]
                                        ++ state_
                                    )

                            else
                                case ( col.limit, strip ) of
                                    ( Nothing, False ) ->
                                        Html.text ""

                                    _ ->
                                        Html.span [ Internal.cls [ "klar-kanban__count" ] ]
                                            ((col.limit |> Maybe.map (\cap -> [ Html.text (limitText cap) ]) |> Maybe.withDefault []) ++ state_)

                        -- The card being moved and the last moved card are always drawn, so
                        -- their move buttons exist for the keyboard and for focus after a move;
                        -- so is a card whose save is on its way or failed (`saves`).
                        pinned =
                            [ Maybe.map .card state.session, Maybe.map .card state.last ] |> List.filterMap identity

                        pinnedEnd =
                            items
                                |> List.indexedMap (\index card -> ( index, card ))
                                |> List.filter (\( _, card ) -> List.member (Ids.toKey data.cardIds (data.cardId card)) pinned || holdsSave (saveOfCard card))
                                |> List.map (Tuple.first >> (+) 1)
                                |> List.maximum
                                |> Maybe.withDefault 0

                        drawn =
                            min count (max pinnedEnd (Dict.get colKey state.shown |> Maybe.withDefault pageSize))

                        hidden =
                            count - drawn

                        showMore =
                            if hidden > 0 then
                                let
                                    firstNew =
                                        items |> List.drop drawn |> List.head |> Maybe.map (data.cardId >> Ids.toKey data.cardIds) |> Maybe.withDefault ""

                                    focusId =
                                        if good && movable then
                                            handleId state.id firstNew

                                        else if hidden > pageSize then
                                            moreId state.id colKey

                                        else
                                            state.id
                                in
                                Html.div [ Internal.cls [ "klar-kanban__more" ] ]
                                    [ Button.view [ Button.small, Button.id (moreId state.id colKey), Button.onClick (toMsg (ShowMore colKey drawn focusId)) ]
                                        (pick "Show " "Vis " ++ number (min pageSize hidden) ++ pick " more" " til")
                                    , Html.span [ Internal.cls [ "klar-kanban__hidden" ] ]
                                        [ Html.text (number drawn ++ pick " of " " av " ++ number count ++ pick " shown" " vist") ]
                                    ]

                            else
                                Html.text ""

                        drawCard index card =
                            let
                                key =
                                    Ids.toKey data.cardIds (data.cardId card)

                                active =
                                    state.session |> Maybe.map (.card >> (==) key) |> Maybe.withDefault False

                                session =
                                    { card = key, source = colKey, target = colKey, position = index, origin = index, title = data.title card, snapshot = current }

                                canCommit =
                                    movable && sessionIntact

                                keys =
                                    if active then
                                        [ ( "Escape", toMsg Cancel ) ]
                                            ++ (if canCommit then
                                                    [ ( "ArrowUp", toMsg (StepPosition -1) ), ( "ArrowDown", toMsg (StepPosition 1) ), ( "ArrowLeft", toMsg (StepColumn -1 current) ), ( "ArrowRight", toMsg (StepColumn 1 current) ), ( "Home", toMsg First ), ( "End", toMsg Last ), ( "Enter", toMsg (Commit current) ), ( " ", toMsg (Commit current) ) ]

                                                else
                                                    []
                                               )

                                    else
                                        []

                                save =
                                    saveOfCard card

                                -- A mark beside the title for every state of the save (a shape
                                -- each, never a colour alone) with its word for a screen reader.
                                saveMark =
                                    case save of
                                        Just known ->
                                            let
                                                ( modifier, icon, word ) =
                                                    case known of
                                                        Saving ->
                                                            ( "saving", Icon.clock, pick "saving" "lagrer" )

                                                        Saved ->
                                                            ( "saved", Icon.checkCircle, pick "saved" "lagret" )

                                                        NotSaved _ ->
                                                            ( "not-saved", Icon.errorCircle, pick "not saved" "ikke lagret" )
                                            in
                                            Html.span [ Internal.cls [ "klar-kanban__save-mark", "klar-kanban__save-mark--" ++ modifier ] ]
                                                [ Icon.view icon, Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (" (" ++ word ++ ")") ] ]

                                        Nothing ->
                                            Html.text ""

                                failure =
                                    case save of
                                        Just (NotSaved f) ->
                                            Just f

                                        _ ->
                                            Nothing

                                -- On a board with duplicate ids the cards that share one are told
                                -- apart by their place, so no two save lines share an id.
                                domKey =
                                    if good then
                                        key

                                    else
                                        key ++ "-duplicate-" ++ String.fromInt index

                                retryButtonId =
                                    saveRetryId state.id domKey

                                saveLineId =
                                    saveId state.id domKey

                                -- "Try again" sends the application's message from the button; the
                                -- click bubbles to the card, whose handler (only for that button,
                                -- and not while it is busy) moves the focus to the move button,
                                -- as `update` has no `msg` to send and `Msg` holds no functions.
                                -- The few levels cover the button's icon and label.
                                onSaveRetryClick =
                                    let
                                        idAt path =
                                            Decode.oneOf [ Decode.at (path ++ [ "id" ]) Decode.string, Decode.succeed "" ]
                                    in
                                    Decode.map3 (\a b d -> List.member retryButtonId [ a, b, d ])
                                        (idAt [ "target" ])
                                        (idAt [ "target", "parentElement" ])
                                        (idAt [ "target", "parentElement", "parentElement" ])
                                        |> Decode.andThen
                                            (\clicked ->
                                                if clicked then
                                                    Decode.succeed (toMsg (RetriedSave key))

                                                else
                                                    Decode.fail "not the retry of this card's save"
                                            )

                                saveRetry =
                                    case ( failure, c.onRetrySave ) of
                                        ( Just f, Just toApp ) ->
                                            -- A disabled board has no move button to take the focus
                                            -- when the line goes, so it draws no "Try again" either.
                                            if Remote.isRetryable f.problem && not c.disabled then
                                                Just ( f, toApp )

                                            else
                                                Nothing

                                        _ ->
                                            Nothing

                                sentence words =
                                    if List.any (\end -> String.endsWith end words) [ ".", "!", "?" ] then
                                        words

                                    else
                                        words ++ "."

                                saveLine =
                                    case failure of
                                        Just f ->
                                            Html.div [ Internal.cls [ "klar-kanban__save-problem" ] ]
                                                [ Html.p [ Attr.id saveLineId ]
                                                    [ Html.text
                                                        ([ pick "Not saved." "Ikke lagret."
                                                         , sentence (Remote.title c.locale f.problem)
                                                         , Remote.detail c.locale f.problem |> Maybe.withDefault ""
                                                         ]
                                                            |> List.filter ((/=) "")
                                                            |> String.join " "
                                                        )
                                                    ]
                                                , case saveRetry of
                                                    Just ( _, toApp ) ->
                                                        Button.view
                                                            [ Button.small
                                                            , Button.secondary
                                                            , Button.id retryButtonId
                                                            , Button.loading f.retrying
                                                            , Button.onClick (toApp (data.cardId card))
                                                            , Button.ariaLabel (pick "Try again: " "Prøv igjen: " ++ data.title card)
                                                            , Button.htmlAttrs [ Attr.attribute "aria-describedby" saveLineId ]
                                                            ]
                                                            (pick "Try again" "Prøv igjen")

                                                    Nothing ->
                                                        Html.text ""
                                                ]

                                        Nothing ->
                                            Html.text ""

                                describedBy =
                                    case failure of
                                        Just _ ->
                                            helpId ++ " " ++ saveLineId

                                        Nothing ->
                                            helpId
                            in
                            ( if good then
                                key

                              else
                                key ++ "-duplicate-" ++ String.fromInt index
                            , Html.li
                                [ Internal.classes [ ( "klar-kanban__card", True ), ( "klar-kanban__card--moving", active ), ( "klar-kanban__card--not-saved", failure /= Nothing ) ]
                                , case saveRetry of
                                    Just ( f, _ ) ->
                                        Internal.attrIf (not f.retrying) (Event.on "click" onSaveRetryClick)

                                    Nothing ->
                                        Internal.attrIf False (Event.on "click" onSaveRetryClick)
                                ]
                                [ Html.div [ Internal.cls [ "klar-kanban__card-head" ] ]
                                    [ if good then
                                        Html.button
                                            [ Attr.type_ "button"
                                            , Attr.id (handleId state.id key)
                                            , Internal.cls [ "klar-kanban__handle" ]
                                            , Attr.attribute "aria-label" (pick "Move " "Flytt " ++ data.title card)
                                            , Attr.attribute "aria-describedby" describedBy
                                            , Attr.attribute "aria-pressed"
                                                (if active then
                                                    "true"

                                                 else
                                                    "false"
                                                )

                                            -- Refreshing or old data: aria-disabled, not disabled, so a
                                            -- button that has focus keeps it while the data settles.
                                            , Attr.disabled (not movable && not active && c.disabled)
                                            , Internal.attrIf (not movable && not active && not c.disabled) (Attr.attribute "aria-disabled" "true")

                                            -- Event.on, not Events.onClick: the message carries the board's
                                            -- snapshot, and Elm would compare it with the last view's in
                                            -- full, card by card (every card id of the board, per card).
                                            , Event.on "click"
                                                (Decode.succeed <|
                                                    toMsg
                                                        (if active then
                                                            if canCommit then
                                                                Commit current

                                                            else
                                                                Cancel

                                                         else if movable then
                                                            Begin session

                                                         else
                                                            NoOp
                                                        )
                                                )
                                            , Event.preventDefaultOn "keydown"
                                                (Internal.keyEvent
                                                    |> Decode.andThen
                                                        (\event ->
                                                            if active && event.key == "Tab" then
                                                                Decode.succeed ( toMsg Leave, False )

                                                            else if event.ctrl || event.meta || event.alt || event.shift then
                                                                Decode.fail "modified key"

                                                            else
                                                                case List.filter (Tuple.first >> (==) event.key) keys |> List.head of
                                                                    Just ( _, message ) ->
                                                                        Decode.succeed ( message, True )

                                                                    Nothing ->
                                                                        Decode.fail "unhandled key"
                                                        )
                                                )
                                            ]
                                            [ Icon.view Icon.move ]

                                      else
                                        Html.text ""
                                    , case c.onOpen of
                                        Just open ->
                                            Html.button [ Attr.type_ "button", Internal.cls [ "klar-kanban__title" ], Events.onClick (open (data.cardId card)) ] [ Html.text (data.title card) ]

                                        Nothing ->
                                            Html.strong [ Internal.cls [ "klar-kanban__card-title" ] ] [ Html.text (data.title card) ]
                                    , saveMark
                                    ]
                                , data.content card
                                , saveLine
                                ]
                            )

                        -- The body of an open column is one `Freshness.region` in every state of its
                        -- cards, so focus after "Try again" (whose button goes away) lands on it.
                        -- Its status line says once that the column loads, failed or is old.
                        retryMsg =
                            c.onRetryColumn |> Maybe.andThen (\toApp -> toApp colKey)

                        buttonId =
                            retryId state.id colKey

                        -- A retry click bubbles up to the column: the application's message from
                        -- the button, then the board's, which moves focus to the column's body
                        -- (or its expand button) once the button has gone. Both retry buttons
                        -- count: this column's own (by id) and the old-data marker's (by the
                        -- class of the span around it). The few levels cover the button's
                        -- icon and label.
                        onRetryClick =
                            let
                                at path =
                                    Decode.map2 Tuple.pair
                                        (Decode.oneOf [ Decode.at (path ++ [ "id" ]) Decode.string, Decode.succeed "" ])
                                        (Decode.oneOf [ Decode.at (path ++ [ "className" ]) Decode.string, Decode.succeed "" ])

                                isRetry ( elementId, className ) =
                                    elementId == buttonId || List.member "klar-stale__action" (String.words className)
                            in
                            Decode.map4 (\a b d e -> List.any isRetry [ a, b, d, e ])
                                (at [ "target" ])
                                (at [ "target", "parentElement" ])
                                (at [ "target", "parentElement", "parentElement" ])
                                (at [ "target", "parentElement", "parentElement", "parentElement" ])
                                |> Decode.andThen
                                    (\clicked ->
                                        if clicked && retryMsg /= Nothing then
                                            Decode.succeed (toMsg (Retried colKey))

                                        else
                                            Decode.fail "not a retry button"
                                    )

                        retryButton problem compact =
                            case ( retryMsg, Remote.isRetryable problem ) of
                                ( Just msg, True ) ->
                                    if compact then
                                        -- A collapsed strip has room for the icon only.
                                        Button.iconOnly
                                            [ Button.small
                                            , Button.ghost
                                            , Button.id buttonId
                                            , Button.loading (Remote.isRefreshing col.cards)
                                            , Button.onClick msg
                                            ]
                                            Icon.refresh
                                            (pick "Try again: " "Prøv igjen: " ++ col.title)

                                    else
                                        Button.view
                                            [ Button.small
                                            , Button.id buttonId
                                            , Button.icon Icon.refresh
                                            , Button.loading (Remote.isRefreshing col.cards)
                                            , Button.onClick msg
                                            , Button.ariaLabel (pick "Try again: " "Prøv igjen: " ++ col.title)
                                            ]
                                            (pick "Try again" "Prøv igjen")

                                _ ->
                                    Html.text ""

                        -- The moving card's own column lost its cards: this invisible element's
                        -- animation start (it does nothing visible) ends the move.
                        lostSignal =
                            if holdsMoving then
                                Html.span
                                    [ Internal.cls [ "klar-kanban__lost" ]
                                    , Attr.attribute "aria-hidden" "true"
                                    , Event.on "animationstart"
                                        (Decode.field "animationName" Decode.string
                                            |> Decode.andThen
                                                (\name ->
                                                    -- The keyframes share the element's class name.
                                                    if name == "klar-kanban__lost" then
                                                        Decode.succeed (toMsg (SourceLost colKey))

                                                    else
                                                        Decode.fail "another animation"
                                                )
                                        )
                                    ]
                                    []

                            else
                                Html.text ""

                        drawBody =
                            let
                                ( settled, freshness ) =
                                    Freshness.settle col.cards

                                spoken =
                                    case settled of
                                        Remote.Loaded _ ->
                                            if ready == Old then
                                                col.title ++ ": " ++ Freshness.announcement c.locale c.settings freshness

                                            else
                                                ""

                                        Remote.Failed problem ->
                                            col.title ++ ": " ++ Remote.title c.locale problem

                                        _ ->
                                            pick "Loading cards in " "Laster kort i " ++ col.title
                            in
                            Freshness.region (regionId state.id colKey)
                                [ Internal.cls [ "klar-kanban__body" ], Internal.attrIf (ready == Waiting) (Attr.attribute "aria-busy" "true") ]
                                spoken
                                (case settled of
                                    Remote.Loaded _ ->
                                        [ Freshness.wrap { locale = c.locale, settings = c.settings, onRetry = retryMsg, inline = True }
                                            []
                                            freshness
                                            [ if full then
                                                Html.p [ Internal.cls [ "klar-kanban__limit" ] ] [ Html.text (pick "WIP limit reached" "Grensen for pågående arbeid er nådd") ]

                                              else
                                                Html.text ""
                                            , if List.isEmpty items then
                                                Html.p [ Internal.cls [ "klar-kanban__empty" ] ] [ Html.text (pick "No cards" "Ingen kort") ]

                                              else
                                                Keyed.ol [ Internal.cls [ "klar-kanban__cards" ] ] (List.indexedMap drawCard (List.take drawn items))
                                            , showMore
                                            ]
                                        ]

                                    Remote.Failed problem ->
                                        [ Html.div [ Internal.cls [ "klar-kanban__failed" ] ]
                                            [ Html.p [ Internal.cls [ "klar-kanban__problem" ] ]
                                                [ Icon.view Icon.errorCircle
                                                , Html.span [] [ Html.text (Remote.title c.locale problem) ]
                                                ]
                                            , case Remote.detail c.locale problem of
                                                Just detail ->
                                                    Html.p [ Internal.cls [ "klar-kanban__detail" ] ] [ Html.text detail ]

                                                Nothing ->
                                                    Html.text ""
                                            , retryButton problem False
                                            , lostSignal
                                            ]
                                        ]

                                    _ ->
                                        [ Html.ol [ Internal.cls [ "klar-kanban__cards", "klar-kanban__skeleton" ], Attr.attribute "aria-hidden" "true" ]
                                            (List.repeat 3 (Html.li [ Internal.cls [ "klar-kanban__card" ] ] [ Skeleton.lines 2 ]))
                                        , lostSignal
                                        ]
                                )
                    in
                    ( if good then
                        colKey

                      else
                        colKey ++ "-duplicate-" ++ String.fromInt columnIndex
                    , if collapsedNow then
                        -- A narrow strip: the heading holds the one button, named by the title and count.
                        Html.section [ Internal.classes [ ( "klar-kanban__column", True ), ( "klar-kanban__column--collapsed", True ) ], Attr.attribute "aria-labelledby" titleId, Event.on "click" onRetryClick ]
                            [ Internal.heading c.headingLevel
                                [ Attr.id titleId, Internal.cls [ "klar-kanban__strip-heading" ] ]
                                [ Html.button
                                    [ Attr.type_ "button"
                                    , Attr.id (toggleId state.id colKey)
                                    , Internal.cls [ "klar-kanban__strip" ]
                                    , Attr.attribute "aria-expanded" "false"
                                    , Attr.title (pick "Expand stage" "Vis kolonnen")
                                    , Events.onClick (toMsg (Toggle colKey))
                                    ]
                                    [ Icon.view Icon.chevronRight
                                    , Html.span [ Internal.cls [ "klar-kanban__strip-title" ] ] [ Html.text col.title ]
                                    , countBadge True
                                    ]
                                ]

                            -- A failed column can be tried again without opening it.
                            , case col.cards of
                                Remote.Failed problem ->
                                    Html.div [ Internal.cls [ "klar-kanban__strip-retry" ] ] [ retryButton problem True ]

                                _ ->
                                    Html.text ""
                            ]

                      else
                        Html.section [ Internal.cls [ "klar-kanban__column" ], Attr.attribute "aria-labelledby" titleId, Event.on "click" onRetryClick ]
                            [ Html.header [ Internal.cls [ "klar-kanban__column-head" ] ]
                                [ Internal.heading c.headingLevel [ Attr.id titleId ] [ Html.text col.title ]
                                , countBadge False
                                , Html.button
                                    [ Attr.type_ "button"
                                    , Attr.id (toggleId state.id colKey)
                                    , Internal.cls [ "klar-kanban__toggle" ]
                                    , Attr.attribute "aria-expanded" "true"
                                    , Attr.attribute "aria-label" (pick "Collapse " "Fold sammen " ++ col.title)
                                    , Attr.title (pick "Collapse stage" "Fold sammen kolonnen")
                                    , Attr.disabled holdsMoving
                                    , Events.onClick (toMsg (Toggle colKey))
                                    ]
                                    [ Icon.view Icon.chevronLeft ]
                                ]
                            , drawBody
                            ]
                    )
            in
            Html.div []
                [ if good then
                    Html.text ""

                  else
                    Html.p [ Internal.cls [ "klar-kanban__warning" ] ] [ Html.text (problemText c.locale InvalidBoard) ]
                , panel
                , Keyed.node "div" [ Internal.cls [ "klar-kanban__columns" ], Attr.tabindex 0, Attr.attribute "role" "region", Attr.attribute "aria-label" (pick "Work stages" "Arbeidskolonner") ] (List.indexedMap drawColumn columns)
                ]
    in
    Html.section [ Attr.id state.id, Attr.tabindex -1, Attr.attribute "aria-label" data.label, Internal.cls [ "klar-kanban" ] ]
        [ Html.p [ Attr.id helpId, Internal.cls [ "klar-kanban__help" ] ] [ Html.text (pick "Choose a move button. Arrow keys choose a stage and position; Enter confirms, Escape or Tab cancels. Destination controls also work with a pointer." "Velg en flytteknapp. Piltastene velger kolonne og plassering; Enter bekrefter, Escape eller Tab avbryter. Mål og plassering kan også velges med pekeren.") ]
        , Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status", Attr.attribute "aria-live" "polite", Attr.attribute "aria-atomic" "true" ] [ Html.text announce ]
        , Html.div [ Internal.cls [ "klar-kanban__save-status" ], Attr.attribute "role" "status" ] [ Html.text saveStatus ]
        , Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "alert" ] [ Html.text boardAlert ]
        , Html.div [] (Collection.view { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = Nothing } (pick "No stages" "Ingen kolonner") data.columns render)
        ]
