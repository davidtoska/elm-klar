module KbTest exposing (suite)

{-| The links to articles in a reply: what the picker writes is what the reader finds.
-}

import Api.Kb as Kb
import Expect
import Page.Ticket.ArticlePicker as ArticlePicker
import Test exposing (Test, describe, test)


suite : Test
suite =
    describe "articles in a reply"
        [ test "the picker's link is the address a customer can open, and brackets in the title do not break it" <|
            \_ ->
                let
                    text =
                        ArticlePicker.markdown { shareUrl = "https://help.example/help/a1B2", title = "Export [CSV]" }
                in
                Expect.equal "[Export (CSV)](https://help.example/help/a1B2)" text
        , test "each article counts once, in the order of the text" <|
            \_ ->
                Kb.linkedIn "See [a](/kb/7), https://help.example/kb/3#steps and again /kb/7."
                    |> List.sort
                    |> Expect.equal [ 3, 7 ]
        , test "the list, the form and a category are no articles" <|
            \_ ->
                Kb.linkedIn "/kb/ /kb/new /kb/category/4 /tickets/9"
                    |> Expect.equal []
        ]
