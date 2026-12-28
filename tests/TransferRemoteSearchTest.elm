module TransferRemoteSearchTest exposing (suite)

{-| The pause of 300 ms before `query` changes cannot be driven here (no time in elm-test, and
the settle message is internal), so only the state before it is tested.

`Transfer.serverSearch` and `Transfer.query`: with the server doing the searching, the
"Available" box does not filter the items it is given, the states of the `remote` (loading,
failed, refreshing) show as usual, and the query is the text of the box after a pause.

-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Select.Option as Option exposing (Option)
import Klar.Settings as Settings
import Klar.Transfer as Transfer
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Selector as Selector exposing (Selector)


ids : Ids Int
ids =
    Ids.int


found : List (Option Int)
found =
    [ Option.option 1 "Coffee", Option.option 2 "Cocoa", Option.option 3 "Tea" ]


type Msg
    = TR (Transfer.Msg Int)
    | Retried


field : Transfer.State Int
field =
    Transfer.init "products"


view : List (Transfer.Attribute Int Msg) -> Remote (List (Option Int)) -> Transfer.State Int -> Html Msg
view extra data state =
    Transfer.view TR ([ Transfer.label "Products", Transfer.remote ids data, Transfer.onRetry Retried ] ++ extra) state


typeIn : List (Transfer.Attribute Int Msg) -> Remote (List (Option Int)) -> String -> Transfer.State Int -> Transfer.State Int
typeIn extra data text state =
    case Drive.fire [ Selector.id "products" ] (Event.input text) (view extra data state) of
        Just (TR inner) ->
            Transfer.update inner state |> Tuple.first

        _ ->
            state


hasRow : Int -> Html Msg -> Bool
hasRow n =
    Drive.has [ Selector.id ("products-a-" ++ String.fromInt n) ]


suite : Test
suite =
    describe "Transfer.serverSearch"
        [ test "without it the box filters the items locally" <|
            \_ ->
                let
                    typed =
                        typeIn [] (Loaded found) "tea" field
                in
                Expect.all
                    [ \h -> Expect.equal True (hasRow 0 h)
                    , \h -> Expect.equal False (hasRow 1 h)
                    ]
                    (view [] (Loaded found) typed)
        , test "with it the box does not filter: the server's items all show" <|
            \_ ->
                let
                    typed =
                        typeIn [ Transfer.serverSearch ] (Loaded found) "tea" field
                in
                Expect.all
                    [ \h -> Expect.equal True (hasRow 0 h)
                    , \h -> Expect.equal True (hasRow 1 h)
                    , \h -> Expect.equal True (hasRow 2 h)
                    ]
                    (view [ Transfer.serverSearch ] (Loaded found) typed)
        , test "the query is empty until the pause has passed" <|
            \_ ->
                typeIn [ Transfer.serverSearch ] (Loaded found) "tea" field
                    |> Transfer.query
                    |> Expect.equal ""
        , test "new answers replace the rows" <|
            \_ ->
                let
                    typed =
                        typeIn [ Transfer.serverSearch ] (Loaded found) "tea" field

                    answer =
                        Loaded [ Option.option 3 "Tea" ]
                in
                Expect.all
                    [ \h -> Expect.equal True (hasRow 0 h)
                    , \h -> Expect.equal False (hasRow 1 h)
                    ]
                    (view [ Transfer.serverSearch ] answer typed)
        , test "while the answer is on its way the old hits stay, dimmed and busy" <|
            \_ ->
                let
                    h =
                        view [ Transfer.serverSearch ] (Remote.refresh (Loaded found)) field
                in
                Expect.all
                    [ \_ -> Expect.equal True (Drive.has [ Selector.class "klar-refreshing", Selector.attribute (Attr.attribute "aria-busy" "true") ] h)
                    , \_ -> Expect.equal True (hasRow 2 h)
                    ]
                    ()
        , test "loading shows busy rows and a failed search shows the problem with a retry" <|
            \_ ->
                let
                    loading =
                        view [ Transfer.serverSearch ] Loading field

                    failed =
                        view [ Transfer.serverSearch ] (Failed (Remote.problem Remote.network)) field
                in
                Expect.all
                    [ \_ -> Expect.equal True (Drive.has [ Selector.attribute (Attr.attribute "aria-busy" "true") ] loading)
                    , \_ -> Expect.equal True (Drive.has [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ] failed)
                    ]
                    ()
        , test "the filter of Chosen stays local" <|
            \_ ->
                let
                    chosen =
                        Transfer.setValues ids [ 1, 3 ] field

                    typed =
                        case Drive.fire [ Selector.id "products-chosen-filter" ] (Event.input "tea") (view [ Transfer.serverSearch ] (Loaded found) chosen) of
                            Just (TR inner) ->
                                Transfer.update inner chosen |> Tuple.first

                            _ ->
                                chosen

                    h =
                        view [ Transfer.serverSearch ] (Loaded found) typed
                in
                Expect.all
                    [ \_ -> Expect.equal True (Drive.has [ Selector.id "products-c-0" ] h)
                    , \_ -> Expect.equal False (Drive.has [ Selector.id "products-c-1" ] h)
                    ]
                    ()
        , test "setValues while searching keeps showing every hit" <|
            \_ ->
                let
                    typed =
                        typeIn [ Transfer.serverSearch ] (Loaded found) "zzz" field |> Transfer.setValues ids [ 1 ]
                in
                Expect.all
                    [ \h -> Expect.equal True (hasRow 0 h)
                    , \h -> Expect.equal True (hasRow 1 h)
                    ]
                    (view [ Transfer.serverSearch ] (Loaded found) typed)
        , test "clear while searching keeps showing every hit" <|
            \_ ->
                let
                    typed =
                        typeIn [ Transfer.serverSearch ] (Loaded found) "zzz" field |> Transfer.clear
                in
                Expect.equal True (hasRow 2 (view [ Transfer.serverSearch ] (Loaded found) typed))
        , test "saved options keep their label and a normal row when the hits do not have them" <|
            \_ ->
                let
                    saved =
                        Transfer.setOptions ids [ Option.option 9 "Sugar" ] field

                    h =
                        view [ Transfer.serverSearch ] (Loaded found) saved
                in
                Expect.all
                    [ \_ -> Expect.equal True (Drive.has [ Selector.id "products-c-0", Selector.containing [ Selector.text "Sugar" ] ] h)
                    , \_ -> Expect.equal False (Drive.has [ Selector.class "klar-transfer__row--unknown" ] h)
                    , \_ -> Expect.equal [ 9 ] (Transfer.values saved)
                    ]
                    ()
        , test "setValues of an id the hits do not have is still an unknown value" <|
            \_ ->
                let
                    h =
                        view [ Transfer.serverSearch ] (Loaded found) (Transfer.setValues ids [ 9 ] field)
                in
                Expect.equal True (Drive.has [ Selector.class "klar-transfer__row--unknown" ] h)
        , test "the chosen ids keep the order they were set in, not the order of the current hits" <|
            \_ ->
                typeIn [ Transfer.serverSearch ] (Loaded found) "t" field
                    |> Transfer.setValues ids [ 3, 1 ]
                    |> Transfer.values
                    |> Expect.equal [ 3, 1 ]
        , test "the live region says how many items were found, in English and Norwegian" <|
            \_ ->
                let
                    typed =
                        typeIn [ Transfer.serverSearch ] (Loaded found) "co" field

                    nb =
                        Transfer.settings (Settings.withLocale Locale.nb Settings.default)
                in
                Expect.all
                    [ \_ -> Expect.equal True (Drive.has [ Selector.attribute (Attr.attribute "aria-live" "polite"), Selector.text "3 shown in" ] (view [ Transfer.serverSearch ] (Loaded found) typed))
                    , \_ -> Expect.equal True (Drive.has [ Selector.attribute (Attr.attribute "aria-live" "polite"), Selector.text "3 vist i" ] (view [ Transfer.serverSearch, nb ] (Loaded found) typed))
                    , \_ -> Expect.equal True (Drive.has [ Selector.attribute (Attr.attribute "aria-live" "polite"), Selector.text "Kunne ikke hentes" ] (view [ Transfer.serverSearch, nb ] (Failed (Remote.problem Remote.network)) typed))
                    ]
                    ()
        ]
