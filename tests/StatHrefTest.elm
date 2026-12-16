module StatHrefTest exposing (suite)

{-| `Stat.href`: a tile that is a real link (`<a href>`) for a drill-down, never a
control inside another one, and the last of `href` and `onClick` wins.
-}

import Expect
import Html.Attributes as Attr
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Stat as Stat
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = Open
    | Retry


late : Link.Target
late =
    Link.internal "/orders?status=late"


suite : Test
suite =
    describe "Stat.href"
        [ test "the tile is one link to the target, with the label and the number inside" <|
            \_ ->
                Stat.view [ Stat.label "Late orders", Stat.int 12, Stat.href late ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "a", Selector.class "klar-stat", Selector.class "klar-stat--interactive", Selector.attribute (Attr.attribute "href" "/orders?status=late") ]
                        , Query.has [ Selector.text "Late orders", Selector.text "12" ]
                        , Query.hasNot [ Selector.attribute (Attr.attribute "target" "_blank") ]
                        , Query.findAll [ Selector.class "klar-stat__external" ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ Selector.tag "button" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the id goes on the link" <|
            \_ ->
                Stat.view [ Stat.label "Late orders", Stat.int 12, Stat.href late, Stat.id "late-tile" ]
                    |> Query.fromHtml
                    |> Query.has [ Selector.tag "a", Selector.id "late-tile" ]
        , test "a link to another site opens a new tab and says so in both languages" <|
            \_ ->
                case Link.external "https://example.com/status" of
                    Just target ->
                        Expect.all
                            [ \settings ->
                                Stat.view [ Stat.label "Uptime", Stat.value "99.9", Stat.href target, Stat.settings settings ]
                                    |> Query.fromHtml
                                    |> Query.has [ Selector.attribute (Attr.attribute "target" "_blank"), Selector.attribute (Attr.attribute "rel" "noopener noreferrer") ]
                            , \settings ->
                                Stat.view [ Stat.label "Uptime", Stat.value "99.9", Stat.href target, Stat.settings settings ]
                                    |> Query.fromHtml
                                    |> Query.findAll [ Selector.class "klar-sr-only", Selector.containing [ Selector.text "(opens in a new tab)" ] ]
                                    |> Query.count (Expect.equal 1)
                            , \settings ->
                                Stat.view [ Stat.label "Uptime", Stat.value "99.9", Stat.href target, Stat.settings settings ]
                                    |> Query.fromHtml
                                    |> Query.findAll [ Selector.class "klar-stat__external" ]
                                    |> Query.count (Expect.equal 1)
                            , \_ ->
                                Stat.view [ Stat.label "Oppetid", Stat.value "99,9", Stat.href target, Stat.settings (Settings.withLocale Locale.nb Settings.default) ]
                                    |> Query.fromHtml
                                    |> Query.has [ Selector.text "(åpnes i en ny fane)" ]
                            ]
                            Settings.default

                    Nothing ->
                        Expect.fail "the address should be accepted"
        , test "a failed tile is a plain block, not a link around its retry button" <|
            \_ ->
                Stat.view
                    [ Stat.label "Late orders"
                    , Stat.href late
                    , Stat.onRetry Retry
                    , Stat.remote (Remote.Failed (Remote.problem Remote.network)) (\n -> [ Stat.int n ])
                    ]
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.tag "a" ]
        , test "old data with its own retry is a plain block too" <|
            \_ ->
                Stat.view
                    [ Stat.label "Late orders"
                    , Stat.href late
                    , Stat.onRetry Retry
                    , Stat.remote stale (\n -> [ Stat.int n ])
                    ]
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.tag "a" ]
        , test "href after onClick makes a link" <|
            \_ ->
                Stat.view [ Stat.label "Late orders", Stat.int 12, Stat.onClick Open, Stat.href late ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "a" ]
                        , Query.hasNot [ Selector.tag "button" ]
                        ]
        , test "onClick after href makes a button" <|
            \_ ->
                Stat.view [ Stat.label "Late orders", Stat.int 12, Stat.href late, Stat.onClick Open ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.tag "button" ]
                        , Query.hasNot [ Selector.tag "a" ]
                        ]
        ]


stale : Remote.Remote Int
stale =
    Remote.refreshWith
        (Remote.refreshWith Remote.Loading (Ok 7) (Time.millisToPosix 0))
        (Err (Remote.problem Remote.network))
        (Time.millisToPosix 60000)
