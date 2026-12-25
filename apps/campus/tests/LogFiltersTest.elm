module LogFiltersTest exposing (suite)

import Expect
import Klar.Locale as Locale
import Klar.ServerList as ServerList
import Page.ListKit as ListKit
import Page.LogFilters as Filters
import Test exposing (Test, describe, test)


fallback : Filters.Filters
fallback =
    Filters.defaults "2026-12-01" "2026-12-14"


suite : Test
suite =
    describe "LogFilters"
        [ test "the list asks with the default range and the known filters, once, and not again for the address it wrote" <|
            \_ ->
                let
                    open query =
                        ListKit.enter Filters.names (Filters.params (Filters.fromQuery fallback query)) query

                    first =
                        open "yearLevel=99&status=late&page=2" ((ServerList.init "log" []).state |> ServerList.setParamNames Filters.names)

                    written =
                        ServerList.toQueryString first.state
                in
                Expect.equal
                    ( [ ( 2, [ ( "from", "2026-12-01" ), ( "status", "late" ), ( "to", "2026-12-14" ) ] ) ]
                    , []
                    , [ [ ( "from", "2026-12-01" ), ( "to", "2026-12-14" ) ] ]
                    )
                    ( List.map (\r -> ( r.query.page, r.params )) first.requests
                    , List.map .params (open written first.state).requests
                    , List.map .params (open "" first.state).requests
                    )
        , test "an address without a range gets the default range" <|
            \_ -> Expect.equal fallback (Filters.fromQuery fallback "")
        , test "the range, the status and the group come from the address; a value the server would refuse is dropped" <|
            \_ ->
                Expect.equal { from = "2026-11-02", to = "2026-11-30", status = "absent", year = "", group = "3", section = "7", noNotice = "true" }
                    (Filters.fromQuery fallback "from=2026-11-02&to=2026-11-30&status=absent&yearLevel=99&group=3&section=7&noNotice=true&page=2")
        , test "the range is always in the address, so a link keeps it" <|
            \_ -> Expect.equal [ ( "from", "2026-12-01" ), ( "to", "2026-12-14" ), ( "status", "late" ) ] (Filters.params { fallback | status = "late" })
        , test "a section is in the address and in the request, but a saved view does not keep it" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal [ ( "from", "2026-12-01" ), ( "to", "2026-12-14" ), ( "section", "7" ) ] (Filters.params { fallback | section = "7" })
                    , \_ -> Expect.equal (Filters.ruleOf fallback) (Filters.ruleOf { fallback | section = "7" })
                    ]
                    ()
        , test "a saved view holds the filters but not the range" <|
            \_ ->
                let
                    f =
                        { fallback | status = "absent", year = "10", group = "3", noNotice = "true" }

                    other =
                        Filters.defaults "2026-09-01" "2026-09-30"
                in
                Expect.equal { f | from = "2026-09-01", to = "2026-09-30" }
                    (Filters.fromRule Locale.en [ { id = 3, name = "10B", yearLevel = 10 } ] (Filters.ruleOf f) other)
        , test "the two seeded views are absence without notice and late arrivals" <|
            \_ -> Expect.equal [ "Absence without notice", "Late arrivals" ] (Filters.seededViews Locale.en |> List.map .name)
        ]
