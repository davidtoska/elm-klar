module CompareTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Compare as Compare
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Settings as Settings
import Klar.Theme exposing (Density(..))
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Time


type Msg
    = Retry
    | OnlyDifferences Bool
    | Chosen Int


type alias Product =
    { id : Int
    , sku : String
    , name : String
    , price : Float
    , warehouse : String
    , discount : Maybe Int
    , summary : String
    }


widget : Product
widget =
    { id = 1
    , sku = "W-100"
    , name = "Widget"
    , price = 12.5
    , warehouse = "Bergen"
    , discount = Nothing
    , summary = "A sturdy steel widget for light duty."
    }


gadget : Product
gadget =
    { id = 2
    , sku = "G-200"
    , name = "Gadget"
    , price = 12.5
    , warehouse = "Bergen"
    , discount = Just 10
    , summary = "A sturdy steel gadget for heavy duty."
    }


gizmo : Product
gizmo =
    { id = 3
    , sku = "Z-300"
    , name = "Gizmo"
    , price = 19
    , warehouse = "Bergen"
    , discount = Nothing
    , summary = "A sturdy steel widget for light duty."
    }


products : List Product
products =
    [ widget, gadget, gizmo ]


fields : List (Compare.Field Product Msg)
fields =
    [ Compare.text "SKU" .sku
    , Compare.text "Warehouse" .warehouse
    , Compare.heading "Pricing"
    , Compare.html "Price" (.price >> String.fromFloat) (\product -> Html.span [ Attr.class "price" ] [ Html.text ("$" ++ String.fromFloat product.price) ])
    , Compare.maybe "Discount" (.discount >> Maybe.map String.fromInt)
    , Compare.heading "Description"
    , Compare.longText "Summary" .summary
    ]


compare : List (Compare.Attribute Int Msg) -> Remote (List Product) -> Html Msg
compare attributes records =
    Compare.viewRemote attributes
        { ariaLabel = "Compare products"
        , ids = Ids.int
        , id = .id
        , header = \product -> Html.span [ Attr.class "product-name" ] [ Html.text product.name ]
        , fields = fields
        }
        records


shown : List (Compare.Attribute Int Msg) -> List Product -> Query.Single Msg
shown attributes records =
    compare attributes (Loaded records) |> Query.fromHtml


byClass : String -> Selector
byClass name =
    Selector.class name


suite : Test
suite =
    describe "Klar.Compare"
        [ statesTests
        , structureTests
        , marksTests
        , baselineTests
        , onlyDifferencesTests
        , notComparedTests
        , missingTests
        , edgeTests
        , wordDiffTests
        , localeTests
        ]


