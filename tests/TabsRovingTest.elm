module TabsRovingTest exposing (suite)

{-| The keys of a tab strip, now taken from Klar.Internal.Roving: the edges of the
strip that have no key to bind.
-}

import Expect
import Json.Encode as Encode
import Klar.Tabs as Tabs
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TabsMsg (Tabs.Msg Int)


suite : Test
suite =
    describe "Klar.Tabs keys"
        [ test "Home on the first tab and End on the last bind nothing" <|
            \_ ->
                Expect.all
                    [ \_ -> sends 0 "Home" three |> Expect.err
                    , \_ -> sends 2 "End" three |> Expect.err
                    ]
                    ()
        , test "a single tab binds no key" <|
            \_ ->
                Expect.all
                    [ \_ -> sends 0 "ArrowRight" one |> Expect.err
                    , \_ -> sends 0 "Home" one |> Expect.err
                    ]
                    ()
        , test "a vertical strip: ArrowUp wraps from the first to the last tab" <|
            \_ ->
                sends 0 "ArrowUp" (Tabs.vertical :: three_)
                    |> Result.map (\(TabsMsg m) -> Tabs.active (Tuple.first (Tabs.update m (Tabs.init "t" 0))))
                    |> Expect.equal (Ok 2)
        , test "a disabled tab is skipped by Home" <|
            \_ ->
                sends 2 "Home" [ Tabs.tabs [ Tabs.tab 0 "A" |> Tabs.disabledTab, Tabs.tab 1 "B", Tabs.tab 2 "C" ] ]
                    |> Result.map (\(TabsMsg m) -> Tabs.active (Tuple.first (Tabs.update m (Tabs.init "t" 2))))
                    |> Expect.equal (Ok 1)
        ]


three_ : List (Tabs.Attribute Int Msg)
three_ =
    [ Tabs.tabs [ Tabs.tab 0 "A", Tabs.tab 1 "B", Tabs.tab 2 "C" ] ]


three : List (Tabs.Attribute Int Msg)
three =
    three_


one : List (Tabs.Attribute Int Msg)
one =
    [ Tabs.tabs [ Tabs.tab 0 "A" ] ]


sends : Int -> String -> List (Tabs.Attribute Int Msg) -> Result String Msg
sends index key attributes =
    Tabs.view TabsMsg attributes (Tabs.init "t" index)
        |> Query.fromHtml
        |> Query.find [ Selector.id ("t-tab-" ++ String.fromInt index) ]
        |> Event.simulate
            (Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string key )
                    , ( "ctrlKey", Encode.bool False )
                    , ( "metaKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool False )
                    , ( "altKey", Encode.bool False )
                    ]
                )
            )
        |> Event.toResult
