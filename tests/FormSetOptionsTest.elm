module FormSetOptionsTest exposing (suite)

{-| `Form.setOptions`: the saved values of a `choices` field keep their labels in a
multi select and in a transfer that search the server, whichever control holds
the field; and the options of a select that searches the server in the rows of a
group belong to each row.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Transfer as Transfer
import Support.PickingDrive as Drive
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type ServiceId
    = ServiceId String


serviceIds : Ids ServiceId
serviceIds =
    Ids.make { toKey = \(ServiceId key) -> key, fromKey = Just << ServiceId }


type alias Fields =
    { dependsOn : Form.Field (List ServiceId) }


type alias Values =
    { dependsOn : List ServiceId }


form : Form.Form () Fields Values
form =
    Spec.define "service" Fields Values
        |> Spec.with (Spec.choices serviceIds "Depends on")
        |> Spec.build


f : Fields
f =
    Form.fields form


saved : List (Select.Option ServiceId)
saved =
    [ Select.option (ServiceId "billing") "Billing API"
    , Select.option (ServiceId "auth") "Auth gateway"
    ]


hits : List (Select.Option ServiceId)
hits =
    [ Select.option (ServiceId "search") "Search"
    , Select.option (ServiceId "mail") "Mail relay"
    ]


multi : List (Select.Option ServiceId) -> Form.State () -> Html Form.Msg
multi options state =
    Form.multiSelect (Form.bind Locale.en identity form state) f.dependsOn (Remote.Loaded options) [ MultiSelect.serverSearch ]


transfer : List (Select.Option ServiceId) -> Form.State () -> Html Form.Msg
transfer options state =
    Form.transfer (Form.bind Locale.en identity form state) f.dependsOn (Remote.Loaded options) [ Transfer.serverSearch ]


{-| Moves the first item of "Available" of the transfer, which then holds the field.
-}
moveFirst : Form.State () -> Form.State ()
moveFirst state =
    case Drive.fire [ Selector.id "service-depends-on-a-0" ] Event.doubleClick (transfer hits state) of
        Just msg ->
            Form.update form msg state |> Tuple.first

        Nothing ->
            state


named : List String -> Html Form.Msg -> Expect.Expectation
named labels html =
    Query.fromHtml html
        |> Expect.all
            (Query.hasNot [ Selector.text "Unknown value" ]
                :: List.map (\label -> Query.has [ Selector.text label ]) labels
            )


type alias LineFields =
    { product : Form.Field (Maybe String) }


type alias Line =
    { product : Maybe String }


type alias OrderFields =
    { lines : Form.Field (Form.Rows LineFields) }


type alias Order =
    { lines : List Line }


order : Form.Form () OrderFields Order
order =
    Spec.define "order" OrderFields Order
        |> Spec.with
            (Spec.rows { label = "Lines", item = \_ -> "Line" }
                (Spec.define "line" LineFields Line
                    |> Spec.with (Spec.choice Ids.string "Product")
                    |> Spec.build
                )
            )
        |> Spec.build


suite : Test
suite =
    describe "Form.setOptions"
        [ test "the values are the options' values, in order, without duplicates" <|
            \_ ->
                Form.init form
                    |> Form.setOptions f.dependsOn (saved ++ List.take 1 saved)
                    |> Form.get f.dependsOn
                    |> Expect.equal [ ServiceId "billing", ServiceId "auth" ]
        , test "a multi select that searches the server shows the saved values by their labels" <|
            \_ ->
                Form.init form
                    |> Form.setOptions f.dependsOn saved
                    |> multi hits
                    |> named [ "Billing API", "Auth gateway" ]
        , test "a transfer that searches the server shows the saved values by their labels" <|
            \_ ->
                Form.init form
                    |> Form.setOptions f.dependsOn saved
                    |> transfer hits
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "service-depends-on-c-0" ]
                    |> Query.has [ Selector.text "Billing API" ]
        , test "it names the values of a transfer the user has worked in" <|
            \_ ->
                Form.init form
                    |> moveFirst
                    |> Form.setOptions f.dependsOn saved
                    |> transfer []
                    |> named [ "Billing API", "Auth gateway" ]
        , test "a multi select drawn after the transfer keeps the labels" <|
            \_ ->
                Form.init form
                    |> moveFirst
                    |> Form.setOptions f.dependsOn saved
                    |> multi []
                    |> named [ "Billing API", "Auth gateway" ]
        , test "a value given twice keeps its first label in every control" <|
            \_ ->
                let
                    state =
                        Form.init form
                            |> Form.setOptions f.dependsOn (saved ++ [ Select.option (ServiceId "billing") "Old billing" ])
                in
                Expect.all
                    [ \s -> multi [] s |> Query.fromHtml |> Query.hasNot [ Selector.text "Old billing" ]
                    , \s -> transfer [] s |> named [ "Billing API", "Auth gateway" ]
                    , \s -> transfer [] s |> Query.fromHtml |> Query.hasNot [ Selector.text "Old billing" ]
                    ]
                    state
        , test "a transfer drawn for values the form has no label for keeps them all, without the saved labels" <|
            \_ ->
                let
                    -- "search" was added without a label: the documented limit is that the
                    -- transfer then names its rows by its items only
                    state =
                        Form.init form
                            |> Form.setOptions f.dependsOn saved
                            |> Form.set f.dependsOn [ ServiceId "billing", ServiceId "auth", ServiceId "search" ]
                in
                Expect.all
                    [ \s -> Form.get f.dependsOn s |> Expect.equal [ ServiceId "billing", ServiceId "auth", ServiceId "search" ]
                    , \s -> transfer hits s |> Query.fromHtml |> Query.has [ Selector.text "Unknown value" ]
                    , \s -> multi [] s |> Query.fromHtml |> Query.has [ Selector.text "Billing API" ]
                    ]
                    state
        , test "an autocomplete does not show the setOption label for a value set since" <|
            \_ ->
                let
                    state =
                        Form.init order
                            |> Form.fillRows (Form.fields order).lines (\_ _ s -> s) [ () ]

                    product =
                        Form.rowFields (Form.fields order).lines state
                            |> List.head
                            |> Maybe.map .product

                    drawn s field =
                        Form.autocomplete (Form.bind Locale.en identity order s) field (Remote.Loaded []) []
                            |> Query.fromHtml
                in
                case product of
                    Just field ->
                        Expect.all
                            [ \s -> drawn s field |> Query.find [ Selector.id (Form.domId field) ] |> Query.has [ Selector.attribute (Attr.value "Chair") ]
                            , \s -> drawn (Form.set field (Just "desk") s) field |> Query.find [ Selector.id (Form.domId field) ] |> Query.hasNot [ Selector.attribute (Attr.value "Chair") ]
                            ]
                            (Form.setOption field (Select.option "chair" "Chair") state)

                    Nothing ->
                        Expect.fail "Expected one row"
        , test "after markClean the loaded form is not dirty" <|
            \_ ->
                Form.init form
                    |> Form.setOptions f.dependsOn saved
                    |> Form.markClean
                    |> Form.isDirty
                    |> Expect.equal False
        , test "the rows of a group keep their own saved choice and their own DOM id" <|
            \_ ->
                let
                    filled =
                        Form.init order
                            |> Form.fillRows (Form.fields order).lines (\_ _ state -> state) [ (), () ]

                    rows =
                        Form.rowFields (Form.fields order).lines filled

                    named_ =
                        List.map2 (\row label -> Form.setOption row.product (Select.option label label)) rows [ "Chair", "Desk" ]
                            |> List.foldl identity filled

                    drawn row =
                        Form.select (Form.bind Locale.en identity order named_) row.product (Remote.Loaded []) [ Select.serverSearch ]
                            |> Query.fromHtml
                in
                case rows of
                    [ first, second ] ->
                        Expect.all
                            [ \_ -> Expect.notEqual (Form.domId first.product) (Form.domId second.product)
                            , \_ -> drawn first |> Query.has [ Selector.text "Chair" ]
                            , \_ -> drawn first |> Query.hasNot [ Selector.text "Desk" ]
                            , \_ -> drawn second |> Query.has [ Selector.text "Desk" ]
                            , \_ -> List.map (\row -> Form.query row.product named_) rows |> Expect.equal [ "", "" ]
                            ]
                            ()

                    _ ->
                        Expect.fail "Expected two rows"
        ]
