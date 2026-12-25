module AccessTest exposing (suite)

import Api.Employee
import Expect
import Json.Decode as D
import Test exposing (Test, describe, test)


base : String
base =
    """"id":20,"number":"10020","firstName":"Ada","lastName":"Lund","email":"a@people.example","phone":"","title":"Engineer","departmentId":3,"departmentName":"Platform","managerId":21,"managerName":"Mia Berg","status":"active","location":"Oslo","employmentType":"permanent","hireDate":"2020-01-01","state":"active","level":3,"country":"NO","version":4,"updatedAt":1780000000000,"chain":[{"id":21,"name":"Mia Berg"},{"id":2,"name":"Ola Dahl"}]"""


asManager : String
asManager =
    "{" ++ base ++ ""","can":{"leave":false,"reviews":false,"activity":false,"reportAbsence":false,"proposeChange":false,"confirmPrinted":false},"access":{"public":"view","personal":"limited","employment":"view","compensation":"none","documents":"none"},"privatePhone":"+47 900","contacts":[{"position":1,"name":"Per","relation":"Brother","phone":"+47 911"}],"ftePercent":100}"""


asStranger : String
asStranger =
    "{" ++ base ++ ""","can":{"leave":false,"reviews":false,"activity":false,"reportAbsence":false,"proposeChange":false,"confirmPrinted":false},"access":{"public":"view","personal":"none","employment":"none","compensation":"none","documents":"none"}}"""


suite : Test
suite =
    describe "what the record shows by access"
        [ test "a manager sees contacts, not pay or the birth date" <|
            \_ ->
                D.decodeString Api.Employee.detailDecoder asManager
                    |> Result.map (\d -> ( Maybe.map List.length d.contacts, d.salaryMinor, d.birthDate ))
                    |> Expect.equal (Ok ( Just 1, Nothing, Nothing ))
        , test "a stranger sees no private group and cannot edit" <|
            \_ ->
                D.decodeString Api.Employee.detailDecoder asStranger
                    |> Result.map (\d -> ( d.contacts, Api.Employee.seesPersonal d, Api.Employee.canEdit d ))
                    |> Expect.equal (Ok ( Nothing, False, False ))
        , test "the manager chain is read nearest first" <|
            \_ ->
                D.decodeString Api.Employee.detailDecoder asStranger
                    |> Result.map (.chain >> List.map .id)
                    |> Expect.equal (Ok [ 21, 2 ])
        ]
