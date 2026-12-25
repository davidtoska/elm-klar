module ConflictTest exposing (suite)

{-| A save that was refused because somebody else changed the record meanwhile (409).
-}

import Dict
import Expect
import Json.Decode as Decode
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Page.People.Hours as Hours
import Test exposing (Test, describe, test)


failure : Int -> String -> { status : Int, code : String, message : String, fields : Dict.Dict String String, current : String }
failure status current =
    { status = status, code = "conflict", message = "Changed meanwhile.", fields = Dict.empty, current = current }


suite : Test
suite =
    describe "changed elsewhere"
        [ test "the form says nothing more when the page has told it" <|
            \_ -> Hours.refused True Locale.en (failure 409 "") |> Expect.equal (Submission.Rejected [])
        , test "else the form says it" <|
            \_ ->
                case Hours.refused False Locale.en (failure 409 "") of
                    Submission.Rejected [ problem ] ->
                        Expect.equal "" problem.field

                    _ ->
                        Expect.fail "one problem without a field"
        , test "the stored record is read from a 409 only" <|
            \_ ->
                [ failure 409 "7", failure 409 "", failure 422 "7" ]
                    |> List.map (\f -> Hours.stored Decode.int (Err f))
                    |> Expect.equal [ Just 7, Nothing, Nothing ]
        ]
