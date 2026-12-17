module Api.Period exposing (Checklist, Detail, Item, Seat, Snapshot, checklistDecoder, detailDecoder)

{-| The close workspace of one period (screen 24): the period with its approval seats and the
totals stored at close, and the checklist.
-}

import Api.Json exposing (andMap, nokMoney, req)
import Json.Decode as Decode exposing (Decoder)
import Klar.Money exposing (Money)


type alias Seat =
    { step : String
    , approver : String
    , decision : String
    , comment : String
    }


type alias Snapshot =
    { debit : Money
    , credit : Money
    , accounts : Int
    , entries : Int
    }


type alias Detail =
    { id : Int
    , label : String
    , start : String
    , end : String
    , status : String
    , requestedBy : String
    , requestedAt : String
    , closedBy : String
    , closedAt : String
    , note : String
    , closeDue : String
    , reopenedCount : Int
    , seats : List Seat
    , snapshot : Maybe Snapshot
    , unchanged : Bool
    }


type alias Item =
    { key : String
    , label : String
    , labelNb : String
    , count : Int
    , failing : Bool
    , blocking : Bool
    , href : String
    }


type alias Checklist =
    { items : List Item
    , canRequest : Bool
    }


seatDecoder : Decoder Seat
seatDecoder =
    Decode.map4 Seat
        (Decode.field "step" Decode.string)
        (Decode.field "approver" Decode.string)
        (Decode.field "decision" Decode.string)
        (Decode.field "comment" Decode.string)


snapshotDecoder : Decoder Snapshot
snapshotDecoder =
    Decode.map4 Snapshot
        (nokMoney "debit")
        (nokMoney "credit")
        (Decode.field "accounts" Decode.int)
        (Decode.field "entries" Decode.int)


detailDecoder : Decoder Detail
detailDecoder =
    Decode.succeed Detail
        |> req "id" Decode.int
        |> req "label" Decode.string
        |> req "start" Decode.string
        |> req "end" Decode.string
        |> req "status" Decode.string
        |> req "requestedBy" Decode.string
        |> req "requestedAt" Decode.string
        |> req "closedBy" Decode.string
        |> req "closedAt" Decode.string
        |> req "note" Decode.string
        |> req "closeDue" Decode.string
        |> req "reopenedCount" Decode.int
        |> req "approvals" (Decode.list seatDecoder)
        |> andMap (Decode.maybe (Decode.field "snapshot" snapshotDecoder))
        |> req "unchanged" Decode.bool


itemDecoder : Decoder Item
itemDecoder =
    Decode.succeed Item
        |> req "key" Decode.string
        |> req "label" Decode.string
        |> req "labelNb" Decode.string
        |> req "count" Decode.int
        |> req "failing" Decode.bool
        |> req "blocking" Decode.bool
        |> req "href" Decode.string


checklistDecoder : Decoder Checklist
checklistDecoder =
    Decode.map2 Checklist
        (Decode.field "items" (Decode.list itemDecoder))
        (Decode.field "canRequest" Decode.bool)
