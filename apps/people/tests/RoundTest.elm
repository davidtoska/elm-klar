module RoundTest exposing (suite)

import Api.Inbox as Inbox
import Api.Round as Round
import Expect
import Json.Decode as D
import Json.Encode as E
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Money as Money
import Klar.Remote as Remote
import Page.PayRounds as PayRounds
import Pages.Rules as Rules
import Refused
import Route
import Test exposing (Test, describe, test)
import Url


suite : Test
suite =
    describe "pay round"
        [ test "a sheet decodes as money in the currency of each line" <|
            \_ ->
                D.decodeString Round.sheetsDecoder sheets
                    |> Result.map (\s -> List.map (\l -> ( Money.toDecimalString l.current, l.proposed |> Maybe.map (\m -> Money.toDecimalString m ++ " " ++ Money.currencyCode (Money.currencyOf m)), l.suggestedBp )) s.lines)
                    |> Expect.equal (Ok [ ( "600000.00", Just "600000.50 NOK", Just 350 ) ])
        , test "a save sends minor units and the version asked for" <|
            \_ ->
                D.decodeString Round.sheetsDecoder sheets
                    |> Result.map (\s -> E.encode 0 (Round.linesBody (\_ -> 7) s.lines))
                    |> Expect.equal (Ok """{"rows":[{"employeeId":8,"proposedMinor":60000050,"note":"","version":7}]}""")
        , test "a conflict names the cell and carries the newer line" <|
            \_ ->
                let
                    failure =
                        Refused.problem { status = 409, code = "conflict", fields = [ ( "rows.2.proposedMinor", "Changed" ), ( "rows.2.version", "5" ) ], current = """{"rows":[""" ++ line ++ "]}" }
                in
                ( Round.problems failure, Remote.extension "current" Round.currentDecoder failure |> Maybe.map (List.map (\l -> ( l.id, l.version ))) )
                    |> Expect.equal ( [ ( 2, "proposedMinor", "Changed" ) ], Just [ ( 8, 1 ) ] )
        , test "a round in the Inbox is decided at the round" <|
            \_ ->
                D.decodeString Inbox.decoder ("""{"kind":"merit","id":1,"event":9,"merit":""" ++ round ++ "}")
                    |> Result.map (\i -> ( i.key, Inbox.decisionPath i ))
                    |> Expect.equal (Ok ( "merit-1", "/api/pay/rounds/1/decision" ))
        , test "the new round's form returns what was put in" <|
            \_ ->
                case Date.fromIso "2027-09-01" of
                    Just day ->
                        let
                            f =
                                Form.fields PayRounds.form

                            v =
                                { name = "Review", day = day, budget = 3.5 }
                        in
                        Check.roundTrip PayRounds.form (\x -> Form.set f.name x.name >> Form.set f.day (Just x.day) >> Form.set f.budget (Just x.budget)) v
                            |> Expect.equal (Ok v)

                    Nothing ->
                        Expect.fail "a date"
        , test "managers and those who see all pay reach the rounds" <|
            \_ ->
                [ "employment.propose", "reports.compensation", "directory.view" ]
                    |> List.map (\held -> Rules.requires ((==) held) (Route.PayRound Nothing) |> Maybe.map ((==) held) |> Maybe.withDefault True)
                    |> Expect.equal [ True, True, False ]
        , test "the addresses parse and print back" <|
            \_ ->
                [ "/pay/rounds", "/pay/rounds/3" ]
                    |> List.map (\path -> Url.fromString ("http://x" ++ path) |> Maybe.map (Route.parse >> Route.href) |> Maybe.withDefault "")
                    |> Expect.equal [ "/pay/rounds", "/pay/rounds/3" ]
        ]


round : String
round =
    """{"id":1,"name":"Pay review","effectiveDate":"2026-09-01","budgetBp":350,"status":"draft","version":1,"createdByName":"E","people":1,"changed":0,"totals":[{"currency":"NOK","current":60000000,"used":0,"budget":2100000,"left":2100000}],"steps":[],"flow":"approved","canEdit":true,"canSubmit":true,"canDecide":false,"canApply":false}"""


sheets : String
sheets =
    """{"round":""" ++ round ++ ""","sheets":[{"id":3,"name":"D","people":1,"changed":0}],"department":3,"lines":[""" ++ line ++ "]}"


line : String
line =
    """{"employeeId":8,"name":"A","title":"T","currency":"NOK","currentMinor":60000000,"proposedMinor":60000050,"rating":3,"suggestedBp":350,"midMinor":60000000,"note":"","version":1,"canEdit":true}"""
