module Api.Inbox exposing (Item, Kind(..), LeaveItem, completeFollowUpPath, decisionPath, decoder, inboxDecoder, keyOf, revokePath)

{-| What waits for the signed-in person (`GET /inbox`): leave requests to decide and the
follow-ups of a long sick leave. Each kind has its own part; `key` is unique across kinds.
-}

import Api exposing (andMap)
import Api.Change as Change
import Api.Leave as Leave
import Api.Round as Round
import Json.Decode as D exposing (Decoder)


{-| `event` is the newest thing that happened to the record behind the line; it goes back with the
decision, so that the server can tell it from the same decision before the record was changed.
-}
type alias Item =
    { key : String, id : Int, event : Int, kind : Kind }


type Kind
    = LeaveRequest LeaveItem
    | FollowUp Leave.FollowUp
    | Change Change.Request
    | Merit Round.Round


type alias LeaveItem =
    { questionAsked : Bool, request : Leave.Request, steps : List Leave.Step, flow : String }


keyOf : String -> Int -> String
keyOf kind id =
    kind ++ "-" ++ String.fromInt id


{-| Where a decision goes; a follow-up is not decided but marked as done.
-}
decisionPath : Item -> String
decisionPath item =
    case item.kind of
        LeaveRequest _ ->
            "/api/leave/requests/" ++ String.fromInt item.id ++ "/decision"

        FollowUp _ ->
            completeFollowUpPath item.id

        Change _ ->
            Change.decisionPath item.id

        Merit _ ->
            Round.decisionPath item.id


{-| A leave decision can be taken back, and a follow-up that was marked as done.
-}
revokePath : Item -> Maybe String
revokePath item =
    case item.kind of
        LeaveRequest _ ->
            Just (decisionPath item ++ "/revoke")

        FollowUp _ ->
            Just ("/api/leave/follow-ups/" ++ String.fromInt item.id ++ "/reopen")

        _ ->
            Nothing


completeFollowUpPath : Int -> String
completeFollowUpPath id =
    "/api/leave/follow-ups/" ++ String.fromInt id ++ "/done"


inboxDecoder : Decoder ( List Item, Int )
inboxDecoder =
    D.map2 Tuple.pair (D.field "items" (D.list decoder)) (D.field "total" D.int)


decoder : Decoder Item
decoder =
    D.map2 Tuple.pair (D.field "kind" D.string) (D.field "id" D.int)
        |> D.andThen
            (\( kind, id ) ->
                D.map2 (Item (keyOf kind id) id)
                    (D.field "event" D.int)
                    (case kind of
                        "leave" ->
                            D.map LeaveRequest leaveDecoder

                        "followup" ->
                            D.map FollowUp (D.field "followUp" Leave.followUpDecoder)

                        "change" ->
                            D.map Change (D.field "change" Change.decoder)

                        "merit" ->
                            D.map Merit (D.field "merit" Round.decoder)

                        "bank" ->
                            D.map Change (D.field "change" Change.decoder)

                        _ ->
                            D.fail ("An Inbox line of an unknown kind: " ++ kind)
                    )
            )


leaveDecoder : Decoder LeaveItem
leaveDecoder =
    D.succeed LeaveItem
        |> andMap (D.field "questionAsked" D.bool)
        |> andMap (D.field "request" Leave.requestDecoder)
        |> andMap (D.field "steps" Leave.stepsDecoder)
        |> andMap (D.field "flow" D.string)
