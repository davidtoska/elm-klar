module OrgTest exposing (suite)

import Api.Org as Org
import Expect
import Json.Decode as D
import Route exposing (Route(..))
import Test exposing (Test, describe, test)
import Url


labels : { title : String, department : String, manager : String }
labels =
    { title = "Title", department = "Department", manager = "Manager" }


planned : Org.Planned
planned =
    { employeeId = 10
    , number = "10010"
    , name = "Ingrid Nygaard"
    , effectiveFrom = "2027-01-01"
    , oldTitle = "Engineer"
    , newTitle = "Senior Engineer"
    , oldDepartment = "Platform"
    , newDepartment = "Platform"
    , oldManager = "Kari Hansen"
    , newManager = ""
    }


parse : String -> Route
parse path =
    Url.fromString ("http://localhost:8804" ++ path) |> Maybe.map Route.parse |> Maybe.withDefault NotFound


suite : Test
suite =
    describe "Org"
        [ test "a planned move becomes one Diff row for each of title, department and manager" <|
            \_ ->
                Org.plannedRows labels planned
                    |> List.map (\r -> ( r.label, r.before, r.after ))
                    |> Expect.equal
                        [ ( "Title", Just "Engineer", Just "Senior Engineer" )
                        , ( "Department", Just "Platform", Just "Platform" )
                        , ( "Manager", Just "Kari Hansen", Nothing )
                        ]
        , test "the planned moves decode from the server's answer" <|
            \_ ->
                D.decodeString Org.plannedDecoder
                    """{"items":[{"employeeId":10,"number":"10010","name":"Ingrid Nygaard","effectiveFrom":"2027-01-01","reason":"promotion","oldTitle":"Engineer","newTitle":"Senior Engineer","oldDepartment":"Platform","newDepartment":"Platform","oldManager":"","newManager":"","oldDepartmentId":2,"newDepartmentId":2}],"total":1,"asOf":"2027-01-02"}"""
                    |> Result.map (List.map .number)
                    |> Expect.equal (Ok [ "10010" ])
        , test "the tree decodes with its counts and the top of the reporting line" <|
            \_ ->
                D.decodeString Org.treeDecoder
                    """{"items":[{"id":1,"name":"Company","parentId":0,"headId":3,"headName":"A B","costCenter":"C1","hrPartnerId":23,"hrPartnerName":"H P","minCoveragePercent":50,"version":1,"employeeCount":2,"depth":0,"people":9,"direct":2}],"total":1,"asOf":"","rootId":3,"rootName":"A B","rootTitle":"CEO"}"""
                    |> Result.map (\t -> ( t.rootId, List.map .people t.items ))
                    |> Expect.equal (Ok ( 3, [ 9 ] ))
        , test "/org/:id and the old /departments/:id both open a department" <|
            \_ ->
                Expect.equal ( Department 4, Department 4, Org ) ( parse "/org/4", parse "/departments/4", parse "/org" )
        , test "a department's address is under /org" <|
            \_ -> Expect.equal "/org/4" (Route.href (Department 4))
        ]
