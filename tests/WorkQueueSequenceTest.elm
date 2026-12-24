module WorkQueueSequenceTest exposing (suite)

{-| The keys of `WorkQueue.onKey` beside an application's shortcuts of two keys: the
last key of `g d` belongs to the shortcut, `d` alone to the row.
-}

import Expect
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.Remote as Remote
import Klar.Shortcut as Shortcut
import Klar.WorkQueue as Queue
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type Msg
    = QueueMsg Queue.Msg
    | Close String
    | Open String
    | Approve String


view : Queue.State -> Html Msg
view =
    Queue.view QueueMsg
        [ Queue.onKey
            [ { keys = Shortcut.char 'd', label = "Close", onPress = Close }
            , { keys = Shortcut.enter, label = "Open", onPress = Open }
            , { keys = Shortcut.mod (Shortcut.char 'e'), label = "Approve", onPress = Approve }
            ]
        ]
        { label = "Orders", items = Remote.Loaded [ "1", "2", "3" ], ids = Ids.string, id = identity, title = identity, summary = always "", detail = Html.text }


type alias Press =
    { key : String, at : Float, repeat : Bool, ctrl : Bool }


key : String -> Float -> Press
key name at =
    { key = name, at = at, repeat = False, ctrl = False }


held : Press -> Press
held press =
    { press | repeat = True }


{-| What came out of a row of presses on the selected row: the application's messages,
the selected row, and whether the last press was left to the browser and the page.
-}
type alias Outcome =
    { state : Queue.State, sent : List Msg, left : Bool }


pressAll : List Press -> Outcome
pressAll =
    List.foldl step { state = Queue.init "q" |> Queue.setSelected Ids.string (Just "1"), sent = [], left = False }


step : Press -> Outcome -> Outcome
step press outcome =
    let
        event =
            Encode.object
                [ ( "key", Encode.string press.key )
                , ( "ctrlKey", Encode.bool press.ctrl )
                , ( "repeat", Encode.bool press.repeat )
                , ( "timeStamp", Encode.float press.at )
                ]

        simulated =
            view outcome.state
                |> Query.fromHtml
                |> Query.find [ S.id ("q-item-" ++ Maybe.withDefault "" (Queue.selected Ids.string outcome.state)) ]
                |> Event.simulate (Event.custom "keydown" event)

        prevented =
            Event.expectPreventDefault simulated == Expect.pass

        stopped =
            Event.expectStopPropagation simulated == Expect.pass
    in
    case Event.toResult simulated of
        Ok (QueueMsg inner) ->
            { outcome | state = Queue.update inner outcome.state |> Tuple.first, left = not prevented && not stopped }

        Ok msg ->
            { outcome | sent = outcome.sent ++ [ msg ], left = not prevented && not stopped }

        Err _ ->
            { outcome | left = True }


selectedOf : Outcome -> Maybe String
selectedOf outcome =
    Queue.selected Ids.string outcome.state


suite : Test
suite =
    describe "Klar.WorkQueue.onKey and shortcuts of two keys"
        [ test "g d leaves d to the page" <|
            \_ ->
                pressAll [ key "g" 1000, key "d" 1200 ]
                    |> Expect.all [ .sent >> Expect.equal [], .left >> Expect.equal True ]
        , test "g itself is left to the page" <|
            \_ ->
                pressAll [ key "g" 1000 ] |> .left |> Expect.equal True
        , test "d alone is the row's, and is not left to the page" <|
            \_ ->
                pressAll [ key "d" 1000 ]
                    |> Expect.all [ .sent >> Expect.equal [ Close "1" ], .left >> Expect.equal False ]
        , test "g, a pause, then d is the row's" <|
            \_ ->
                pressAll [ key "g" 1000, key "d" 2200 ] |> .sent |> Expect.equal [ Close "1" ]
        , test "the key after the sequence is the row's again" <|
            \_ ->
                pressAll [ key "g" 1000, key "d" 1200, key "d" 1300 ] |> .sent |> Expect.equal [ Close "1" ]
        , test "holding d at the end of g d does not reach the row" <|
            \_ ->
                pressAll [ key "g" 1000, key "d" 1200, held (key "d" 1700), held (key "d" 1730) ]
                    |> Expect.all [ .sent >> Expect.equal [], .left >> Expect.equal True ]
        , test "holding d sends its message once, and keeps the repeats from the page" <|
            \_ ->
                pressAll [ key "d" 1000, held (key "d" 1500), held (key "d" 1530) ]
                    |> Expect.all [ .sent >> Expect.equal [ Close "1" ], .left >> Expect.equal False ]
        , test "a held g counts from its first press" <|
            \_ ->
                pressAll [ key "g" 1000, held (key "g" 1500), held (key "g" 2100), key "d" 2300 ] |> .sent |> Expect.equal [ Close "1" ]
        , test "named keys and keys with Ctrl work right after g" <|
            \_ ->
                let
                    e =
                        key "e" 1200
                in
                pressAll [ key "g" 1000, key "Enter" 1100, { e | ctrl = True } ] |> .sent |> Expect.equal [ Open "1", Approve "1" ]
        , test "g j is left to the page, j alone moves, and a held j keeps moving" <|
            \_ ->
                Expect.equal [ Just "1", Just "2", Just "3" ]
                    [ pressAll [ key "g" 1000, key "j" 1200 ] |> selectedOf
                    , pressAll [ key "j" 1000 ] |> selectedOf
                    , pressAll [ key "j" 1000, held (key "j" 1500) ] |> selectedOf
                    ]
        , test "an arrow after g ends the sequence" <|
            \_ ->
                pressAll [ key "g" 1000, key "ArrowDown" 1100, key "d" 1200 ] |> .sent |> Expect.equal [ Close "2" ]
        ]
