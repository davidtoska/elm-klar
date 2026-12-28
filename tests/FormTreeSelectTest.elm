module FormTreeSelectTest exposing (suite)

{-| `Form.treeSelect` (a `choice` field) and `Form.multiTreeSelect` (a `choices`
field): the chosen node is the field's value, and the label, the problems and
the focus are the field's.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Klar.Picking as Picking
import Klar.Remote as Remote
import Klar.Select as Select
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type SiteId
    = SiteId String


siteIds : Ids SiteId
siteIds =
    Ids.make { toKey = \(SiteId key) -> key, fromKey = Just << SiteId }


type alias Fields =
    { site : Form.Field (Maybe SiteId)
    , regions : Form.Field (List SiteId)
    }


type alias Values =
    { site : SiteId
    , regions : List SiteId
    }


form : Form.Form () Fields Values
form =
    Spec.define "stock" Fields Values
        |> Spec.with (Spec.choice siteIds "Warehouse" |> Spec.required |> Spec.hint (\_ -> "Where it is stored."))
        |> Spec.with (Spec.choices siteIds "Regions" |> Spec.atLeast 1)
        |> Spec.build


f : Fields
f =
    Form.fields form


sites : List (Picking.Node SiteId)
sites =
    [ Picking.branch siteIds
        (SiteId "europe")
        "Europe"
        [ Picking.leaf siteIds (SiteId "oslo") "Oslo"
        , Picking.leaf siteIds (SiteId "bergen") "Bergen"
        ]
    , Picking.leaf siteIds (SiteId "asia") "Asia"
    ]


bound : Locale -> Form.State () -> Form.View Form.Msg
bound locale state =
    Form.bind locale identity form state


single : Form.State () -> Html Form.Msg
single state =
    Form.treeSelect (bound Locale.en state) f.site (Remote.Loaded sites) []


multiple : Form.State () -> Html Form.Msg
multiple state =
    Form.multiTreeSelect (bound Locale.en state) f.regions (Remote.Loaded sites) []


run : Maybe Form.Msg -> Form.State () -> Form.State ()
run msg state =
    case msg of
        Just inner ->
            Form.update form inner state |> Tuple.first

        Nothing ->
            state


on : (Form.State () -> Html Form.Msg) -> List Selector.Selector -> ( String, Encode.Value ) -> Form.State () -> Form.State ()
on draw selectors event state =
    run (Drive.fire selectors event (draw state)) state


suite : Test
suite =
    describe "Form.treeSelect and Form.multiTreeSelect"
        [ test "a node the user chooses is the field's value, and the popup closes" <|
            \_ ->
                Form.init form
                    |> on single [ Selector.id "stock-warehouse" ] (Drive.key "Enter")
                    |> on single [ Selector.id "stock-warehouse-row-1" ] Event.click
                    |> (\state -> ( Form.get f.site state, Form.isDirty state ))
                    |> Expect.equal ( Just (SiteId "asia"), True )
        , test "a checked branch is one id in a choices field" <|
            \_ ->
                Form.init form
                    |> on multiple [ Selector.id "stock-regions" ] (Drive.key "Enter")
                    |> on multiple [ Selector.id "stock-regions-row-0" ] Event.click
                    |> Form.get f.regions
                    |> Expect.equal [ SiteId "europe" ]
        , test "a loaded value shows the node's label" <|
            \_ ->
                Form.init form
                    |> Form.set f.site (Just (SiteId "oslo"))
                    |> single
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Oslo" ]
        , test "set after the user chose replaces the choice" <|
            \_ ->
                Form.init form
                    |> on single [ Selector.id "stock-warehouse" ] (Drive.key "Enter")
                    |> on single [ Selector.id "stock-warehouse-row-1" ] Event.click
                    |> Form.set f.site (Just (SiteId "europe"))
                    |> Form.get f.site
                    |> Expect.equal (Just (SiteId "europe"))
        , test "the label, the hint and the required mark are the declaration's" <|
            \_ ->
                single (Form.init form)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Warehouse" ]
                        , Query.has [ Selector.text "Where it is stored." ]
                        , Query.find [ Selector.id "stock-warehouse" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-required" "true") ]
                        ]
        , test "required problems show after a submit, on both" <|
            \_ ->
                let
                    tried =
                        (Form.submit Locale.en form (Form.init form)).state
                in
                Expect.all
                    [ \s -> single s |> Query.fromHtml |> Query.has [ Selector.text "Required" ]
                    , \s -> multiple s |> Query.fromHtml |> Query.has [ Selector.text "Choose at least 1" ]
                    , \s -> single s |> Query.fromHtml |> Query.find [ Selector.id "stock-warehouse" ] |> Query.has [ Selector.attribute (Attr.attribute "aria-invalid" "true") ]
                    ]
                    tried
        , test "a problem from the server shows on the field" <|
            \_ ->
                Form.init form
                    |> Form.set f.site (Just (SiteId "oslo"))
                    |> Form.rejected [ Form.problem f.site "The warehouse is closed" ] form
                    |> Tuple.first
                    |> single
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "The warehouse is closed" ]
        , test "the problem is in Norwegian in a Norwegian view" <|
            \_ ->
                (Form.submit Locale.nb form (Form.init form)).state
                    |> (\state -> Form.treeSelect (bound Locale.nb state) f.site (Remote.Loaded sites) [])
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Må fylles ut" ]
        , test "focus and the summary go to the field's combobox" <|
            \_ ->
                Expect.all
                    [ \s -> single s |> Query.fromHtml |> Query.find [ Selector.id (Form.domId f.site) ] |> Query.has [ Selector.attribute (Attr.attribute "role" "combobox") ]
                    , \s -> multiple s |> Query.fromHtml |> Query.find [ Selector.id (Form.domId f.regions) ] |> Query.has [ Selector.attribute (Attr.attribute "role" "combobox") ]
                    ]
                    (Form.init form)
        , test "opening and closing without a choice changes nothing and shows nothing" <|
            \_ ->
                Form.init form
                    |> on single [ Selector.id "stock-warehouse" ] (Drive.key "Enter")
                    |> on single [ Selector.id "stock-warehouse-search" ] (Drive.key "Escape")
                    |> (\state -> ( Form.isDirty state, Form.get f.site state ))
                    |> Expect.equal ( False, Nothing )
        , test "revert and markClean work on a chosen node" <|
            \_ ->
                let
                    chosen =
                        Form.init form
                            |> on single [ Selector.id "stock-warehouse" ] (Drive.key "Enter")
                            |> on single [ Selector.id "stock-warehouse-row-1" ] Event.click
                in
                Expect.all
                    [ \s -> Form.revert form s |> Form.get f.site |> Expect.equal Nothing
                    , \s -> Form.revert form s |> Form.isDirty |> Expect.equal False
                    , \s -> Form.markClean s |> Form.isDirty |> Expect.equal False
                    , \s -> Form.revert form s |> single |> Query.fromHtml |> Query.hasNot [ Selector.text "Asia" ]
                    ]
                    chosen
        , test "a select and a tree select can draw the same field" <|
            \_ ->
                Form.init form
                    |> on single [ Selector.id "stock-warehouse" ] (Drive.key "Enter")
                    |> on single [ Selector.id "stock-warehouse-row-1" ] Event.click
                    |> (\state -> Form.select (bound Locale.en state) f.site (Remote.Loaded [ Select.option (SiteId "asia") "Asia" ]) [])
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Asia" ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "role" "alert") ]
                        ]
        , test "both are read-only while the form saves" <|
            \_ ->
                let
                    saving =
                        (Form.init form
                            |> Form.set f.site (Just (SiteId "asia"))
                            |> Form.set f.regions [ SiteId "europe" ]
                            |> Form.submit Locale.en form
                        ).state
                in
                Expect.all
                    [ \s -> single s |> Query.fromHtml |> Query.find [ Selector.id "stock-warehouse" ] |> Query.has [ Selector.attribute (Attr.attribute "aria-readonly" "true") ]
                    , \s -> multiple s |> Query.fromHtml |> Query.find [ Selector.id "stock-regions" ] |> Query.has [ Selector.attribute (Attr.attribute "aria-readonly" "true") ]
                    ]
                    saving
        , test "a lazy node that is not asked for is a leaf" <|
            \_ ->
                let
                    lazyTree state =
                        Form.treeSelect (bound Locale.en state) f.site (Remote.Loaded [ Picking.lazy siteIds (SiteId "far") "Far away" Remote.NotAsked ]) []
                in
                Form.init form
                    |> on lazyTree [ Selector.id "stock-warehouse" ] (Drive.key "Enter")
                    |> lazyTree
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "stock-warehouse-row-0" ]
                    |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-expanded" "false") ]
        ]
