module MultiSelectCreatableTest exposing (suite)

{-| `MultiSelect.creatable`: a guest picker over a directory that also takes a
free external address. When the search text matches no option, a first row
"Create “<text>”" is an option of the listbox; choosing it (click or Enter) adds
a value made of the text, with the text as its chip label.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.MultiSelect as MultiSelect
import Klar.Select as Select
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Guest
    = Member String
    | External String


type Msg
    = Guests (MultiSelect.Msg Guest)


directory : List (Select.Option Guest)
directory =
    [ Select.option (Member "p1") "Ada Lovelace", Select.option (Member "p2") "Grace Hopper" ]


viewWith : List (MultiSelect.Attribute Guest Msg) -> MultiSelect.State Guest -> Html Msg
viewWith extra state =
    MultiSelect.view Guests
        ([ MultiSelect.label "Guests"
         , MultiSelect.options directory
         , MultiSelect.creatable External
         ]
            ++ extra
        )
        state


opened : MultiSelect.State Guest
opened =
    MultiSelect.init "guests" |> MultiSelect.open |> Tuple.first


{-| The state after this event on the element found by the selectors.
-}
after : List Selector.Selector -> ( String, Encode.Value ) -> MultiSelect.State Guest -> Result String (MultiSelect.State Guest)
after selectors event state =
    viewWith [] state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\(Guests msg) -> MultiSelect.update msg state |> Tuple.first)


search : List Selector.Selector
search =
    [ Selector.class "klar-select__search-input" ]


typed : String -> MultiSelect.State Guest
typed text =
    after search (Event.input text) opened |> Result.withDefault opened


createRow : List Selector.Selector
createRow =
    [ Selector.class "klar-select__option--create" ]


enter : ( String, Encode.Value )
enter =
    ( "keydown"
    , Encode.object
        [ ( "key", Encode.string "Enter" )
        , ( "ctrlKey", Encode.bool False )
        , ( "metaKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "isComposing", Encode.bool False )
        , ( "repeat", Encode.bool False )
        , ( "target", Encode.object [ ( "value", Encode.string "ada@example.com" ) ] )
        ]
    )


suite : Test
suite =
    describe "Klar.MultiSelect.creatable"
        [ test "a text that matches no option offers a create row, an option of the listbox" <|
            \_ ->
                viewWith [] (typed "ada@example.com")
                    |> Query.fromHtml
                    |> Query.find createRow
                    |> Query.has
                        [ Selector.attribute (Attr.attribute "role" "option")
                        , Selector.text "Create “ada@example.com”"
                        ]
        , test "the create row is in Norwegian with Locale.nb" <|
            \_ ->
                viewWith [ MultiSelect.settings (Settings.default |> Settings.withLocale Locale.nb) ] (typed "ada@example.com")
                    |> Query.fromHtml
                    |> Query.find createRow
                    |> Query.has [ Selector.text "Opprett «ada@example.com»" ]
        , test "a text that is an option, in another case, offers no create row" <|
            \_ ->
                viewWith [] (typed "ada lovelace")
                    |> Query.fromHtml
                    |> Query.findAll createRow
                    |> Query.count (Expect.equal 0)
        , test "a click on the create row adds a value made of the text and keeps the list open" <|
            \_ ->
                after createRow Event.click (typed "ada@example.com")
                    |> Result.map (\state -> ( MultiSelect.values state, MultiSelect.isOpen state ))
                    |> Expect.equal (Ok ( [ External "ada@example.com" ], True ))
        , test "Enter in the search box creates the highlighted create row" <|
            \_ ->
                after search enter (typed "ada@example.com")
                    |> Result.map MultiSelect.values
                    |> Expect.equal (Ok [ External "ada@example.com" ])
        , test "the created value's chip shows the typed text, though it is not an option" <|
            \_ ->
                after createRow Event.click (typed "ada@example.com")
                    |> Result.map
                        (MultiSelect.close
                            >> Tuple.first
                            >> viewWith []
                            >> Query.fromHtml
                            >> Query.findAll [ Selector.class "klar-select__chip", Selector.containing [ Selector.text "ada@example.com" ] ]
                            >> Query.count (Expect.equal 1)
                        )
                    |> Result.withDefault (Expect.fail "no click")
        , test "without creatable there is no create row" <|
            \_ ->
                MultiSelect.view Guests [ MultiSelect.label "Guests", MultiSelect.options directory ] (typed "ada@example.com")
                    |> Query.fromHtml
                    |> Query.findAll createRow
                    |> Query.count (Expect.equal 0)
        ]
