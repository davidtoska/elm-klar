module ReceivingTest exposing (suite)

import Api.Receiving exposing (Item)
import Context exposing (Context)
import Dict
import Expect
import Json.Encode as E
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Toast as Toast
import Page.Receiving as Receiving exposing (Msg(..))
import Page.ReceivingParts exposing (addressOf, chosenIn, nextAfter, successorOf)
import Test exposing (Test, describe, test)


item : String -> Item
item id =
    { id = id, kind = "purchases", title = id, status = "placed", supplier = "", warehouse = "", warehouseTitle = "", due = "", bucket = "week", open = 1, revision = 1, lines = [] }


next : Maybe String -> List String -> Maybe String
next successor ids =
    nextAfter successor (List.map item ids) |> Maybe.map .id


context : Context
context =
    Context.init Settings.default
        { actor = { id = "ingrid", name = "Ingrid", role = "warehouse", org = "harbor", scope = "" }
        , email = ""
        , title = ""
        , permissions = []
        , preferences = E.null
        , languageChosen = False
        , zone = { name = "Europe/Oslo", default = 60, eras = [] }
        , demo = False
        }
        "seed"


did : Msg -> Receiving.Model -> Receiving.Model
did msg model =
    Receiving.update context identity msg model |> (\( next_, _, _ ) -> next_)


count : Float -> Receiving.Model -> Receiving.Model
count n model =
    { model | rows = List.map (\r -> { r | received = Just n }) model.rows }


expected : String -> Item
expected id =
    { id = id, kind = "purchases", title = id, status = "placed", supplier = "", warehouse = "", warehouseTitle = "", due = "", bucket = "week", open = 10, revision = 1, lines = [ { id = "l", product = "p", title = "P", sku = "S", ean = "", expected = 10, due = "" } ] }


{-| The receipt for A is on its way, and the person counts B.
-}
countingB : Receiving.Model
countingB =
    Receiving.init
        |> did (Loaded (Ok (List.map expected [ "A", "B", "C" ])))
        |> did (Choose "A")
        |> count 3
        |> did Post
        |> did (Choose "B")
        |> count 7
        |> did (NoteInput "two boxes were wet")


{-| What the person sees of B and what is kept for A.
-}
seen : Receiving.Model -> { selected : Maybe String, received : List (Maybe Float), note : String, notice : Maybe String, busy : Bool, keptForA : Maybe (List (Maybe Float)) }
seen model =
    { selected = model.selected, received = List.map .received model.rows, note = model.note, notice = model.notice, busy = model.busy, keptForA = Dict.get "A" model.desks |> Maybe.map (.rows >> List.map .received) }


suite : Test
suite =
    describe "Receiving"
        [ chosen, elsewhere ]


elsewhere : Test
elsewhere =
    describe "The answer for A comes while B is counted"
        [ test "a good one leaves B as it is and forgets what was typed for A" <|
            \_ ->
                countingB
                    |> did (PostReply (expected "A") (Ok { record = "A", kind = "purchases", revision = 2, message = "", command = "c" }))
                    |> did (Loaded (Ok (List.map expected [ "B", "C" ])))
                    |> Expect.all
                        [ seen >> Expect.equal { selected = Just "B", received = [ Just 7 ], note = "two boxes were wet", notice = Nothing, busy = False, keptForA = Nothing }
                        , .toast >> Toast.count >> Expect.equal 1
                        ]
        , test "a refusal is not said of B, and A keeps what was typed" <|
            \_ ->
                countingB
                    |> did (PostReply (expected "A") (Err (Remote.problem Remote.conflict)))
                    |> Expect.all
                        [ seen >> Expect.equal { selected = Just "B", received = [ Just 7 ], note = "two boxes were wet", notice = Nothing, busy = False, keptForA = Just [ Just 3 ] }
                        , .wish >> Expect.equal countingB.wish
                        , .toast >> Toast.count >> Expect.equal 1
                        ]
        , test "the refusal is said of A while A is on screen" <|
            \_ ->
                countingB
                    |> did (Choose "A")
                    |> did (PostReply (expected "A") (Err (Remote.problem Remote.conflict)))
                    |> .notice
                    |> Expect.notEqual Nothing
        ]


chosen : Test
chosen =
    describe "What is chosen once a receipt is posted"
        [ test "the purchase after it" <|
            \_ -> next (successorOf "b" (List.map item [ "a", "b", "c" ])) [ "a", "c" ] |> Expect.equal (Just "c")
        , test "the only purchase again when a part of it is still expected" <|
            \_ -> next (successorOf "a" [ item "a" ]) [ "a" ] |> Expect.equal (Just "a")
        , test "the first when the successor is gone as well" <|
            \_ -> next (Just "c") [ "a" ] |> Expect.equal (Just "a")
        , test "nothing when nothing is left" <|
            \_ -> next Nothing [] |> Expect.equal Nothing
        , test "the address names the chosen delivery" <|
            \_ -> [ Just "harbor-purchase-open-001", Just "a & b", Nothing ] |> List.map (addressOf >> chosenIn) |> Expect.equal [ Just "harbor-purchase-open-001", Just "a & b", Nothing ]
        ]
