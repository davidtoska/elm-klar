module ConflictTest exposing (suite)

{-| A save that was refused because somebody else changed the record meanwhile (409).
-}

import Expect
import Json.Decode as Decode
import Klar.Api as KlarApi
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Remote as Remote
import Page.People.Hours as Hours
import Test exposing (Test, describe, test)


failure : Int -> String -> Remote.Problem
failure status current =
    let
        body =
            if current == "" then
                """{"code":"conflict","message":"Changed meanwhile."}"""

            else
                """{"code":"conflict","message":"Changed meanwhile.","current":""" ++ current ++ "}"
    in
    case KlarApi.read (Decode.fail "no good answer") (KlarApi.Answered status body) of
        Err problem ->
            problem

        Ok () ->
            Remote.problem Remote.unknown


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
