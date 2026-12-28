module CommandPaletteChooseTest exposing (suite)

{-| Choosing an item closes the palette however it is chosen: a click on the
`option` element itself (also a script's `option.click()`, which is dispatched on
that element and does not come from inside it) closes it, and the click then
bubbles to the row, which sends the item's own message.
-}

import Expect
import Html.Attributes
import Klar.CommandPalette as CommandPalette
import Klar.Overlay as Overlay
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = GoToSearch
    | Palette CommandPalette.Msg


opened : CommandPalette.State
opened =
    CommandPalette.init "palette"
        |> CommandPalette.open "opener"
        |> Tuple.first


drawn : Query.Single Msg
drawn =
    CommandPalette.view Palette
        [ CommandPalette.sections
            [ CommandPalette.section "Go to" [ CommandPalette.item "All results" GoToSearch ] ]
        ]
        opened
        |> (\overlay -> Overlay.host { attributes = [], page = [], overlays = [ overlay ] })
        |> Query.fromHtml


role : String -> Selector.Selector
role name =
    Selector.attribute (Html.Attributes.attribute "role" name)


suite : Test
suite =
    describe "CommandPalette: choosing an item"
        [ test "a click on the option element closes the palette" <|
            \_ ->
                case
                    drawn
                        |> Query.find [ role "option" ]
                        |> Event.simulate Event.click
                        |> Event.toResult
                of
                    Ok (Palette inner) ->
                        CommandPalette.update inner opened
                            |> Tuple.first
                            |> CommandPalette.isOpen
                            |> Expect.equal False

                    _ ->
                        Expect.fail "the click on the option did not close the palette"
        , test "the click bubbles to the row, which sends the item's own message" <|
            \_ ->
                drawn
                    |> Query.find [ Selector.class "klar-palette__row" ]
                    |> Event.simulate Event.click
                    |> Event.expect GoToSearch
        , test "the option is the element with the id of aria-activedescendant" <|
            \_ ->
                drawn
                    |> Query.find [ Selector.id "palette-option-0" ]
                    |> Query.has
                        [ role "option"
                        , Selector.attribute (Html.Attributes.attribute "aria-selected" "true")
                        ]
        , test "the row around the option has no role of its own" <|
            \_ ->
                drawn
                    |> Query.find [ Selector.class "klar-palette__row" ]
                    |> Query.has [ role "none" ]
        ]
