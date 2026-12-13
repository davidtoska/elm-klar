module PinInputTest exposing (suite)

{-| `Klar.PinInput`: the one-time code and PIN field. The pure logic of the boxes
(typing, pasting, Backspace, refusing characters) is tested on `Klar.PinInput.Code`;
the rendered markup and the wiring of keys through `update` on `Klar.PinInput`.
-}

import Expect
import Html
import Html.Attributes
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.PinInput as PinInput
import Klar.PinInput.Code as Code exposing (Code, Kind(..))
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "Klar.PinInput"
        [ cleaningTests
        , typingTests
        , pasteTests
        , inputEventTests
        , compositionTests
        , erasingTests
        , completenessTests
        , stateTests
        , renderTests
        , keyTests
        ]


{-| A code of six boxes from a text where `_` is an empty box.
-}
boxes : String -> Code
boxes text =
    String.toList text
        |> List.map
            (\char ->
                if char == '_' then
                    Nothing

                else
                    Just char
            )


shown : Code -> String
shown code =
    String.fromList (List.map (Maybe.withDefault '_') code)


cleaningTests : Test
cleaningTests =
    describe "clean"
        [ test "drops spaces and hyphens" <|
            \_ -> Code.clean " 123 - 456 " |> Expect.equal [ '1', '2', '3', '4', '5', '6' ]
        , test "drops dashes and non-breaking spaces" <|
            \_ -> Code.clean "123–456\u{00A0}7" |> Expect.equal (String.toList "1234567")
        , test "full-width digits and letters count as ordinary ones" <|
            \_ -> Code.clean "１２Ａｂ" |> Expect.equal [ '1', '2', 'A', 'b' ]
        , test "keeps every other character, so it can be refused" <|
            \_ -> Code.clean "12a!" |> Expect.equal [ '1', '2', 'a', '!' ]
        , test "digits take only 0 to 9" <|
            \_ -> List.map (Code.accepts Digits) [ '0', '9', 'a', 'A', '٣', '!' ] |> Expect.equal [ True, True, False, False, False, False ]
        , test "alphanumeric takes ASCII letters and digits" <|
            \_ -> List.map (Code.accepts Alphanumeric) [ '0', 'a', 'Z', 'å', '-' ] |> Expect.equal [ True, True, True, False, False ]
        ]


typingTests : Test
typingTests =
    describe "typing one character"
        [ test "fills the box and moves focus to the next" <|
            \_ ->
                Code.enter Digits 0 "4" (Code.empty 6)
                    |> Expect.equal (Just { code = boxes "4_____", focus = Just 1 })
        , test "replaces the character of a filled box" <|
            \_ ->
                Code.enter Digits 2 "9" (boxes "123456")
                    |> Maybe.map (.code >> shown)
                    |> Expect.equal (Just "129456")
        , test "in the last box, focus stays" <|
            \_ ->
                Code.enter Digits 5 "6" (boxes "12345_")
                    |> Expect.equal (Just { code = boxes "123456", focus = Nothing })
        , test "a letter in a field for digits is refused" <|
            \_ -> Code.enter Digits 1 "a" (boxes "1_____") |> Expect.equal Nothing
        , test "a space is refused" <|
            \_ -> Code.enter Digits 1 " " (boxes "1_____") |> Expect.equal Nothing
        , test "a letter in an alphanumeric field is kept as typed" <|
            \_ ->
                Code.enter Alphanumeric 0 "k" (Code.empty 4)
                    |> Maybe.map (.code >> shown)
                    |> Expect.equal (Just "k___")
        , test "a box outside the row is refused" <|
            \_ -> Code.enter Digits 6 "1" (Code.empty 6) |> Expect.equal Nothing
        ]


