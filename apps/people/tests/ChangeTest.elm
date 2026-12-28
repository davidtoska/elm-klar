module ChangeTest exposing (suite)

import Api.Change as Change
import Api.Inbox as Inbox
import Expect
import Json.Decode as D
import Pages.Rules as Rules
import Route
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "proposals"
        [ test "a pay in force that is hidden arrives empty" <|
            \_ ->
                D.decodeString Change.decoder request
                    |> Result.map (\r -> ( r.band, List.map .old r.diff ))
                    |> Expect.equal (Ok ( "inside", [ "" ] ))
        , test "an Inbox line of a proposal is decided at the proposal" <|
            \_ ->
                D.decodeString Inbox.decoder ("""{"kind":"change","id":3,"event":9,"change":""" ++ request ++ "}")
                    |> Result.map (\i -> ( i.key, Inbox.decisionPath i, Inbox.revokePath i ))
                    |> Expect.equal (Ok ( "change-3", "/api/change-requests/3/decision", Nothing ))
        , test "the change form opens for whoever may change or propose" <|
            \_ ->
                [ [ "employment.change" ], [ "employment.propose" ], [] ]
                    |> List.map (\held -> Rules.requires (\p -> List.member p held) (Route.EmployeeChange 4) |> Maybe.map (\p -> List.member p held) |> Maybe.withDefault True)
                    |> Expect.equal [ True, True, False ]
        ]


request : String
request =
    """{"id":3,"kind":"change","employeeId":8,"employeeName":"A","status":"pending","requestedBy":21,"requestedByName":"B","createdAt":1780000000000,"version":1,"effectiveFrom":"2026-08-01","reason":"promotion","note":"","diff":[{"kind":"pay","field":"salaryMinor","old":"","new":"70000000"}],"currency":"NOK","band":"inside","steps":[],"flow":"pending","canDecide":false,"canCancel":true,"problem":""}"""
