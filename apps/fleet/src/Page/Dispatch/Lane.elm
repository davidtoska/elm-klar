module Page.Dispatch.Lane exposing (Lane, answer, begin, init, problemText, refocus, replace, retry, saves)

{-| One board of the dispatch screen with the bookkeeping of Klar's "saving a move on a server":
the columns now, the columns before the request, the kept `Move`, the save as a `Remote ()` and a
round number, so that an answer to an older request changes nothing. Both boards have cards
with whole-number ids and columns named by text.
-}

import Api exposing (Failure)
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)


type alias Lane card =
    { state : Kanban.State
    , columns : List (Kanban.Column String card)
    , before : List (Kanban.Column String card)
    , pending : Maybe (Kanban.Move Int String)
    , save : Remote ()
    , round : Int
    , problem : Maybe Kanban.Problem
    }


init : String -> Lane card
init id =
    { state = Kanban.init id, columns = [], before = [], pending = Nothing, save = Remote.NotAsked, round = 0, problem = Nothing }


{-| The Kanban update. A move the board applied is returned with the new round: the page sends it.
A move the board cannot apply (the board changed) is kept as a problem to show.
-}
begin : Ids String -> (card -> Int) -> Kanban.Msg -> Lane card -> ( Lane card, Cmd Kanban.Msg, Maybe ( Kanban.Move Int String, Int ) )
begin columnIds cardKey inner lane =
    let
        ( state, cmd ) =
            Kanban.update inner lane.state

        next =
            { lane | state = state }
    in
    case Kanban.move Ids.int columnIds lane.state state of
        Just change ->
            case Kanban.applyMove Ids.int columnIds cardKey change lane.columns of
                Ok columns ->
                    ( { next
                        | columns = columns
                        , before = lane.columns
                        , pending = Just change
                        , save = Remote.Loading
                        , round = lane.round + 1
                        , problem = Nothing
                      }
                    , cmd
                    , Just ( change, lane.round + 1 )
                    )

                Err problem ->
                    ( { next | pending = Nothing, save = Remote.NotAsked, problem = Just problem }, cmd, Nothing )

        Nothing ->
            ( next, cmd, Nothing )


{-| Try the kept move again, as a new round.
-}
retry : Ids String -> (card -> Int) -> Lane card -> ( Lane card, Maybe ( Kanban.Move Int String, Int ) )
retry columnIds cardKey lane =
    case lane.pending of
        Just change ->
            case Kanban.applyMove Ids.int columnIds cardKey change lane.columns of
                Ok columns ->
                    ( { lane | columns = columns, save = Remote.refresh lane.save, round = lane.round + 1, problem = Nothing }
                    , Just ( change, lane.round + 1 )
                    )

                Err problem ->
                    ( { lane | pending = Nothing, save = Remote.NotAsked, problem = Just problem }, Nothing )

        Nothing ->
            ( lane, Nothing )


{-| The answer to a request of a round. An older round changes nothing. On success the server's copy
of the card (when there is one) replaces ours; on a refusal the card goes back and focus returns to it.
-}
answer : Ids String -> (card -> Int) -> Int -> Result Failure (Maybe card) -> Lane card -> ( Lane card, Cmd Kanban.Msg )
answer columnIds cardKey round result lane =
    if round /= lane.round then
        ( lane, Cmd.none )

    else
        case result of
            Ok copy ->
                let
                    settled =
                        { lane
                            | columns =
                                case copy of
                                    Just card ->
                                        Kanban.replaceCard Ids.int cardKey card lane.columns

                                    Nothing ->
                                        lane.columns
                            , save = Remote.settle lane.save (Ok ())
                        }
                in
                ( settled, refocus settled )

            Err failure ->
                let
                    back =
                        { lane | columns = lane.before, save = Remote.settle lane.save (Err (Api.failureProblem failure)) }
                in
                ( back
                , case lane.pending of
                    Just change ->
                        Kanban.focusCard Ids.int (Kanban.cardId change) back.state

                    Nothing ->
                        Cmd.none
                )


{-| Focus on the card that was moved last, with the board as it is now.
-}
refocus : Lane card -> Cmd Kanban.Msg
refocus lane =
    case lane.pending of
        Just change ->
            Kanban.focusCard Ids.int (Kanban.cardId change) lane.state

        Nothing ->
            Cmd.none


{-| The server's copy of a card after a move that kept it where it went.
-}
replace : (card -> Int) -> card -> Lane card -> Lane card
replace cardKey card lane =
    { lane | columns = Kanban.replaceCard Ids.int cardKey card lane.columns }


saves : Lane card -> Int -> Remote ()
saves lane id =
    if Maybe.map Kanban.cardId lane.pending == Just id then
        lane.save

    else
        Remote.NotAsked


problemText : Locale -> Lane card -> Maybe String
problemText locale lane =
    Maybe.map (Kanban.problemText locale) lane.problem