pasteTests : Test
pasteTests =
    describe "pasting"
        [ test "a whole code fills every box, whichever box it is pasted into" <|
            \_ ->
                Code.enter Digits 3 "123 456" (boxes "98____")
                    |> Expect.equal (Just { code = boxes "123456", focus = Just 5 })
        , test "a code with hyphens fills every box" <|
            \_ ->
                Code.enter Digits 0 "123-456" (Code.empty 6)
                    |> Maybe.map (.code >> shown)
                    |> Expect.equal (Just "123456")
        , test "a shorter code fills from the box it is pasted into" <|
            \_ ->
                Code.enter Digits 1 "234" (boxes "1_____")
                    |> Expect.equal (Just { code = boxes "1234__", focus = Just 4 })
        , test "a shorter code that does not fit from that box is refused" <|
            \_ -> Code.enter Digits 4 "234" (boxes "1_____") |> Expect.equal Nothing
        , test "a code that is too long is refused, not cut" <|
            \_ -> Code.enter Digits 0 "1234567" (Code.empty 6) |> Expect.equal Nothing
        , test "a code with a character that does not belong is refused as a whole" <|
            \_ -> Code.enter Digits 0 "12a456" (boxes "9_____") |> Expect.equal Nothing
        , test "full-width digits of an input method fill the boxes" <|
            \_ ->
                Code.enter Digits 0 "１２３４" (Code.empty 4)
                    |> Maybe.map (.code >> shown)
                    |> Expect.equal (Just "1234")
        ]


inputEventTests : Test
inputEventTests =
    describe "the input event (a phone keyboard, a paste)"
        [ test "a character typed after the old one replaces it" <|
            \_ -> Code.entered (Just '1') { text = "12", caret = 2 } |> Expect.equal "2"
        , test "a character typed before the old one replaces it" <|
            \_ -> Code.entered (Just '1') { text = "21", caret = 1 } |> Expect.equal "2"
        , test "a code pasted before the old character is read without it" <|
            \_ -> Code.entered (Just '1') { text = "1234561", caret = 6 } |> Expect.equal "123456"
        , test "a code pasted after the old character is read without it" <|
            \_ -> Code.entered (Just '9') { text = "9123456", caret = 7 } |> Expect.equal "123456"
        , test "a selected character typed over gives the new one" <|
            \_ -> Code.entered (Just '1') { text = "5", caret = 1 } |> Expect.equal "5"
        , test "an empty box gives the whole text" <|
            \_ -> Code.entered Nothing { text = "42", caret = 2 } |> Expect.equal "42"
        , test "an emptied box is cleared and keeps focus" <|
            \_ ->
                Code.fromInput Digits { box = 2, at = 2 } { text = "", caret = 0 } (boxes "123___")
                    |> Expect.equal (Just { code = boxes "12____", focus = Nothing })
        , test "a typed character moves on" <|
            \_ ->
                Code.fromInput Digits { box = 2, at = 2 } { text = "37", caret = 2 } (boxes "123___")
                    |> Expect.equal (Just { code = boxes "127___", focus = Just 3 })
        , test "a letter typed on a phone is refused" <|
            \_ -> Code.fromInput Digits { box = 2, at = 2 } { text = "3x", caret = 2 } (boxes "123___") |> Expect.equal Nothing
        , test "a whole code pasted over a selected first character it starts with is kept whole" <|
            \_ ->
                Code.fromInput Digits { box = 0, at = 0 } { text = "123456", caret = 6 } (boxes "1_____")
                    |> Maybe.map (.code >> shown)
                    |> Expect.equal (Just "123456")
        , test "a whole code pasted over a selected character it ends with is kept whole" <|
            \_ ->
                Code.fromInput Digits { box = 0, at = 0 } { text = "123456", caret = 6 } (boxes "6_____")
                    |> Maybe.map (.code >> shown)
                    |> Expect.equal (Just "123456")
        , test "a character typed in a box focus is leaving goes to the next box" <|
            \_ ->
                Code.fromInput Digits { box = 0, at = 1 } { text = "12", caret = 2 } (boxes "1_____")
                    |> Expect.equal (Just { code = boxes "12____", focus = Just 2 })
        , test "a commit reported twice changes nothing the second time" <|
            \_ ->
                Code.fromInput Alphanumeric { box = 2, at = 3 } { text = "b", caret = 1 } (boxes "12b___")
                    |> Expect.equal Nothing
        , test "a whole code reported twice changes nothing the second time" <|
            \_ ->
                Code.fromInput Digits { box = 5, at = 5 } { text = "123456", caret = 6 } (boxes "123456")
                    |> Expect.equal Nothing
        ]


