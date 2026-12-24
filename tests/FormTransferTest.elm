module FormTransferTest exposing (suite)

{-| `Form.transfer` for a `choices` field: the moved items are the field's value,
and the label, the problems and the focus are the field's.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Transfer as Transfer
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type ProductId
    = ProductId String


productIds : Ids ProductId
productIds =
    Ids.make { toKey = \(ProductId key) -> key, fromKey = Just << ProductId }


type alias Fields =
    { products : Form.Field (List ProductId) }


type alias Values =
    { products : List ProductId }


form : Form.Form () Fields Values
form =
    Spec.define "promotion" Fields Values
        |> Spec.with (Spec.choices productIds "Products" |> Spec.atLeast 1 |> Spec.hint (\_ -> "What is on sale."))
        |> Spec.build


f : Fields
f =
    Form.fields form


products : List (Select.Option ProductId)
products =
    [ Select.option (ProductId "chair") "Chair"
    , Select.option (ProductId "desk") "Desk"
    , Select.option (ProductId "lamp") "Lamp"
    ]


viewIn : Locale -> Form.State () -> Html Form.Msg
viewIn locale state =
    Form.transfer (Form.bind locale identity form state) f.products (Remote.Loaded products) []


view : Form.State () -> Html Form.Msg
view =
    viewIn Locale.en


run : Maybe Form.Msg -> Form.State () -> Form.State ()
run msg state =
    case msg of
        Just inner ->
            Form.update form inner state |> Tuple.first

        Nothing ->
            state


moveAvailable : Int -> Form.State () -> Form.State ()
moveAvailable n state =
    run (Drive.fire [ Selector.id ("promotion-products-a-" ++ String.fromInt n) ] Event.doubleClick (view state)) state


suite : Test
suite =
    describe "Form.transfer"
        [ test "a moved item is in the field's value, and the form is dirty" <|
            \_ ->
                Form.init form
                    |> moveAvailable 1
                    |> (\state -> ( Form.get f.products state, Form.isDirty state ))
                    |> Expect.equal ( [ ProductId "desk" ], True )
        , test "two moves keep the order of the items" <|
            \_ ->
                Form.init form
                    |> moveAvailable 2
                    |> moveAvailable 0
                    |> Form.get f.products
                    |> Expect.equal [ ProductId "chair", ProductId "lamp" ]
        , test "a loaded value is in Chosen" <|
            \_ ->
                Form.init form
                    |> Form.set f.products [ ProductId "lamp" ]
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "promotion-products-c-0" ]
                    |> Query.has [ Selector.text "Lamp" ]
        , test "set after a move replaces the value" <|
            \_ ->
                Form.init form
                    |> moveAvailable 0
                    |> Form.set f.products [ ProductId "desk" ]
                    |> Form.get f.products
                    |> Expect.equal [ ProductId "desk" ]
        , test "the label and the hint are the declaration's" <|
            \_ ->
                view (Form.init form)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Products" ]
                        , Query.has [ Selector.text "What is on sale." ]
                        ]
        , test "an empty field shows its problem after a submit, in the view's language" <|
            \_ ->
                let
                    tried =
                        (Form.submit Locale.en form (Form.init form)).state
                in
                Expect.all
                    [ \s -> view s |> Query.fromHtml |> Query.has [ Selector.text "Choose at least 1" ]
                    , \s -> viewIn Locale.nb s |> Query.fromHtml |> Query.has [ Selector.text "Velg minst 1" ]
                    ]
                    tried
        , test "a problem from the server shows on the field" <|
            \_ ->
                Form.init form
                    |> Form.set f.products [ ProductId "desk" ]
                    |> Form.rejected [ Form.problem f.products "The desk is not for sale" ] form
                    |> Tuple.first
                    |> view
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "The desk is not for sale" ]
        , test "revert and markClean work on moved items" <|
            \_ ->
                let
                    moved =
                        Form.init form |> moveAvailable 1
                in
                Expect.all
                    [ \s -> Form.revert form s |> Form.get f.products |> Expect.equal []
                    , \s -> Form.revert form s |> Form.isDirty |> Expect.equal False
                    , \s -> Form.revert form s |> view |> Query.fromHtml |> Query.findAll [ Selector.id "promotion-products-c-0" ] |> Query.count (Expect.equal 0)
                    , \s -> Form.markClean s |> Form.isDirty |> Expect.equal False
                    ]
                    moved
        , test "marking an item changes nothing in the value" <|
            \_ ->
                Form.init form
                    |> (\state -> run (Drive.fire [ Selector.id "promotion-products-a-0" ] Event.click (view state)) state)
                    |> (\state -> ( Form.isDirty state, Form.get f.products state ))
                    |> Expect.equal ( False, [] )
        , test "a multi select and a transfer can draw the same field" <|
            \_ ->
                Form.init form
                    |> moveAvailable 1
                    |> (\state -> Form.multiSelect (Form.bind Locale.en identity form state) f.products (Remote.Loaded products) [])
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Desk" ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "role" "alert") ]
                        ]
        , test "it cannot move items while the form saves" <|
            \_ ->
                let
                    saving =
                        (Form.init form |> Form.set f.products [ ProductId "desk" ] |> Form.submit Locale.en form).state
                in
                saving
                    |> moveAvailable 0
                    |> Form.get f.products
                    |> Expect.equal [ ProductId "desk" ]
        , test "the query of a transfer that searches the server is empty before the pause in the typing" <|
            \_ ->
                let
                    searching state =
                        Form.transfer (Form.bind Locale.en identity form state) f.products (Remote.Loaded products) [ Transfer.serverSearch ]

                    typed =
                        Form.init form
                            |> (\state -> run (Drive.fire [ Selector.id (Form.domId f.products) ] (Event.input "desk") (searching state)) state)
                in
                Expect.all
                    [ \s -> Form.query f.products s |> Expect.equal ""
                    , \s -> Form.isDirty s |> Expect.equal False
                    , \s -> searching s |> Query.fromHtml |> Query.find [ Selector.id (Form.domId f.products) ] |> Query.has [ Selector.attribute (Attr.value "desk") ]
                    ]
                    typed
        , test "focus and the summary go to the filter box of Available" <|
            \_ ->
                view (Form.init form)
                    |> Query.fromHtml
                    |> Query.find [ Selector.id (Form.domId f.products) ]
                    |> Query.has [ Selector.tag "input" ]
        ]
