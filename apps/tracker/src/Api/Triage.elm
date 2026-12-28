module Api.Triage exposing (Item, Queue, duplicates, queue)

{-| The triage queue: the issues that wait, and the possible duplicates of one of them. The actions
are `Api.Issues.triage`.
-}

import Api exposing (Issue)
import Dict exposing (Dict)
import Json.Decode as D exposing (Decoder)
import Klar.Remote as Remote
import Time


type alias Item =
    { issue : Issue, description : String, reporter : String, createdAt : Time.Posix }


type alias Queue =
    { items : List Item, total : Int, handledToday : Int, labels : Dict String (List String) }


queue : (Result Remote.Problem Queue -> msg) -> Cmd msg
queue =
    Api.get "triage"
        (D.map4 Queue
            (D.field "items" (D.list itemDecoder))
            (D.field "total" D.int)
            (D.field "handledToday" D.int)
            (D.field "labels" (D.dict (D.list D.string)))
        )


itemDecoder : Decoder Item
itemDecoder =
    D.map4 Item
        Api.issueDecoder
        (D.field "description" D.string)
        (D.field "reporterName" D.string)
        (D.field "createdAt" Api.momentDecoder)


duplicates : Int -> (Result Remote.Problem (List Issue) -> msg) -> Cmd msg
duplicates id =
    Api.get ("issues/" ++ String.fromInt id ++ "/duplicates") (D.field "items" (D.list Api.issueDecoder))
