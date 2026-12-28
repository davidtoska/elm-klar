module AnotherWishTest exposing (suite)

{-| What a person begins anew is another wish than the one whose answer was lost, and what they take up again is the same.
-}

import Api.Receiving exposing (Item)
import Api.Records as Records
import Api.Schedule exposing (Job)
import Context exposing (Context)
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Page.Discussion as Discussion
import Page.Receiving as Receiving
import Page.Recovery as Recovery
import Page.Schedule as Schedule
import Page.ScheduleModel as ScheduleModel
import Page.Shipment as Shipment
import Test exposing (Test, describe, test)
import Wish exposing (Wish)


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


lost : Wish -> Wish
lost =
    Wish.settle (Err (Remote.problem Remote.network))


{-| A press at this revision whose answer was lost.
-}
unanswered : String -> Int -> { a | wish : Wish } -> { a | wish : Wish }
unanswered record revision model =
    { model | wish = Wish.begin record revision model.wish |> Tuple.first |> lost }


pressed : String -> Int -> { a | wish : Wish } -> { number : String, revision : Int }
pressed record revision model =
    Wish.begin record revision model.wish |> Tuple.second


delivery : String -> Int -> Int -> Item
delivery id revision open =
    { id = id
    , kind = "purchases"
    , title = id
    , status = "placed"
    , supplier = ""
    , warehouse = ""
    , warehouseTitle = ""
    , due = ""
    , bucket = "week"
    , open = open
    , revision = revision
    , lines = [ { id = "l", product = "p", title = "", sku = "", ean = "", expected = open, due = "" } ]
    }


{-| The list as it was read, with this delivery chosen by the address.
-}
desk : List Item -> String -> Receiving.Model -> Receiving.Model
desk items id model =
    Receiving.enter identity ("chosen=" ++ id) { model | items = Remote.Loaded items } |> Tuple.first


received : Maybe Float -> Receiving.Model -> Receiving.Model
received quantity model =
    { model | rows = List.map (\r -> { r | received = quantity }) model.rows }


{-| Five of ten were received on the first delivery, and the answer was lost.
-}
halfReceived : Receiving.Model
halfReceived =
    desk [ delivery "a" 3 10, delivery "b" 1 4 ] "a" Receiving.init |> received (Just 5) |> unanswered "a" 3


shipment : String -> Int -> Shipment.Model -> Shipment.Model
shipment status revision model =
    case
        D.decodeString Records.detailDecoder
            ("""{"record":{"id":"s1","kind":"shipments","title":"","status":\"""" ++ status ++ """","revision":""" ++ String.fromInt revision ++ ""","parent":"","customer":"","updated":"","data":{}},"actions":[],"related":[],"history":[],"facts":[],"sections":[]}""")
    of
        Ok detail ->
            shipmentDid (Shipment.Loaded (Ok detail)) model

        Err _ ->
            model


shipmentDid : Shipment.Msg -> Shipment.Model -> Shipment.Model
shipmentDid msg model =
    let
        ( next, _, _ ) =
            Shipment.update context identity msg model
    in
    next


ask : Schedule.Model -> Schedule.Model
ask model =
    let
        ( next, _, _ ) =
            Schedule.update context identity (ScheduleModel.Ask (Job "w1" "" 4 2 "" "" "" "" "" "")) model
    in
    next


discuss : Maybe String -> Discussion.Model -> Discussion.Model
discuss record model =
    Discussion.enter identity record model |> Tuple.first


recover : String -> Recovery.Model -> Recovery.Model
recover order model =
    let
        ( next, _, _ ) =
            Recovery.enter { scope = identity, record = order, locale = Locale.en, seed = "seed" } model
    in
    next


