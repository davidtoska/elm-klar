module SequenceTest exposing (suite)

import Expect
import Sequence
import Test exposing (Test, describe, test)


item : Int -> Int -> Sequence.Item
item id grams =
    { orderId = id
    , number = "NF-" ++ String.fromInt id
    , customer = "Synthetic customer"
    , city = "Oslo"
    , windowFromMin = 480
    , windowToMin = 720
    , weightG = grams
    , recorded = False
    }


crew : { free : Bool, route : String, capacityG : Int } -> { id : Int, name : String, free : Bool, reason : String, route : String, capacityG : Int, cooled : Bool, tailLift : Bool, regulated : Bool }
crew c =
    { id = 1, name = "EL 10002", free = c.free, reason = "", route = c.route, capacityG = c.capacityG, cooled = False, tailLift = False, regulated = False }


stops : List Sequence.Item
stops =
    [ item 1 0, item 2 0, item 3 0 ]


suite : Test
suite =
    describe "Sequence"
        [ describe "accept"
            [ test "the answer to the newest change is drawn" <|
                \_ -> Expect.equal True (Sequence.accept { answer = 4, newest = 4 })
            , test "an answer older than the newest change is ignored" <|
                \_ -> Expect.equal False (Sequence.accept { answer = 3, newest = 4 })
            ]
        , test "the preview asks for the draft's orders in order and its crew" <|
            \_ ->
                Sequence.previewPath 7 { items = [ item 3 1000, item 1 2000 ], driver = Just 5, vehicle = Nothing }
                    |> Expect.equal "/api/routes/7/preview?orders=3%2C1&driver=5&vehicle=none"
        , test "the weight of the draft is the sum of its stops" <|
            \_ -> Expect.equal 3000 (Sequence.weightG { items = [ item 3 1000, item 1 2000 ], driver = Nothing, vehicle = Nothing })
        , describe "neighbour"
            [ test "the item after" <| \_ -> Expect.equal (Just 2) (Sequence.neighbour 1 stops |> Maybe.map .orderId)
            , test "the item before the last" <| \_ -> Expect.equal (Just 2) (Sequence.neighbour 3 stops |> Maybe.map .orderId)
            , test "none when it stands alone" <| \_ -> Expect.equal Nothing (Sequence.neighbour 1 [ item 1 0 ] |> Maybe.map .orderId)
            ]
        , describe "crewRank"
            [ test "free and large enough comes first" <|
                \_ -> Expect.equal 0 (Sequence.crewRank "OSL-1" 500000 (crew { free = True, route = "", capacityG = 800000 }))
            , test "free but too small comes second" <|
                \_ -> Expect.equal 1 (Sequence.crewRank "OSL-1" 900000 (crew { free = True, route = "", capacityG = 800000 }))
            , test "on another route is last" <|
                \_ -> Expect.equal 2 (Sequence.crewRank "OSL-1" 0 (crew { free = False, route = "OSL-2", capacityG = 800000 }))
            , test "the route's own vehicle counts as free" <|
                \_ -> Expect.equal 0 (Sequence.crewRank "OSL-1" 0 (crew { free = False, route = "OSL-1", capacityG = 800000 }))
            ]
        ]