compositionTests : Test
compositionTests =
    describe "an input method composing (Android keyboards in a box for letters)"
        [ test "one composed character the box takes is put in at once" <|
            \_ ->
                Code.fromComposition Alphanumeric { box = 0, at = 0 } { text = "k", caret = 1 } (Code.empty 4)
                    |> Expect.equal (Just { code = boxes "k___", focus = Just 1 })
        , test "a composed character replaces the old one" <|
            \_ ->
                Code.fromComposition Alphanumeric { box = 0, at = 0 } { text = "ak", caret = 2 } (boxes "a___")
                    |> Maybe.map (.code >> shown)
                    |> Expect.equal (Just "k___")
        , test "a composition of several characters waits for its end" <|
            \_ ->
                Code.fromComposition Alphanumeric { box = 0, at = 0 } { text = "ka", caret = 2 } (Code.empty 4)
                    |> Expect.equal Nothing
        , test "a composed character the box does not take waits" <|
            \_ ->
                Code.fromComposition Digits { box = 0, at = 0 } { text = "k", caret = 1 } (Code.empty 4)
                    |> Expect.equal Nothing
        , test "the same composed character again changes nothing" <|
            \_ ->
                Code.fromComposition Alphanumeric { box = 0, at = 1 } { text = "k", caret = 1 } (boxes "k___")
                    |> Expect.equal Nothing
        ]


erasingTests : Test
erasingTests =
    describe "Backspace and Delete"
        [ test "Backspace in a filled box empties it and stays" <|
            \_ ->
                Code.backspace 2 (boxes "123___")
                    |> Expect.equal { code = boxes "12____", focus = Nothing }
        , test "Backspace in an empty box empties the one before and moves there" <|
            \_ ->
                Code.backspace 3 (boxes "123___")
                    |> Expect.equal { code = boxes "12____", focus = Just 2 }
        , test "Backspace in the first box when it is empty does nothing" <|
            \_ ->
                Code.backspace 0 (Code.empty 6)
                    |> Expect.equal { code = Code.empty 6, focus = Nothing }
        , test "Delete empties the box and stays" <|
            \_ ->
                Code.delete 1 (boxes "123___")
                    |> Expect.equal { code = boxes "1_3___", focus = Nothing }
        ]


completenessTests : Test
completenessTests =
    describe "completeness"
        [ test "a full row is complete and has a value" <|
            \_ -> ( Code.isComplete Digits (boxes "123456"), Code.value Digits (boxes "123456") ) |> Expect.equal ( True, Just "123456" )
        , test "a row with a gap is not complete" <|
            \_ -> ( Code.isComplete Digits (boxes "12_456"), Code.value Digits (boxes "12_456") ) |> Expect.equal ( False, Nothing )
        , test "a letter left from another kind keeps the value Nothing" <|
            \_ -> Code.value Digits (boxes "12a456") |> Expect.equal Nothing
        , test "fill puts a code in from the first box" <|
            \_ -> Code.fill Digits "12 3" (Code.empty 6) |> Expect.equal (Just (boxes "123___"))
        , test "fill with an empty text empties the boxes" <|
            \_ -> Code.fill Digits "" (boxes "123456") |> Expect.equal (Just (Code.empty 6))
        , test "fill refuses a code that does not fit" <|
            \_ -> ( Code.fill Digits "1234567" (Code.empty 6), Code.fill Digits "12a" (Code.empty 6) ) |> Expect.equal ( Nothing, Nothing )
        , test "resize cuts and pads" <|
            \_ -> ( Code.resize 4 (boxes "123456"), Code.resize 4 (boxes "12") ) |> Expect.equal ( boxes "1234", boxes "12__" )
        ]


