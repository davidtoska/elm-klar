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
                Expect.equal { year = "10", group = "3", status = "leave" }
                    (Filters.fromQuery "yearLevel=10&group=3&status=leave&page=2")
        , test "a value the server would refuse is dropped" <|
            \_ ->
                Expect.equal noFilters (Filters.fromQuery "yearLevel=99&status=gone&group=x")
        , test "a saved view's rule gives the same filters back" <|
            \_ ->
                let
                    f =
                        { year = "10", group = "3", status = "active" }
                in
                Expect.equal f (Filters.fromRule Locale.en groups (Filters.ruleOf f))
        , test "the empty filters make an empty rule and come back empty" <|
            \_ -> Expect.equal noFilters (Filters.fromRule Locale.en groups (Filters.ruleOf noFilters))
        , test "the two seeded views are Year 10 and On leave" <|
            \_ ->
                Expect.equal [ "Year 10", "On leave" ]
                    (Filters.seededViews Locale.en |> List.map .name)
        , test "a seeded view applies as its filter" <|
            \_ ->
                Filters.seededViews Locale.en
                    |> List.map (\v -> Filters.fromRule Locale.en groups v.rule)
                    |> Expect.equal [ { noFilters | year = "10" }, { noFilters | status = "leave" } ]
        , test "everything that is set is in the address" <|
            \_ -> Expect.equal [ ( "yearLevel", "10" ), ( "status", "leave" ) ] (Filters.params { year = "10", group = "", status = "leave" })
        ]
