module SickTest exposing (suite)

import Api.Inbox as Inbox
import Copy.Leave as C
import Expect
import Json.Decode as D
import Klar.Date as Date
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Page.Absence as Absence
import Route
import Test exposing (Test, describe, test)
import Url


fill : Absence.Values -> Form.State () -> Form.State ()
fill v state =
    let
        f =
            Form.fields Absence.form
    in
    state
        |> Form.set f.kind (Just v.kind)
        |> Form.set f.from (Just v.from)
        |> Form.set f.unknownEnd v.unknownEnd
        |> Form.set f.to v.to
        |> Form.set f.grade v.grade
        |> Form.set f.reason (Maybe.withDefault "" v.reason)


returns : Absence.Values -> Expect.Expectation
returns v =
    Check.roundTrip Absence.form fill v |> Expect.equal (Ok v)


suite : Test
suite =
    describe "sick leave"
        [ test "an open sick leave has no last day in the form's values" <|
            \_ ->
                case Date.fromIso "2026-06-08" of
                    Just from ->
                        returns { kind = "sick", from = from, unknownEnd = True, to = Nothing, grade = Just 50, reason = Nothing }

                    Nothing ->
                        Expect.fail "a date"
        , test "care needs a last day and has no grade" <|
            \_ ->
                case Date.fromIso "2026-06-08" of
                    Just from ->
                        returns { kind = "care", from = from, unknownEnd = False, to = Just from, grade = Nothing, reason = Just "School" }

                    Nothing ->
                        Expect.fail "a date"
        , test "the period of an open absence names no last day" <|
            \_ ->
                Expect.equal [ "From 2026-06-08, no last day yet", "2026-06-08 to 2026-06-09" ]
                    (List.map (\open -> C.period Locale.en { startDate = "2026-06-08", endDate = "2026-06-09", open = open }) [ True, False ])
        , test "an Inbox line knows its kind, its key and where a write goes" <|
            \_ ->
                D.decodeString Inbox.decoder """{"kind":"followup","id":4,"event":9,"followUp":{"id":4,"requestId":9,"employeeId":8,"employeeName":"A","kind":"plan","dueDay":"2026-06-09","status":"open","note":"","doneByName":"","startDate":"2026-05-13","day":29,"canDo":true}}"""
                    |> Result.map (\i -> ( i.key, Inbox.decisionPath i, Inbox.revokePath i ))
                    |> Expect.equal (Ok ( "followup-4", "/api/leave/follow-ups/4/done", Just "/api/leave/follow-ups/4/reopen" ))
        , test "the absence addresses parse and print back" <|
            \_ ->
                [ "/leave/absence", "/people/20/absence" ]
                    |> List.map (\path -> Url.fromString ("http://x" ++ path) |> Maybe.map (Route.parse >> Route.href) |> Maybe.withDefault "")
                    |> Expect.equal [ "/leave/absence", "/people/20/absence" ]
        ]
