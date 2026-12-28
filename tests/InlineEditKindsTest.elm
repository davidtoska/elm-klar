module InlineEditKindsTest exposing (suite)

{-| The kinds of value of an inline edit, driven through its view: a number read
and written in the language, a date shown and edited per language, a choice
shown by its label, and the lifecycle (commit, cancel, unchanged, invalid) that
is the same for every kind.
-}

import Expect
import Html.Attributes
import Json.Encode as Encode exposing (Value)
import Klar.InlineEdit as InlineEdit
import Klar.Locale as Locale exposing (Locale)
import Klar.Select as Select
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Time


type Msg
    = Edit InlineEdit.Msg


type alias Step =
    InlineEdit.State -> Result String InlineEdit.State


in_ : Locale -> InlineEdit.Attribute Msg
in_ lang =
    InlineEdit.settings (Settings.withLocale lang Settings.default)


on : List (InlineEdit.Attribute Msg) -> List Selector -> ( String, Value ) -> Step
on attributes selectors event state =
    InlineEdit.view Edit attributes state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Edit inner) -> Tuple.first (InlineEdit.update inner state))


steps : List Step -> InlineEdit.State -> Result String InlineEdit.State
steps list state =
    List.foldl (\step result -> Result.andThen step result) (Ok state) list


display : List Selector
display =
    [ Selector.class "klar-inline-edit__display" ]


editor : List Selector
editor =
    [ Selector.id "field" ]


key : String -> ( String, Value )
key name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


{-| Opens the editor, types the text (unless it is `Nothing`) and presses a key.
-}
typeAndPress : List (InlineEdit.Attribute Msg) -> Maybe String -> String -> String -> Result String InlineEdit.State
typeAndPress attributes text name stored =
    steps
        ([ on attributes display Event.click ]
            ++ (case text of
                    Just typed ->
                        [ on attributes editor (Event.input typed) ]

                    Nothing ->
                        []
               )
            ++ [ on attributes editor (key name) ]
        )
        (InlineEdit.init "field" stored)


{-| Leaving the editor with this text in it, for another element of the page.
-}
blurWith : String -> ( String, Value )
blurWith text =
    Event.custom "blur"
        (Encode.object
            [ ( "target"
              , Encode.object
                    [ ( "value", Encode.string text )
                    , ( "ownerDocument", Encode.object [ ( "activeElement", Encode.object [ ( "id", Encode.string "elsewhere" ) ] ) ] )
                    ]
              )
            ]
        )


{-| Opens the editor and leaves it (or presses Enter) without typing: the value
must not change and nothing is saved.
-}
untouched : List (InlineEdit.Attribute Msg) -> ( String, Value ) -> String -> Expect.Expectation
untouched attributes event stored =
    case steps [ on attributes display Event.click, on attributes editor event ] (InlineEdit.init "field" stored) of
        Ok state ->
            Expect.equal ( stored, False, False ) ( InlineEdit.value state, InlineEdit.isSaving state, InlineEdit.isEditing state )

        Err problem ->
            Expect.fail problem


opened : List (InlineEdit.Attribute Msg) -> String -> Result String InlineEdit.State
opened attributes stored =
    on attributes display Event.click (InlineEdit.init "field" stored)


expectPending : Maybe String -> Result String InlineEdit.State -> Expect.Expectation
expectPending expected result =
    case result of
        Ok state ->
            Expect.equal expected (InlineEdit.pending state)

        Err problem ->
            Expect.fail problem


