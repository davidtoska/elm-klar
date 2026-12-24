module FormAutocompleteTest exposing (suite)

{-| `Form.autocomplete` for a `choice` field: a typed suggestion is the value,
typed text that is no suggestion stays with a problem, and the label, the
problems, the focus and `setOption` are the field's.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Autocomplete as Autocomplete
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Select as Select
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type CustomerId
    = CustomerId String


customerIds : Ids CustomerId
customerIds =
    Ids.make { toKey = \(CustomerId key) -> key, fromKey = Just << CustomerId }


type alias Fields =
    { customer : Form.Field (Maybe CustomerId) }


type alias Values =
    { customer : CustomerId }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.choice customerIds "Customer" |> Spec.required |> Spec.hint (\_ -> "Who pays."))
        |> Spec.build


f : Fields
f =
    Form.fields form


type alias LineFields =
    { customer : Form.Field (Maybe CustomerId) }


type alias Line =
    { customer : Maybe CustomerId }


type alias LinesFields =
    { lines : Form.Field (Form.Rows LineFields) }


lines : Form.Form () LinesFields { lines : List Line }
lines =
    Spec.define "lines" LinesFields (\l -> { lines = l })
        |> Spec.with
            (Spec.rows { label = "Lines", item = \_ -> "Line" }
                (Spec.define "line" LineFields Line
                    |> Spec.with (Spec.choice customerIds "Customer")
                    |> Spec.build
                )
            )
        |> Spec.build


lf : LinesFields
lf =
    Form.fields lines


customers : List (Select.Option CustomerId)
customers =
    [ Select.option (CustomerId "acme") "Acme Supplies"
    , Select.option (CustomerId "contoso") "Contoso"
    ]


viewIn : Locale -> Form.State () -> Html Form.Msg
viewIn locale state =
    Form.autocomplete (Form.bind locale identity form state) f.customer (Remote.Loaded customers) []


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


typeText : String -> Form.State () -> Form.State ()
typeText text state =
    run (Drive.fire [ Selector.id "order-customer" ] (Event.input text) (view state)) state


leave : Form.State () -> Form.State ()
leave state =
    run (Drive.fire [ Selector.id "order-customer" ] Event.blur (view state)) state