notComparedTests : Test
notComparedTests =
    let
        drawn wanted attributes records =
            Compare.view attributes
                { ariaLabel = "Compare products", ids = Ids.int, id = .id, header = .name >> Html.text, fields = wanted }
                records
                |> Query.fromHtml

        nameRow =
            Query.find [ byClass "klar-compare__row", Selector.containing [ Selector.text "Name" ] ]

        name =
            Compare.notCompared (Compare.text "Name" .name)
    in
    describe "a field that is not compared"
        [ test "is drawn plain: no sign, no hidden words, not dimmed" <|
            \_ ->
                drawn (name :: fields) [] products
                    |> nameRow
                    |> Expect.all
                        [ Query.has [ Selector.text "Gadget" ]
                        , Query.hasNot [ byClass "klar-compare__cell--differs" ]
                        , Query.hasNot [ byClass "klar-compare__sign" ]
                        , Query.hasNot [ Selector.text "Same as baseline" ]
                        , Query.hasNot [ byClass "klar-compare__row--equal" ]
                        ]
        , test "a value one record lacks is a dash, not a difference" <|
            \_ ->
                drawn [ Compare.notCompared (Compare.maybe "Name" (.discount >> Maybe.map String.fromInt)) ] [] products
                    |> nameRow
                    |> Expect.all
                        [ Query.has [ Selector.text "Not provided" ]
                        , Query.hasNot [ byClass "klar-compare__cell--differs" ]
                        ]
        , test "is not in the count" <|
            \_ -> drawn (name :: fields) [] products |> Query.has [ Selector.text "4 of 5 fields differ from the baseline" ]
        , test "onlyDifferences leaves it out, with its heading" <|
            \_ ->
                drawn (fields ++ [ Compare.heading "Identity", name ]) [ Compare.onlyDifferences True ] products
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "Name" ]
                        , Query.hasNot [ Selector.text "Identity" ]
                        , Query.has [ Selector.text "Showing 4 of 5 fields" ]
                        ]
        , test "no difference among the compared fields does not claim that all values are the same" <|
            \_ ->
                drawn [ name, Compare.text "Warehouse" .warehouse ] [ Compare.onlyDifferences True ] products
                    |> Expect.all
                        [ Query.has [ Selector.text "No differences" ]
                        , Query.has [ Selector.text "All the fields that are compared have the same values." ]
                        ]
        , test "with nothing else the rows are drawn and the summary says that nothing is compared" <|
            \_ ->
                drawn [ name ] [] products
                    |> Expect.all
                        [ Query.has [ Selector.text "Gadget" ]
                        , Query.has [ Selector.text "There are no fields to compare the records by." ]
                        , Query.hasNot [ Selector.text "No fields" ]
                        ]
        , test "a heading is unchanged" <|
            \_ -> drawn (Compare.notCompared (Compare.heading "Identity") :: fields) [] products |> Query.has [ byClass "klar-compare__heading", Selector.text "Identity" ]
        , test "one field differs, in the singular" <|
            \_ -> drawn [ Compare.text "SKU" .sku, Compare.text "Warehouse" .warehouse ] [] products |> Query.has [ Selector.text "1 of 2 fields differs from the baseline" ]
        ]


