module SideNavDisclosureTest exposing (suite)

{-| `Klar.SideNav` follows the WAI-ARIA disclosure navigation pattern: a list of links,
each its own tab stop (no roving focus), with groups as disclosure buttons
(`aria-expanded`, `aria-controls` naming an id in the page, Enter and Space left to the
button). In the icon rail every top-level link keeps its label as its accessible name
and shows it as a tooltip that keyboard focus shows too.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids
import Klar.SideNav as SideNav
import Support.Css as Css
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


menu : List (SideNav.Entry String msg)
menu =
    [ SideNav.section "Workspace"
        [ SideNav.item Ids.string { key = "orders", label = "Orders", href = "#/orders" }
        , SideNav.group Ids.string
            { key = "reports", label = "Reports" }
            [ SideNav.item Ids.string { key = "monthly", label = "Monthly", href = "#/reports/monthly" }
            , SideNav.item Ids.string { key = "yearly", label = "Yearly", href = "#/reports/yearly" }
            ]
        , SideNav.item Ids.string { key = "archive", label = "Archive", href = "#/archive" } |> SideNav.disabledItem
        ]
    ]


closed : SideNav.State String
closed =
    SideNav.init "nav"


open : SideNav.State String
open =
    SideNav.expandGroup Ids.string "reports" closed


nav : List (SideNav.Attribute String SideNav.Msg) -> SideNav.State String -> Html SideNav.Msg
nav attributes state =
    SideNav.view identity (SideNav.entries menu :: attributes) state


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string name )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


press : String -> String -> Html SideNav.Msg -> Result String SideNav.Msg
press domId name html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.id domId ]
        |> Event.simulate (key name)
        |> Event.toResult


groupButton : Html SideNav.Msg -> Query.Single SideNav.Msg
groupButton html =
    html |> Query.fromHtml |> Query.find [ Selector.id "nav-group-reports" ]


