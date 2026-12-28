module FormChosenOptionTest exposing (suite)

{-| `Form.chosenOption`: the option of the value of a `select` field that
searches the server stays readable after the next search replaced the hits
(the label, also of a "Create" row), and it goes with the value.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Select as Select
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type CustomerId
    = CustomerId String


customerIds : Ids CustomerId
customerIds =
    Ids.make { toKey = \(CustomerId key) -> key, fromKey = Just << CustomerId }


type alias Fields =
    { customer : Form.Field (Maybe CustomerId) }


type alias Values =
    { customer : Maybe CustomerId }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.choice customerIds "Customer")
        |> Spec.build


f : Fields
f =
    Form.fields form


firstHits : List (Select.Option CustomerId)
firstHits =
    [ Select.option (CustomerId "acme") "Acme Supplies" |> Select.withDescription "acme.example"
    , Select.option (CustomerId "contoso") "Contoso Ltd" |> Select.withDescription "contoso.example"
    ]


otherHits : List (Select.Option CustomerId)
otherHits =
    [ Select.option (CustomerId "globex") "Globex"
    , Select.option (CustomerId "initech") "Initech"
    ]


view : List (Select.Option CustomerId) -> Form.State () -> Html Form.Msg
view hits state =
    Form.select (Form.bind Locale.en identity form state)
        f.customer
        (Remote.Loaded hits)
        [ Select.serverSearch, Select.creatable (\_ -> "new") ]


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


{-| One event on one element of the view drawn with these hits, fed back
through `Form.update`; an error when nothing answers it.
-}
step : String -> List Selector -> ( String, Encode.Value ) -> List (Select.Option CustomerId) -> Result String (Form.State ()) -> Result String (Form.State ())
step what selectors event hits =
    Result.andThen
        (\state ->
            case Drive.fire selectors event (view hits state) of
                Just msg ->
                    Ok (Tuple.first (Form.update form msg state))

                Nothing ->
                    Err ("nothing answered: " ++ what)
        )


openList : List (Select.Option CustomerId) -> Result String (Form.State ()) -> Result String (Form.State ())
openList =
    step "Home on the field" [ Selector.class "klar-select__trigger" ] (keydown "Home")


search : String -> List (Select.Option CustomerId) -> Result String (Form.State ()) -> Result String (Form.State ())
search text =
    step ("typing " ++ text) [ Selector.id "order-customer-search" ] (Event.input text)


clickRow : String -> List (Select.Option CustomerId) -> Result String (Form.State ()) -> Result String (Form.State ())
clickRow text =
    step ("a click on " ++ text)
        [ Selector.attribute (Attr.attribute "role" "option"), Selector.containing [ Selector.text text ] ]
        Event.click


{-| Contoso picked from the first hits, then a new search whose hits do not
have it.
-}
pickedThenSearched : Result String (Form.State ())
pickedThenSearched =
    Ok (Form.init form)
        |> openList firstHits
        |> clickRow "Contoso Ltd" firstHits
        |> openList otherHits
        |> search "glo" otherHits


label : Form.State () -> Maybe String
label =
    Form.chosenOption f.customer >> Maybe.map Select.optionLabel


