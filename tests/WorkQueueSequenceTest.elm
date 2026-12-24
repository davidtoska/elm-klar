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


view : Maybe (List Shortcut.Keys) -> Queue.State -> Html Msg
view shortcuts =
    Queue.view QueueMsg
        (Queue.selectable
            :: Queue.onKey
                [ { keys = Shortcut.char 'd', label = "Close", onPress = Close }
                , { keys = Shortcut.enter, label = "Open", onPress = Open }
                , { keys = Shortcut.mod (Shortcut.char 'e'), label = "Approve", onPress = Approve }
                ]
            :: (case shortcuts of
                    Just keys ->
                        [ Queue.appShortcuts (List.map (\one -> Shortcut.shortcut one "Test" "Test" ()) keys) ]

                    Nothing ->
                        []
               )
        )
        { label = "Orders", items = Remote.Loaded [ "1", "2", "3" ], ids = Ids.string, id = identity, title = identity, summary = always "", detail = Html.text }


type alias Press =
    { key : String, at : Float, repeat : Bool, ctrl : Bool }


key : String -> Float -> Press
key name at =
    { key = name, at = at, repeat = False, ctrl = False }


ctrl : Press -> Press
ctrl press =
    { press | ctrl = True }


held : Press -> Press
held press =
    { press | repeat = True }


{-| What came out of a row of presses on the selected row: the application's messages,
the selected row, and whether the last press was left to the browser and the page.
-}
type alias Outcome =
    { state : Queue.State, sent : List Msg, left : Bool }


{-| With an application that has not named its shortcuts.
-}
pressAll : List Press -> Outcome
pressAll =
    pressWith Nothing


{-| With these shortcuts given to `appShortcuts`.
-}
pressNamed : List Press -> Outcome
pressNamed =
    pressWith
        (Just
            [ Shortcut.char 'a'
            , Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'd' ]
            , Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'j' ]
            , Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'x' ]
            , Shortcut.sequence [ Shortcut.mod (Shortcut.char 'k'), Shortcut.char 'd' ]
            , Shortcut.sequence [ Shortcut.char 'h', Shortcut.char 'h', Shortcut.char 'd' ]
            , Shortcut.sequence [ Shortcut.char 'g', Shortcut.mod (Shortcut.char 'e') ]
            ]
        )


pressWith : Maybe (List Shortcut.Keys) -> List Press -> Outcome
pressWith shortcuts =
    List.foldl (step shortcuts) { state = Queue.init "q" |> Queue.setSelected Ids.string (Just "1"), sent = [], left = False }


step : Maybe (List Shortcut.Keys) -> Press -> Outcome -> Outcome
step shortcuts press outcome =
    let
        event =
            Encode.object
                [ ( "key", Encode.string press.key )
                , ( "ctrlKey", Encode.bool press.ctrl )
                , ( "repeat", Encode.bool press.repeat )
                , ( "timeStamp", Encode.float press.at )
                ]

        simulated =
            view shortcuts outcome.state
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


checkedOf : Outcome -> List String
checkedOf outcome =
    Queue.checkedIds Ids.string [ "1", "2", "3" ] outcome.state


suite : Test
suite =
    describe "Klar.WorkQueue.onKey and shortcuts of two keys"
        [ describe "with appShortcuts" named
        , describe "without appShortcuts" unnamed
        ]


named : List Test
named =
    [ test "g d and g j and g x are the page's" <|
        \_ ->
            [ "d", "j", "x" ]
                |> List.map (\last -> pressNamed [ key "g" 1000, key last 1200 ])
                |> List.map (\outcome -> { sent = outcome.sent, selected = selectedOf outcome, checked = checkedOf outcome, left = outcome.left })
                |> Expect.equal (List.repeat 3 { sent = [], selected = Just "1", checked = [], left = True })
    , test "a sequence that starts with a modifier: Ctrl, Ctrl+K, d" <|
        \_ ->
            pressNamed [ ctrl (key "Control" 900), ctrl (key "k" 1000), key "d" 1200 ]
                |> Expect.all [ .sent >> Expect.equal [], .left >> Expect.equal True ]
    , test "a sequence that ends with a modifier: g, Ctrl, Ctrl+E" <|
        \_ ->
            pressNamed [ key "g" 1000, ctrl (key "Control" 1100), ctrl (key "e" 1200) ]
                |> Expect.all [ .sent >> Expect.equal [], .left >> Expect.equal True ]
    , test "a sequence of three keys" <|
        \_ ->
            pressNamed [ key "h" 1000, key "h" 1500, key "d" 2300 ]
                |> Expect.all [ .sent >> Expect.equal [], .left >> Expect.equal True ]
    , test "right after a complete shortcut of one letter every key works" <|
        \_ ->
            Expect.all
                [ \_ -> pressNamed [ key "a" 1000, key "j" 1200 ] |> selectedOf |> Expect.equal (Just "2")
                , \_ -> pressNamed [ key "a" 1000, key "x" 1200 ] |> checkedOf |> Expect.equal [ "1" ]
                , \_ -> pressNamed [ key "a" 1000, key "d" 1200 ] |> .sent |> Expect.equal [ Close "1" ]
                ]
                ()
    , test "and right after a letter that means nothing, or Ctrl+C" <|
        \_ ->
            Expect.equal [ [ Close "1" ], [ Close "1" ] ]
                [ pressNamed [ key "q" 1000, key "d" 1200 ] |> .sent
                , pressNamed [ ctrl (key "c" 1000), key "d" 1200 ] |> .sent
                ]
    , test "a wrong key ends the sequence" <|
        \_ ->
            pressNamed [ key "g" 1000, key "q" 1100, key "d" 1200 ] |> .sent |> Expect.equal [ Close "1" ]
    , test "a key of the row that no sequence goes on with works within one" <|
        \_ ->
            pressNamed [ key "g" 1000, key "Enter" 1100 ] |> .sent |> Expect.equal [ Open "1" ]
    , test "after a pause, and after the sequence, d is the row's" <|
        \_ ->
            Expect.equal [ [ Close "1" ], [ Close "1" ] ]
                [ pressNamed [ key "g" 1000, key "d" 2200 ] |> .sent
                , pressNamed [ key "g" 1000, key "d" 1200, key "d" 1300 ] |> .sent
                ]
    , test "holding d at the end of g d does not reach the row" <|
        \_ ->
            pressNamed [ key "g" 1000, key "d" 1200, held (key "d" 1700) ]
                |> Expect.all [ .sent >> Expect.equal [], .left >> Expect.equal True ]
    ]


unnamed : List Test
unnamed =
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
    , test "the queue's own x works right after any letter, and once while it is held" <|
        \_ ->
            Expect.equal [ [ "1" ], [ "1" ] ]
                [ pressAll [ key "a" 1000, key "x" 1200 ] |> checkedOf
                , pressAll [ key "x" 1000, held (key "x" 1500) ] |> checkedOf
                ]
    , test "j moves right after any letter, and a held j keeps moving" <|
        \_ ->
            Expect.equal [ Just "2", Just "2", Just "3" ]
                [ pressAll [ key "a" 1000, key "j" 1200 ] |> selectedOf
                , pressAll [ key "j" 1000 ] |> selectedOf
                , pressAll [ key "j" 1000, held (key "j" 1500) ] |> selectedOf
                ]
    , test "an arrow after g ends the sequence" <|
        \_ ->
            pressAll [ key "g" 1000, key "ArrowDown" 1100, key "d" 1200 ] |> .sent |> Expect.equal [ Close "2" ]
    ]
