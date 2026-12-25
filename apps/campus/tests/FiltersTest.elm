module FiltersTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Klar.SavedViews as SavedViews
import Page.StudentFilters as Filters exposing (noFilters)
import Test exposing (Test, describe, test)


groups : List { id : Int, name : String, yearLevel : Int }
groups =
    [ { id = 3, name = "10B", yearLevel = 10 } ]


suite : Test
suite =
    describe "StudentFilters"
        [ test "the address round trips through the filters" <|
            \_ ->
                Expect.equal { year = "10", group = "3", status = "leave", chronic = "" }
                    (Filters.fromQuery "yearLevel=10&group=3&status=leave&page=2")
        , test "a value the server would refuse is dropped" <|
            \_ ->
                Expect.equal noFilters (Filters.fromQuery "yearLevel=99&status=gone&group=x")
        , test "a saved view's rule gives the same filters back" <|
            \_ ->
                let
                    f =
                        { year = "10", group = "3", status = "active", chronic = "true" }
                in
                Expect.equal f (Filters.fromRule Locale.en groups (Filters.ruleOf f))
        , test "the empty filters make an empty rule and come back empty" <|
            \_ -> Expect.equal noFilters (Filters.fromRule Locale.en groups (Filters.ruleOf noFilters))
        , test "the seeded views are Year 10, On leave, Admitted for 2027/28 and Chronic absence" <|
            \_ ->
                Expect.equal [ "Year 10", "On leave", "Admitted for 2027/28", "Chronic absence" ]
                    (Filters.seededViews Locale.en |> List.map .name)
        , test "a seeded view applies as its filter" <|
            \_ ->
                Filters.seededViews Locale.en
                    |> List.map (\v -> Filters.fromRule Locale.en groups v.rule)
                    |> Expect.equal [ { noFilters | year = "10" }, { noFilters | status = "leave" }, { noFilters | status = "admitted" }, { noFilters | chronic = "true" } ]
        , test "everything that is set is in the address" <|
            \_ -> Expect.equal [ ( "yearLevel", "10" ), ( "status", "leave" ) ] (Filters.params { noFilters | year = "10", status = "leave" })
        , test "chronic absence is dropped for a role without the right to read absence" <|
            \_ ->
                Expect.equal ( "", "true", "10" )
                    ( (Filters.allowed { attendance = False } { noFilters | chronic = "true" }).chronic
                    , (Filters.allowed { attendance = True } { noFilters | chronic = "true" }).chronic
                    , (Filters.allowed { attendance = False } { noFilters | year = "10" }).year
                    )
        , test "chronic absence is in the address only when it is on, and only as true" <|
            \_ ->
                Expect.equal ( [ ( "chronic", "true" ) ], "true", "" )
                    ( Filters.params (Filters.setChronic True noFilters)
                    , (Filters.fromQuery "chronic=true").chronic
                    , (Filters.fromQuery "chronic=maybe").chronic
                    )
        ]
