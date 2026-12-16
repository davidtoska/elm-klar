module Klar.Kanban.Update exposing (update)

{-| What each message of the board does to its state, and the focus it asks for.
-}

import Dict
import Klar.Internal as Internal
import Klar.Kanban.Board exposing (accepts, cardFocusIds, findStage, handleId, pageSize, regionId, sameBoard, sizeWithout, sourceHasData, toggleId)
import Klar.Kanban.Types exposing (Action(..), Data, Note(..), Readiness(..), Session)
import Set


update : Action -> Data -> ( Data, Cmd Action )
update msg state =
    let
        quiet updated =
            ( updated, Cmd.none )

        placed skipped unready next stage =
            Placed { target = next.target, at = next.position + 1, total = sizeWithout next stage + 1, skipped = skipped, unready = unready, over = overBy next stage }

        overBy next stage =
            case stage.limit of
                Just cap ->
                    if stage.soft && next.target /= next.source && List.length stage.cards + stage.unloaded >= cap then
                        Just cap

                    else
                        Nothing

                Nothing ->
                    Nothing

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
            ( { state | session = Nothing, note = Changed }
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
            ( { state | session = Just session, note = Picked session }, Internal.focusFirst [ handleId state.id session.card, state.id ] NoOp )

        Cancel ->
            case state.session of
                Just session ->
                    ( { state | session = Nothing, note = Cancelled session }, Internal.focusFirst [ handleId state.id session.card, regionId state.id session.source, state.id ] NoOp )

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
                ( { state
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
            ( { state | shown = Dict.insert key (drawn + pageSize) state.shown, note = Revealed key (drawn + pageSize) }
            , Internal.focusFirst [ focusId, state.id ] NoOp
            )

        RetriedSave key ->
            -- A card's "Try again" goes away once the save succeeds (and the card may move
            -- to another stage when the application applies the move again): its move
            -- button keeps its id wherever the card is drawn. In a collapsed stage it has no
            -- button: then the expand button of the stage it was last moved to, as `focusCard`.
            ( state, Internal.focusFirst (cardFocusIds state key) NoOp )

        Retried key ->
            -- Try again goes away with the failure; the column's body is there in every state
            -- of an open column, its expand button in a collapsed one.
            ( state, Internal.focusFirst [ regionId state.id key, toggleId state.id key, state.id ] NoOp )

        FocusAway value ->
            quiet { state | away = value }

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

                        Commit current verdict ->
                            case findStage session.target current of
                                Just stage ->
                                    if verdict.target /= session.target || verdict.position /= session.position then
                                        -- A handler from an older view (two keys in one frame): its verdict
                                        -- is about another place. Stay open and say where the card is now;
                                        -- the next view asks the rule about this place.
                                        positionAt session.position session

                                    else if session.target == session.source && session.position == session.origin then
                                        -- Dropped back where it started: no request, nothing to save.
                                        ( { state | session = Nothing, note = Returned session.title }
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

                                    else if verdict.refusal /= Nothing then
                                        -- The application's rule (`validateMove`), asked by the view for
                                        -- this place: the move stays open, so another place can be chosen.
                                        -- The note keeps the reason as it was then (a later change of the
                                        -- rule shows in the panel at once and in the status at the next key).
                                        -- The flag flips on a repeat, so the status text changes and is said again.
                                        let
                                            reason =
                                                Maybe.withDefault "" verdict.refusal
                                        in
                                        quiet { state | session = Just { session | snapshot = current }, note = Refused reason (state.note /= Refused reason True) }

                                    else
                                        let
                                            sent =
                                                { session | snapshot = current }
                                        in
                                        ( { state | session = Nothing, serial = state.serial + 1, last = Just sent, note = Submitted session.title session.target (session.position + 1) }
                                          -- A card moved into a collapsed column has no button: its column's has.
                                        , Internal.focusFirst [ handleId state.id session.card, toggleId state.id session.target, state.id ] NoOp
                                        )

                                Nothing ->
                                    quiet { state | note = Changed }

                        _ ->
                            quiet state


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
