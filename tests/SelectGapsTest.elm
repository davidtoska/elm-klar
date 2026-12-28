module SelectGapsTest exposing (suite)

{-| Gaps closed in the select family after a comparison with the WAI-ARIA 1.2
combobox pattern and the best known select components:

  - Home and End on the closed field open the list on the first and the last
    option (disabled options are skipped), as in the WAI-ARIA select-only
    combobox; nothing is chosen by it.
  - When a search leaves no row, the footer with its live count goes away with
    the list, so a hidden live region that is always in the open popup says
    "No matches" (or "No options") in its place, in English and Norwegian. It is
    silent while there are rows.

-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.MultiSelect as MultiSelect
import Klar.Remote exposing (Remote(..))
import Klar.Select as Select
import Klar.Settings as Settings
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


suite : Test
suite =
    describe "Select family gaps"
        [ homeEndClosedTests
        , emptyStatusTests
        ]


type Msg
    = SelectMsg (Select.Msg String)
    | MultiMsg (MultiSelect.Msg String)


fruits : List (Select.Option String)
fruits =
    [ Select.option "a" "Apple" |> Select.disabledOption
    , Select.option "b" "Banana"
    , Select.option "c" "Cherry"
    , Select.option "d" "Date"
    , Select.option "e" "Elderberry" |> Select.disabledOption
    ]


keydown : String -> ( String, Encode.Value )
keydown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "isComposing", Encode.bool False )
            , ( "keyCode", Encode.int 0 )
            ]
        )


trigger : List Selector
trigger =
    [ Selector.class "klar-select__trigger" ]


highlighted : List Selector
highlighted =
    [ Selector.class "klar-select__option--highlighted" ]


selectView : List (Select.Attribute String Msg) -> Select.State String -> Html Msg
selectView attributes state =
    Select.view SelectMsg (Select.label "Fruit" :: Select.options fruits :: attributes) state


multiView : List (MultiSelect.Attribute String Msg) -> MultiSelect.State String -> Html Msg
multiView attributes state =
    MultiSelect.view MultiMsg (MultiSelect.label "Fruits" :: MultiSelect.options fruits :: attributes) state


{-| The select after a key on its closed field, fed back through `update`.
-}
selectAfterKey : String -> Select.State String -> Result String (Select.State String)
selectAfterKey key state =
    selectView [] state
        |> Query.fromHtml
        |> Query.find trigger
        |> Event.simulate (keydown key)
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    SelectMsg inner ->
                        Ok (Tuple.first (Select.update inner state))

                    MultiMsg _ ->
                        Err "a message of another component"
            )


multiAfterKey : String -> MultiSelect.State String -> Result String (MultiSelect.State String)
multiAfterKey key state =
    multiView [] state
        |> Query.fromHtml
        |> Query.find trigger
        |> Event.simulate (keydown key)
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    MultiMsg inner ->
                        Ok (Tuple.first (MultiSelect.update inner state))

                    SelectMsg _ ->
                        Err "a message of another component"
            )


homeEndClosedTests : Test
homeEndClosedTests =
    describe "Home and End on the closed field"
        [ test "Home opens a select on the first option that can be chosen" <|
            \_ ->
                case selectAfterKey "Home" (Select.init "fruit") of
                    Ok state ->
                        Expect.all
                            [ \s -> Expect.equal True (Select.isOpen s)
                            , \s -> selectView [] s |> Query.fromHtml |> Query.find highlighted |> Query.has [ Selector.text "Banana" ]
                            , \s -> Expect.equal Nothing (Select.value s)
                            ]
                            state

                    Err why ->
                        Expect.fail why
        , test "End opens a select on the last option that can be chosen" <|
            \_ ->
                case selectAfterKey "End" (Select.init "fruit" |> Select.setValue (Just "b")) of
                    Ok state ->
                        Expect.all
                            [ \s -> Expect.equal True (Select.isOpen s)
                            , \s -> selectView [] s |> Query.fromHtml |> Query.find highlighted |> Query.has [ Selector.text "Date" ]
                            , \s -> Expect.equal (Just "b") (Select.value s)
                            ]
                            state

                    Err why ->
                        Expect.fail why
        , test "the search box points at the option End went to" <|
            \_ ->
                case selectAfterKey "End" (Select.init "fruit") of
                    Ok state ->
                        selectView [] state
                            |> Query.fromHtml
                            |> Query.find [ Selector.id "fruit-search" ]
                            |> Query.has [ Selector.attribute (Attr.attribute "aria-activedescendant" "fruit-opt-3") ]

                    Err why ->
                        Expect.fail why
        , test "a disabled select does not react to Home" <|
            \_ ->
                selectView [ Select.disabled True ] (Select.init "fruit")
                    |> Query.fromHtml
                    |> Query.find trigger
                    |> Event.simulate (keydown "Home")
                    |> Event.toResult
                    |> Expect.err
        , test "a read-only select does not react to End" <|
            \_ ->
                selectView [ Select.readOnly True ] (Select.init "fruit")
                    |> Query.fromHtml
                    |> Query.find trigger
                    |> Event.simulate (keydown "End")
                    |> Event.toResult
                    |> Expect.err
        , test "Home opens a multi select on the first option, nothing is checked" <|
            \_ ->
                case multiAfterKey "Home" (MultiSelect.init "fruits") of
                    Ok state ->
                        Expect.all
                            [ \s -> Expect.equal True (MultiSelect.isOpen s)
                            , \s -> multiView [] s |> Query.fromHtml |> Query.find highlighted |> Query.has [ Selector.text "Banana" ]
                            , \s -> Expect.equal [] (MultiSelect.values s)
                            ]
                            state

                    Err why ->
                        Expect.fail why
        , test "End opens a multi select on the last option" <|
            \_ ->
                case multiAfterKey "End" (MultiSelect.init "fruits") of
                    Ok state ->
                        multiView [] state |> Query.fromHtml |> Query.find highlighted |> Query.has [ Selector.text "Date" ]

                    Err why ->
                        Expect.fail why
        ]


