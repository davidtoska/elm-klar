module Klar.Kanban.Board exposing (accepts, cardFocusIds, cardList, cardSaveOf, commit, findStage, fits, handleId, hasData, holdsSave, intact, moreId, pageSize, readiness, refusalId, refusalOf, regionId, retryId, sameBoard, saveId, saveOfCard, saveRetryId, sizeWithout, snapshot, sourceHasData, stageOf, titleId, toggleId, unloadedOf, valid)

{-| The facts about a board that do not draw anything: the stages of a snapshot,
whether a move still fits it, the DOM ids and where the focus goes.
-}

import Klar.Ids as Ids exposing (Ids)
import Klar.Internal as Internal
import Klar.Kanban.Types exposing (Action(..), CardSave(..), ColumnData, Config, Content, Readiness(..), Session, Snapshot, Stage)
import Klar.Remote as Remote exposing (Remote)
import Set


cardList : { a | cards : Remote (List card) } -> List card
cardList data =
    Remote.toMaybe data.cards |> Maybe.withDefault []


{-| The cards the server has in a column beyond those given (`withTotalCount`). It is
the number cut off when the total was given, kept as it is through moves (which change
only the given cards), and none while the column has no cards to count from.
-}
unloadedOf : ColumnData columnId card -> Int
unloadedOf data =
    case Remote.toMaybe data.cards of
        Just _ ->
            data.cut

        Nothing ->
            0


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


{-| Room for the card: its own stage, one under its limit, or any stage when the board lets
limits be exceeded (`soft`). Readiness aside.
-}
fits : Session -> Stage -> Bool
fits session stage =
    stage.key == session.source || stage.soft || (stage.limit |> Maybe.map (\maximum -> List.length stage.cards + stage.unloaded < maximum) |> Maybe.withDefault True)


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


handleId : String -> String -> String
handleId domId key =
    domId ++ "-move-" ++ Internal.percentEncode key


{-| The title of a card with `onOpen`: a dialog it opens gives focus back to it.
-}
titleId : String -> String -> String
titleId domId key =
    domId ++ "-title-" ++ Internal.percentEncode key


toggleId : String -> String -> String
toggleId domId key =
    domId ++ "-toggle-" ++ Internal.percentEncode key


moreId : String -> String -> String
moreId domId key =
    domId ++ "-more-" ++ Internal.percentEncode key


{-| The DOM id of the line in a card that says why it was not saved.
-}
saveId : String -> String -> String
saveId domId key =
    domId ++ "-save-" ++ Internal.percentEncode key


saveRetryId : String -> String -> String
saveRetryId domId key =
    domId ++ "-save-retry-" ++ Internal.percentEncode key


{-| The DOM id of the panel line that says why the proposed place is not allowed.
-}
refusalId : String -> String
refusalId domId =
    domId ++ "-refusal"


{-| The confirmation of the proposal as drawn, with the rule's verdict on that place.
-}
commit : Snapshot -> Maybe String -> Session -> Action
commit current refusal session =
    Commit current { target = session.target, position = session.position, refusal = refusal }


{-| Why the application's rule (`validateMove`) refuses the proposed place, if it does.
The place the card started from is not a move, so it is never refused. Asked only for
the one proposal on screen (and once per stage in the panel), never per card.
-}
refusalOf : Config cardId msg -> Ids cardId -> Session -> Maybe String
refusalOf c cardIds session =
    if session.target == session.source && session.position == session.origin then
        Nothing

    else
        c.validateMove |> Maybe.andThen (\rule -> Ids.fromKey cardIds session.card |> Maybe.andThen (\id -> rule id session))


{-| How many cards a long column shows at first, and how many more each "Show more" adds.
-}
pageSize : Int
pageSize =
    50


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


snapshot : Ids cardId -> Ids columnId -> (card -> cardId) -> List (ColumnData columnId card) -> Snapshot
snapshot cardIds columnIds toId columns =
    List.map (stageOf cardIds columnIds toId) columns


stageOf : Ids cardId -> Ids columnId -> (card -> cardId) -> ColumnData columnId card -> Stage
stageOf cardIds columnIds toId data =
    { key = Ids.toKey columnIds data.id, cards = List.map (toId >> Ids.toKey cardIds) (cardList data), unloaded = unloadedOf data, limit = data.limit, soft = data.soft, ready = readiness data.cards }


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


saveOfCard : Config cardId msg -> Content cardId columnId card msg -> card -> Maybe CardSave
saveOfCard c data card =
    c.saves |> Maybe.andThen (\saveOf -> cardSaveOf (saveOf (data.cardId card)))