{-| The editor stays open and the message is shown under it and announced.
-}
expectRefused : List (InlineEdit.Attribute Msg) -> String -> Result String InlineEdit.State -> Expect.Expectation
expectRefused attributes message result =
    case result of
        Ok state ->
            Expect.all
                [ \s -> Expect.equal True (InlineEdit.isEditing s)
                , \s -> Expect.equal Nothing (InlineEdit.pending s)
                , \s ->
                    InlineEdit.view Edit attributes s
                        |> Query.fromHtml
                        |> Query.find [ Selector.class "klar-inline-edit__error" ]
                        |> Query.has [ Selector.text message ]
                , \s ->
                    InlineEdit.view Edit attributes s
                        |> Query.fromHtml
                        |> Query.find [ Selector.attribute (Html.Attributes.attribute "role" "status") ]
                        |> Query.has [ Selector.text message ]
                , \s ->
                    InlineEdit.view Edit attributes s
                        |> Query.fromHtml
                        |> Query.find editor
                        |> Query.has
                            [ Selector.attribute (Html.Attributes.attribute "aria-invalid" "true")
                            , Selector.attribute (Html.Attributes.attribute "aria-describedby" "field-error")
                            ]
                , \s ->
                    InlineEdit.view Edit attributes s
                        |> Query.fromHtml
                        |> Query.find [ Selector.id "field-error" ]
                        |> Query.has [ Selector.text message ]
                ]
                state

        Err problem ->
            Expect.fail problem


shows : List (InlineEdit.Attribute Msg) -> String -> String -> Expect.Expectation
shows attributes stored text =
    InlineEdit.view Edit attributes (InlineEdit.init "field" stored)
        |> Query.fromHtml
        |> Query.find display
        |> Query.has [ Selector.text text ]


editsAs : List (InlineEdit.Attribute Msg) -> String -> String -> Expect.Expectation
editsAs attributes stored text =
    case opened attributes stored of
        Ok state ->
            InlineEdit.view Edit attributes state
                |> Query.fromHtml
                |> Query.find editor
                |> Query.has [ Selector.attribute (Html.Attributes.value text) ]

        Err problem ->
            Expect.fail problem


