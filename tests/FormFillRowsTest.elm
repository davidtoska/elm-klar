module FormFillRowsTest exposing (suite)

{-| `Form.fillRows` reuses the rows that are there: they keep their ids (and so
their DOM ids), rows beyond them get new ids, and no id, nested ones included,
is ever given to a second row.
-}

import Expect
import Html.Attributes
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias LineFields =
    { email : Form.Field String
    , note : Form.Field String
    }


type alias Line =
    { email : String
    , note : Maybe String
    }


lineForm : Form.Form () LineFields Line
lineForm =
    Spec.define "line" LineFields Line
        |> Spec.with (Spec.text "Email" |> Spec.required)
        |> Spec.with (Spec.text "Note")
        |> Spec.build


type alias Fields =
    { name : Form.Field String
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Values =
    { name : String
    , lines : List Line
    }


form : Form.Form () Fields Values
form =
    Spec.define "invite" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.rows { label = "Lines", item = \_ -> "Line" } lineForm)
        |> Spec.build


f : Fields
f =
    Form.fields form


filled : List String -> Form.State () -> Form.State ()
filled items =
    Form.fillRows f.lines (\email row -> Form.set row.email email) items


two : Form.State ()
two =
    Form.init form |> filled [ "a@x.no", "b@x.no" ] |> Form.markClean


emailIds : Form.State () -> List String
emailIds state =
    Form.rowFields f.lines state |> List.map (\row -> Form.domId row.email)


emails : Form.State () -> List String
emails state =
    Form.rowFields f.lines state |> List.map (\row -> Form.get row.email state)



-- NESTED ROWS: entries with splits


type alias SplitFields =
    { share : Form.Field (Maybe Float) }


splitForm : Form.Form () SplitFields { share : Float }
splitForm =
    Spec.define "split" SplitFields (\share -> { share = share })
        |> Spec.with (Spec.number "Share" |> Spec.required)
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
        |> Spec.with (Spec.rows { label = "Entries", item = \_ -> "Entry" } entryForm)
        |> Spec.build


j : JournalFields
j =
    Form.fields journal


fillJournal : List (List Float) -> Form.State () -> Form.State ()
fillJournal entries =
    Form.fillRows j.entries
        (\shares entry -> Form.fillRows entry.splits (\share split -> Form.set split.share (Just share)) shares)
        entries


splitIds : Form.State () -> List String
splitIds state =
    Form.rowFields j.entries state
        |> List.concatMap (\entry -> Form.rowFields entry.splits state)
        |> List.map (\split -> Form.domId split.share)


suite : Test
suite =
    describe "fillRows"
        [ test "the rows that are there keep their DOM ids, in order" <|
            \_ ->
                two
                    |> filled [ "c@x.no", "d@x.no", "e@x.no" ]
                    |> emailIds
                    |> List.take 2
                    |> Expect.equal (emailIds two)
        , test "the drawn input of a refilled row has the same id and the new value" <|
            \_ ->
                let
                    after =
                        filled [ "c@x.no", "d@x.no" ] two

                    firstId =
                        List.head (emailIds two) |> Maybe.withDefault ""
                in
                case Form.rowFields f.lines after of
                    first :: _ ->
                        Form.textInput (Form.bind Locale.en identity form after) first.email []
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "input" ]
                            |> Query.has [ Selector.id firstId, Selector.attribute (Html.Attributes.value "c@x.no") ]

                    [] ->
                        Expect.fail "rows expected"
        , test "added rows get new ids, never an id a row had before" <|
            \_ ->
                let
                    ids =
                        two |> filled [ "c@x.no" ] |> filled [ "c@x.no", "d@x.no", "e@x.no" ] |> emailIds
                in
                Expect.all
                    [ \list -> List.length list |> Expect.equal 3
                    , \list -> List.take 1 list |> Expect.equal (List.take 1 (emailIds two))
                    , \list -> List.drop 1 list |> List.filter (\id -> List.member id (emailIds two)) |> Expect.equal []
                    ]
                    ids
        , test "the rows of a group inside a reused row never get an id an earlier row had" <|
            \_ ->
                let
                    first =
                        Form.init journal |> fillJournal [ [ 1, 2, 3 ] ]

                    after =
                        first |> fillJournal [ [] ] |> fillJournal [ [ 7, 8 ] ]
                in
                Expect.all
                    [ \ids -> List.length ids |> Expect.equal 2
                    , \ids -> List.filter (\id -> List.member id (splitIds first)) ids |> Expect.equal []
                    ]
                    (splitIds after)
        , test "a handle of a nested row that was replaced reads nothing" <|
            \_ ->
                let
                    first =
                        Form.init journal |> fillJournal [ [ 1, 2, 3 ] ]

                    held =
                        Form.rowFields j.entries first
                            |> List.concatMap (\entry -> Form.rowFields entry.splits first)
                            |> List.drop 1
                            |> List.head

                    after =
                        first |> fillJournal [ [ 7, 8 ] ]
                in
                Maybe.map (\split -> Form.get split.share after) held
                    |> Expect.equal (Just Nothing)
        , test "nested values come out in order after refills" <|
            \_ ->
                Form.init journal
                    |> fillJournal [ [ 1, 2, 3 ], [ 4 ] ]
                    |> fillJournal [ [ 7, 8 ] ]
                    |> Form.toValues Locale.en journal
                    |> Result.map (.entries >> List.map (.splits >> List.map .share))
                    |> Expect.equal (Ok [ [ 7, 8 ] ])
        , test "fewer items remove the rows past the end" <|
            \_ ->
                two |> filled [ "z@x.no" ] |> emails |> Expect.equal [ "z@x.no" ]
        , test "a refilled row starts empty before fill: the other field of the row is cleared" <|
            \_ ->
                case Form.rowFields f.lines two of
                    first :: _ ->
                        two
                            |> Form.set first.note "old"
                            |> filled [ "c@x.no" ]
                            |> (\state -> Form.rowFields f.lines state |> List.map (\row -> Form.get row.note state))
                            |> Expect.equal [ "" ]

                    [] ->
                        Expect.fail "rows expected"
        , test "a problem given with outside for a refilled row goes" <|
            \_ ->
                case Form.rowFields f.lines two of
                    first :: _ ->
                        two
                            |> Form.set f.name "Team"
                            |> Form.outside form [ Form.problem first.email "Already invited" ]
                            |> filled [ "c@x.no" ]
                            |> Form.problems Locale.en form
                            |> Expect.equal []

                    [] ->
                        Expect.fail "rows expected"
        , test "filling the same values again is clean, other values are dirty" <|
            \_ ->
                ( two |> filled [ "a@x.no", "b@x.no" ] |> Form.isDirty
                , two |> filled [ "a@x.no", "c@x.no" ] |> Form.isDirty
                )
                    |> Expect.equal ( False, True )
        , test "a refilled form's values come out in order" <|
            \_ ->
                two
                    |> Form.set f.name "Team"
                    |> filled [ "c@x.no", "d@x.no", "e@x.no" ]
                    |> Form.toValues Locale.en form
                    |> Result.map (.lines >> List.map .email)
                    |> Expect.equal (Ok [ "c@x.no", "d@x.no", "e@x.no" ])
        ]
