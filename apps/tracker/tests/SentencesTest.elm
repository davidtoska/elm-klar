module SentencesTest exposing (suite)

{-| The sentences of the feeds and the counts, in both languages: the names a person knows, never a
key, and a singular for one.
-}

import Copy.Activity as Activity
import Copy.Count as Count
import Copy.Live as Live
import Expect
import Klar.Locale as Locale exposing (Locale)
import Klar.Rule as Rule
import Page.IssueFields as IssueFields
import Test exposing (Test, describe, test)


row : { actorName : String, kind : String, field : String, oldValue : String, newValue : String, oldName : String, newName : String }
row =
    { actorName = "Mia Dahl", kind = "changed", field = "status", oldValue = "todo", newValue = "in_progress", oldName = "To do", newName = "In progress" }


both : (Locale -> a) -> List a
both text =
    [ text Locale.en, text Locale.nb ]


suite : Test
suite =
    describe "Sentences"
        [ test "a move in the activity feed has the names of the statuses" <|
            \_ ->
                both (\l -> Activity.feedLine l row)
                    |> Expect.equal [ "Mia Dahl changed status from To do to In progress", "Mia Dahl endret status fra To do til In progress" ]
        , test "an accepted issue says so" <|
            \_ ->
                both (\l -> Activity.feedLine l { row | kind = "triaged", field = "", oldValue = "", newValue = "accept", oldName = "", newName = "" })
                    |> Expect.equal [ "Mia Dahl accepted the issue", "Mia Dahl godtok saken" ]
        , test "a notification of a move has the name of the status" <|
            \_ ->
                both (\l -> Live.itemTitle l { kind = "change", key = "WEB-1", actors = [], title = "WEB-1 moved to in_progress", to = "In progress" })
                    |> Expect.equal [ "WEB-1 moved to In progress", "WEB-1 ble flyttet til In progress" ]
        , test "one issue and one point are singular" <|
            \_ ->
                both (\l -> [ Count.issues l 1, Count.issues l 2, Count.points l 1, Count.points l 0 ])
                    |> Expect.equal [ [ "1 issue", "2 issues", "1 point", "0 points" ], [ "1 sak", "2 saker", "1 poeng", "0 poeng" ] ]
        , test "'in no sprint' stays when the list leaves its project, a sprint does not" <|
            \_ ->
                [ Rule.when "sprint" Rule.IsEmpty [], Rule.isAnyOf "sprint" [ "3" ] ]
                    |> List.map (\condition -> IssueFields.hasScoped (Rule.allOf [ condition ]))
                    |> Expect.equal [ False, True ]
        ]
