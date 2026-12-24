module Api.Change exposing (DiffRow, Request, decisionPath, decoder, forEmployee, listDecoder)

{-| A change that waits for approval (S27): a job or pay change a manager proposes
(`kind` "change"), or a new bank account of one's own ("bank"). What the viewer may not see
is left out by the server: `old` is empty for a pay in force that is hidden.
-}

import Api exposing (andMap)
import Api.Leave as Leave
import Json.Decode as D exposing (Decoder)
import Time


type alias Request =
    { id : Int
    , kind : String
    , employeeId : Int
    , employeeName : String
    , status : String
    , requestedBy : Int
    , requestedByName : String
    , createdAt : Time.Posix
    , effectiveFrom : String
    , reason : String
    , note : String
    , diff : List DiffRow
    , currency : String
    , band : String
    , steps : List Leave.Step
    , flow : String
    , canCancel : Bool
    , problem : String
    }


type alias DiffRow =
    { kind : String, field : String, old : String, new : String }


decisionPath : Int -> String
decisionPath id =
    "/api/change-requests/" ++ String.fromInt id ++ "/decision"


forEmployee : Int -> String
forEmployee id =
    "/api/employees/" ++ String.fromInt id ++ "/change-requests"


listDecoder : Decoder (List Request)
listDecoder =
    D.field "items" (D.list decoder)


decoder : Decoder Request
decoder =
    D.succeed Request
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "kind" D.string)
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "employeeName" D.string)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "requestedBy" D.int)
        |> andMap (D.field "requestedByName" D.string)
        |> andMap (D.field "createdAt" (D.map Time.millisToPosix D.int))
        |> andMap (D.field "effectiveFrom" D.string)
        |> andMap (D.field "reason" D.string)
        |> andMap (D.field "note" D.string)
        |> andMap (D.field "diff" (D.list diffDecoder))
        |> andMap (D.field "currency" D.string)
        |> andMap (D.field "band" D.string)
        |> andMap (D.field "steps" Leave.stepsDecoder)
        |> andMap (D.field "flow" D.string)
        |> andMap (D.field "canCancel" D.bool)
        |> andMap (D.field "problem" D.string)


diffDecoder : Decoder DiffRow
diffDecoder =
    D.map4 DiffRow
        (D.field "kind" D.string)
        (D.field "field" D.string)
        (D.field "old" D.string)
        (D.field "new" D.string)