stateTests : Test
stateTests =
    describe "the state"
        [ test "a new field has six empty boxes and no value" <|
            \_ -> ( PinInput.value (PinInput.init "code"), PinInput.isComplete (PinInput.init "code") ) |> Expect.equal ( Nothing, False )
        , test "setValue fills the boxes" <|
            \_ -> PinInput.init "code" |> PinInput.setValue "123 456" |> PinInput.value |> Expect.equal (Just "123456")
        , test "setValue with a letter changes nothing" <|
            \_ -> PinInput.init "code" |> PinInput.setValue "123456" |> PinInput.setValue "12345a" |> PinInput.value |> Expect.equal (Just "123456")
        , test "setLength gives a four-digit PIN" <|
            \_ -> PinInput.init "pin" |> PinInput.setLength 4 |> PinInput.setValue "1234" |> PinInput.value |> Expect.equal (Just "1234")
        , test "setLength is kept between 1 and 12" <|
            \_ ->
                ( PinInput.init "pin" |> PinInput.setLength 0 |> PinInput.setValue "7" |> PinInput.value
                , PinInput.init "pin" |> PinInput.setLength 40 |> PinInput.setValue "123456789012" |> PinInput.value
                )
                    |> Expect.equal ( Just "7", Just "123456789012" )
        , test "alphanumeric takes letters" <|
            \_ -> PinInput.init "code" |> PinInput.setKind PinInput.alphanumeric |> PinInput.setValue "K7Q-2XM" |> PinInput.value |> Expect.equal (Just "K7Q2XM")
        , test "clear empties the boxes" <|
            \_ -> PinInput.init "code" |> PinInput.setValue "123456" |> PinInput.clear |> PinInput.value |> Expect.equal Nothing
        , test "setValue while the user is typing keeps their code" <|
            \_ ->
                PinInput.init "code"
                    |> press 0 "4"
                    |> PinInput.setValue "999999"
                    |> PinInput.view identity []
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "code" ]
                    |> Query.has [ Selector.attribute (valueAttr "4") ]
        , test "setValue after the user has left the field shows the new code" <|
            \_ ->
                PinInput.init "code"
                    |> press 0 "4"
                    |> leave
                    |> PinInput.setValue "999999"
                    |> PinInput.value
                    |> Expect.equal (Just "999999")
        , test "typing the last digit makes the value Just" <|
            \_ ->
                PinInput.init "code"
                    |> PinInput.setLength 2
                    |> press 0 "1"
                    |> press 1 "2"
                    |> PinInput.value
                    |> Expect.equal (Just "12")
        , test "keys faster than focus all go to the next boxes" <|
            \_ ->
                -- focus has not moved yet: every key still comes from the first box
                PinInput.init "code"
                    |> PinInput.setLength 3
                    |> press 0 "1"
                    |> press 0 "2"
                    |> press 0 "3"
                    |> PinInput.value
                    |> Expect.equal (Just "123")
        , test "after focus has left the row, keys go where they are typed again" <|
            \_ ->
                PinInput.init "code"
                    |> PinInput.setLength 3
                    |> press 0 "1"
                    |> leave
                    |> press 0 "9"
                    |> PinInput.setLength 1
                    |> PinInput.value
                    |> Expect.equal (Just "9")
        ]


renderTests : Test
renderTests =
    let
        html attributes =
            PinInput.view identity (PinInput.label "Sign-in code" :: attributes) (PinInput.init "code")
                |> Query.fromHtml
    in
    describe "the markup"
        [ test "the boxes are a group named by the label" <|
            \_ ->
                html []
                    |> Query.find [ Selector.attribute (attr "role" "group") ]
                    |> Query.has [ Selector.attribute (attr "aria-labelledby" "code-label") ]
        , test "six boxes, named by their place" <|
            \_ ->
                html []
                    |> Query.findAll [ Selector.class "klar-pin__box" ]
                    |> Query.index 2
                    |> Query.has [ Selector.attribute (attr "aria-label" "Digit 3 of 6"), Selector.id "code-pin-3" ]
        , test "the names follow the language of the settings" <|
            \_ ->
                html [ PinInput.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> Query.find [ Selector.id "code" ]
                    |> Query.has [ Selector.attribute (attr "aria-label" "Siffer 1 av 6") ]
        , test "the first box offers the one-time code and asks for digits" <|
            \_ ->
                html []
                    |> Query.find [ Selector.id "code" ]
                    |> Query.has [ Selector.attribute (attr "autocomplete" "one-time-code"), Selector.attribute (attr "inputmode" "numeric") ]
        , test "the other boxes do not offer it" <|
            \_ ->
                html []
                    |> Query.find [ Selector.id "code-pin-2" ]
                    |> Query.has [ Selector.attribute (attr "autocomplete" "off") ]
        , test "masked boxes are password inputs" <|
            \_ ->
                html [ PinInput.masked ]
                    |> Query.findAll [ Selector.attribute (attr "type" "password") ]
                    |> Query.count (Expect.equal 6)
        , test "an error marks every box invalid and is read with every box" <|
            \_ ->
                html [ PinInput.error "The code is wrong" ]
                    |> Expect.all
                        [ Query.findAll [ Selector.attribute (attr "aria-invalid" "true") ] >> Query.count (Expect.equal 6)
                        , Query.findAll [ Selector.attribute (attr "aria-describedby" "code-error") ] >> Query.count (Expect.equal 6)
                        ]
        , test "a blank error marks no box invalid" <|
            \_ ->
                html [ PinInput.errorMaybe (Just " ") ]
                    |> Query.findAll [ Selector.attribute (attr "aria-invalid" "true") ]
                    |> Query.count (Expect.equal 0)
        , test "only the box to fill next is in the Tab order" <|
            \_ ->
                PinInput.init "code"
                    |> PinInput.setValue "12"
                    |> PinInput.view identity []
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Html.Attributes.tabindex 0) ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.id "code-pin-3" ]
                        ]
        ]


