module TreeBranchNamesTest exposing (suite)

{-| `Klar.Tree`: a lazy branch that loads is named in the announcement, and the
"Try again" button of a failed branch carries the name of the node, in both locales.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Tree as Tree
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = TreeMsg Tree.Msg
    | Retried String


suite : Test
suite =
    describe "Klar.Tree branch names"
        [ test "the live region names the branch that loads" <|
            \_ ->
                live Locale.en (Remote.Loading |> branches |> List.take 1)
                    |> Query.has [ Selector.text "Loading Box ..." ]
        , test "the live region names the branch that loads, in Norwegian" <|
            \_ ->
                live Locale.nb (Remote.Loading |> branches |> List.take 1)
                    |> Query.has [ Selector.text "Henter Box ..." ]
        , test "two loading branches are both named" <|
            \_ ->
                live Locale.en (branches Remote.Loading)
                    |> Query.has [ Selector.text "Loading Box ...", Selector.text "Loading Crate ..." ]
        , test "the Try again button names the node, the visible text stays" <|
            \_ ->
                retryButton Locale.en "Box"
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Try again: Box"), Selector.text "Try again" ]
        , test "the Try again button names the node, in Norwegian" <|
            \_ ->
                retryButton Locale.nb "Crate"
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-label" "Prøv igjen: Crate"), Selector.text "Prøv igjen" ]
        ]


branches : Remote (List (Tree.Node String)) -> List (Tree.Node String)
branches children =
    [ Tree.lazy Ids.string "box" "Box" children
    , Tree.lazy Ids.string "crate" "Crate" children
    ]


render : Locale -> List (Tree.Node String) -> Query.Single Msg
render locale nodes =
    Tree.view TreeMsg
        [ Tree.ariaLabel "Catalog"
        , Tree.onRetryChildren Retried
        , Tree.settings (Settings.withLocale locale Settings.default)
        ]
        (Tree.setExpandedIds Ids.string [ "box", "crate" ] (Tree.init "tree"))
        nodes
        |> (\html -> Query.fromHtml (Html.div [] [ html ]))


live : Locale -> List (Tree.Node String) -> Query.Single Msg
live locale nodes =
    render locale nodes
        |> Query.find [ Selector.class "klar-tree-wrap" ]
        |> Query.children [ Selector.attribute (Attr.attribute "role" "status"), Selector.class "klar-sr-only" ]
        |> Query.first


retryButton : Locale -> String -> Query.Single Msg
retryButton locale name =
    let
        failed =
            Remote.Failed (Remote.problem Remote.network)
    in
    render locale (branches failed)
        |> Query.find
            [ Selector.tag "button"
            , Selector.attribute
                (Attr.attribute "aria-label"
                    ((if locale == Locale.nb then
                        "Prøv igjen: "

                      else
                        "Try again: "
                     )
                        ++ name
                    )
                )
            ]
