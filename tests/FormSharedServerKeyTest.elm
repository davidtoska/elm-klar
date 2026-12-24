module FormSharedServerKeyTest exposing (suite)

{-| Two fields of one level (the form's own, or one row's) given the same
`Spec.serverKey` make a server problem on that key one of the whole form. The
summary says so, in the view's language, whenever it is drawn.
-}

import Expect
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale as Locale exposing (Locale)
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias LineFields =
    { note : Form.Field String
    , comment : Form.Field String
    }


type alias Line =
    { note : String
    , comment : String
    }


lineForm : Form.Form () LineFields Line
lineForm =
    Spec.define "line" LineFields Line
        |> Spec.with (Spec.text "Note" |> Spec.required |> Spec.serverKey "text")
        |> Spec.with (Spec.text "Comment" |> Spec.required |> Spec.serverKey "text")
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
    Spec.define "ticket" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.rows { label = "Lines", item = \_ -> "Line" } lineForm |> Spec.atLeast 1)
        |> Spec.build


type alias CleanFields =
    { name : Form.Field String
    , email : Form.Field String
    }


type alias Clean =
    { name : String
    , email : String
    }


clean : Form.Form () CleanFields Clean
clean =
    Spec.define "clean" CleanFields Clean
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.text "Email" |> Spec.required |> Spec.serverKey "email_address")
        |> Spec.build


type alias TopFields =
    { email : Form.Field String
    , backup : Form.Field String
    }


top : Form.Form () TopFields Clean
top =
    Spec.define "top" TopFields Clean
        |> Spec.with (Spec.text "Email" |> Spec.required)
        |> Spec.with (Spec.text "Backup email" |> Spec.required |> Spec.serverKey "email")
        |> Spec.build


summaryOf : Locale -> Form.Form () fields values -> Form.State () -> Html Form.Msg
summaryOf locale declared state =
    Form.summary (Form.bind locale identity declared state)


suite : Test
suite =
    describe "a server key two fields share"
        [ test "the summary of a tried form names the fields and the key" <|
            \_ ->
                Form.init form
                    |> Form.reveal form
                    |> Tuple.first
                    |> summaryOf Locale.en form
                    |> Query.fromHtml
                    |> Query.has [ Selector.containing [ Selector.text "have the same server key \"text\"" ] ]
        , test "a rejected problem on that key stays one of the whole form, with the warning beside it" <|
            \_ ->
                let
                    state =
                        Form.init form
                            |> Form.rejected [ { field = "lines.0.text", label = "", message = "Too long.", step = Nothing } ] form
                            |> Tuple.first
                in
                Expect.all
                    [ \s -> summaryOf Locale.en form s |> Query.fromHtml |> Query.has [ Selector.containing [ Selector.text "Too long." ] ]
                    , \s -> summaryOf Locale.en form s |> Query.fromHtml |> Query.has [ Selector.containing [ Selector.text "Give each field its own Spec.serverKey." ] ]
                    ]
                    state
        , test "it is said in Norwegian in a Norwegian view" <|
            \_ ->
                Form.init form
                    |> Form.reveal form
                    |> Tuple.first
                    |> summaryOf Locale.nb form
                    |> Query.fromHtml
                    |> Query.has [ Selector.containing [ Selector.text "har samme servernøkkel «text»" ] ]
        , test "a key one field has by default and another by Spec.serverKey is shared too" <|
            \_ ->
                Form.init top
                    |> Form.reveal top
                    |> Tuple.first
                    |> summaryOf Locale.en top
                    |> Query.fromHtml
                    |> Query.has [ Selector.containing [ Selector.text "The fields Email, Backup email have the same server key \"email\"" ] ]
        , test "no summary is drawn for it before a try" <|
            \_ ->
                Form.init form
                    |> summaryOf Locale.en form
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.containing [ Selector.text "same server key" ] ]
        , test "the line is not counted in the summary's heading" <|
            \_ ->
                Form.init top
                    |> Form.reveal top
                    |> Tuple.first
                    |> summaryOf Locale.en top
                    |> Query.fromHtml
                    |> Query.has [ Selector.containing [ Selector.text "The form has 2 errors" ] ]
        , test "the line is no problem of the form and holds nothing back" <|
            \_ ->
                Form.init top
                    |> Form.set (Form.fields top).email "a@example.com"
                    |> Form.set (Form.fields top).backup "b@example.com"
                    |> (\state -> ( Form.problems Locale.en top state, Form.toValues Locale.en top state ))
                    |> Expect.equal ( [], Ok { name = "a@example.com", email = "b@example.com" } )
        , test "a form whose keys are unique has no such line" <|
            \_ ->
                Form.init clean
                    |> Form.reveal clean
                    |> Tuple.first
                    |> summaryOf Locale.en clean
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.containing [ Selector.text "same server key" ] ]
        , test "the line names the fields of the row" <|
            \_ ->
                Form.init form
                    |> Form.reveal form
                    |> Tuple.first
                    |> summaryOf Locale.en form
                    |> Query.fromHtml
                    |> Query.has [ Selector.containing [ Selector.text "Note, Comment" ] ]
        ]