statesTests : Test
statesTests =
    describe "the states"
        [ test "no records is the empty state" <|
            \_ ->
                compare [] (Loaded [])
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Nothing to compare" ]
                        , Query.hasNot [ Selector.tag "table" ]
                        ]
        , test "the empty state can be changed" <|
            \_ ->
                compare [ Compare.emptyState [ EmptyState.title "Pick two products" ] ] (Loaded [])
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Pick two products" ]
        , test "loading is a skeleton and says so" <|
            \_ ->
                compare [] Loading
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ byClass "klar-skeleton" ]
                        , Query.has [ Selector.text "Loading ..." ]
                        , Query.has [ Selector.attribute (Attr.attribute "aria-busy" "true") ]
                        ]
        , test "not asked yet is a skeleton as well" <|
            \_ -> compare [] NotAsked |> Query.fromHtml |> Query.has [ byClass "klar-skeleton" ]
        , test "a failure shows the problem and a button to try again" <|
            \_ ->
                compare [ Compare.onRetry Retry ] (Failed (Remote.problem Remote.server))
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect Retry
        , test "there is no button for a problem that would fail again" <|
            \_ ->
                compare [ Compare.onRetry Retry ] (Failed (Remote.problem Remote.notFound))
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.tag "button" ]
        , test "there is no button without a message" <|
            \_ ->
                compare [] (Failed (Remote.problem Remote.server))
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.tag "button" ]
        , test "data that is being refreshed keeps the table, dims it and says so" <|
            \_ ->
                compare [] (Remote.refresh (Loaded products))
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ byClass "klar-compare--refreshing" ]
                        , Query.has [ byClass "klar-compare__progress" ]
                        , Query.has [ Selector.text "Refreshing ..." ]
                        , Query.has [ Selector.text "W-100" ]
                        , Query.find [ Selector.tag "table" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-busy" "true") ]
                        , Query.hasNot [ byClass "klar-stale" ]
                        ]
        , test "a table that is not refreshing has no progress line and is not busy" <|
            \_ ->
                shown [] products
                    |> Expect.all
                        [ Query.hasNot [ byClass "klar-compare__progress" ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "aria-busy" "true") ]
                        ]
        , test "old data after a failed refresh is marked, with the time and a retry" <|
            \_ ->
                compare [ Compare.onRetry Retry ] stale
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "W-100" ]
                        , Query.find [ byClass "klar-compare__toolbar" ] >> Query.has [ byClass "klar-stale", Selector.text "Old data from 14:05 UTC" ]
                        , Query.hasNot [ byClass "klar-compare--refreshing" ]
                        , Query.find [ byClass "klar-stale" ]
                            >> Query.find [ Selector.tag "button" ]
                            >> Event.simulate Event.click
                            >> Event.expect Retry
                        ]
        , test "old data has no retry without a message" <|
            \_ -> compare [] stale |> Query.fromHtml |> Query.find [ byClass "klar-stale" ] |> Query.hasNot [ Selector.tag "button" ]
        , test "old data that is refreshed again is marked and busy" <|
            \_ ->
                compare [ Compare.onRetry Retry ] (Remote.refresh stale)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ byClass "klar-stale" ]
                        , Query.has [ byClass "klar-compare--refreshing" ]
                        , Query.has [ Selector.text "Refreshing ..." ]
                        ]
        , test "the time of old data is written in the zone of the settings" <|
            \_ ->
                compare [ Compare.settings (Settings.withZone (Time.customZone 120 []) Settings.default) ] stale
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Old data from 16:05" ]
        , test "fresh, refreshing and old data draw the same elements around the table" <|
            \_ ->
                -- the toolbar and the frame stay in their places, so focus inside survives a refresh
                Expect.all
                    (List.map
                        (\remote ->
                            \_ ->
                                compare [ Compare.onlyDifferences False, Compare.onOnlyDifferences OnlyDifferences ] remote
                                    |> Query.fromHtml
                                    |> Query.children []
                                    |> Expect.all
                                        [ Query.count (Expect.equal 3)
                                        , Query.index 0 >> Query.has [ Selector.attribute (Attr.attribute "role" "status") ]
                                        , Query.index 1 >> Query.has [ byClass "klar-compare__toolbar" ]
                                        , Query.index 2 >> Query.has [ byClass "klar-compare__frame" ]
                                        , Query.index 2 >> Query.children [] >> Query.first >> Query.has [ byClass "klar-compare__scroll" ]
                                        ]
                        )
                        [ Loaded products, Remote.refresh (Loaded products), stale, Remote.refresh stale ]
                    )
                    ()
        , test "an id makes the comparison a place for focus in every state" <|
            \_ ->
                Expect.all
                    (List.map
                        (\remote ->
                            \_ ->
                                compare [ Compare.id "compare-products" ] remote
                                    |> Query.fromHtml
                                    |> Query.has [ Selector.id "compare-products", Selector.attribute (Attr.tabindex -1), byClass "klar-compare" ]
                        )
                        [ Loading, Failed (Remote.problem Remote.server), Loaded [], Loaded products, stale ]
                    )
                    ()
        ]


{-| Old data: loaded at 14:05 UTC, then a refresh failed.
-}
stale : Remote (List Product)
stale =
    Remote.refreshWith (Remote.refreshWith Loading (Ok products) (Time.millisToPosix (14 * 3600000 + 5 * 60000)))
        (Err (Remote.problem Remote.server))
        (Time.millisToPosix (15 * 3600000))


