module TreeSelectStatusTest exposing (suite)

{-| The popup of `Klar.TreeSelect` keeps one polite live region for as long as it
is open; only its text changes (the count, "No matches", the loading text), and the
visible footer status is not a second live region.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Locale as Locale
import Klar.Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.TreeSelect as TreeSelect exposing (Single)
import Support.PickingDrive as Drive
import Support.PickingTrees as Trees
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = TS (TreeSelect.Msg String)


view : List (TreeSelect.Attribute String Msg) -> TreeSelect.State Single String -> Html Msg
view extra state =
    TreeSelect.view TS (TreeSelect.label "Site" :: TreeSelect.nodes Trees.cities :: extra) state


feed : Maybe Msg -> TreeSelect.State Single String -> TreeSelect.State Single String
feed maybe state =
    case maybe of
        Just (TS inner) ->
            TreeSelect.update inner state |> Tuple.first

        Nothing ->
            state


opened : TreeSelect.State Single String
opened =
    let
        closed =
            TreeSelect.init "site" TreeSelect.single
    in
    feed (Drive.fire [ Selector.id "site" ] (Drive.key "Enter") (view [] closed)) closed


searched : List (TreeSelect.Attribute String Msg) -> String -> TreeSelect.State Single String
searched extra text =
    feed (Drive.fire [ Selector.id "site-search" ] (Event.input text) (view extra opened)) opened


liveRegion : List Selector
liveRegion =
    [ Selector.class "klar-sr-only", Selector.attribute (Attr.attribute "role" "status") ]


contains : String -> List (TreeSelect.Attribute String Msg) -> TreeSelect.State Single String -> Bool
contains text extra state =
    Drive.has (liveRegion ++ [ Selector.containing [ Selector.text text ] ]) (view extra state)


suite : Test
suite =
    describe "TreeSelect live status"
        [ test "the count is said by exactly one live region while open and loaded" <|
            \_ ->
                Expect.equal 1 (Drive.count (liveRegion ++ [ Selector.containing [ Selector.text "options" ] ]) (view [] opened))
        , test "No matches is said by exactly one live region while the search matches nothing" <|
            \_ ->
                Expect.equal 1 (Drive.count (liveRegion ++ [ Selector.containing [ Selector.text "No matches" ] ]) (view [] (searched [] "zzzzqq")))
        , test "the live region says the count, then No matches, in English" <|
            \_ ->
                Expect.equal [ True, True ]
                    [ Drive.has (liveRegion ++ [ Selector.containing [ Selector.text "options" ] ]) (view [] opened)
                    , contains "No matches" [] (searched [] "zzzzqq")
                    ]
        , test "the live region says Ingen treff in Norwegian" <|
            \_ ->
                let
                    nb =
                        [ TreeSelect.settings (Settings.withLocale Locale.nb Settings.default) ]
                in
                Expect.equal True (contains "Ingen treff" nb (searched nb "zzzzqq"))
        , test "the visible footer status is not a second live region" <|
            \_ ->
                Expect.equal 0
                    (Drive.count
                        [ Selector.class "klar-select__status"
                        , Selector.attribute (Attr.attribute "role" "status")
                        ]
                        (view [] opened)
                    )
        , test "the live region says the loading text while the options load" <|
            \_ ->
                let
                    loading =
                        view [ TreeSelect.remote Loading ] opened
                in
                Expect.equal True (Drive.has (liveRegion ++ [ Selector.containing [ Selector.text "Loading" ] ]) loading)
        ]
