module ListUrlTest exposing (suite)

import Api
import Expect
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Test exposing (Test, describe, test)


{-| The request the list would send for an address: the first one of the step.
-}
requestFor : String -> List ( String, String ) -> Maybe ServerList.Request
requestFor query params =
    let
        start =
            (ServerList.init "directory" []).state |> ServerList.setParamNames [ "managerId" ]

        withParams =
            (ServerList.setParams params start).state
    in
    ServerList.fromQueryString query withParams |> .requests |> List.head


withRule : Rule.Rule -> Maybe ServerList.Request
withRule rule =
    ServerList.setRule rule (ServerList.init "directory" []).state |> .requests |> List.head


fields : List (Rule.Field ())
fields =
    [ Rule.bareField "location" "Location" (Rule.choiceKind [ { value = "Oslo", label = "Oslo" }, { value = "Bergen", label = "Bergen" } ])
        |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    , Rule.bareField "hireDate" "Hired" Rule.dateKind |> Rule.withOperators [ Rule.Between ]
    ]


urlOf : Maybe ServerList.Request -> String
urlOf =
    Maybe.map (Api.listUrl "employees" []) >> Maybe.withDefault "no request"


suite : Test
suite =
    describe "listUrl"
        [ test "the first page is page 1 at the list's page size" <|
            \_ ->
                Expect.equal "/api/employees?page=1&pageSize=25" (urlOf (requestFor "" []))
        , test "page 3 of 25 is offset 50" <|
            \_ ->
                Expect.equal "/api/employees?page=3&pageSize=25" (urlOf (requestFor "page=3&size=25" []))
        , test "a descending sort is sort and dir" <|
            \_ ->
                Expect.equal "/api/employees?page=1&pageSize=25&sort=hireDate&dir=desc" (urlOf (requestFor "sort=-hireDate" []))
        , test "an ascending sort says asc" <|
            \_ ->
                Expect.equal "/api/employees?page=1&pageSize=25&sort=name&dir=asc" (urlOf (requestFor "sort=name" []))
        , test "the search is q, trimmed and encoded" <|
            \_ ->
                Expect.equal "/api/employees?page=1&pageSize=25&q=ann%20b" (urlOf (requestFor "search=%20ann%20b%20" []))
        , test "the page's own parameter rides along" <|
            \_ ->
                Expect.equal "/api/employees?page=1&pageSize=25&managerId=me" (urlOf (requestFor "managerId=me" []))
        , test "a column id is the server's sort key" <|
            \_ ->
                Expect.equal "number" (Table.columnName (Table.columnId "number"))
        , describe "filter bar"
            [ test "a choice condition is one comma-separated parameter" <|
                \_ ->
                    withRule (Rule.isAnyOf "location" [ "Oslo", "Bergen" ])
                        |> Maybe.map (Api.choiceParams fields [ "location" ])
                        |> Expect.equal (Just [ ( "location", "Oslo,Bergen" ) ])
            , test "no condition on the field sends nothing for it" <|
                \_ ->
                    withRule (Rule.is "location" "Oslo")
                        |> Maybe.map (Api.choiceParams fields [ "location", "level" ])
                        |> Expect.equal (Just [ ( "location", "Oslo" ) ])
            , test "between on the hire date is from and to" <|
                \_ ->
                    withRule (Rule.allOf [ Rule.when "hireDate" Rule.Between [ "2020-01-01", "2020-12-31" ] ])
                        |> Maybe.map (Api.rangeParams "hireDate")
                        |> Expect.equal (Just [ ( "from", "2020-01-01" ), ( "to", "2020-12-31" ) ])
            , test "a half-typed range asks for nothing" <|
                \_ ->
                    withRule (Rule.allOf [ Rule.when "hireDate" Rule.Between [ "2020-01-01", "" ] ])
                        |> Maybe.map (Api.rangeParams "hireDate")
                        |> Expect.equal (Just [])
            ]
        ]