structureTests : Test
structureTests =
    describe "the table"
        [ test "the records are column headings and the fields are row headings" <|
            \_ ->
                shown [] products
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "col") ] >> Query.count (Expect.equal 4)
                        , Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "row") ] >> Query.count (Expect.equal 5)
                        ]
        , test "a group of fields has a heading that spans the table" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "rowgroup") ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.first >> Query.has [ Selector.text "Pricing", Selector.attribute (Attr.colspan 4) ]
                        ]
        , test "the box that scrolls is a named region and a tab stop, and the name is said once" <|
            \_ ->
                shown [] products
                    |> Expect.all
                        [ Query.find [ byClass "klar-compare__scroll" ]
                            >> Query.has
                                [ Selector.attribute (Attr.attribute "role" "region")
                                , Selector.attribute (Attr.attribute "aria-label" "Compare products")
                                , Selector.attribute (Attr.tabindex 0)
                                ]
                        , Query.findAll [ Selector.attribute (Attr.attribute "aria-label" "Compare products") ] >> Query.count (Expect.equal 1)
                        ]
        , test "view takes the records as they are" <|
            \_ ->
                Compare.view []
                    { ariaLabel = "Compare products"
                    , ids = Ids.int
                    , id = .id
                    , header = \product -> Html.text product.name
                    , fields = fields
                    }
                    products
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "4 of 5 fields differ from the baseline" ]
                        , Query.hasNot [ byClass "klar-compare--refreshing" ]
                        ]
        , test "only the differences can be shown without a switch" <|
            \_ ->
                shown [ Compare.onlyDifferences True ] products
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "Warehouse" ]
                        , Query.hasNot [ Selector.tag "input" ]
                        ]
        , test "the skeleton is hidden from screen readers, which hear that it is loading" <|
            \_ ->
                compare [] Loading
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ Selector.tag "table" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                        , Query.find [ Selector.attribute (Attr.attribute "role" "status") ] >> Query.has [ Selector.text "Loading ..." ]
                        ]
        , test "the heading of a record is whatever the application gives" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "product-name" ]
                    |> Query.count (Expect.equal 3)
        , test "the values are shown as text or as the Html of the application" <|
            \_ ->
                shown [] products
                    |> Expect.all
                        [ Query.has [ Selector.text "W-100" ]
                        , Query.findAll [ byClass "price" ] >> Query.count (Expect.equal 3)
                        ]
        , test "the density is a class" <|
            \_ ->
                Expect.all
                    [ \_ -> shown [ Compare.density Compact ] products |> Query.has [ byClass "klar-compare--compact" ]
                    , \_ -> shown [ Compare.density Comfortable ] products |> Query.has [ byClass "klar-compare--comfortable" ]
                    , \_ -> shown [] products |> Query.has [ byClass "klar-compare--normal" ]
                    ]
                    ()
        , test "a maximum height is a style on the box that scrolls" <|
            \_ ->
                shown [ Compare.maxHeight 320 ] products
                    |> Query.find [ byClass "klar-compare__scroll" ]
                    |> Query.has [ Selector.attribute (Attr.attribute "style" "max-height:320px") ]
        , test "the headings of the fields come in the order they were given" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "row") ]
                    |> Query.first
                    |> Query.has [ Selector.text "SKU" ]
        ]


