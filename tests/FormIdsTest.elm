module FormIdsTest exposing (suite)

{-| The DOM ids of a declared form are unique: every field kind drawn by its
own control (select, multi select, autocomplete, tree selects, transfer, date
pickers, recurrence), the error summary, the announcement line and the status
region of the save, also when fields are named after those regions ("Status",
"Summary", "Asked"). A label names the focusable control. And the invisible
submit button of `FormLayout.view` has a name in the form's language.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Date as Date exposing (Date)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Picking as Picking
import Klar.Recurrence as Recurrence
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { status : Form.Field (Maybe String)
    , summary : Form.Field (List String)
    , asked : Form.Field (Maybe String)
    , site : Form.Field (Maybe String)
    , sites : Form.Field (List String)
    , moved : Form.Field (List String)
    , due : Form.Field (Maybe Date)
    , period : Form.Field (Maybe ( Date, Date ))
    , repeat : Form.Field (Maybe Recurrence.Rule)
    }


type alias Values =
    { status : String
    , summary : List String
    , asked : Maybe String
    , site : Maybe String
    , sites : List String
    , moved : List String
    , due : Maybe Date
    , period : Maybe ( Date, Date )
    , repeat : Maybe Recurrence.Rule
    }


form : Form.Form () Fields Values
form =
    Spec.define "orders" Fields Values
        |> Spec.with (Spec.choice Ids.string "Status" |> Spec.required)
        |> Spec.with (Spec.choices Ids.string "Summary" |> Spec.atLeast 1)
        |> Spec.with (Spec.choice Ids.string "Asked")
        |> Spec.with (Spec.choice Ids.string "Site")
        |> Spec.with (Spec.choices Ids.string "Sites")
        |> Spec.with (Spec.choices Ids.string "Moved")
        |> Spec.with (Spec.date "Due")
        |> Spec.with (Spec.dateRange "Period")
        |> Spec.with (Spec.recurrence "Repeat")
        |> Spec.build


f : Fields
f =
    Form.fields form


options : List (Select.Option String)
options =
    [ Select.option "open" "Open", Select.option "closed" "Closed" ]


nodes : List (Picking.Node String)
nodes =
    [ Picking.leaf Ids.string "oslo" "Oslo" ]


{-| The whole form, with every problem showing (so the error ids are there too).
-}
page : Html ()
page =
    let
        state =
            Form.init form
                |> Form.setOption f.asked (Select.option "open" "Open")
                |> Form.reveal form
                |> Tuple.first

        v =
            Form.bind Locale.en (\_ -> ()) form state
    in
    FormLayout.view [ FormLayout.id "orders", FormLayout.onSubmit () ]
        [ Form.summary v
        , Form.select v f.status (Remote.Loaded options) []
        , Form.multiSelect v f.summary (Remote.Loaded options) []
        , Form.autocomplete v f.asked (Remote.Loaded options) []
        , Form.treeSelect v f.site (Remote.Loaded nodes) []
        , Form.multiTreeSelect v f.sites (Remote.Loaded nodes) []
        , Form.transfer v f.moved (Remote.Loaded options) []
        , Form.datePicker v f.due []
        , Form.dateRangePicker v f.period []
        , Form.recurrencePicker v f.repeat (Date.fromEpochDay 20000) []
        , Submission.view [] (Form.submission state)
        ]


{-| Every id the page is expected to hold, each exactly once.
-}
expectedIds : List String
expectedIds =
    [ "orders"
    , "orders--summary"
    , "orders--asked"
    , "orders--status"
    , "orders-status"
    , "orders-status-label"
    , "orders-status-error"
    , "orders-summary"
    , "orders-summary-label"
    , "orders-summary-error"
    , "orders-asked"
    , "orders-asked-label"
    , "orders-site"
    , "orders-site-label"
    , "orders-sites"
    , "orders-sites-label"
    , "orders-moved"
    , "orders-moved-label"
    , "orders-due"
    , "orders-due-label"
    , "orders-period-from"
    , "orders-period-to"
    , "orders-repeat"
    , "orders-repeat-label"
    ]


once : String -> Test
once id =
    test ("the id " ++ id ++ " is on exactly one element") <|
        \_ ->
            -- findAll looks only below the root, so the form itself needs a parent
            Query.fromHtml (Html.div [] [ page ])
                |> Query.findAll [ Selector.id id ]
                |> Query.count (Expect.equal 1)


labelNamesControl : { id : String, role : String } -> Test
labelNamesControl wanted =
    test ("the label of " ++ wanted.id ++ " names the " ++ wanted.role) <|
        \_ ->
            Expect.all
                [ \html ->
                    Query.fromHtml html
                        |> Query.findAll [ Selector.tag "label", Selector.attribute (Attr.for wanted.id) ]
                        |> Query.count (Expect.equal 1)
                , \html ->
                    Query.fromHtml html
                        |> Query.find [ Selector.id wanted.id ]
                        |> Query.has [ Selector.attribute (Attr.attribute "role" wanted.role) ]
                ]
                page


hiddenSubmit : List (FormLayout.Attribute ()) -> Query.Single ()
hiddenSubmit attributes =
    FormLayout.view (FormLayout.onSubmit () :: attributes) []
        |> Query.fromHtml
        |> Query.find [ Selector.tag "button", Selector.attribute (Attr.type_ "submit") ]


suite : Test
suite =
    describe "Form ids and the hidden submit button"
        [ describe "no duplicate ids in a declared form" (List.map once expectedIds)
        , describe "labels and the focusable controls"
            [ labelNamesControl { id = "orders-status", role = "combobox" }
            , labelNamesControl { id = "orders-summary", role = "combobox" }
            , labelNamesControl { id = "orders-asked", role = "combobox" }
            ]
        , describe "the invisible submit button of FormLayout.view"
            [ test "it is hidden from screen readers and out of the tab order" <|
                \_ ->
                    hiddenSubmit []
                        |> Query.has
                            [ Selector.attribute (Attr.attribute "aria-hidden" "true")
                            , Selector.attribute (Attr.tabindex -1)
                            , Selector.class "klar-sr-only"
                            ]
            , test "it has a name in English by default" <|
                \_ ->
                    hiddenSubmit []
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Submit") ]
            , test "it has a name in Norwegian with Norwegian settings" <|
                \_ ->
                    hiddenSubmit [ FormLayout.settings (Settings.withLocale Locale.nb Settings.default) ]
                        |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Send inn") ]
            , test "there is none without onSubmit" <|
                \_ ->
                    FormLayout.view [] []
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.tag "button" ]
                        |> Query.count (Expect.equal 0)
            ]
        ]
