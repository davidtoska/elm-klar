module MenuCheckTest exposing (suite)

{-| Items that are on or off (`checkItem`) and choices of a set (`radioItem`).
-}

import Expect
import Html.Attributes as Attr
import Klar.Icon as Icon
import Klar.Menu as Menu
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type Msg
    = MenuMsg Menu.Msg
    | Archived Bool
    | Density String


entries : List (Menu.Item Msg)
entries =
    [ Menu.checkItem "Show archived" True (Archived False)
    , Menu.checkItem "Wrap lines" False (Archived True) |> Menu.withIcon Icon.edit
    , Menu.heading "Density"
    , Menu.radioItem "Compact" False (Density "compact")
    , Menu.radioItem "Normal" True (Density "normal")
    , Menu.radioItem "Spacious" False (Density "spacious") |> Menu.disabledItem
    ]


opened : Query.Single Msg
opened =
    Menu.view MenuMsg [ Menu.label "View", Menu.items entries ] (Tuple.first (Menu.open (Menu.init "view-menu")))
        |> Query.fromHtml


role : String -> Selector
role name =
    Selector.attribute (Attr.attribute "role" name)


checked : String -> Selector
checked value =
    Selector.attribute (Attr.attribute "aria-checked" value)


suite : Test
suite =
    describe "Klar.Menu check and radio items"
        [ test "a check item is a menuitemcheckbox that says whether it is checked" <|
            \_ ->
                opened
                    |> Query.findAll [ role "menuitemcheckbox" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.index 0 >> Query.has [ checked "true", Selector.text "Show archived" ]
                        , Query.index 1 >> Query.has [ checked "false" ]
                        ]
        , test "a checked item shows the check mark, an unchecked one its own icon" <|
            \_ ->
                opened
                    |> Query.findAll [ role "menuitemcheckbox" ]
                    |> Expect.all
                        [ Query.index 0 >> Query.has [ Selector.class "klar-icon--check" ]
                        , Query.index 1 >> Query.hasNot [ Selector.class "klar-icon--check" ]
                        ]
        , test "radio items are menuitemradio in a group named by their heading" <|
            \_ ->
                opened
                    |> Query.find [ role "group" ]
                    |> Expect.all
                        [ Query.findAll [ role "menuitemradio" ] >> Query.count (Expect.equal 3)
                        , Query.findAll [ role "menuitemradio", checked "true" ] >> Query.count (Expect.equal 1)
                        , Query.find [ role "menuitemradio", checked "true" ] >> Query.has [ Selector.text "Normal", Selector.class "klar-menu__dot" ]
                        ]
        , test "picking a check item sends its message" <|
            \_ ->
                opened
                    |> Query.find [ role "menuitemcheckbox", checked "true" ]
                    |> Event.simulate Event.click
                    |> Event.expect (Archived False)
        , test "picking a radio item sends its message" <|
            \_ ->
                opened
                    |> Query.find [ role "menuitemradio", Selector.containing [ Selector.text "Compact" ] ]
                    |> Event.simulate Event.click
                    |> Event.expect (Density "compact")
        , test "a disabled radio item says so and cannot be picked" <|
            \_ ->
                opened
                    |> Query.find [ role "menuitemradio", Selector.containing [ Selector.text "Spacious" ] ]
                    |> Query.has [ Selector.attribute (Attr.attribute "aria-disabled" "true"), checked "false" ]
        , test "a plain item stays a menuitem without aria-checked" <|
            \_ ->
                Menu.view MenuMsg [ Menu.label "View", Menu.items [ Menu.item "Open" (Archived True) ] ] (Tuple.first (Menu.open (Menu.init "m")))
                    |> Query.fromHtml
                    |> Query.find [ role "menuitem" ]
                    |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-checked" "false") ]
        ]