suite : Test
suite =
    describe "Form.chosenOption"
        [ test "the picked option is read after a new search replaced the hits" <|
            \_ ->
                case pickedThenSearched of
                    Ok state ->
                        Expect.all
                            [ \s -> Expect.equal (Just (CustomerId "contoso")) (Form.get f.customer s)
                            , \s -> Expect.equal (Just "Contoso Ltd") (label s)
                            , \s -> Expect.equal (Just (CustomerId "contoso")) (Form.chosenOption f.customer s |> Maybe.map Select.optionValue)
                            ]
                            state

                    Err problem ->
                        Expect.fail problem
        , test "it goes when the value is emptied" <|
            \_ ->
                pickedThenSearched
                    |> Result.map (Form.set f.customer Nothing >> label)
                    |> Expect.equal (Ok Nothing)
        , test "it goes when the field is reverted to the empty baseline" <|
            \_ ->
                pickedThenSearched
                    |> Result.map (Form.revert form >> label)
                    |> Expect.equal (Ok Nothing)
        , test "set with the same value keeps it; set with another value drops it" <|
            \_ ->
                pickedThenSearched
                    |> Result.map
                        (\s ->
                            ( label (Form.set f.customer (Just (CustomerId "contoso")) s)
                            , label (Form.set f.customer (Just (CustomerId "acme")) s)
                            )
                        )
                    |> Expect.equal (Ok ( Just "Contoso Ltd", Nothing ))
        , test "a Create row gives the typed text as the label" <|
            \_ ->
                Ok (Form.init form)
                    |> openList otherHits
                    |> search "Newco AS" otherHits
                    |> step "a click on the Create row" [ Selector.attribute (Attr.attribute "role" "option"), Selector.containing [ Selector.class "klar-select__create-icon" ] ] Event.click otherHits
                    |> Result.map (\s -> ( Form.get f.customer s, label s ))
                    |> Expect.equal (Ok ( Just (CustomerId "new"), Just "Newco AS" ))
        , test "Create pressed before the pause of the search has the text at once, also with Enter, and the search is empty" <|
            \_ ->
                -- no `Settle` message is delivered here: 300 ms have not passed since the typing
                let
                    -- the hits of the text have not come, or there are none
                    typed =
                        Ok (Form.init form)
                            |> openList []
                            |> search "Newco AS" []
                in
                [ typed |> Result.map (\s -> ( label s, Form.query f.customer s ))
                , typed
                    |> step "Enter in the search box" [ Selector.id "order-customer-search" ] (keydown "Enter") []
                    |> Result.map (\s -> ( label s, Form.query f.customer s ))
                ]
                    |> Expect.equal [ Ok ( Nothing, "" ), Ok ( Just "Newco AS", "" ) ]
        , test "the field emptied in the same update takes the next Create as a new choice" <|
            \_ ->
                let
                    create text =
                        openList otherHits
                            >> search text otherHits
                            >> step "a click on the Create row" [ Selector.attribute (Attr.attribute "role" "option"), Selector.containing [ Selector.class "klar-select__create-icon" ] ] Event.click otherHits
                in
                Ok (Form.init form)
                    |> create "Newco AS"
                    |> Result.map (Form.set f.customer Nothing)
                    |> create "Other AS"
                    |> Result.map label
                    |> Expect.equal (Ok (Just "Other AS"))
        , test "setOption is read back, description included" <|
            \_ ->
                Form.init form
                    |> Form.setOption f.customer (Select.option (CustomerId "c-42") "Northwind" |> Select.withDescription "northwind.example")
                    |> Form.chosenOption f.customer
                    |> Maybe.map (\o -> ( Select.optionValue o, Select.optionLabel o ))
                    |> Expect.equal (Just ( CustomerId "c-42", "Northwind" ))
        , test "Select.chosenOption follows the value of a plain select" <|
            \_ ->
                let
                    given =
                        Select.init "customer" |> Select.setOption (Select.option "c-42" "Northwind")
                in
                ( Select.chosenOption given |> Maybe.map Select.optionLabel
                , Select.chosenOption (Select.setValue (Just "c-7") given)
                , Select.chosenOption (Select.clear given)
                )
                    |> Expect.equal ( Just "Northwind", Nothing, Nothing )
        , test "a value from set has no option, and an empty field none" <|
            \_ ->
                ( Form.init form |> Form.set f.customer (Just (CustomerId "acme")) |> label
                , Form.init form |> label
                )
                    |> Expect.equal ( Nothing, Nothing )
        , test "revert brings back the option given with setOption, by its label" <|
            \_ ->
                Ok (Form.init form |> Form.setOption f.customer (Select.option (CustomerId "c-42") "Northwind") |> Form.markClean)
                    |> openList firstHits
                    |> clickRow "Contoso Ltd" firstHits
                    |> Result.map (\s -> ( label s, label (Form.revert form s) ))
                    |> Expect.equal (Ok ( Just "Contoso Ltd", Just "Northwind" ))
        , test "revert brings back a picked option the form was made clean with" <|
            \_ ->
                pickedThenSearched
                    |> Result.map (Form.markClean >> Form.set f.customer Nothing >> Form.revert form >> label)
                    |> Expect.equal (Ok (Just "Contoso Ltd"))
        , test "a radio pick has no option; setOption on a radio field is read back" <|
            \_ ->
                let
                    radioView state =
                        Form.radio (Form.bind Locale.en identity form state) f.customer firstHits []

                    picked =
                        Drive.fire [ Selector.attribute (Attr.value "0") ] (Event.custom "change" Encode.null) (radioView (Form.init form))
                            |> Maybe.map (\msg -> Form.update form msg (Form.init form) |> Tuple.first)
                in
                ( picked |> Maybe.map (\s -> ( Form.get f.customer s, label s ))
                , Form.init form |> Form.setOption f.customer (Select.option (CustomerId "contoso") "Contoso Ltd") |> label
                )
                    |> Expect.equal ( Just ( Just (CustomerId "acme"), Nothing ), Just "Contoso Ltd" )
        ]
