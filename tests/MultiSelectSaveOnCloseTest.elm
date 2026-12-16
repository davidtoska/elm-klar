module MultiSelectSaveOnCloseTest exposing (suite)

{-| The documented recipe "save when the list closes" of `Klar.MultiSelect`:
picks made while the list is open leave `isOpen` True (nothing to save yet), and
once the list closes `isOpen` is False and `values` holds the picks.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.MultiSelect as MultiSelect
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Multi (MultiSelect.Msg String)


options : List (Select.Option String)
options =
    [ Select.option "a" "Alpha", Select.option "b" "Beta" ]


viewOf : MultiSelect.State String -> Html Msg
viewOf state =
    MultiSelect.view Multi [ MultiSelect.label "Labels", MultiSelect.options options ] state


opened : MultiSelect.State String
opened =
    MultiSelect.init "labels" |> MultiSelect.open |> Tuple.first


after : List Selector.Selector -> ( String, Encode.Value ) -> MultiSelect.State String -> Result String (MultiSelect.State String)
after selectors event state =
    viewOf state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Multi msg) -> MultiSelect.update msg state |> Tuple.first)


pickBeta : MultiSelect.State String -> Result String (MultiSelect.State String)
pickBeta =
    after [ Selector.attribute (Attr.attribute "role" "option"), Selector.containing [ Selector.text "Beta" ] ] Event.click


escape : MultiSelect.State String -> Result String (MultiSelect.State String)
escape =
    after [ Selector.class "klar-layer" ]
        ( "keydown"
        , Encode.object
            [ ( "key", Encode.string "Escape" )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "repeat", Encode.bool False )
            , ( "defaultPrevented", Encode.bool False )
            ]
        )


{-| The recipe's condition: closed after the update and changed since the last save.
-}
shouldSave : List String -> MultiSelect.State String -> Bool
shouldSave saved state =
    not (MultiSelect.isOpen state) && MultiSelect.values state /= saved


suite : Test
suite =
    describe "Klar.MultiSelect, save when the list closes"
        [ test "a pick in the open list changes the values but the list stays open: not saved yet" <|
            \_ ->
                pickBeta opened
                    |> Result.map (\s -> ( MultiSelect.values s, MultiSelect.isOpen s, shouldSave [] s ))
                    |> Expect.equal (Ok ( [ "b" ], True, False ))
        , test "closing the list after a pick: closed, values hold the pick, saved once" <|
            \_ ->
                pickBeta opened
                    |> Result.andThen escape
                    |> Result.map (\s -> ( MultiSelect.values s, MultiSelect.isOpen s, shouldSave [] s ))
                    |> Expect.equal (Ok ( [ "b" ], False, True ))
        , test "closing the list without a change: nothing to save" <|
            \_ ->
                escape opened
                    |> Result.map (shouldSave [])
                    |> Expect.equal (Ok False)
        , test "isOpen before and after tells the closing itself" <|
            \_ ->
                escape opened
                    |> Result.map (\s -> MultiSelect.isOpen opened && not (MultiSelect.isOpen s))
                    |> Expect.equal (Ok True)
        ]
