module SprintSuggestionTest exposing (suite)

import Expect
import Klar.Date as Date
import Klar.Form as Form
import Page.Sprints.Form exposing (fields, form)
import Page.Sprints.Suggestion as Suggestion exposing (Suggestion)
import Test exposing (Test, describe, test)


web : Suggestion
web =
    { projectId = 1, name = "WEB Sprint 9", startDate = Date.fromIso "2026-12-21", endDate = Date.fromIso "2027-01-01", capacity = 40 }


api : Suggestion
api =
    { web | projectId = 2, name = "API Sprint 4" }


opened : Form.State ()
opened =
    Form.init form |> Form.set fields.project (Just 1) |> Form.markClean


suite : Test
suite =
    describe "The suggestion of a new sprint"
        [ test "fills an untouched form and leaves it clean" <|
            \_ ->
                let
                    filled =
                        Suggestion.apply Nothing web opened
                in
                Expect.equal ( "WEB Sprint 9", Date.fromIso "2027-01-01", False )
                    ( Form.get fields.name filled, Form.get fields.endDate filled, Form.isDirty filled )
        , test "a typed name stays, the empty dates are filled" <|
            \_ ->
                let
                    filled =
                        opened |> Form.set fields.name "Winter" |> Suggestion.apply Nothing web
                in
                Expect.equal ( "Winter", Date.fromIso "2026-12-21" ) ( Form.get fields.name filled, Form.get fields.startDate filled )
        , test "another project replaces the first suggestion, not what was typed" <|
            \_ ->
                opened
                    |> Suggestion.apply Nothing web
                    |> Form.set fields.capacity (Just 12)
                    |> Form.set fields.project (Just 2)
                    |> Suggestion.apply (Just web) api
                    |> (\state -> Expect.equal ( "API Sprint 4", Just 12 ) ( Form.get fields.name state, Form.get fields.capacity state ))
        , test "a late answer about another project changes nothing" <|
            \_ ->
                Expect.equal "" (Form.get fields.name (Suggestion.apply Nothing api opened))
        ]
