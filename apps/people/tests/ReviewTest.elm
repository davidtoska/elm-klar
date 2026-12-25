module ReviewTest exposing (suite)

import Api.Review as Review
import Expect
import Klar.Locale as Locale
import Klar.Rule as Rule
import Test exposing (Test, describe, test)


fields : List (Rule.Field ())
fields =
    Review.audienceFields Locale.en [ ( "3", "Platform" ), ( "4", "Sales" ) ]


query : Rule.Rule -> String
query =
    Review.audienceQuery fields


refused : Rule.Rule -> Bool
refused rule =
    Review.audienceProblem Locale.en fields rule /= Nothing


suite : Test
suite =
    describe "The audience of a review cycle"
        [ test "all of several conditions is the query of the employee list" <|
            \_ ->
                let
                    rule =
                        Rule.allOf [ Rule.is "department" "3", Rule.isAnyOf "location" [ "Oslo", "Bergen" ], Rule.when "hireDate" Rule.OnOrBefore [ "2026-01-31" ] ]
                in
                ( query rule, refused rule ) |> Expect.equal ( "department=3&location=Oslo,Bergen&to=2026-01-31", False )
        , test "the stored query comes back as the same rule" <|
            \_ ->
                "department=3&location=Bergen,Oslo&to=2026-01-31"
                    |> Review.audienceRule
                    |> query
                    |> Expect.equal "department=3&location=Bergen,Oslo&to=2026-01-31"
        , test "hired before two days is hired before the first" <|
            \_ ->
                query (Rule.allOf [ Rule.when "hireDate" Rule.OnOrBefore [ "2026-05-01" ], Rule.when "hireDate" Rule.OnOrBefore [ "2025-05-01" ] ])
                    |> Expect.equal "to=2025-05-01"
        , test "an unfinished condition is an issue, so the form does not save it" <|
            \_ ->
                List.length (Rule.validate Locale.en fields (Rule.allOf [ Rule.isAnyOf "department" [] ])) |> Expect.equal 1
        , test "a rule the query would widen to everyone is refused" <|
            \_ ->
                [ Rule.anyOf [ Rule.is "department" "3", Rule.is "location" "Oslo" ]
                , Rule.anyOf [ Rule.when "hireDate" Rule.OnOrBefore [ "2026-05-01" ], Rule.when "hireDate" Rule.OnOrBefore [ "2025-05-01" ] ]
                , Rule.allOf [ Rule.is "level" "3", Rule.anyOf [ Rule.is "department" "3", Rule.is "location" "Oslo" ] ]
                , Rule.allOf [ Rule.is "department" "3", Rule.is "department" "4" ]
                ]
                    |> List.map refused
                    |> Expect.equal [ True, True, True, True ]
        , test "any of the values of one field is one list" <|
            \_ ->
                let
                    rule =
                        Rule.anyOf [ Rule.is "department" "3", Rule.is "department" "4" ]
                in
                ( query rule, refused rule ) |> Expect.equal ( "department=3,4", False )
        , test "no conditions is everyone" <|
            \_ -> ( query (Rule.allOf []), refused (Rule.allOf []) ) |> Expect.equal ( "", False )
        ]
