module Klar.Kanban exposing
    ( view
    , Column, column, remoteColumn, columnId, cards, Limit, limit, withLimit, withTotalCount
    , State, init, Msg, update, focusCard, collapsedIds, setCollapsedIds
    , Move, move, cardId, source, target, position, applyMove, withdraw, replaceCard, Problem, problemText
    , Attribute, onOpen, disabled, headingLevel, onRetry, onRetryColumn, saves, onRetrySave, validateMove, allowOverLimit, settings
    )

{-| A dense board of ordered work columns, with explicit card moves, work-in-progress
limits and keyboard operation that does not depend on dragging.

Use when: work moves between stages and the order inside a stage matters.
Do not use when: one list only needs reordering; use `Klar.Sortable`, or `Klar.WorkQueue` for reviewing one record beside its details.
Quick path: `column`, `init`, `update`, `move`, `applyMove`, `columnId`, `cards`, `view`

Keep your records in the model and build the columns from them where they are needed:

    import Klar.Kanban as Kanban
    import Klar.Locale as Locale exposing (Locale)

    -- type alias Order = { id : OrderId, number : String, stage : Stage }
    -- model: board : Kanban.State, orders : List Order, moveProblem : Maybe Kanban.Problem
    -- init: Kanban.init "orders-board"
    boardColumns : Locale -> List Order -> List (Kanban.Column Stage Order)
    boardColumns locale orders =
        [ ( Received, Locale.pick locale { en = "Received", nb = "Mottatt" } )
        , ( Packing, Locale.pick locale { en = "Packing", nb = "Pakkes" } )
        , ( Shipped, Locale.pick locale { en = "Shipped", nb = "Sendt" } )
        ]
            |> List.map (\( stage, title ) -> Kanban.column stage title (List.filter (\order -> order.stage == stage) orders))

    -- the records as they stand on the board: each with the stage of its column, and the
    -- order inside a stage is the order of the list
    boardOrders : List (Kanban.Column Stage Order) -> List Order
    boardOrders columns =
        List.concatMap
            (\column -> List.map (\order -> { order | stage = Kanban.columnId column }) (Kanban.cards column))
            columns

    BoardMsg inner ->
        let
            ( board, cmd ) =
                Kanban.update inner model.board

            next =
                { model | board = board }
        in
        case Kanban.move orderIds stageIds model.board board of
            Just change ->
                case Kanban.applyMove orderIds stageIds .id change (boardColumns (Settings.locale model.settings) model.orders) of
                    Ok columns ->
                        ( { next | orders = boardOrders columns, moveProblem = Nothing }, Cmd.map BoardMsg cmd )

                    Err problem ->
                        ( { next | moveProblem = Just problem }, Cmd.map BoardMsg cmd )

            Nothing ->
                ( next, Cmd.map BoardMsg cmd )

    -- view:
    Kanban.view BoardMsg [ Kanban.settings model.settings ]
        { label = "Order fulfilment"
        , columns = Remote.Loaded (boardColumns (Settings.locale model.settings) model.orders)
        , columnIds = stageIds, cardIds = orderIds, cardId = .id
        , title = .number, content = viewOrderSummary
        }
        model.board

`boardOrders` holds the records of the board and no others: when the page shows only some
of them (a filter, a stage without a column), set the stage of the moved record alone,
`{ order | stage = Kanban.target change }`. When the order inside a stage is not yours to
keep (a date, a priority), that is enough too: sort the records where you build the columns.

Keep the columns in the model instead when the server sends the board as columns, or when
the columns load on their own (`remoteColumn`): the result of `applyMove` is then the new
columns, stored as it is, and `replaceCard` changes one card.

The stage titles are not kept in the `State`: the board reads them from the columns you
pass to `view` on every render, so with columns built in the view a language switch changes
every heading, count, button name and status message at once, with no re-init. Only the ids
are stored.

Make columns with `column`; `limit` validates a non-negative capacity and `withLimit`
attaches it. A full column refuses incoming cards, while cards already there may
be reordered or moved out, even if a server update put the count over the limit.
The board never truncates or silently removes cards. Moves your own rules forbid (a
status flow, an order the server keeps) are refused with a reason by `validateMove`,
before they become a request.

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
When the server sent only the first cards of a column, give its count with
`withTotalCount`: the header shows the true total and the column ends with
"180 more cards not loaded (50 of 230 loaded)", so no `Alert` per cut column is needed.

    -- Start with the finished stage folded away:
    Kanban.init "orders-board" |> Kanban.setCollapsedIds stageIds [ Shipped ]

Keep the command from `update`: it restores focus to the moved card after a local
move.

Saving a move on a server (the server confirms or refuses it): apply the `Move` at once,
keep the records and the `Move` from before, send the request, and put the records back
if the server refuses. Give the board the save of each card with `saves` (the same
[Klar.Remote](Klar-Remote) `()` as `DataGrid.saves`). While the request is on its way the
card stands in its new place marked "saving" (`aria-busy`, a clock, dashed), so the
person sees the result and knows it is not settled; a polite line counts the cards. When
the server confirms, put its copy of the record in the place of yours (a new version or
status; with columns in the model, `replaceCard` does it). When it refuses, the card goes
back, marked "not saved" with the server's problem (`Remote.withDetail`) and
"Try again" (`onRetrySave`). Applying the kept `Move` again works, as the records are
back to what it was made against. If the board changed in the meantime (a refresh,
another move), `applyMove` returns a `Problem`: do not retry; drop the kept move and its
save (`NotAsked`), keep the records the refresh gave, and show `problemText` instead.
Moves the server would always refuse belong in `validateMove`, so they are refused with
a reason before they are sent. When the card goes back, call `focusCard` with the board
as it is now: its move button is drawn anew in the old stage, and focus that was on it
would fall to the page. If the person has put the focus elsewhere since the request,
`focusCard` leaves it there. Number the requests and ignore an answer to one that is
no longer the last (a later move, a retry, or a refresh that dropped the kept move):
putting `before` back then would undo newer work.

    -- model: before : List Order, pending : Maybe (Kanban.Move OrderId Stage)
    --        moveSave : Remote (), saveRound : Int
    -- Ok columns from applyMove (saveMove answers with SavedMove (model.saveRound + 1)):
    ( { next | orders = boardOrders columns, before = model.orders, pending = Just change, moveSave = Remote.Loading, saveRound = model.saveRound + 1 }
    , saveMove (model.saveRound + 1) change
    )

    -- SavedMove round result, result : Result Remote.Problem Order. An older round: ( model, Cmd.none ).
    -- On Ok the server's copy of the order replaces yours (in the same place); on Err the
    -- card goes back to where it was, marked "not saved"
    ( { model
        | orders =
            case result of
                Ok saved ->
                    List.map
                        (\order ->
                            if order.id == saved.id then
                                saved

                            else
                                order
                        )
                        model.orders

                Err _ ->
                    model.before
        , moveSave = Remote.settle model.moveSave (Result.map (always ()) result)
      }
    , case ( result, model.pending ) of
        ( Err _, Just change ) ->
            Cmd.map BoardMsg (Kanban.focusCard orderIds (Kanban.cardId change) model.board)

        _ ->
            Cmd.none
    )

    -- RetryMove _: apply model.pending to the board again and send it as a new round,
    -- with moveSave = Remote.refresh model.moveSave (the line stays, its button busy)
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

@docs Column, column, remoteColumn, columnId, cards, Limit, limit, withLimit, withTotalCount


# State

@docs State, init, Msg, update, focusCard, collapsedIds, setCollapsedIds


# Move requests

@docs Move, move, cardId, source, target, position, applyMove, withdraw, replaceCard, Problem, problemText


# Attributes

@docs Attribute, onOpen, disabled, headingLevel, onRetry, onRetryColumn, saves, onRetrySave, validateMove, allowOverLimit, settings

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
import Klar.Kanban.Board as Board exposing (cardList, findStage, fits, hasData, intact, sameBoard, sizeWithout, valid)
import Klar.Kanban.Say as Say
import Klar.Kanban.Types exposing (Action(..), ColumnData, Config, Data, Note(..), Reason(..), Session, Snapshot)
import Klar.Kanban.Update as Update
import Klar.Kanban.ViewColumn as ViewColumn
import Klar.Kanban.ViewPanel as ViewPanel
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Set


{-| One stage, containing your records in their displayed order.
-}
type Column columnId card
    = Column (ColumnData columnId card)


{-| Creates a stage without a WIP limit. The label is your text; empty stages stay visible.
-}
column : columnId -> String -> List card -> Column columnId card
column columnId_ title items =
    Column { id = columnId_, title = title, cards = Remote.Loaded items, limit = Nothing, soft = False, cut = 0 }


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
    Column { id = columnId_, title = title, cards = items, limit = Nothing, soft = False, cut = 0 }


{-| The id of a stage: with `cards`, what `applyMove` made of the board, to write each
record's stage back where the records are kept on their own.

    column |> Kanban.cards |> List.map (\order -> { order | stage = Kanban.columnId column })

-}
columnId : Column columnId card -> columnId
columnId (Column data) =
    data.id


{-| Records in a stage, in order. The application owns these values. A `remoteColumn`
whose cards are not there yet (loading or failed) has none.
-}
cards : Column columnId card -> List card
cards (Column data) =
    Board.cardList data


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


{-| The number of cards the server has in a stage when it sent only the first of them
(a column cut at 50 by the API). The header count then shows this total (and a WIP
limit counts it), and the end of the column says how many more there are:
"180 more cards not loaded (50 of 230 loaded)". The cards you give are the ones
drawn and moved; the unloaded ones take no place in a move. A total at or below the
number of cards given says nothing. Without it the count is the cards given.

The column keeps the number cut off (the total less the cards it holds when
`withTotalCount` is applied), not the total: `applyMove` then changes only the given
cards, so a card moved out lowers the count by one, a card moved in raises it, and
the WIP limit sees both. Apply it to a column that holds its cards (`column`, or a
`remoteColumn` once loaded); one without cards yet shows no count and cuts nothing.
When the server sends a new page or a new total, build the column again and apply
`withTotalCount` with the new total. If you build columns in your `view` from your
own list, store the unloaded count once per page load (the server's total less the
cards of that page) and add it to the list length each time. The count then stays
right after every move you apply, with no more bookkeeping.

    -- model: packing : List Order, packingUnloaded : Int
    -- set on each page load: packingUnloaded = total - List.length page
    Kanban.column Packing "Packing" model.packing
        |> Kanban.withTotalCount (List.length model.packing + model.packingUnloaded)

To show more, load more and give the longer list; the board has no "load more"
button of its own. This is not the board's own "Show 50 more", which reveals cards
you already gave.

-}
withTotalCount : Int -> Column columnId card -> Column columnId card
withTotalCount total (Column data) =
    Column
        { data
            | cut =
                case Remote.toMaybe data.cards of
                    Just items ->
                        max 0 (total - List.length items)

                    Nothing ->
                        0
        }


{-| Interaction state only: the current move proposal, which columns are collapsed and
how many cards long columns show; never your application records.
-}
type State
    = State Data


{-| Creates a board with no card being moved, every column expanded and long columns
showing their first 50 cards. The DOM id must be unique on the page.
-}
init : String -> State
init domId =
    State { id = domId, session = Nothing, serial = 0, last = Nothing, note = Quiet, collapsed = Set.empty, shown = Dict.empty, away = False }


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
    = Msg Action


{-| Changes only the proposal until confirmation, then records one request and
restores focus to the card's move button. The application still decides what to save.
-}
update : Msg -> State -> ( State, Cmd Msg )
update (Msg action) (State state) =
    Update.update action state
        |> Tuple.mapBoth State (Cmd.map Msg)


{-| Restores focus after an asynchronous server answer moves a card. Map the command
with the same message constructor used for `update`. When the card is in a collapsed
column, focus goes to that column's expand button when the card is the one last moved on
this board, else to the board itself.

It does nothing when the person has put the focus somewhere else on the page since
(the board hears the focus leave it for another element), so a late answer never takes
the focus away from what they are doing. Focus that fell to the page, because the
focused move button was drawn anew elsewhere, is brought back. Pass the board's state as
it is now (`model.board`), not one kept from when the request was sent.

-}
focusCard : Ids cardId -> cardId -> State -> Cmd Msg
focusCard ids value (State state) =
    if state.away then
        Cmd.none

    else
        Internal.focusFirst (Board.cardFocusIds state (Ids.toKey ids value)) (Msg NoOp)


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


{-| Takes back what a screen reader heard about the last move. The board says "Order 1042:
move requested to Packing, position 1" as the move is confirmed. When it comes to nothing
(`applyMove` gives a `Problem`, the person cancels your dialog, the server refuses), call
this in the same update and the board says "Move cancelled. Order 1042 stays in Received,
position 2 of 5.":

    MoveCancelled ->
        ( { model | board = Kanban.withdraw model.board }, Cmd.none )

It moves no card (the records are yours) and leaves the focus and the collapsed columns
alone; see `focusCard` for the focus. After any other step it changes nothing.

-}
withdraw : State -> State
withdraw (State state) =
    case ( state.note, state.last ) of
        ( Submitted _ _ _, Just session ) ->
            State { state | note = Cancelled session }

        _ ->
            State state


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
    = Problem Reason


{-| A human explanation of an invalid board, changed snapshot, full stage or unknown
destination. No application data is changed when `applyMove` returns a problem.
-}
problemText : Locale -> Problem -> String
problemText loc (Problem reason) =
    Say.reasonText loc reason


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
            Board.snapshot cardIds columnIds toId (List.map unwrap columns)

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
        Err (Problem InvalidBoard)

    else if not (sameBoard change.snapshot current) then
        Err (Problem BoardChanged)

    else
        case ( found, findStage targetKey current ) of
            ( Just item, Just stage ) ->
                if not (hasData stage.ready) then
                    Err (Problem InvalidMove)

                else if not (fits session { stage | soft = (findStage targetKey change.snapshot |> Maybe.map .soft) == Just True }) then
                    Err (Problem ColumnFull)

                else if change.position < 0 || change.position > sizeWithout session stage then
                    Err (Problem InvalidMove)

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
                Err (Problem InvalidMove)


{-| Puts a newer copy of one card in the place of the card with the same id, wherever it
is on the board, and keeps every column's order and `Remote` state. Use it when your
record of the card changed while it stays where it is: the server's answer to a move
(a new version or status), or the stage field of a card that `applyMove` just moved
(`applyMove` moves your record as it was). A card that is not on the board adds
nothing. A kept `Move` still applies afterwards, as only ids and order guard it.

    -- order : Order, your record of the moved card (Kanban.cardId change)
    Kanban.applyMove orderIds stageIds .id change model.columns
        |> Result.map (\columns -> Kanban.replaceCard orderIds .id { order | stage = Kanban.target change } columns)

-}
replaceCard : Ids cardId -> (card -> cardId) -> card -> List (Column columnId card) -> List (Column columnId card)
replaceCard cardIds toId fresh columns =
    let
        key =
            Ids.toKey cardIds (toId fresh)

        swap item =
            if Ids.toKey cardIds (toId item) == key then
                fresh

            else
                item
    in
    List.map (\(Column data) -> Column { data | cards = Remote.map (List.map swap) data.cards }) columns


{-| Optional board behaviour. Later attributes win; the board is movable by default.
-}
type Attribute cardId msg
    = Attribute (Config cardId msg -> Config cardId msg)


{-| Turns card titles into buttons sending their application id. Absent by default.

Open a dialog or drawer from it with `""` as the opener: focus goes back to the title
when it closes, also after a save that moved the card to another column.

    OpenOrder id ->
        let
            ( drawer, cmd ) =
                Drawer.open "" model.orderDrawer
        in
        ( { model | open = Just id, orderDrawer = drawer }, Cmd.map DrawerMsg cmd )

The DOM id of a title is `<board id>-title-<card key>` (`orders-board-title-1042`), the key
from the card's `Ids`, percent-encoded.

-}
onOpen : (cardId -> msg) -> Attribute cardId msg
onOpen toMsg =
    Attribute (\c -> { c | onOpen = Just toMsg })


{-| Prevents new moves and confirmation. Existing cards remain readable. Defaults to `False`.
The help line above the board then says that cards cannot be moved now, instead of how to
move them. The move buttons stay, unavailable, so nothing jumps on a board that is disabled
only while a save runs.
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
    card's title, "(saving)" for a screen reader, a dashed border and `aria-busy` on
    the card, as its place is not settled yet.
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


{-| A lead may override work-in-progress limits: with `True` a column that is full
still accepts cards, and `applyMove` accepts such a move (it reads the choice from the
`Move`, so the application needs no second flag). Limits stay visible: a column shows
"WIP limit reached" at its limit and "WIP limit exceeded" with a red count above it; the "Move to…" panel
lists the full column as "full, over limit if chosen" and the polite status says "Over the
work-in-progress limit of 3." for the proposed place, in both languages. With `False` (the default) a full column still refuses incoming cards. `applyMove` honours the override
recorded when the move was made (a move made while the attribute was on is accepted later,
even if the person has lost the right since), so the server must check the person's role
itself. Pass `True` only for people allowed to override.

    Kanban.view BoardMsg
        [ Kanban.allowOverLimit model.isLead ]
        config
        model.board

-}
allowOverLimit : Bool -> Attribute cardId msg
allowOverLimit allowed =
    Attribute (\c -> { c | overLimit = allowed })


{-| The message of "Try again" on a card that was not saved (see `saves`), with the
card's id. Without it a card that was not saved shows its problem and no button.
-}
onRetrySave : (cardId -> msg) -> Attribute cardId msg
onRetrySave toMsg =
    Attribute (\c -> { c | onRetrySave = Just toMsg })


{-| The application's rule for which moves are allowed: given the proposed `Move`, return
`Nothing` to allow it or `Just` the reason (your text, in the person's language) to refuse
it. Absent by default (every move that fits the limits is allowed).

The rule is asked for the place on screen only, so it may depend on the card, both stages
and the position, also within one stage (`source == target`: refuse reordering where the
server keeps its own order). A refused place can still be proposed, but not confirmed:
the "Move to…" panel says "Not allowed: " and the reason (the moving card's move button is
described by it), "Move here" is disabled, the destination selector marks a stage "not
allowed here" when the place it would propose is refused, and the polite status says the
reason with the proposed place. Enter or Space on a refused place keeps the move open and
says the reason again, so the person can choose another place; `move` returns `Nothing`.
The place the card started from is never asked about. WIP limits and stages that are not
ready are checked first, as without a rule. Look the card up by `cardId` in your model;
keep the rule cheap, it runs on each view while a card is being moved.

The `Ids` must be the board's `columnIds`, as for `onRetryColumn`: the board reads the
stages of the `Move` back from them, and a stage they cannot read back is not asked about
(the rule is skipped for that place).

    Kanban.validateMove stageIds
        (\change ->
            if Kanban.source change == Kanban.target change then
                Just "Orders keep their priority order."

            else if Kanban.target change == Shipped && isOnHold model (Kanban.cardId change) then
                Just "An order on hold cannot be shipped."

            else
                Nothing
        )

-}
validateMove : Ids columnId -> (Move cardId columnId -> Maybe String) -> Attribute cardId msg
validateMove columnIds rule =
    Attribute (\c -> { c | validateMove = Just (proposal columnIds rule) })


proposal : Ids columnId -> (Move cardId columnId -> Maybe String) -> cardId -> Session -> Maybe String
proposal columnIds rule card session =
    Maybe.map2 (\from to -> rule (Move { card = card, source = from, target = to, position = session.position, snapshot = session.snapshot }))
        (Ids.fromKey columnIds session.source)
        (Ids.fromKey columnIds session.target)
        |> Maybe.andThen identity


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
            List.foldl (\(Attribute change) acc -> change acc) { onOpen = Nothing, disabled = False, headingLevel = 3, onRetry = Nothing, onRetryColumn = Nothing, saves = Nothing, onRetrySave = Nothing, validateMove = Nothing, overLimit = False, locale = Locale.default, settings = Settings.default } attributes

        pick en nb =
            Locale.pick c.locale { en = en, nb = nb }

        helpId =
            state.id ++ "-help"

        content =
            { cardIds = data.cardIds, columnIds = data.columnIds, cardId = data.cardId, title = data.title, content = data.content }

        saveOfCard card =
            Board.saveOfCard c content card

        -- The polite line that counts the cards' saves (`saves`), drawn always (empty
        -- without saves) so a change of its text is announced. The saved cards are
        -- counted only when nothing is saving, so a batch is said as it starts and ends.
        saveStatus =
            case c.saves of
                Nothing ->
                    ""

                Just _ ->
                    Say.saveStatus c.locale (Remote.toMaybe data.columns |> Maybe.withDefault [] |> List.concatMap cards |> List.filterMap saveOfCard)

        names =
            Remote.toMaybe data.columns
                |> Maybe.withDefault []
                |> List.map (\(Column col) -> { key = Ids.toKey data.columnIds col.id, title = col.title, total = List.length (cardList col) })

        -- The application's rule asked once per view, for the one proposal on screen.
        refusal =
            state.session |> Maybe.andThen (Board.refusalOf c data.cardIds)

        -- A proposed place the rule refuses is said with its reason as it is reached.
        announce =
            case ( state.note, refusal ) of
                ( Placed _, Just reason ) ->
                    Say.announce c.locale names state.note ++ " " ++ Say.refusalText c.locale reason

                _ ->
                    Say.announce c.locale names state.note

        -- What the always-drawn alert says: the board is not valid, or the board changed under
        -- a move in progress. Empty text while there is nothing to say (or no board yet).
        boardAlert =
            case Remote.toMaybe data.columns of
                Nothing ->
                    ""

                Just columns ->
                    let
                        current =
                            Board.snapshot data.cardIds data.columnIds data.cardId (List.map (unwrap >> softened c.overLimit) columns)
                    in
                    if not (valid current) then
                        Say.reasonText c.locale InvalidBoard

                    else
                        case state.session of
                            Just session ->
                                if not (intact session current) then
                                    Say.reasonText c.locale BoardChanged

                                else
                                    ""

                            Nothing ->
                                ""

        render columns =
            let
                rows =
                    List.map (unwrap >> softened c.overLimit) columns

                current =
                    Board.snapshot data.cardIds data.columnIds data.cardId rows

                good =
                    valid current

                available =
                    not c.disabled && not (Remote.isRefreshing data.columns) && not (Remote.isStale data.columns) && good

                -- Once per view: it compares every card id of the board, so a card must not
                -- ask for it (200 drawn cards x 8000 ids took 750 ms per keystroke).
                sessionIntact =
                    state.session |> Maybe.map (\moving -> intact moving current) |> Maybe.withDefault False

                env =
                    { toMsg = toMsg << Msg, c = c, data = content, state = state, current = current, good = good, available = available, sessionIntact = sessionIntact, refusal = refusal }

                panel =
                    case state.session of
                        Nothing ->
                            Html.text ""

                        Just _ ->
                            ViewPanel.draw env rows
            in
            Html.div []
                [ if good then
                    Html.text ""

                  else
                    Html.p [ Internal.cls [ "klar-kanban__warning" ] ] [ Html.text (Say.reasonText c.locale InvalidBoard) ]
                , panel
                , Keyed.node "div" [ Internal.cls [ "klar-kanban__columns" ], Attr.tabindex 0, Attr.attribute "role" "region", Attr.attribute "aria-label" (pick "Work stages" "Arbeidskolonner") ] (List.indexedMap (ViewColumn.draw env) rows)
                ]
    in
    Html.section
        [ Attr.id state.id
        , Attr.tabindex -1
        , Attr.attribute "aria-label" data.label
        , Internal.cls [ "klar-kanban" ]

        -- Where the focus is, for `focusCard`: away once it goes to another element of
        -- the page, back as soon as it comes into the board. A focusout to nowhere (a
        -- focused button drawn anew, a click on empty page) is not leaving.
        , Event.on "focusout"
            (Decode.field "relatedTarget" (Decode.nullable (within state.id 40))
                |> Decode.andThen
                    (\next ->
                        if next == Just False then
                            Decode.succeed (toMsg (Msg (FocusAway True)))

                        else
                            Decode.fail "the focus stays in the board or goes nowhere"
                    )
            )
        , Internal.attrIf state.away (Event.on "focusin" (Decode.succeed (toMsg (Msg (FocusAway False)))))
        ]
        [ Html.p [ Attr.id helpId, Internal.cls [ "klar-kanban__help" ] ]
            [ Html.text
                (if c.disabled then
                    pick "Cards cannot be moved now." "Kortene kan ikke flyttes nå."

                 else
                    pick "Choose a move button. Arrow keys choose a stage and position; Enter confirms, Escape or Tab cancels. Destination controls also work with a pointer." "Velg en flytteknapp. Piltastene velger kolonne og plassering; Enter bekrefter, Escape eller Tab avbryter. Mål og plassering kan også velges med pekeren."
                )
            ]
        , Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status", Attr.attribute "aria-live" "polite", Attr.attribute "aria-atomic" "true" ] [ Html.text announce ]
        , Html.div [ Internal.cls [ "klar-kanban__save-status" ], Attr.attribute "role" "status" ] [ Html.text saveStatus ]
        , Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "alert" ] [ Html.text boardAlert ]
        , Html.div [] (Collection.view { locale = c.locale, settings = c.settings, onRetry = c.onRetry, onLoadMore = Nothing } (pick "No stages" "Ingen kolonner") data.columns render)
        ]


{-| Whether an element is the board (the element with this id) or inside it, looking
up at most `depth` ancestors (a card's own content sits about a dozen levels down).
-}
within : String -> Int -> Decode.Decoder Bool
within domId depth =
    Decode.maybe (Decode.field "id" Decode.string)
        |> Decode.andThen
            (\id ->
                if id == Just domId then
                    Decode.succeed True

                else if depth <= 0 then
                    Decode.succeed False

                else
                    Decode.field "parentElement" (Decode.nullable (Decode.lazy (\_ -> within domId (depth - 1))))
                        |> Decode.map (Maybe.withDefault False)
            )


softened : Bool -> ColumnData columnId card -> ColumnData columnId card
softened over data =
    { data | soft = over }


unwrap : Column columnId card -> ColumnData columnId card
unwrap (Column data) =
    data
