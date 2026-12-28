module FormInitialTest exposing (suite)

{-| `Spec.initial`: the value a field starts with, in `init` and in every new row
(`addRow`, the rows of `atLeast`, the rows `fillRows` makes).
-}

import Expect
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Validate as Validate
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias LineFields =
    { product : Form.Field String
    , mark : Form.Field (Maybe Int)
    , quantity : Form.Field (Maybe Float)
    , rush : Form.Field Bool
    }


type alias Line =
    { product : String
    , mark : Int
    , quantity : Float
    , rush : Bool
    }


lineForm : Form.Form () LineFields Line
lineForm =
    Spec.define "line" LineFields Line
        |> Spec.with (Spec.text "Product" |> Spec.required)
        |> Spec.with (Spec.choice Ids.int "Mark" |> Spec.initial (Just 4) |> Spec.required)
        |> Spec.with (Spec.number "Quantity" |> Spec.required |> Spec.initial (Just 1) |> Spec.withMessage (\_ -> "Give a quantity"))
        |> Spec.with (Spec.toggle "Rush" |> Spec.initial True)
        |> Spec.build


type alias Fields =
    { reference : Form.Field String
    , company : Form.Field Bool
    , vat : Form.Field String
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { reference : Maybe String
    , company : Bool
    , vat : Maybe String
    , lines : List Line
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.text "Reference" |> Spec.initial "PO-" |> Spec.rules [ Validate.maxLength 20 ])
        |> Spec.with (Spec.toggle "Company")
        |> Spec.with (Spec.text "VAT" |> Spec.initial "NO")
        |> Spec.with (Spec.rows { label = "Lines", item = \_ -> "Line" } lineForm |> Spec.atLeast 1)
        |> Spec.shownWhen (\handles state -> Form.get handles.company state) .vat
        |> Spec.build


f : Fields
f =
    Form.fields form


type alias SplitFields =
    { share : Form.Field (Maybe Float) }


splitForm : Form.Form () SplitFields { share : Float }
splitForm =
    Spec.define "split" SplitFields (\share -> { share = share })
        |> Spec.with (Spec.number "Share" |> Spec.required |> Spec.initial (Just 100))
        |> Spec.build


type alias EntryFields =
    { splits : Form.Field (Form.Rows SplitFields) }


entryForm : Form.Form () EntryFields { splits : List { share : Float } }
entryForm =
    Spec.define "entry" EntryFields (\splits -> { splits = splits })
        |> Spec.with (Spec.rows { label = "Splits", item = \_ -> "Split" } splitForm |> Spec.atLeast 1)
        |> Spec.build


type alias JournalFields =
    { entries : Form.Field (Form.Rows EntryFields) }


journal : Form.Form () JournalFields { entries : List { splits : List { share : Float } } }
journal =
    Spec.define "journal" JournalFields (\entries -> { entries = entries })
        |> Spec.with (Spec.rows { label = "Entries", item = \_ -> "Entry" } entryForm |> Spec.atLeast 1)
        |> Spec.build


shares : Form.State () -> List (List (Maybe Float))
shares state =
    Form.rowFields (Form.fields journal).entries state
        |> List.map (\entry -> Form.rowFields entry.splits state |> List.map (\split -> Form.get split.share state))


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
    press (Form.addRow (Form.bind Locale.en identity form state) f.lines [] "Add line") state


lines : Form.State () -> List { mark : Maybe Int, quantity : Maybe Float, rush : Bool }
lines state =
    Form.rowFields f.lines state
        |> List.map (\row -> { mark = Form.get row.mark state, quantity = Form.get row.quantity state, rush = Form.get row.rush state })


fresh : { mark : Maybe Int, quantity : Maybe Float, rush : Bool }
fresh =
    { mark = Just 4, quantity = Just 1, rush = True }


named : Form.State () -> Form.State ()
named state =
    Form.rowFields f.lines state
        |> List.foldl (\row -> Form.set row.product "Bolts") state


suite : Test
suite =
    describe "Spec.initial"
        [ test "init puts the initial values in the form's own fields" <|
            \_ ->
                Form.init form
                    |> (\state -> ( Form.get f.reference state, Form.get f.vat state, Form.get f.company state ))
                    |> Expect.equal ( "PO-", "NO", False )
        , test "the rows of atLeast start with the initial values" <|
            \_ ->
                Form.init form |> lines |> Expect.equal [ fresh ]
        , test "a new form with initial values is not dirty" <|
            \_ ->
                Form.init form |> Form.isDirty |> Expect.equal False
        , test "a row added with addRow starts with the initial values" <|
            \_ ->
                Form.init form |> add |> lines |> Expect.equal [ fresh, fresh ]
        , test "a required field with an initial value is no problem in a new row" <|
            \_ ->
                Form.init form
                    |> add
                    |> named
                    |> Form.toValues Locale.en form
                    |> Result.map (.lines >> List.map .mark)
                    |> Expect.equal (Ok [ 4, 4 ])
        , test "fillRows starts each row from the initial values and fill sets over them" <|
            \_ ->
                Form.init form
                    |> Form.fillRows f.lines (\mark row -> Form.set row.mark mark) [ Just 2, Nothing ]
                    |> lines
                    |> Expect.equal [ { fresh | mark = Just 2 }, { fresh | mark = Nothing } ]
        , test "revert brings the initial values back" <|
            \_ ->
                Form.init form
                    |> Form.set f.reference "PO-77"
                    |> Form.revert form
                    |> Form.get f.reference
                    |> Expect.equal "PO-"
        , test "a hidden field is still read as empty" <|
            \_ ->
                Form.init form
                    |> named
                    |> Form.toValues Locale.en form
                    |> Result.map .vat
                    |> Expect.equal (Ok Nothing)
        , test "a shown field gives its initial value" <|
            \_ ->
                Form.init form
                    |> named
                    |> Form.set f.company True
                    |> Form.toValues Locale.en form
                    |> Result.map .vat
                    |> Expect.equal (Ok (Just "NO"))
        , test "revert after addRow removes the new row and the first keeps its initial values" <|
            \_ ->
                Form.init form
                    |> add
                    |> Form.revert form
                    |> (\state -> ( lines state, Form.isDirty state ))
                    |> Expect.equal ( [ fresh ], False )
        , test "a group inside a row starts its rows with their initial values" <|
            \_ ->
                Form.init journal
                    |> shares
                    |> Expect.equal [ [ Just 100 ] ]
        , test "a nested group with an initial value gives a record on a new form" <|
            \_ ->
                Form.init journal
                    |> Form.toValues Locale.en journal
                    |> Expect.equal (Ok { entries = [ { splits = [ { share = 100 } ] } ] })
        , test "withMessage after initial keeps the initial value" <|
            \_ ->
                Form.init form
                    |> lines
                    |> List.map .quantity
                    |> Expect.equal [ Just 1 ]
        ]
