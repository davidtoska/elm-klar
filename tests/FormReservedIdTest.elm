module FormReservedIdTest exposing (suite)

{-| The form's own parts have the ids `<form id>--summary`, `--status` and
`--asked`. A field id is `<form id>-` and a slug, and a slug never holds `--`
or starts or ends with `-`, so no field label (also "Status", "Summary",
"Asked", or one written with dashes) can give one of them. The page-level check
that every id is on one element is in FormIdsTest.
-}

import Expect
import Klar.Form.Text as Text
import Test exposing (Test, describe, test)


labels : List String
labels =
    [ "Status"
    , "Summary"
    , "Asked"
    , "-status"
    , "- Status"
    , "status-"
    , "--status"
    , "--summary"
    , "Summary--"
    , "a -- b"
    , "A_-_B"
    , "   "
    , ""
    , "--"
    ]


clean : String -> Test
clean label =
    test ("the slug of " ++ Debug.toString label ++ " has no reserved shape") <|
        \_ ->
            let
                s =
                    Text.slug label
            in
            Expect.all
                [ \x -> Expect.equal False (String.contains "--" x)
                , \x -> Expect.equal False (String.startsWith "-" x)
                , \x -> Expect.equal False (String.endsWith "-" x)
                , \x -> Expect.equal False (String.isEmpty x)
                ]
                s


suite : Test
suite =
    describe "field ids cannot meet the form's own ids"
        [ describe "slugs" (List.map clean labels)
        , test "a field named Status is <id>-status, the status line <id>--status" <|
            \_ ->
                Expect.notEqual ("orders-" ++ Text.slug "Status") "orders--status"
        ]
