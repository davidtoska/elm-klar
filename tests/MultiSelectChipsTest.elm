module MultiSelectChipsTest exposing (suite)

{-| The chips of a closed multi select: the × of every chip is out of the Tab
order (the field is one Tab stop) and the arrow keys move the focus between them,
as in `Klar.TagInput`.

The messages of a multi select are opaque, so the tests compare the message of one
key with the message of another that must mean the same ("ArrowLeft on the field"
is "ArrowRight on the chip before the last"), and check what `update` does to the
chosen values.

-}

import Expect exposing (Expectation)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.MultiSelect as MultiSelect
import Klar.Select as Select
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = Multi (MultiSelect.Msg String)


suite : Test
suite =
    describe "MultiSelect chips: keyboard roving"
        [ tabOrderTests
        , fieldTests
        , moveTests
        , removeTests
        ]


options : List (Select.Option String)
options =
    [ Select.option "a" "Alpha", Select.option "b" "Beta", Select.option "c" "Gamma" ]


three : MultiSelect.State String
three =
    MultiSelect.init "tags" |> MultiSelect.setValues [ "a", "b", "c" ]


one : MultiSelect.State String
one =
    MultiSelect.init "tags" |> MultiSelect.setValues [ "a" ]


viewOf : MultiSelect.State String -> Html Msg
viewOf state =
    MultiSelect.view Multi [ MultiSelect.label "Tags", MultiSelect.options options ] state


field : List Selector
field =
    [ Selector.attribute (Attr.attribute "role" "combobox") ]


chip : Int -> List Selector
chip index =
    [ Selector.id ("tags-chip-" ++ String.fromInt index) ]


type alias Press =
    { key : String
    , ctrl : Bool
    , repeat : Bool
    , composing : Bool
    }


press : String -> Press
press key =
    { key = key, ctrl = False, repeat = False, composing = False }


keydown : Press -> ( String, Encode.Value )
keydown p =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string p.key )
            , ( "ctrlKey", Encode.bool p.ctrl )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "repeat", Encode.bool p.repeat )
            , ( "isComposing", Encode.bool p.composing )
            ]
        )


{-| The message a key on the element sends, if it sends one.
-}
sent : MultiSelect.State String -> List Selector -> Press -> Result String (MultiSelect.Msg String)
sent state selectors p =
    viewOf state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate (keydown p)
        |> Event.toResult
        |> Result.map (\(Multi inner) -> inner)


clicked : MultiSelect.State String -> List Selector -> Int -> Result String (MultiSelect.Msg String)
clicked state selectors detail =
    viewOf state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate (Event.custom "click" (Encode.object [ ( "detail", Encode.int detail ) ]))
        |> Event.toResult
        |> Result.map (\(Multi inner) -> inner)


{-| The same message: the keys mean the same.
-}
expectSame : Result String (MultiSelect.Msg String) -> Result String (MultiSelect.Msg String) -> Expectation
expectSame left right =
    case ( left, right ) of
        ( Ok a, Ok b ) ->
            Expect.equal a b

        ( Err why, _ ) ->
            Expect.fail why

        ( _, Err why ) ->
            Expect.fail why


expectDifferent : Result String (MultiSelect.Msg String) -> Result String (MultiSelect.Msg String) -> Expectation
expectDifferent left right =
    case ( left, right ) of
        ( Ok a, Ok b ) ->
            Expect.notEqual a b

        ( Err why, _ ) ->
            Expect.fail why

        ( _, Err why ) ->
            Expect.fail why


expectIgnored : Result String (MultiSelect.Msg String) -> Expectation
expectIgnored result =
    case result of
        Ok _ ->
            Expect.fail "the key was handled"

        Err _ ->
            Expect.pass


valuesAfter : MultiSelect.State String -> Result String (MultiSelect.Msg String) -> Result String (List String)
valuesAfter state result =
    Result.map (\msg -> MultiSelect.values (Tuple.first (MultiSelect.update msg state))) result


expectValues : List String -> Result String (List String) -> Expectation
expectValues expected result =
    case result of
        Ok values ->
            Expect.equal expected values

        Err why ->
            Expect.fail why



-- TAB ORDER


tabOrderTests : Test
tabOrderTests =
    describe "the Tab order"
        [ test "no × is a Tab stop and each has a stable id" <|
            \_ ->
                viewOf three
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-tag__remove" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 3)
                        , Query.each (Query.has [ Selector.attribute (Attr.tabindex -1) ])
                        , Query.index 0 >> Query.has (chip 0)
                        , Query.index 1 >> Query.has (chip 1)
                        , Query.index 2 >> Query.has (chip 2)
                        ]
        , test "the field itself is not taken out of the Tab order" <|
            \_ ->
                viewOf three
                    |> Query.fromHtml
                    |> Query.find field
                    |> Query.hasNot [ Selector.attribute (Attr.tabindex -1) ]
        ]



-- THE FIELD