emptyLive : List Selector
emptyLive =
    [ Selector.class "klar-sr-only", Selector.attribute (Attr.attribute "role" "status"), Selector.attribute (Attr.attribute "aria-live" "polite") ]


{-| The hidden live region of the open popup: its last child, which is there in
every state (the search box has hidden live regions of its own, for loading).
-}
popupStatus : Html msg -> Query.Single msg
popupStatus html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-select__popup" ]
        |> Query.children []
        |> Query.index -1


openSelectWith : String -> Select.State String
openSelectWith text =
    Select.init "fruit"
        |> Select.open
        |> Tuple.first
        |> typeInSelect text


typeInSelect : String -> Select.State String -> Select.State String
typeInSelect text state =
    selectView [] state
        |> Query.fromHtml
        |> Query.find [ Selector.id "fruit-search" ]
        |> Event.simulate (Event.input text)
        |> Event.toResult
        |> Result.map
            (\msg ->
                case msg of
                    SelectMsg inner ->
                        Tuple.first (Select.update inner state)

                    MultiMsg _ ->
                        state
            )
        |> Result.withDefault state


emptyStatusTests : Test
emptyStatusTests =
    describe "the live region of an empty list"
        [ test "a search that leaves nothing says No matches" <|
            \_ ->
                selectView [] (openSelectWith "zzz")
                    |> popupStatus
                    |> Query.has (Selector.text "No matches" :: emptyLive)
        , test "with rows it says the count, and it is the only live region that does" <|
            \_ ->
                let
                    html =
                        selectView [] (openSelectWith "an")
                in
                Expect.all
                    [ \_ -> html |> popupStatus |> Query.has (Selector.text " of 5 matches" :: emptyLive)
                    , \_ -> html |> popupStatus |> Query.hasNot [ Selector.text "No matches" ]
                    , \_ -> Expect.equal 1 (Drive.count [ Selector.attribute (Attr.attribute "role" "status"), Selector.containing [ Selector.text "matches" ] ] html)
                    , \_ -> Expect.equal 0 (Drive.count [ Selector.class "klar-select__status", Selector.attribute (Attr.attribute "role" "status") ] html)
                    ]
                    ()
        , test "the count is in Norwegian too" <|
            \_ ->
                selectView [ Select.settings (Settings.default |> Settings.withLocale Locale.nb) ] (openSelectWith "an")
                    |> popupStatus
                    |> Query.has (Selector.text " av 5 treff" :: emptyLive)
        , test "a multi select says the count and how many are selected, once" <|
            \_ ->
                let
                    html =
                        multiView [] (MultiSelect.init "fruits" |> MultiSelect.open |> Tuple.first)
                in
                Expect.all
                    [ \_ -> html |> popupStatus |> Query.has (Selector.text " options · 0 selected" :: emptyLive)
                    , \_ -> Expect.equal 1 (Drive.count [ Selector.attribute (Attr.attribute "role" "status"), Selector.containing [ Selector.text "0 selected" ] ] html)
                    ]
                    ()
        , test "the loading text is in the same region" <|
            \_ ->
                Select.view SelectMsg [ Select.label "Fruit", Select.remote Loading ] (Select.init "fruit" |> Select.open |> Tuple.first)
                    |> popupStatus
                    |> Query.has (Selector.text "Loading" :: emptyLive)
        , test "no options at all says No options" <|
            \_ ->
                Select.view SelectMsg [ Select.label "Fruit", Select.options [] ] (Select.init "fruit" |> Select.open |> Tuple.first)
                    |> popupStatus
                    |> Query.has (Selector.text "No options" :: emptyLive)
        , test "in Norwegian" <|
            \_ ->
                selectView [ Select.settings (Settings.default |> Settings.withLocale Locale.nb) ] (openSelectWith "zzz")
                    |> popupStatus
                    |> Query.has (Selector.text "Ingen treff" :: emptyLive)
        , test "a multi select says it too" <|
            \_ ->
                let
                    opened =
                        MultiSelect.init "fruits" |> MultiSelect.open |> Tuple.first

                    typed =
                        multiView [] opened
                            |> Query.fromHtml
                            |> Query.find [ Selector.id "fruits-search" ]
                            |> Event.simulate (Event.input "zzz")
                            |> Event.toResult
                            |> Result.map
                                (\msg ->
                                    case msg of
                                        MultiMsg inner ->
                                            Tuple.first (MultiSelect.update inner opened)

                                        SelectMsg _ ->
                                            opened
                                )
                            |> Result.withDefault opened
                in
                multiView [] typed
                    |> popupStatus
                    |> Query.has (Selector.text "No matches" :: emptyLive)
        ]
