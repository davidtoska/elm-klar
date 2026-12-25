module AccountFormTest exposing (suite)

import Expect
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Check as Check
import Klar.Locale as Locale
import Ledger.Merge as Merge
import MergeCheck
import Page.AccountForm as AccountForm
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "the account form"
        [ test "a record survives the form: every field comes back as it went in" <|
            \_ -> Check.roundTrip AccountForm.form AccountForm.fill AccountForm.sample |> Expect.equal (Ok AccountForm.sample)
        , test "every field that can be hidden can be empty" <|
            \_ -> Check.failingWhenHidden AccountForm.form |> Expect.equal []
        , test "a new account starts clean" <|
            \_ -> Form.isDirty AccountForm.blank |> Expect.equal False
        , test "ledger-f1-1: a conflict settles every field, so none of the other person's changes is lost" <|
            \_ ->
                let
                    parts =
                        AccountForm.parts (\_ -> String.fromInt)
                            |> List.map (Merge.within (\state -> { form = state, parent = Nothing }) (\draft _ -> draft.form))
                in
                [ Form.init AccountForm.form, AccountForm.blank ]
                    |> List.map (\before -> MergeCheck.takesAll { form = AccountForm.form, fill = AccountForm.fill, parts = parts, before = before } AccountForm.sample)
                    |> Expect.equal [ Ok AccountForm.sample, Ok AccountForm.sample ]
        , test "ledger-f1-1: the header account beside the form is settled too" <|
            \_ ->
                let
                    under parent =
                        { form = AccountForm.blank, parent = parent }

                    settled versions =
                        (Merge.apply Locale.en (AccountForm.parts (\_ -> String.fromInt)) (ConflictResolver.init "conflict") versions).parent
                in
                [ settled { base = Just (under (Just 78)), yours = under (Just 78), theirs = under (Just 90) }
                , settled { base = Just (under (Just 78)), yours = under Nothing, theirs = under (Just 78) }
                ]
                    |> Expect.equal [ Just 90, Nothing ]
        ]
