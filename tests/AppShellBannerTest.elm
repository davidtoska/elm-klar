module AppShellBannerTest exposing (suite)

{-| `AppShell.banner`: no banner draws no wrapper, a conditional attribute list leaves
it out, and an empty banner is never a landmark or a live region.
-}

import Expect
import Html exposing (Html)
import Html.Attributes
import Klar.AppShell as AppShell
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


shell : Maybe String -> List (AppShell.Attribute msg) -> Html msg
shell notice attributes =
    AppShell.view
        ([ AppShell.brand (Html.text "Orders") ]
            ++ (case notice of
                    Just text ->
                        [ AppShell.banner (Html.text text) ]

                    Nothing ->
                        []
               )
            ++ attributes
        )
        [ Html.text "page" ]


banner : Maybe String -> List (AppShell.Attribute msg) -> Query.Single msg
banner notice attributes =
    shell notice attributes |> Query.fromHtml |> Query.find [ S.class "klar-app-shell__banner" ]


suite : Test
suite =
    describe "AppShell.banner"
        [ test "without the attribute there is no banner wrapper" <|
            \_ ->
                shell Nothing []
                    |> Query.fromHtml
                    |> Query.findAll [ S.class "klar-app-shell__banner" ]
                    |> Query.count (Expect.equal 0)
        , test "with the attribute the banner is drawn" <|
            \_ ->
                banner (Just "Maintenance tonight at 22:00.") []
                    |> Query.has [ S.text "Maintenance tonight at 22:00." ]
        , test "an empty banner is a plain block: no role, no live region, no landmark" <|
            \_ ->
                banner Nothing [ AppShell.banner (Html.text "") ]
                    |> Expect.all
                        [ Query.has [ S.tag "div" ]
                        , Query.hasNot [ S.attribute (Html.Attributes.attribute "role" "region") ]
                        , Query.hasNot [ S.attribute (Html.Attributes.attribute "role" "status") ]
                        , Query.hasNot [ S.attribute (Html.Attributes.attribute "role" "alert") ]
                        , Query.hasNot [ S.attribute (Html.Attributes.attribute "aria-live" "polite") ]
                        , Query.hasNot [ S.attribute (Html.Attributes.attribute "aria-live" "assertive") ]
                        ]
        ]
