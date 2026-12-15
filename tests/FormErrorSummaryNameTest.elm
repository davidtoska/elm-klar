module FormErrorSummaryNameTest exposing (suite)

{-| The focused error summary wrapper is named by the title of its alert, and is
the only element in it that takes focus.
-}

import Expect
import Html.Attributes as Attr
import Klar.Form.Layout as FormLayout
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


problems : List { field : String, message : String }
problems =
    [ { field = "email", message = "Invalid email address" } ]


suite : Test
suite =
    describe "Form error summary accessible name"
        [ test "the wrapper is a group named like the alert title" <|
            \_ ->
                let
                    page =
                        FormLayout.errorSummary [ FormLayout.id "billing" ] problems |> Query.fromHtml
                in
                Expect.all
                    [ Query.has
                        [ S.id "billing--summary"
                        , S.attribute (Attr.attribute "role" "group")
                        , S.attribute (Attr.attribute "aria-label" "The form has 1 error")
                        ]
                    , Query.find [ S.class "klar-alert__title" ] >> Query.has [ S.text "The form has 1 error" ]
                    , -- the box itself takes focus (tabindex -1); nothing inside it does
                      Query.findAll [ S.attribute (Attr.tabindex -1) ] >> Query.count (Expect.equal 0)
                    ]
                    page
        , test "without a form id the default id is used" <|
            \_ ->
                FormLayout.errorSummary [] problems
                    |> Query.fromHtml
                    |> Query.has [ S.id "form--summary", S.attribute (Attr.attribute "aria-label" "The form has 1 error") ]
        ]
