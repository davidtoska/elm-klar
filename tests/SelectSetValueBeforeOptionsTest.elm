module SelectSetValueBeforeOptionsTest exposing (suite)

{-| `Select.setValue (Just v)` on a select whose options have not arrived yet
(a detail page sets the saved value when the record loads, and the options come
later, or are already in the model but the state was never drawn with them).
The label of the chosen option must show on the first paint that has the
options, without any `update` in between, and the raw value (usually an id) is
never shown.
-}

import Expect
import Html exposing (Html)
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Select.setValue before the options are known"
        [ test "a plain options list drawn after setValue shows the chosen label" <|
            \_ ->
                field [ Select.options warehouses ] saved
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-select__value" ]
                    |> Query.has [ Selector.text "Bergen" ]
        , test "the raw value is never shown" <|
            \_ ->
                field [ Select.options warehouses ] saved
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.text "w-2" ]
        , test "value returns the value before any options are seen" <|
            \_ ->
                Select.value saved
                    |> Expect.equal (Just "w-2")
        , test "remote options: Loading shows a muted Loading, not the value" <|
            \_ ->
                field [ Select.remote Loading ] saved
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-select__value--unknown" ]
                    |> Query.has [ Selector.text "Loading" ]
        , test "remote options: NotAsked shows a muted Loading too" <|
            \_ ->
                field [ Select.remote NotAsked ] saved
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-select__value--unknown" ]
        , test "remote options: the same state drawn with Loaded shows the label" <|
            \_ ->
                field [ Select.remote (Loaded warehouses) ] saved
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-select__value" ]
                    |> Query.has [ Selector.text "Bergen" ]
        , test "remote options: Loaded after Loading needs no update in between" <|
            \_ ->
                -- the state holds no copy of the options: what Loading drew is gone
                field [ Select.remote (Remote.settle Loading (Ok warehouses)) ] saved
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-select__value--unknown" ]
                    |> Query.count (Expect.equal 0)
        , test "remote options: a refresh (Kept) still shows the label" <|
            \_ ->
                field [ Select.remote (Remote.refresh (Loaded warehouses)) ] saved
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-select__value" ]
                    |> Query.has [ Selector.text "Bergen" ]
        , test "setValue replaces an earlier chosen option, and the new label shows" <|
            \_ ->
                Select.init "warehouse"
                    |> Select.setOption (Select.option "w-1" "Oslo")
                    |> Select.setValue (Just "w-3")
                    |> field [ Select.options warehouses ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-select__value" ]
                    |> Query.has [ Selector.text "Trondheim" ]
        , test "a value missing from the loaded options says Unknown value, not the id" <|
            \_ ->
                Select.init "warehouse"
                    |> Select.setValue (Just "w-9")
                    |> field [ Select.remote (Loaded warehouses) ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Unknown value" ]
                        , Query.hasNot [ Selector.text "w-9" ]
                        ]
        ]


type Msg
    = SelectMsg (Select.Msg String)


warehouses : List (Select.Option String)
warehouses =
    [ Select.option "w-1" "Oslo"
    , Select.option "w-2" "Bergen"
    , Select.option "w-3" "Trondheim"
    ]


{-| A fresh state given its value from code before it has ever been drawn.
-}
saved : Select.State String
saved =
    Select.init "warehouse"
        |> Select.setValue (Just "w-2")


field : List (Select.Attribute String Msg) -> Select.State String -> Html Msg
field attributes state =
    Select.view SelectMsg (Select.label "Warehouse" :: attributes) state