suite : Test
suite =
    describe "Klar.InlineEdit kinds"
        [ describe "number"
            [ test "parses English and commits the stored form" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.en ] (Just "1,234.5") "Enter" "12"
                        |> expectPending (Just "1234.5")
            , test "parses Norwegian" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.nb ] (Just "1234,5") "Enter" "12"
                        |> expectPending (Just "1234.5")
            , test "is shown in the language" <|
                \_ -> shows [ InlineEdit.number, in_ Locale.nb ] "12.5" "12,5"
            , test "starts the editor written in the language" <|
                \_ -> editsAs [ InlineEdit.number, in_ Locale.nb ] "12.5" "12,5"
            , test "an unchanged number saves nothing" <|
                \_ ->
                    case typeAndPress [ InlineEdit.number, in_ Locale.nb ] Nothing "Enter" "1234.5" of
                        Ok state ->
                            Expect.equal ( False, False ) ( InlineEdit.isSaving state, InlineEdit.isEditing state )

                        Err problem ->
                            Expect.fail problem
            , test "an invalid number keeps the editor open" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.en ] (Just "twelve") "Enter" "12"
                        |> expectRefused [ InlineEdit.number, in_ Locale.en ] "Must be a number"
            , test "an invalid number in Norwegian" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.nb ] (Just "tolv") "Enter" "12"
                        |> expectRefused [ InlineEdit.number, in_ Locale.nb ] "Må være et tall"
            , test "below min is refused, not moved into range" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, InlineEdit.min 1, in_ Locale.en ] (Just "0") "Enter" "12"
                        |> expectRefused [ InlineEdit.number, InlineEdit.min 1, in_ Locale.en ] "Must be at least 1"
            , test "above max is refused" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, InlineEdit.max 99, in_ Locale.nb ] (Just "100") "Enter" "12"
                        |> expectRefused [ InlineEdit.number, InlineEdit.max 99, in_ Locale.nb ] "Må være høyst 99"
            , test "an empty number is no value" <|
                \_ ->
                    typeAndPress [ InlineEdit.number ] (Just "  ") "Enter" "12"
                        |> expectPending (Just "")
            , test "Escape cancels and keeps the value" <|
                \_ ->
                    case typeAndPress [ InlineEdit.number ] (Just "40") "Escape" "12" of
                        Ok state ->
                            Expect.equal ( "12", False, Nothing ) ( InlineEdit.value state, InlineEdit.isEditing state, InlineEdit.pending state )

                        Err problem ->
                            Expect.fail problem
            , describe "an untouched value is confirmed as it is stored"
                [ test "float noise, by Enter" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.en ] (key "Enter") "0.30000000000000004"
                , test "float noise, by blur" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.en ] (blurWith "0.3") "0.30000000000000004"
                , test "a decimal from a database, by Enter" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.nb ] (key "Enter") "12.50"
                , test "a decimal from a database, by blur" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.nb ] (blurWith "12,5") "12.50"
                , test "more than 10 decimals, by Enter" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.en ] (key "Enter") "1e-11"
                , test "more than 10 decimals, by blur" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.en ] (blurWith "0") "1e-11"
                , test "a stored text that is not a number, by Enter" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.en ] (key "Enter") "n/a"
                , test "a stored text that is not a number, by blur" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.en ] (blurWith "n/a") "n/a"
                , test "a stored text that is not a date, by blur" <|
                    \_ -> untouched [ InlineEdit.date, in_ Locale.nb ] (blurWith "soon") "soon"
                , test "a large number" <|
                    \_ -> untouched [ InlineEdit.number, in_ Locale.en ] (key "Enter") "1e+21"
                ]
            , test "a large number is written in full" <|
                \_ -> shows [ InlineEdit.number, in_ Locale.en ] "1e+21" "1,000,000,000,000,000,000,000"
            , test "a negative number in English" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.en ] (Just "-3.5") "Enter" "0"
                        |> expectPending (Just "-3.5")
            , test "a negative number with a minus sign" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.en ] (Just "−3.5") "Enter" "0"
                        |> expectPending (Just "-3.5")
            , test "Norwegian thousands with a plain space" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.nb ] (Just "1 234,5") "Enter" "0"
                        |> expectPending (Just "1234.5")
            , test "an unclear grouping in Norwegian is refused" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.nb ] (Just "10.000") "Enter" "0"
                        |> Result.map (\state -> ( InlineEdit.isEditing state, InlineEdit.pending state ))
                        |> Expect.equal (Ok ( True, Nothing ))
            , test "min does not apply to an empty field" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, InlineEdit.min 1 ] (Just "") "Enter" "12"
                        |> expectPending (Just "")
            , test "required refuses an empty number" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, InlineEdit.required, InlineEdit.min 1, in_ Locale.en ] (Just "") "Enter" "12"
                        |> expectRefused [ InlineEdit.number, InlineEdit.required, InlineEdit.min 1, in_ Locale.en ] "Required"
            , test "required in Norwegian" <|
                \_ ->
                    typeAndPress [ InlineEdit.date, InlineEdit.required, in_ Locale.nb ] (Just " ") "Enter" "2026-12-24"
                        |> expectRefused [ InlineEdit.date, InlineEdit.required, in_ Locale.nb ] "Må fylles ut"
            , test "required marks the input" <|
                \_ ->
                    case opened [ InlineEdit.number, InlineEdit.required ] "12" of
                        Ok state ->
                            InlineEdit.view Edit [ InlineEdit.number, InlineEdit.required ] state
                                |> Query.fromHtml
                                |> Query.find editor
                                |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-required" "true") ]

                        Err problem ->
                            Expect.fail problem
            , test "no numeric keypad when negatives are allowed" <|
                \_ ->
                    case opened [ InlineEdit.number ] "12" of
                        Ok state ->
                            InlineEdit.view Edit [ InlineEdit.number ] state
                                |> Query.fromHtml
                                |> Query.find editor
                                |> Query.hasNot [ Selector.attribute (Html.Attributes.attribute "inputmode" "decimal") ]

                        Err problem ->
                            Expect.fail problem
            , test "the numeric keypad when min is zero or more" <|
                \_ ->
                    case opened [ InlineEdit.number, InlineEdit.min 0 ] "12" of
                        Ok state ->
                            InlineEdit.view Edit [ InlineEdit.number, InlineEdit.min 0 ] state
                                |> Query.fromHtml
                                |> Query.find editor
                                |> Query.has [ Selector.attribute (Html.Attributes.attribute "inputmode" "decimal") ]

                        Err problem ->
                            Expect.fail problem
            , test "a typed number is committed by blur" <|
                \_ ->
                    steps
                        [ on [ InlineEdit.number ] display Event.click
                        , on [ InlineEdit.number ] editor (blurWith "40")
                        ]
                        (InlineEdit.init "field" "12")
                        |> expectPending (Just "40")
            , test "the stored form reads back with String.toFloat" <|
                \_ ->
                    typeAndPress [ InlineEdit.number, in_ Locale.nb ] (Just "−3,25") "Enter" "0"
                        |> Result.map (InlineEdit.pending >> Maybe.andThen String.toFloat)
                        |> Expect.equal (Ok (Just -3.25))
            ]
        , describe "date"
            [ test "is shown long in English" <|
                \_ -> shows [ InlineEdit.date, in_ Locale.en ] "2026-12-24" "24 December 2026"
            , test "is shown long in Norwegian" <|
                \_ -> shows [ InlineEdit.date, in_ Locale.nb ] "2026-12-24" "24. desember 2026"
            , test "is edited as ISO in English" <|
                \_ -> editsAs [ InlineEdit.date, in_ Locale.en ] "2026-12-24" "2026-12-24"
            , test "is edited day first in Norwegian" <|
                \_ -> editsAs [ InlineEdit.date, in_ Locale.nb ] "2026-12-24" "24.12.2026"
            , test "a typed Norwegian date commits as ISO" <|
                \_ ->
                    typeAndPress [ InlineEdit.date, in_ Locale.nb ] (Just "1.2.2027") "Enter" "2026-12-24"
                        |> expectPending (Just "2027-02-01")
            , test "an unchanged date saves nothing" <|
                \_ ->
                    typeAndPress [ InlineEdit.date, in_ Locale.nb ] Nothing "Enter" "2026-12-24"
                        |> Result.map InlineEdit.isSaving
                        |> Expect.equal (Ok False)
            , test "+3 is in three days when the settings know the time" <|
                \_ ->
                    let
                        attributes =
                            [ InlineEdit.date, InlineEdit.settings (Settings.withNow (Time.millisToPosix 1797206400000) Settings.default) ]
                    in
                    -- 1797206400000 is 2026-12-14T00:00:00Z
                    typeAndPress attributes (Just "+3") "Enter" "2026-12-24"
                        |> expectPending (Just "2026-12-17")
            , test "+3 is refused when the settings do not know the time" <|
                \_ ->
                    typeAndPress [ InlineEdit.date, in_ Locale.en ] (Just "+3") "Enter" "2026-12-24"
                        |> expectRefused [ InlineEdit.date, in_ Locale.en ] "Invalid date"
            , test "an invalid date keeps the editor open" <|
                \_ ->
                    typeAndPress [ InlineEdit.date, in_ Locale.en ] (Just "soon") "Enter" "2026-12-24"
                        |> expectRefused [ InlineEdit.date, in_ Locale.en ] "Invalid date"
            , test "an invalid date in Norwegian" <|
                \_ ->
                    typeAndPress [ InlineEdit.date, in_ Locale.nb ] (Just "31.02.2027") "Enter" "2026-12-24"
                        |> expectRefused [ InlineEdit.date, in_ Locale.nb ] "Ugyldig dato"
            ]
        , describe "choice"
            (let
                status =
                    InlineEdit.choice
                        [ Select.option "open" "Open"
                        , Select.option "shipped" "Shipped"
                        ]
             in
             [ test "is shown by its label" <|
                \_ -> shows [ status ] "shipped" "Shipped"
             , test "the accessible name carries the label" <|
                \_ ->
                    InlineEdit.view Edit [ status, InlineEdit.ariaLabel "Status" ] (InlineEdit.init "field" "open")
                        |> Query.fromHtml
                        |> Query.find display
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-label" "Edit Status: Open") ]
             , test "the editor is a select" <|
                \_ ->
                    case opened [ status ] "open" of
                        Ok state ->
                            InlineEdit.view Edit [ status ] state
                                |> Query.fromHtml
                                |> Query.find editor
                                |> Query.has [ Selector.tag "select" ]

                        Err problem ->
                            Expect.fail problem
             , test "picking an option and Enter commits its value" <|
                \_ ->
                    typeAndPress [ status ] (Just "shipped") "Enter" "open"
                        |> expectPending (Just "shipped")
             , test "leaving the select commits the pick" <|
                \_ ->
                    steps
                        [ on [ status ] display Event.click
                        , on [ status ] editor (Event.input "shipped")
                        , on [ status ] editor (blurWith "shipped")
                        ]
                        (InlineEdit.init "field" "open")
                        |> expectPending (Just "shipped")
             , test "the save button commits the pick" <|
                \_ ->
                    steps
                        [ on [ status ] display Event.click
                        , on [ status ] editor (Event.input "shipped")
                        , on [ status ] [ Selector.class "klar-inline-edit__action--save" ] Event.click
                        ]
                        (InlineEdit.init "field" "open")
                        |> expectPending (Just "shipped")
             , test "an own empty option clears the choice" <|
                \_ ->
                    let
                        clearable =
                            InlineEdit.choice
                                [ Select.option "" "No status"
                                , Select.option "open" "Open"
                                ]
                    in
                    steps
                        [ on [ clearable ] display Event.click
                        , on [ clearable ] editor (Event.input "")
                        , on [ clearable ] editor (key "Enter")
                        ]
                        (InlineEdit.init "field" "open")
                        |> expectPending (Just "")
             , test "Escape cancels the pick" <|
                \_ ->
                    typeAndPress [ status ] (Just "shipped") "Escape" "open"
                        |> Result.map (\state -> ( InlineEdit.value state, InlineEdit.isEditing state ))
                        |> Expect.equal (Ok ( "open", False ))
             , test "no value starts on an empty option" <|
                \_ ->
                    case opened [ status ] "" of
                        Ok state ->
                            InlineEdit.view Edit [ status ] state
                                |> Query.fromHtml
                                |> Query.findAll [ Selector.tag "option" ]
                                |> Query.count (Expect.equal 3)

                        Err problem ->
                            Expect.fail problem
             , test "no value shows the empty text" <|
                \_ -> shows [ status, InlineEdit.emptyText "No status" ] "" "No status"
             , test "a disabled option is a disabled option of the select" <|
                \_ ->
                    let
                        withArchived =
                            InlineEdit.choice
                                [ Select.option "open" "Open"
                                , Select.option "archived" "Archived" |> Select.disabledOption
                                ]
                    in
                    case opened [ withArchived ] "open" of
                        Ok state ->
                            InlineEdit.view Edit [ withArchived ] state
                                |> Query.fromHtml
                                |> Query.find [ Selector.tag "option", Selector.attribute (Html.Attributes.value "archived") ]
                                |> Query.has [ Selector.disabled True ]

                        Err problem ->
                            Expect.fail problem
             , test "a disabled option that is the value is shown by its label" <|
                \_ ->
                    shows
                        [ InlineEdit.choice
                            [ Select.option "open" "Open"
                            , Select.option "archived" "Archived" |> Select.disabledOption
                            ]
                        ]
                        "archived"
                        "Archived"
             ]
            )
        ]