suite : Test
suite =
    describe "Klar.SideNav as disclosure navigation"
        [ describe "Tab order, not roving focus"
            [ test "no link and no group is taken out of the Tab order, open or collapsed" <|
                \_ ->
                    Expect.all
                        [ \_ -> nav [] open |> Query.fromHtml |> Query.findAll [ Selector.attribute (Attr.tabindex -1) ] |> Query.count (Expect.equal 0)
                        , \_ -> nav [ SideNav.collapsed True ] closed |> Query.fromHtml |> Query.findAll [ Selector.attribute (Attr.tabindex -1) ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "every enabled link is a real link with an href" <|
                \_ ->
                    nav [] open
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.tag "a" ]
                        |> Query.count (Expect.equal 3)
            , test "Tab is left to the browser on a link and on a group" <|
                \_ ->
                    Expect.all
                        [ \_ -> press "nav-link-orders" "Tab" (nav [] open) |> Expect.err
                        , \_ -> press "nav-group-reports" "Tab" (nav [] open) |> Expect.err
                        ]
                        ()
            , test "a disabled link is not focusable: no href, no id, no tabindex" <|
                \_ ->
                    nav [] open
                        |> Query.fromHtml
                        |> Query.find [ Selector.attribute (Attr.attribute "aria-disabled" "true") ]
                        |> Expect.all
                            [ Query.has [ Selector.tag "span", Selector.attribute (Attr.attribute "role" "link") ]
                            , Query.hasNot [ Selector.attribute (Attr.tabindex 0) ]
                            , Query.hasNot [ Selector.attribute (Attr.href "#/archive") ]
                            ]
            ]
        , describe "a group is a disclosure button"
            [ test "it is a button that does not submit a form" <|
                \_ ->
                    groupButton (nav [] closed)
                        |> Query.has [ Selector.tag "button", Selector.attribute (Attr.type_ "button") ]
            , test "a closed group says so and names no list, as there is none in the page" <|
                \_ ->
                    Expect.all
                        [ \_ -> groupButton (nav [] closed) |> Query.has [ Selector.attribute (Attr.attribute "aria-expanded" "false") ]
                        , \_ -> groupButton (nav [] closed) |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-controls" "nav-children-reports") ]
                        , \_ -> nav [] closed |> Query.fromHtml |> Query.findAll [ Selector.id "nav-children-reports" ] |> Query.count (Expect.equal 0)
                        ]
                        ()
            , test "an open group says so and names its list, which holds its links" <|
                \_ ->
                    Expect.all
                        [ \_ ->
                            groupButton (nav [] open)
                                |> Query.has
                                    [ Selector.attribute (Attr.attribute "aria-expanded" "true")
                                    , Selector.attribute (Attr.attribute "aria-controls" "nav-children-reports")
                                    ]
                        , \_ ->
                            nav [] open
                                |> Query.fromHtml
                                |> Query.find [ Selector.id "nav-children-reports" ]
                                |> Query.has [ Selector.containing [ Selector.id "nav-link-monthly" ] ]
                        ]
                        ()
            , test "in the icon rail the flyout is in the page, so aria-controls names it even while the group is closed" <|
                \_ ->
                    Expect.all
                        [ \_ -> groupButton (nav [ SideNav.collapsed True ] closed) |> Query.has [ Selector.attribute (Attr.attribute "aria-controls" "nav-children-reports") ]
                        , \_ -> nav [ SideNav.collapsed True ] closed |> Query.fromHtml |> Query.findAll [ Selector.id "nav-children-reports" ] |> Query.count (Expect.equal 1)
                        ]
                        ()
            , test "Enter and Space are the button's own: the keydown is not taken, the click toggles" <|
                \_ ->
                    Expect.all
                        [ \_ -> press "nav-group-reports" "Enter" (nav [] closed) |> Expect.err
                        , \_ -> press "nav-group-reports" " " (nav [] closed) |> Expect.err
                        , \_ ->
                            groupButton (nav [] closed)
                                |> Event.simulate Event.click
                                |> Event.toResult
                                |> Result.map (\msg -> SideNav.update msg closed |> Tuple.first |> SideNav.isExpanded Ids.string "reports")
                                |> Expect.equal (Ok True)
                        , \_ ->
                            groupButton (nav [] open)
                                |> Event.simulate Event.click
                                |> Event.toResult
                                |> Result.map (\msg -> SideNav.update msg open |> Tuple.first |> SideNav.isExpanded Ids.string "reports")
                                |> Expect.equal (Ok False)
                        ]
                        ()
            ]
        , describe "the current page"
            [ test "only the current link carries aria-current=\"page\"" <|
                \_ ->
                    nav [ SideNav.current "monthly" ] open
                        |> Query.fromHtml
                        |> Query.findAll [ Selector.attribute (Attr.attribute "aria-current" "page") ]
                        |> Expect.all
                            [ Query.count (Expect.equal 1)
                            , Query.first >> Query.has [ Selector.id "nav-link-monthly" ]
                            ]
            , test "a group is never the current page, even when it holds it" <|
                \_ ->
                    groupButton (nav [ SideNav.current "monthly" ] closed)
                        |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-current" "page") ]
            ]
        , describe "the icon rail"
            [ test "a top-level link keeps its label in the page as its accessible name" <|
                \_ ->
                    nav [ SideNav.collapsed True ] closed
                        |> Query.fromHtml
                        |> Query.find [ Selector.id "nav-link-orders" ]
                        |> Query.find [ Selector.class "klar-side-nav__label" ]
                        |> Expect.all
                            [ Query.has [ Selector.exactText "Orders" ]
                            , Query.hasNot [ Selector.attribute (Attr.attribute "aria-hidden" "true") ]
                            ]
            , test "a top-level link shows its label as a tooltip, with no native title beside it" <|
                \_ ->
                    nav [ SideNav.collapsed True ] closed
                        |> Query.fromHtml
                        |> Query.find [ Selector.id "nav-link-orders" ]
                        |> Expect.all
                            [ Query.has [ Selector.attribute (Attr.attribute "data-tip" "Orders") ]
                            , Query.hasNot [ Selector.attribute (Attr.title "Orders") ]
                            ]
            , test "a disabled top-level link has the tooltip too" <|
                \_ ->
                    nav [ SideNav.collapsed True ] closed
                        |> Query.fromHtml
                        |> Query.find [ Selector.attribute (Attr.attribute "aria-disabled" "true") ]
                        |> Query.has [ Selector.attribute (Attr.attribute "data-tip" "Archive") ]
            , test "a link in a flyout shows its label and has no tooltip" <|
                \_ ->
                    nav [ SideNav.collapsed True ] closed
                        |> Query.fromHtml
                        |> Query.find [ Selector.id "nav-link-monthly" ]
                        |> Query.hasNot [ Selector.attribute (Attr.attribute "data-tip" "Monthly") ]
            , test "a group of the rail is named by its label" <|
                \_ ->
                    groupButton (nav [ SideNav.collapsed True ] closed)
                        |> Query.find [ Selector.class "klar-side-nav__label" ]
                        |> Query.has [ Selector.exactText "Reports" ]
            ]
        , flyoutTests
        ]


{-| The flyout of a group in the icon rail. The keyboard opens it only by opening the
group, so `aria-expanded` is true whenever it shows for the keyboard; Escape closes it
and focus goes back to the group's button; a hover preview is hidden by the Escape flag
of the shell (WCAG 1.4.13).
-}
flyoutTests : Test
flyoutTests =
    let
        rail state =
            nav [ SideNav.collapsed True ] state

        expandedAfter msgResult state =
            msgResult
                |> Result.map (\msg -> SideNav.update msg state |> Tuple.first)
                |> Result.map (\next -> groupButton (rail next) |> Query.has [ Selector.attribute (Attr.attribute "aria-expanded" "true") ])

        groupItem html =
            html |> Query.fromHtml |> Query.find [ Selector.class "klar-side-nav__group" ]

        escape prevented =
            Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string "Escape" )
                    , ( "defaultPrevented", Encode.bool prevented )
                    , ( "ctrlKey", Encode.bool False )
                    , ( "metaKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool False )
                    , ( "altKey", Encode.bool False )
                    ]
                )

        escapeOn html =
            groupItem html |> Event.simulate (escape False) |> Event.toResult
    in
    describe "the flyout of the icon rail"
        [ test "a closed group of the rail says aria-expanded=\"false\"" <|
            \_ ->
                groupButton (rail closed)
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-expanded" "false") ]
        , test "Enter or Space (the button's click) opens the flyout, and the button then says aria-expanded=\"true\"" <|
            \_ ->
                case expandedAfter (groupButton (rail closed) |> Event.simulate Event.click |> Event.toResult) closed of
                    Ok expectation ->
                        expectation

                    Err problem ->
                        Expect.fail problem
        , test "Arrow Right opens the flyout, and the button then says aria-expanded=\"true\"" <|
            \_ ->
                case expandedAfter (press "nav-group-reports" "ArrowRight" (rail closed)) closed of
                    Ok expectation ->
                        expectation

                    Err problem ->
                        Expect.fail problem
        , test "Escape on an open flyout closes it" <|
            \_ ->
                escapeOn (rail open)
                    |> Result.map (\msg -> SideNav.update msg open |> Tuple.first |> SideNav.isExpanded Ids.string "reports")
                    |> Expect.equal (Ok False)
        , test "Escape on an open flyout gives a command that puts focus back on the group's button" <|
            \_ ->
                case escapeOn (rail open) of
                    Ok msg ->
                        Expect.notEqual Cmd.none (Tuple.second (SideNav.update msg open))

                    Err problem ->
                        Expect.fail problem
        , test "the button that focus goes back to has the id of the group" <|
            \_ ->
                rail open
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "nav-group-reports" ]
                    |> Query.has [ Selector.tag "button", Selector.attribute (Attr.attribute "aria-controls" "nav-children-reports") ]
        , test "Escape is left alone on a closed group, in the full menu, and when something inside has used it" <|
            \_ ->
                Expect.all
                    [ \_ -> escapeOn (rail closed) |> Expect.err
                    , \_ -> escapeOn (nav [] open) |> Expect.err
                    , \_ -> groupItem (rail open) |> Event.simulate (escape True) |> Event.toResult |> Expect.err
                    ]
                    ()
        , test "the stylesheet no longer opens a flyout on the focus of a closed group" <|
            \_ ->
                Expect.all
                    [ \_ -> Expect.equal False (String.contains ".klar-side-nav__group:focus-within" Css.rules)
                    , \_ -> Expect.equal True (String.contains ".klar-side-nav__group--open:focus-within" Css.rules)
                    ]
                    ()
        , test "the stylesheet hides a hover preview after Escape, as it hides the tooltips" <|
            \_ ->
                Expect.equal True
                    (String.contains "[data-klar-tips-hidden] & .klar-side-nav__group:not(.klar-side-nav__group--open):hover" Css.rules)
        ]