keyTests : Test
keyTests =
    let
        keydown key index state =
            PinInput.view identity [] state
                |> Query.fromHtml
                |> Query.find [ Selector.id (idOf index) ]
                |> Event.simulate (Event.custom "keydown" (keyEvent key))
                |> Event.toResult
    in
    describe "keys"
        [ test "a digit key fills the box" <|
            \_ ->
                PinInput.init "code"
                    |> PinInput.setLength 1
                    |> press 0 "7"
                    |> PinInput.value
                    |> Expect.equal (Just "7")
        , test "Backspace sends a message" <|
            \_ -> keydown "Backspace" 2 (PinInput.init "code") |> Expect.ok
        , test "ArrowLeft in the first box is left to the browser" <|
            \_ -> keydown "ArrowLeft" 0 (PinInput.init "code") |> Expect.err
        , test "Ctrl+V is left to the browser" <|
            \_ ->
                PinInput.view identity [] (PinInput.init "code")
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "code" ]
                    |> Event.simulate (Event.custom "keydown" (Encode.object [ ( "key", Encode.string "v" ), ( "ctrlKey", Encode.bool True ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ]))
                    |> Event.toResult
                    |> Expect.err
        , test "read-only boxes take no digit" <|
            \_ ->
                PinInput.view identity [ PinInput.readOnly True ] (PinInput.init "code")
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "code" ]
                    |> Event.simulate (Event.custom "keydown" (keyEvent "7"))
                    |> Event.toResult
                    |> Expect.err
        ]



-- HELPERS


idOf : Int -> String
idOf index =
    if index == 0 then
        "code"

    else
        "code-pin-" ++ String.fromInt (index + 1)


keyEvent : String -> Encode.Value
keyEvent key =
    Encode.object
        [ ( "key", Encode.string key )
        , ( "ctrlKey", Encode.bool False )
        , ( "metaKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        ]


{-| Types a key into box `index` through the view and `update`, as a user would.
-}
press : Int -> String -> PinInput.State -> PinInput.State
press index key state =
    PinInput.view identity [] state
        |> Query.fromHtml
        |> Query.find [ Selector.id (idOf index) ]
        |> Event.simulate (Event.custom "keydown" (keyEvent key))
        |> Event.toResult
        |> Result.map (\msg -> PinInput.update msg state |> Tuple.first)
        |> Result.withDefault state


{-| Focus leaves the row for somewhere outside it.
-}
leave : PinInput.State -> PinInput.State
leave state =
    PinInput.view identity [] state
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-pin" ]
        |> Event.simulate (Event.custom "focusout" (Encode.object [ ( "relatedTarget", Encode.null ) ]))
        |> Event.toResult
        |> Result.map (\msg -> PinInput.update msg state |> Tuple.first)
        |> Result.withDefault state


attr : String -> String -> Html.Attribute msg
attr key val =
    Html.Attributes.attribute key val


valueAttr : String -> Html.Attribute msg
valueAttr val =
    Html.Attributes.value val
