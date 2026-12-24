module FormRowsTest exposing (suite)

{-| Repeating rows: `moveRowUp`/`moveRowDown`, `Spec.atMost`, and the status line
that `addRow` carries.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale exposing (Locale)
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias ContactFields =
    { name : Form.Field String }


type alias Contact =
    { name : String }


contactForm : Form.Form () ContactFields Contact
contactForm =
    Spec.define "contact" ContactFields Contact
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.build


type alias Fields =
    { contacts : Form.Field (Form.Rows ContactFields) }


type alias Values =
    { contacts : List Contact }


form : Form.Form () Fields Values
form =
    Spec.define "supplier" Fields Values
        |> Spec.with (Spec.rows { label = "Contacts", item = \_ -> "Contact" } contactForm |> Spec.atMost 3)
        |> Spec.build


f : Fields
f =
    Form.fields form


bound : Locale -> Form.State () -> Form.View Form.Msg
bound locale state =
    Form.bind locale identity form state


press : Html Form.Msg -> Form.State () -> Form.State ()
press html state =
    Html.div [] [ html ]
        |> Query.fromHtml
        |> Query.find [ Selector.tag "button" ]
        |> Event.simulate Event.click
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


add : Form.State () -> Form.State ()
add state =
    press (Form.addRow (bound Locale.en state) f.contacts [] "Add contact") state


up : Int -> Form.State () -> Form.State ()
up position state =
    press (Form.moveRowUp (bound Locale.en state) f.contacts position []) state


down : Int -> Form.State () -> Form.State ()
down position state =
    press (Form.moveRowDown (bound Locale.en state) f.contacts position []) state


remove : Int -> Form.State () -> Form.State ()
remove position state =
    press (Form.removeRow (bound Locale.en state) f.contacts position []) state


three : Form.State ()
three =
    Form.init form
        |> Form.fillRows f.contacts (\name row -> Form.set row.name name) [ "Ada", "Bo", "Cy" ]
        |> Form.markClean


names : Form.State () -> List String
names state =
    Form.rowFields f.contacts state |> List.map (\row -> Form.get row.name state)


statusShows : String -> Locale -> Form.State () -> Expect.Expectation
statusShows text locale state =
    Form.addRow (bound locale state) f.contacts [] "Add contact"
        |> Query.fromHtml
        |> Query.find [ Selector.attribute (Attr.attribute "role" "status") ]
        |> Query.has [ Selector.text text ]


suite : Test
suite =
    describe "repeating rows"
        [ test "moving a row up changes the order and keeps its value" <|
            \_ ->
                three |> up 2 |> names |> Expect.equal [ "Ada", "Cy", "Bo" ]
        , test "moving a row down changes the order" <|
            \_ ->
                three |> down 0 |> names |> Expect.equal [ "Bo", "Ada", "Cy" ]
        , test "a move makes the form dirty, and moving back is clean again" <|
            \_ ->
                ( three |> down 0 |> Form.isDirty, three |> down 0 |> up 1 |> Form.isDirty )
                    |> Expect.equal ( True, False )
        , test "the first row cannot move up and the last cannot move down" <|
            \_ ->
                ( three |> up 0 |> names, three |> down 2 |> names )
                    |> Expect.equal ( [ "Ada", "Bo", "Cy" ], [ "Ada", "Bo", "Cy" ] )
        , test "the edge buttons stay in place, unavailable" <|
            \_ ->
                Html.div [] [ Form.moveRowUp (bound Locale.en three) f.contacts 0 [] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-disabled" "true") ]
        , test "the move buttons are named by the item and position" <|
            \_ ->
                Html.div [] [ Form.moveRowDown (bound Locale.en three) f.contacts 1 [] ]
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Move contact 2 down") ]
        , test "removing after a move removes the row at that position" <|
            \_ ->
                three |> up 2 |> remove 1 |> names |> Expect.equal [ "Ada", "Bo" ]
        , test "the values follow the order" <|
            \_ ->
                three
                    |> down 0
                    |> Form.toValues Locale.en form
                    |> Result.map (.contacts >> List.map .name)
                    |> Expect.equal (Ok [ "Bo", "Ada", "Cy" ])
        , test "at the atMost limit the add button is unavailable and adds nothing" <|
            \_ ->
                Expect.all
                    [ \s -> add s |> names |> List.length |> Expect.equal 3
                    , \s ->
                        Form.addRow (bound Locale.en s) f.contacts [] "Add contact"
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "button" ]
                            |> Query.has [ Selector.attribute (Attr.attribute "aria-disabled" "true") ]
                    ]
                    three
        , test "loaded rows over the limit are kept, with a problem" <|
            \_ ->
                Form.init form
                    |> Form.fillRows f.contacts (\name row -> Form.set row.name name) [ "A", "B", "C", "D" ]
                    |> (\state -> ( List.length (names state), Form.problems Locale.en form state |> List.map .message ))
                    |> Expect.equal ( 4, [ "No more than 3" ] )
        , test "the status line is drawn before any change, empty" <|
            \_ ->
                Form.addRow (bound Locale.en three) f.contacts [] "Add contact"
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.attribute (Attr.attribute "role" "status") ]
                    |> Query.count (Expect.equal 1)
        , test "the status line says what was added" <|
            \_ ->
                Form.init form |> add |> add |> statusShows "Contact 2 added. Rows: 2." Locale.en
        , test "the status line says what was removed" <|
            \_ ->
                three |> remove 0 |> statusShows "Contact 1 removed. Rows: 2." Locale.en
        , test "the status line says where a row moved, in Norwegian too" <|
            \_ ->
                three |> up 2 |> statusShows "Contact er flyttet til plass 2 av 3." Locale.nb
        ]