marksTests : Test
marksTests =
    describe "the differences"
        [ test "a cell that differs from the baseline has a sign and says so in text" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__cell--differs" ]
                    |> Query.each
                        (Expect.all
                            [ Query.has [ Selector.text "Differs from baseline" ]
                            , Query.has [ Selector.text "≠" ]
                            ]
                        )
        , test "a cell that is the same says so in text" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__cell--same" ]
                    |> Query.each (Query.has [ Selector.text "Same as baseline" ])
        , test "the sign is hidden from screen readers" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__sign" ]
                    |> Query.each (Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ])
        , test "the baseline column has no marks" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__cell--baseline" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 5)
                        , Query.each (Query.hasNot [ Selector.text "Differs from baseline" ])
                        ]
        , test "the count of cells of each kind" <|
            \_ ->
                -- 5 fields x 2 other records: SKU (2 differ), Warehouse (2 same), Price (1 same, 1 differs),
                -- Discount (1 differs, 1 same), Summary (1 differs, 1 same)
                shown [] products
                    |> Expect.all
                        [ Query.findAll [ byClass "klar-compare__cell--differs" ] >> Query.count (Expect.equal 5)
                        , Query.findAll [ byClass "klar-compare__cell--same" ] >> Query.count (Expect.equal 5)
                        ]
        , test "a row where every record is equal is marked as equal" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__row--equal" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "Warehouse" ]
                        ]
        , test "the toolbar says how many fields differ" <|
            \_ ->
                shown [] products
                    |> Query.has [ Selector.text "4 of 5 fields differ from the baseline" ]
        , test "the summary is said by the status region, the first child of the comparison" <|
            \_ ->
                shown [] products
                    |> Query.children []
                    |> Query.first
                    |> Query.has [ Selector.attribute (Attr.attribute "role" "status"), Selector.text "4 of 5 fields differ from the baseline" ]
        , test "the status element is drawn before the failure and carries the failure title after it" <|
            \_ ->
                let
                    live data =
                        compare [] data |> Query.fromHtml |> Query.children [] |> Query.first
                in
                Expect.all
                    [ \_ -> live Loading |> Query.has [ Selector.attribute (Attr.attribute "role" "status"), Selector.text "Loading ..." ]
                    , \_ -> live (Loaded products) |> Query.has [ Selector.attribute (Attr.attribute "role" "status") ]
                    , \_ -> live (Loaded []) |> Query.has [ Selector.attribute (Attr.attribute "role" "status") ]
                    , \_ -> live (Failed (Remote.problem Remote.server)) |> Query.has [ Selector.attribute (Attr.attribute "role" "status"), Selector.text (Remote.title Locale.en (Remote.problem Remote.server)) ]
                    ]
                    ()
        , test "two records with exactly the same texts are the same, and a trailing space is a difference" <|
            \_ ->
                shown [] [ widget, { gadget | sku = "W-100" }, { gizmo | sku = "W-100 " } ]
                    |> Query.findAll [ byClass "klar-compare__row", Selector.containing [ Selector.text "SKU" ] ]
                    |> Query.first
                    |> Expect.all
                        [ Query.has [ Selector.containing [ byClass "klar-compare__cell--same" ] ]
                        , Query.has [ Selector.containing [ byClass "klar-compare__cell--differs" ] ]
                        ]
        ]