suite : Test
suite =
    describe "Another wish"
        [ describe "receiving"
            [ test "the rest of a delivery that was changed meanwhile is another receipt, on the revision on screen" <|
                \_ ->
                    let
                        read =
                            [ delivery "a" 4 5, delivery "b" 1 4 ]

                        back =
                            halfReceived |> desk [ delivery "a" 3 10, delivery "b" 1 4 ] "b" |> desk read "b" |> desk read "a"
                    in
                    ( List.map .received back.rows, pressed "a" 4 back )
                        |> Expect.all
                            [ Tuple.first >> Expect.equal [ Nothing ]
                            , Tuple.second >> .revision >> Expect.equal 4
                            , Tuple.second >> .number >> Expect.notEqual (pressed "a" 3 halfReceived).number
                            ]
            , test "the typed rows are taken up again with their posting, also when the list was read before the other was chosen" <|
                \_ ->
                    let
                        read =
                            [ delivery "a" 4 5, delivery "b" 1 4 ]

                        back =
                            halfReceived |> desk read "a" |> desk read "b" |> desk read "a"
                    in
                    ( List.map .received back.rows, pressed "a" 4 back )
                        |> Expect.equal ( [ Just 5 ], pressed "a" 3 halfReceived )
            , test "no number comes twice for one delivery, whatever was put aside in between" <|
                \_ ->
                    let
                        list revision =
                            [ delivery "a" revision 5, delivery "b" 1 4 ]

                        first =
                            Receiving.init |> desk (list 1) "b" |> received (Just 1) |> desk (list 1) "a"

                        second =
                            first |> desk (list 1) "b" |> desk (list 2) "a"

                        third =
                            second |> desk (list 2) "b" |> desk (list 3) "a"

                        numbers =
                            List.map (\model -> (pressed "a" 1 model).number) [ first, second, third ]
                    in
                    numbers |> List.map (\n -> List.length (List.filter ((==) n) numbers)) |> Expect.equal [ 1, 1, 1 ]
            ]
        , test "a booking dialog that is opened again sends the work as it is now" <|
            \_ ->
                let
                    before =
                        ask Schedule.init |> unanswered "w1" 3
                in
                pressed "w1" 4 (ask before)
                    |> Expect.all [ .revision >> Expect.equal 4, .number >> Expect.notEqual (pressed "w1" 3 before).number ]
        , test "the next step of a shipment is sent on the revision the step before it made" <|
            \_ ->
                let
                    started =
                        Shipment.init |> shipment "planned" 3 |> shipmentDid Shipment.Start |> shipmentDid (Shipment.Replied (Err (Remote.problem Remote.network)))

                    packed =
                        started |> shipment "picking" 4 |> shipmentDid Shipment.Pack
                in
                -- The wish that is held says what was sent.
                ( packed.busy, pressed "s1/pack" 9 packed |> .revision ) |> Expect.equal ( True, 4 )
        , test "a page with a step on its way is not left without a question" <|
            \_ ->
                let
                    sent =
                        Shipment.init |> shipment "planned" 3 |> shipmentDid Shipment.Start
                in
                [ Shipment.init |> shipment "planned" 3, sent, shipment "planned" 3 sent ]
                    |> List.map Shipment.isDirty
                    |> Expect.equal [ False, True, False ]
        , test "a step whose answer was lost is sent again as it was" <|
            \_ ->
                Shipment.init
                    |> shipment "planned" 3
                    |> shipmentDid Shipment.Start
                    |> shipmentDid (Shipment.Replied (Err (Remote.problem Remote.network)))
                    |> shipment "picking" 4
                    |> shipmentDid Shipment.Start
                    |> pressed "s1/start-pick" 9
                    |> .revision
                    |> Expect.equal 3
        , test "the same words after a visit to another record are another comment" <|
            \_ ->
                let
                    written =
                        discuss (Just "orders/o1") Discussion.init
                in
                [ written |> discuss Nothing |> discuss (Just "orders/o1"), written |> discuss (Just "orders/o2") |> discuss (Just "orders/o1"), discuss (Just "orders/o1") written ]
                    |> List.map (\model -> Wish.number model.wish == Wish.number written.wish)
                    |> Expect.equal [ False, False, True ]
        , test "decisions on the suggestions of an order after a visit to another one are new decisions" <|
            \_ ->
                let
                    decided =
                        recover "o1" Recovery.init |> unanswered "o1" 3
                in
                pressed "o1" 4 (decided |> recover "o2" |> recover "o1")
                    |> Expect.all [ .revision >> Expect.equal 4, .number >> Expect.notEqual (pressed "o1" 3 decided).number ]
        ]
