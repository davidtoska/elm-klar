module TabsLinksTest exposing (suite)

{-| `Tabs.links`: tabs that are pages, a `nav` of real links with
`aria-current="page"` on the current one, never a `tablist`.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as S


type Page
    = Overview
    | Members
    | Billing


url : Page -> Link.Target
url page =
    Link.internal
        (case page of
            Overview ->
                "/projects/7"

            Members ->
                "/projects/7/members"

            Billing ->
                "/projects/7/billing"
        )


strip : List (Tabs.Attribute Page msg) -> Page -> Html msg
strip extra current =
    Tabs.links
        ([ Tabs.ariaLabel "Project"
         , Tabs.tabs
            [ Tabs.tab Overview "Overview"
            , Tabs.tab Members "Members" |> Tabs.withCount 1234
            , Tabs.tab Billing "Billing" |> Tabs.disabledTab
            ]
         ]
            ++ extra
        )
        { current = current, href = url }


suite : Test
suite =
    describe "Tabs.links"
        [ test "is a navigation landmark named by ariaLabel, with no tablist or tab roles" <|
            \_ ->
                strip [] Overview
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.tag "nav", S.attribute (Attr.attribute "aria-label" "Project"), S.class "klar-tabs" ]
                        , Query.findAll [ S.attribute (Attr.attribute "role" "tablist") ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ S.attribute (Attr.attribute "role" "tab") ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ S.tag "button" ] >> Query.count (Expect.equal 0)
                        ]
        , test "every enabled tab is a link to its page" <|
            \_ ->
                strip [] Overview
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "a", S.containing [ S.text "Overview" ] ] >> Query.has [ S.attribute (Attr.attribute "href" "/projects/7") ]
                        , Query.find [ S.tag "a", S.containing [ S.text "Members" ] ] >> Query.has [ S.attribute (Attr.attribute "href" "/projects/7/members"), S.class "klar-tabs__tab" ]
                        ]
        , test "only the current tab has aria-current=page and the active look" <|
            \_ ->
                strip [] Members
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.attribute (Attr.attribute "aria-current" "page") ] >> Query.count (Expect.equal 1)
                        , Query.find [ S.attribute (Attr.attribute "aria-current" "page") ] >> Query.has [ S.text "Members", S.class "klar-tabs__tab--active" ]
                        , Query.findAll [ S.class "klar-tabs__tab--active" ] >> Query.count (Expect.equal 1)
                        ]
        , test "a disabled tab cannot be followed and is never current" <|
            \_ ->
                strip [] Billing
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ S.tag "a", S.containing [ S.text "Billing" ] ]
                            >> Query.has [ S.attribute (Attr.attribute "aria-disabled" "true"), S.class "klar-tabs__tab--disabled" ]
                        , Query.findAll [ S.attribute (Attr.attribute "href" "/projects/7/billing") ] >> Query.count (Expect.equal 0)
                        , Query.findAll [ S.attribute (Attr.attribute "aria-current" "page") ] >> Query.count (Expect.equal 0)
                        ]
        , test "the count is written in the language of settings" <|
            \_ ->
                strip [ Tabs.settings (Settings.default |> Settings.withLocale Locale.nb) ] Overview
                    |> Query.fromHtml
                    |> Query.find [ S.class "klar-tabs__count" ]
                    |> Query.has [ S.text "1\u{00A0}234" ]
        , test "the look attributes are the ones of view" <|
            \_ ->
                strip [ Tabs.boxed, Tabs.small ] Overview
                    |> Query.fromHtml
                    |> Query.has [ S.tag "nav", S.classes [ "klar-tabs--boxed", "klar-tabs--sm" ] ]
        ]