baselineTests : Test
baselineTests =
    describe "the baseline"
        [ test "the first record is the baseline" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__head--baseline" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.first >> Query.has [ Selector.text "Widget", Selector.text "Baseline" ]
                        ]
        , test "another record can be the baseline" <|
            \_ ->
                shown [ Compare.baseline 3 ] products
                    |> Query.findAll [ byClass "klar-compare__head--baseline" ]
                    |> Query.first
                    |> Query.has [ Selector.text "Gizmo" ]
        , test "the cells are compared with the record that is the baseline" <|
            \_ ->
                -- the summary of the gizmo is the summary of the widget
                shown [ Compare.baseline 3 ] products
                    |> Query.findAll [ byClass "klar-compare__row", Selector.containing [ Selector.text "Summary" ] ]
                    |> Query.first
                    |> Query.findAll [ byClass "klar-compare__cell" ]
                    |> Query.index 0
                    |> Query.has [ byClass "klar-compare__cell--same" ]
        , test "a baseline that is not among the records is the first record" <|
            \_ ->
                shown [ Compare.baseline 99 ] products
                    |> Query.find [ byClass "klar-compare__head--baseline" ]
                    |> Query.has [ Selector.text "Widget" ]
        , test "the user can choose the baseline in the heading of a record" <|
            \_ ->
                shown [ Compare.onBaseline Chosen ] products
                    |> Query.findAll [ Selector.tag "button", Selector.containing [ Selector.text "Set as baseline" ] ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.index 1 >> Event.simulate Event.click >> Event.expect (Chosen 3)
                        ]
        , test "every button is named with the title of its record, so a screen reader tells them apart" <|
            \_ ->
                shown [ Compare.onBaseline Chosen, Compare.id "cmp" ] products
                    |> Expect.all
                        [ Query.find [ Selector.id "cmp-pick-2" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-labelledby" "cmp-pick-2 cmp-title-2") ]
                        , Query.find [ Selector.id "cmp-title-2" ] >> Query.has [ Selector.text "Gadget" ]
                        , Query.find [ Selector.id "cmp-pick-3" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-labelledby" "cmp-pick-3 cmp-title-3") ]
                        , Query.find [ Selector.id "cmp-title-3" ] >> Query.has [ Selector.text "Gizmo" ]
                        , Query.find [ Selector.id "cmp-pick-1" ] >> Query.has [ Selector.attribute (Attr.attribute "aria-labelledby" "cmp-pick-1 cmp-title-1"), Selector.text "Baseline" ]
                        ]
        , test "the baseline has the button in the same place, saying so, and it cannot be pressed" <|
            \_ ->
                shown [ Compare.onBaseline Chosen, Compare.baseline 2 ] products
                    |> Query.find [ byClass "klar-compare__head--baseline" ]
                    |> Query.find [ Selector.tag "button" ]
                    |> Expect.all
                        [ Query.has [ Selector.text "Baseline", Selector.attribute (Attr.attribute "aria-disabled" "true") ]
                        , Event.simulate Event.click >> Event.toResult >> Expect.err
                        ]
        , test "without the attribute the baseline is a tag and there are no buttons" <|
            \_ ->
                shown [] products
                    |> Expect.all
                        [ Query.hasNot [ Selector.tag "button" ]
                        , Query.has [ byClass "klar-compare__tag" ]
                        ]
        , test "a single record has nothing to choose" <|
            \_ -> shown [ Compare.onBaseline Chosen ] [ widget ] |> Query.hasNot [ Selector.tag "button" ]
        , test "a single record's title has no id, and no element has id=\"\"" <|
            \_ ->
                shown [ Compare.onBaseline Chosen, Compare.id "cmp" ] [ widget ]
                    |> Expect.all
                        [ Query.hasNot [ Selector.id "cmp-title-1" ]
                        , Query.findAll [ Selector.attribute (Attr.attribute "id" "") ] >> Query.count (Expect.equal 0)
                        ]
        , test "a single record is not called the baseline" <|
            \_ -> shown [] [ widget ] |> Query.hasNot [ byClass "klar-compare__head--baseline" ]
        ]


onlyDifferencesTests : Test
onlyDifferencesTests =
    describe "showing only the differences"
        [ test "without the attribute there is no switch" <|
            \_ -> shown [] products |> Query.hasNot [ Selector.tag "input" ]
        , test "the switch is shown and is on or off as the application says" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        shown [ Compare.onlyDifferences False, Compare.onOnlyDifferences OnlyDifferences ] products
                            |> Query.find [ Selector.tag "input" ]
                            |> Query.has [ Selector.attribute (Attr.attribute "role" "switch"), Selector.checked False ]
                    , \_ ->
                        shown [ Compare.onlyDifferences True, Compare.onOnlyDifferences OnlyDifferences ] products
                            |> Query.find [ Selector.tag "input" ]
                            |> Query.has [ Selector.checked True ]
                    ]
                    ()
        , test "the switch has its label" <|
            \_ ->
                shown [ Compare.onlyDifferences False, Compare.onOnlyDifferences OnlyDifferences ] products
                    |> Query.has [ Selector.text "Show only differences" ]
        , test "flipping the switch sends the new value" <|
            \_ ->
                shown [ Compare.onlyDifferences False, Compare.onOnlyDifferences OnlyDifferences ] products
                    |> Query.find [ Selector.tag "input" ]
                    |> Event.simulate (Event.check True)
                    |> Event.expect (OnlyDifferences True)
        , test "when it is off the rows that are equal are dimmed and still there" <|
            \_ ->
                shown [ Compare.onlyDifferences False, Compare.onOnlyDifferences OnlyDifferences ] products
                    |> Expect.all
                        [ Query.has [ Selector.text "Warehouse" ]
                        , Query.has [ byClass "klar-compare__row--equal" ]
                        ]
        , test "when it is on the rows that are equal are left out" <|
            \_ ->
                shown [ Compare.onlyDifferences True, Compare.onOnlyDifferences OnlyDifferences ] products
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "Warehouse" ]
                        , Query.has [ Selector.text "SKU" ]
                        , Query.hasNot [ byClass "klar-compare__row--equal" ]
                        ]
        , test "the counts follow the switch" <|
            \_ ->
                shown [ Compare.onlyDifferences True, Compare.onOnlyDifferences OnlyDifferences ] products
                    |> Query.has [ Selector.text "Showing 4 of 5 fields" ]
        , test "a heading with no row left is left out too" <|
            \_ ->
                -- all three have the same price: the heading "Pricing" has nothing under it
                -- once the discount is the same too
                shown [ Compare.onlyDifferences True, Compare.onOnlyDifferences OnlyDifferences ] [ widget, { widget | id = 2 }, { widget | id = 3 } ]
                    |> Expect.all
                        [ Query.hasNot [ Selector.text "Pricing" ]
                        , Query.has [ Selector.text "No differences" ]
                        ]
        , test "a heading with a row left stays" <|
            \_ ->
                shown [ Compare.onlyDifferences True, Compare.onOnlyDifferences OnlyDifferences ] products
                    |> Expect.all
                        [ Query.has [ Selector.text "Pricing" ]
                        , Query.has [ Selector.text "Description" ]
                        ]
        , test "with a single record the switch is dimmed and everything is shown" <|
            \_ ->
                shown [ Compare.onlyDifferences True, Compare.onOnlyDifferences OnlyDifferences ] [ widget ]
                    |> Expect.all
                        [ Query.find [ Selector.tag "input" ] >> Query.has [ Selector.disabled True ]
                        , Query.has [ Selector.text "Warehouse" ]
                        ]
        ]


