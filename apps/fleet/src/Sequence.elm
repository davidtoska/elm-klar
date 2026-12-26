module Sequence exposing
    ( Draft
    , Item
    , accept
    , crewRank
    , draftOf
    , fromOrder
    , neighbour
    , orderIds
    , previewPath
    , weightG
    )

{-| What the sequence editor (plan screen 11) edits, without the page: the draft (the stops in
order and the crew), how it becomes a preview request, which preview answer may be shown, and in
which order the vehicles are offered.

The draft holds only plain values, so `Klar.History` can compare two drafts with `==`.

-}

import Api
import Api.Routes exposing (Crew, Detail)
import Url.Builder


{-| One stop of the draft: the order and what the list shows of it. A recorded stop (arrived,
delivered, failed) keeps its place.
-}
type alias Item =
    { orderId : Int
    , number : String
    , customer : String
    , city : String
    , windowFromMin : Int
    , windowToMin : Int
    , weightG : Int
    , recorded : Bool
    }


type alias Draft =
    { items : List Item
    , driver : Maybe Int
    , vehicle : Maybe Int
    }


{-| The draft of a route as it is stored: the stops that are on it (not skipped), in sequence.
-}
draftOf : Detail -> Draft
draftOf detail =
    { items =
        detail.stops
            |> List.filter (\s -> s.status /= "skipped")
            |> List.sortBy .seq
            |> List.map
                (\s ->
                    { orderId = s.orderId
                    , number = s.orderNumber
                    , customer = s.customer
                    , city = s.city
                    , windowFromMin = s.windowFromMin
                    , windowToMin = s.windowToMin
                    , weightG = s.weightG
                    , recorded = s.status /= "pending"
                    }
                )
    , driver = detail.route.driverId
    , vehicle = detail.route.vehicleId
    }


{-| An unplanned order of the pool, as a new stop.
-}
fromOrder : Api.Order -> Item
fromOrder order =
    { orderId = order.id
    , number = order.number
    , customer = order.customer
    , city = order.city
    , windowFromMin = order.windowFromMin
    , windowToMin = order.windowToMin
    , weightG = order.weightG
    , recorded = False
    }


{-| The item after the one with this order, or the one before it when it is the last.
-}
neighbour : Int -> List { a | orderId : Int } -> Maybe { a | orderId : Int }
neighbour orderId items =
    case items of
        first :: second :: rest ->
            if first.orderId == orderId then
                Just second

            else if second.orderId == orderId then
                Just (List.head rest |> Maybe.withDefault first)

            else
                neighbour orderId (second :: rest)

        _ ->
            Nothing


orderIds : Draft -> List Int
orderIds draft =
    List.map .orderId draft.items


weightG : Draft -> Int
weightG draft =
    List.sum (List.map .weightG draft.items)


{-| `GET /api/routes/{id}/preview` for the draft: the server computes the plan and writes nothing.
-}
previewPath : Int -> Draft -> String
previewPath routeId draft =
    let
        crew name value =
            Url.Builder.string name (Maybe.map String.fromInt value |> Maybe.withDefault "none")
    in
    Url.Builder.absolute [ "api", "routes", String.fromInt routeId, "preview" ]
        [ Url.Builder.string "orders" (String.join "," (List.map String.fromInt (orderIds draft)))
        , crew "driver" draft.driver
        , crew "vehicle" draft.vehicle
        ]


{-| A preview answer is drawn only when it answers the newest change: every change counts one
generation up, and an answer that comes back late, for an older draft, is dropped.
-}
accept : { answer : Int, newest : Int } -> Bool
accept generations =
    generations.answer == generations.newest


{-| Where a driver or vehicle comes in the list: free and fitting first (0), free but too small for
the draft's weight (1), then the ones that are taken or unavailable (2), which are offered
disabled with the reason. The crew of this route itself counts as free.
-}
crewRank : String -> Int -> Crew -> Int
crewRank routeCode weight crew =
    if not (crew.free || crew.route == routeCode) then
        2

    else if crew.capacityG > 0 && crew.capacityG < weight then
        1

    else
        0