fieldTests : Test
fieldTests =
    describe "the closed field"
        [ test "ArrowLeft moves the focus to the last chip" <|
            \_ ->
                expectSame (sent three field (press "ArrowLeft")) (sent three (chip 1) (press "ArrowRight"))
        , test "ArrowLeft with a modifier is left alone" <|
            \_ ->
                expectIgnored (sent three field { key = "ArrowLeft", ctrl = True, repeat = False, composing = False })
        , test "ArrowLeft without chips is left alone" <|
            \_ ->
                expectIgnored (sent (MultiSelect.init "tags") field (press "ArrowLeft"))
        , test "Backspace still removes the last chip" <|
            \_ ->
                sent three field (press "Backspace")
                    |> valuesAfter three
                    |> expectValues [ "a", "b" ]
        ]



-- MOVING


moveTests : Test
moveTests =
    describe "keys on a ×"
        [ test "ArrowLeft goes to the chip before, and stays on the first" <|
            \_ ->
                Expect.all
                    [ \_ -> expectSame (sent three (chip 2) (press "ArrowLeft")) (sent three (chip 0) (press "ArrowRight"))
                    , \_ -> expectSame (sent three (chip 0) (press "ArrowLeft")) (sent three (chip 2) (press "Home"))
                    ]
                    ()
        , test "ArrowRight goes to the next chip, and past the last one to the field" <|
            \_ ->
                Expect.all
                    [ \_ -> expectSame (sent three (chip 0) (press "ArrowRight")) (sent three (chip 2) (press "ArrowLeft"))
                    , \_ -> expectSame (sent three (chip 2) (press "ArrowRight")) (sent three (chip 1) (press "Escape"))
                    ]
                    ()
        , test "End and Escape go to the field, Home to the first chip" <|
            \_ ->
                Expect.all
                    [ \_ -> expectSame (sent three (chip 1) (press "End")) (sent three (chip 1) (press "Escape"))
                    , \_ -> expectDifferent (sent three (chip 1) (press "End")) (sent three (chip 1) (press "Home"))
                    , \_ -> expectSame (sent three (chip 2) (press "Home")) (sent three (chip 1) (press "ArrowLeft"))
                    ]
                    ()
        , test "other keys and modifiers are left alone" <|
            \_ ->
                Expect.all
                    [ \_ -> expectIgnored (sent three (chip 1) (press "a"))
                    , \_ -> expectIgnored (sent three (chip 1) (press "Tab"))
                    , \_ -> expectIgnored (sent three (chip 1) { key = "ArrowRight", ctrl = True, repeat = False, composing = False })
                    , \_ -> expectIgnored (sent three (chip 1) { key = "ArrowRight", ctrl = False, repeat = False, composing = True })
                    ]
                    ()
        ]



-- REMOVING


removeTests : Test
removeTests =
    describe "removing from a ×"
        [ test "Backspace removes that value" <|
            \_ ->
                sent three (chip 1) (press "Backspace")
                    |> valuesAfter three
                    |> expectValues [ "a", "c" ]
        , test "Delete removes that value" <|
            \_ ->
                sent three (chip 1) (press "Delete")
                    |> valuesAfter three
                    |> expectValues [ "a", "c" ]
        , test "a held Backspace or Delete is left alone" <|
            \_ ->
                Expect.all
                    [ \_ -> expectIgnored (sent three (chip 1) { key = "Backspace", ctrl = False, repeat = True, composing = False })
                    , \_ -> expectIgnored (sent three (chip 1) { key = "Delete", ctrl = False, repeat = True, composing = False })
                    ]
                    ()
        , test "the focus goes to the chip before with Backspace, to the one that takes the place with Delete" <|
            \_ ->
                Expect.all
                    [ -- on the last chip: Backspace -> chip 1, Delete -> the field
                      \_ -> expectDifferent (sent three (chip 2) (press "Backspace")) (sent three (chip 2) (press "Delete"))
                    , -- on the first chip both land on the first chip left
                      \_ -> expectSame (sent three (chip 0) (press "Backspace")) (sent three (chip 0) (press "Delete"))
                    , -- on the middle chip: Backspace -> chip 0, Delete -> chip 1
                      \_ -> expectDifferent (sent three (chip 1) (press "Backspace")) (sent three (chip 1) (press "Delete"))
                    ]
                    ()
        , test "the last chip left sends the focus to the field with either key" <|
            \_ ->
                expectSame (sent one (chip 0) (press "Backspace")) (sent one (chip 0) (press "Delete"))
        , test "a keyboard click works like Delete" <|
            \_ ->
                Expect.all
                    [ \_ -> expectSame (clicked three (chip 1) 0) (sent three (chip 1) (press "Delete"))
                    , \_ -> expectSame (clicked three (chip 2) 0) (sent three (chip 2) (press "Delete"))
                    ]
                    ()
        , test "a mouse click removes the value and is not a keyboard click" <|
            \_ ->
                Expect.all
                    [ \_ -> clicked three (chip 1) 1 |> valuesAfter three |> expectValues [ "a", "c" ]
                    , \_ -> expectDifferent (clicked three (chip 1) 1) (clicked three (chip 1) 0)
                    ]
                    ()
        , test "the removal is announced once" <|
            \_ ->
                case sent three (chip 1) (press "Delete") of
                    Ok msg ->
                        viewOf (Tuple.first (MultiSelect.update msg three))
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.attribute (Attr.attribute "role" "status"), Selector.containing [ Selector.text "Beta removed" ] ]
                            |> Query.count (Expect.equal 1)

                    Err why ->
                        Expect.fail why
        ]