missingTests : Test
missingTests =
    describe "values that are missing"
        [ test "a missing value is a dash with a hidden text" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__none-mark" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.each (Query.has [ Selector.attribute (Attr.attribute "aria-hidden" "true") ])
                        ]
        , test "the hidden text says that it was not provided" <|
            \_ -> shown [] products |> Query.has [ Selector.text "Not provided" ]
        , test "no value and no value are the same" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__row", Selector.containing [ Selector.text "Discount" ] ]
                    |> Query.first
                    |> Query.findAll [ byClass "klar-compare__cell" ]
                    |> Expect.all
                        [ Query.index 0 >> Query.has [ byClass "klar-compare__cell--baseline" ]
                        , Query.index 1 >> Query.has [ byClass "klar-compare__cell--differs" ]
                        , Query.index 2 >> Query.has [ byClass "klar-compare__cell--same" ]
                        ]
        , test "a blank text is no value" <|
            \_ ->
                shown [] [ { widget | sku = "  " }, { gadget | sku = "" } ]
                    |> Query.findAll [ byClass "klar-compare__row", Selector.containing [ Selector.text "SKU" ] ]
                    |> Query.first
                    |> Query.has [ Selector.containing [ byClass "klar-compare__cell--same" ] ]
        , test "the html of a field is not drawn for a missing value" <|
            \_ ->
                shown [] [ widget, { gadget | price = 0 } ]
                    |> Query.findAll [ byClass "price" ]
                    |> Query.count (Expect.equal 2)
        ]