suite : Test
suite =
    describe "Form.autocomplete"
        [ test "a typed suggestion is the field's value once the user leaves, and the form is dirty" <|
            \_ ->
                Form.init form
                    |> typeText "contoso"
                    |> leave
                    |> (\state -> ( Form.get f.customer state, Form.isDirty state ))
                    |> Expect.equal ( Just (CustomerId "contoso"), True )
        , test "typed text that is no suggestion stays and says so after the user leaves" <|
            \_ ->
                Form.init form
                    |> typeText "Nobody"
                    |> leave
                    |> view
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Choose one of the suggestions" ]
                        , Query.find [ Selector.id "order-customer" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-invalid" "true") ]
                        ]
        , test "the problem waits while the user types" <|
            \_ ->
                Form.init form
                    |> typeText "Nob"
                    |> view
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.text "Choose one of the suggestions" ]
        , test "text that is no suggestion is no value: the form does not save it" <|
            \_ ->
                Form.init form
                    |> typeText "Nobody"
                    |> leave
                    |> Form.toValues Locale.en form
                    |> Result.mapError (List.map .message)
                    |> Expect.equal (Err [ "Choose one of the suggestions" ])
        , test "the problem is in Norwegian in a Norwegian view" <|
            \_ ->
                Form.init form
                    |> typeText "Nobody"
                    |> leave
                    |> viewIn Locale.nb
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Velg et av forslagene" ]
        , test "the label, the hint and the required mark are the declaration's" <|
            \_ ->
                view (Form.init form)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Customer" ]
                        , Query.has [ Selector.text "Who pays." ]
                        , Query.find [ Selector.id "order-customer" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-required" "true") ]
                        ]
        , test "a required choice shows Required after a submit" <|
            \_ ->
                (Form.submit Locale.en form (Form.init form)).state
                    |> view
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Required" ]
        , test "a problem from the server shows on the field" <|
            \_ ->
                Form.init form
                    |> Form.set f.customer (Just (CustomerId "acme"))
                    |> Form.rejected [ Form.problem f.customer "The customer is blocked" ] form
                    |> Tuple.first
                    |> view
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "The customer is blocked" ]
        , test "a loaded value shows the label of its option" <|
            \_ ->
                Form.init form
                    |> Form.set f.customer (Just (CustomerId "acme"))
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-customer" ]
                    |> Query.has [ Selector.attribute (Attr.value "Acme Supplies") ]
        , test "setOption shows a label the options do not have (server search)" <|
            \_ ->
                Form.init form
                    |> Form.setOption f.customer (Select.option (CustomerId "c-42") "Northwind")
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-customer" ]
                    |> Query.has [ Selector.attribute (Attr.value "Northwind") ]
        , test "query is the autocomplete's search text, and setOption puts a value in a field the user typed in" <|
            \_ ->
                Form.init form
                    |> typeText "North"
                    |> leave
                    |> Form.setOption f.customer (Select.option (CustomerId "c-42") "Northwind")
                    |> (\state -> ( Form.query f.customer state, Form.get f.customer state ))
                    |> Expect.equal ( "Northwind", Just (CustomerId "c-42") )
        , test "set replaces what the user typed" <|
            \_ ->
                Form.init form
                    |> typeText "Nobody"
                    |> leave
                    |> Form.set f.customer (Just (CustomerId "contoso"))
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-customer" ]
                    |> Query.has [ Selector.attribute (Attr.value "Contoso") ]
        , test "focus and the summary go to the input" <|
            \_ ->
                (Form.submit Locale.en form (Form.init form)).state
                    |> (\state -> Html.div [] [ Form.summary (Form.bind Locale.en identity form state), view state ])
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.id (Form.domId f.customer) ] >> Query.has [ Selector.tag "input", Selector.attribute (Attr.attribute "role" "combobox") ]
                        , Query.find [ Selector.class "klar-form__control" ] >> Query.has [ Selector.id (Form.domId f.customer) ]
                        ]
        , test "a late message of the view drawn before revert brings nothing back" <|
            \_ ->
                let
                    typed =
                        Form.init form |> typeText "Nob"

                    oldView =
                        view typed

                    reverted =
                        Form.revert form typed
                            |> run (Drive.fire [ Selector.id "order-customer" ] Event.blur oldView)
                in
                Expect.all
                    [ \s -> Expect.equal False (Form.isDirty s)
                    , \s -> view s |> Query.fromHtml |> Query.find [ Selector.id "order-customer" ] |> Query.has [ Selector.attribute (Attr.value "") ]
                    ]
                    reverted
        , test "after markClean, choosing the saved value again is clean" <|
            \_ ->
                Form.init form
                    |> typeText "contoso"
                    |> leave
                    |> Form.markClean
                    |> typeText "Acme Supplies"
                    |> leave
                    |> typeText "Contoso"
                    |> leave
                    |> Form.isDirty
                    |> Expect.equal False
        , test "emptying a required field shows Required at once" <|
            \_ ->
                Form.init form
                    |> typeText "contoso"
                    |> leave
                    |> typeText ""
                    |> view
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Required" ]
        , test "leaving a short text that never opened the list shows its problem" <|
            \_ ->
                let
                    short state =
                        Form.autocomplete (Form.bind Locale.en identity form state) f.customer (Remote.Loaded customers) [ Autocomplete.minChars 3 ]

                    typed =
                        run (Drive.fire [ Selector.id "order-customer" ] (Event.input "ab") (short (Form.init form))) (Form.init form)
                in
                -- Query.find looks below the root, and the wrapper is the root of the binder's view
                run (Drive.fire [ Selector.class "klar-form__control" ] (Event.custom "focusout" (Encode.object [])) (Html.div [] [ short typed ])) typed
                    |> short
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Choose one of the suggestions" ]
        , test "a select and an autocomplete can draw the same field" <|
            \_ ->
                let
                    picked =
                        Form.init form |> typeText "contoso" |> leave

                    asSelect =
                        Form.select (Form.bind Locale.en identity form picked) f.customer (Remote.Loaded customers) []
                in
                Expect.all
                    [ \_ -> asSelect |> Query.fromHtml |> Query.has [ Selector.text "Contoso" ]
                    , \_ -> asSelect |> Query.fromHtml |> Query.hasNot [ Selector.attribute (Attr.attribute "role" "alert") ]
                    ]
                    ()
        , test "a value without a known label says Unknown value" <|
            \_ ->
                Form.init form
                    |> Form.set f.customer (Just (CustomerId "gone"))
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-customer" ]
                    |> Query.has [ Selector.attribute (Attr.value "Unknown value") ]
        , test "in a row, a value loaded with fillRows and setOption shows its label" <|
            \_ ->
                let
                    state =
                        Form.init lines
                            |> Form.fillRows lf.lines (\( id, name ) row -> Form.setOption row.customer (Select.option id name)) [ ( CustomerId "x1", "Wide World" ), ( CustomerId "x2", "Tailspin" ) ]

                    v =
                        Form.bind Locale.en identity lines state
                in
                Form.rowFields lf.lines state
                    |> List.map (\row -> Form.autocomplete v row.customer (Remote.Loaded []) [])
                    |> Html.div []
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.value "Tailspin") ]
                    |> Query.count (Expect.equal 1)
        , test "it is read-only while the form saves" <|
            \_ ->
                (Form.init form |> Form.set f.customer (Just (CustomerId "acme")) |> Form.submit Locale.en form).state
                    |> view
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "order-customer" ]
                    |> Query.has [ Selector.attribute (Attr.readonly True) ]
        ]