edgeTests : Test
edgeTests =
    describe "few and many records"
        [ test "a single record has nothing to compare and says so" <|
            \_ ->
                shown [] [ widget ]
                    |> Expect.all
                        [ Query.has [ Selector.text "Only one record" ]
                        , Query.hasNot [ byClass "klar-compare__cell--differs" ]
                        , Query.hasNot [ byClass "klar-compare__cell--same" ]
                        , Query.findAll [ byClass "klar-compare__cell--alone" ] >> Query.count (Expect.equal 5)
                        ]
        , test "two records with the same id are both drawn" <|
            \_ ->
                shown [] [ widget, { gadget | id = 1 } ]
                    |> Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "col") ]
                    |> Query.count (Expect.equal 3)
        , test "a hundred records" <|
            \_ ->
                let
                    many =
                        List.range 1 100 |> List.map (\i -> { widget | id = i, name = "Item " ++ String.fromInt i, sku = "S-" ++ String.fromInt (modBy 7 i) })
                in
                shown [] many
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "th", Selector.attribute (Attr.scope "col") ] >> Query.count (Expect.equal 101)
                        , Query.findAll [ byClass "klar-compare__head--baseline" ] >> Query.count (Expect.equal 1)
                        ]
        , test "a hundred equal records have no differing cell" <|
            \_ ->
                shown [] (List.range 1 100 |> List.map (\i -> { widget | id = i }))
                    |> Expect.all
                        [ Query.hasNot [ byClass "klar-compare__cell--differs" ]
                        , Query.has [ Selector.text "0 of 5 fields differ from the baseline" ]
                        ]
        ]


wordDiffTests : Test
wordDiffTests =
    describe "long text"
        [ test "the cell that differs marks the words that differ from the baseline" <|
            \_ ->
                shown [] [ widget, gadget ]
                    |> Query.findAll [ byClass "klar-compare__cell--long", byClass "klar-compare__cell--differs" ]
                    |> Query.first
                    |> Expect.all
                        [ Query.findAll [ Selector.tag "del" ] >> Query.first >> Query.has [ Selector.text "widget" ]
                        , Query.findAll [ Selector.tag "ins" ] >> Query.first >> Query.has [ Selector.text "gadget" ]
                        , Query.findAll [ Selector.tag "del" ] >> Query.count (Expect.equal 2)
                        , Query.has [ Selector.text "heavy" ]
                        ]
        , test "the baseline is shown as it is" <|
            \_ ->
                shown [] [ widget, gadget ]
                    |> Query.findAll [ byClass "klar-compare__cell--long", byClass "klar-compare__cell--baseline" ]
                    |> Query.first
                    |> Expect.all
                        [ Query.hasNot [ Selector.tag "ins" ]
                        , Query.has [ Selector.text "A sturdy steel widget for light duty." ]
                        ]
        , test "a cell that is the same is shown as it is" <|
            \_ ->
                shown [] products
                    |> Query.findAll [ byClass "klar-compare__cell--long", byClass "klar-compare__cell--same" ]
                    |> Query.first
                    |> Query.hasNot [ Selector.tag "ins" ]
        , test "a text with nothing in common is shown as it is" <|
            \_ ->
                shown [] [ widget, { gadget | summary = "Completely unrelated" } ]
                    |> Query.findAll [ byClass "klar-compare__cell--long", byClass "klar-compare__cell--differs" ]
                    |> Query.first
                    |> Expect.all
                        [ Query.hasNot [ Selector.tag "ins" ]
                        , Query.has [ Selector.text "Completely unrelated" ]
                        ]
        ]


localeTests : Test
localeTests =
    describe "the language"
        [ test "Norwegian" <|
            \_ ->
                shown [ Compare.settings (Settings.withLocale Locale.nb Settings.default), Compare.onlyDifferences False, Compare.onOnlyDifferences OnlyDifferences ] products
                    |> Expect.all
                        [ Query.has [ Selector.text "Felt" ]
                        , Query.has [ Selector.text "Referanse" ]
                        , Query.has [ Selector.text "Avviker fra referansen" ]
                        , Query.has [ Selector.text "Lik referansen" ]
                        , Query.has [ Selector.text "Vis bare forskjeller" ]
                        , Query.has [ Selector.text "4 av 5 felt avviker fra referansen" ]
                        ]
        , test "Norwegian states" <|
            \_ ->
                compare [ Compare.settings (Settings.withLocale Locale.nb Settings.default) ] (Loaded [])
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Ingenting å sammenligne" ]
        ]
