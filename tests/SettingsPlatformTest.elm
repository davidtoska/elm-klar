module SettingsPlatformTest exposing (suite)

{-| The keyboard platform of `Klar.Settings` reaches every place that draws a
shortcut: the key caps of a context menu, a split button, a row menu of a table
and a search field are those of a Mac when the application says so, and the
menus announce the Mac names in `aria-keyshortcuts`.
-}

import Expect exposing (Expectation)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.ContextMenu as ContextMenu
import Klar.Locale as Locale
import Klar.Menu as Menu
import Klar.Remote exposing (Remote(..))
import Klar.SearchInput as SearchInput
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.SplitButton as SplitButton
import Klar.Table as Table
import Support.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "The keyboard platform of Klar.Settings"
        [ contextMenuTests
        , splitButtonTests
        , tableTests
        , searchInputTests
        ]


type Msg
    = Context (ContextMenu.Msg String)
    | Split SplitButton.Msg
    | Search SearchInput.Msg
    | TableMsg Table.Msg
    | Picked


mac : Settings
mac =
    Settings.default |> Settings.withPlatform Settings.mac


copy : Shortcut.Keys
copy =
    Shortcut.mod (Shortcut.char 'c')


items : List (Menu.Item Msg)
items =
    [ Menu.item "Copy" Picked |> Menu.withShortcut copy ]


{-| The menu item is announced with the names ARIA uses on a Mac, and its key
caps are those of a Mac.
-}
expectMacMenu : Html Msg -> Expectation
expectMacMenu html =
    Expect.all
        [ \_ ->
            html
                |> Query.fromHtml
                |> Query.find [ Selector.attribute (Attr.attribute "aria-keyshortcuts" "Meta+C") ]
                |> Query.has []
        , \_ ->
            html
                |> Query.fromHtml
                |> Query.find [ Selector.class "klar-menu__keys" ]
                |> Query.has [ Selector.text "⌘" ]
        , \_ ->
            html
                |> Query.fromHtml
                |> Query.hasNot [ Selector.text "Ctrl" ]
        ]
        ()


{-| Without settings the keyboard is a PC, so the test above does not pass by
accident.
-}
expectPcMenu : Html Msg -> Expectation
expectPcMenu html =
    html
        |> Query.fromHtml
        |> Query.find [ Selector.attribute (Attr.attribute "aria-keyshortcuts" "Control+C") ]
        |> Query.has []



-- CONTEXT MENU


drawContext : List (ContextMenu.Attribute String Msg) -> ContextMenu.State String -> Html Msg
drawContext attributes state =
    Html.div []
        [ ContextMenu.area Context state { id = "order-row", target = "1042" } [ Html.text "Order 1042" ]
        , ContextMenu.view Context attributes (\_ -> items) state
        ]


rightClick : ( String, Encode.Value )
rightClick =
    Event.custom "contextmenu"
        (Encode.object
            [ ( "clientX", Encode.float 120 )
            , ( "clientY", Encode.float 80 )
            , ( "view", Encode.object [ ( "innerWidth", Encode.int 1024 ), ( "innerHeight", Encode.int 768 ) ] )
            , ( "currentTarget", Encode.object [ ( "id", Encode.string "order-row" ) ] )
            , ( "button", Encode.int 2 )
            , ( "pointerType", Encode.string "mouse" )
            ]
        )


contextOpened : Result String (ContextMenu.State String)
contextOpened =
    let
        closed =
            ContextMenu.init "order-context"
    in
    drawContext [] closed
        |> Query.fromHtml
        |> Query.find [ Selector.id "order-row" ]
        |> Event.simulate rightClick
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    Context inner ->
                        Ok (Tuple.first (ContextMenu.update inner closed))

                    _ ->
                        Err "the right click did not send a message of the context menu"
            )


contextMenuTests : Test
contextMenuTests =
    describe "ContextMenu.settings"
        [ test "draws the keys of a Mac" <|
            \_ ->
                case contextOpened of
                    Ok state ->
                        expectMacMenu (drawContext [ ContextMenu.settings mac ] state)

                    Err problem ->
                        Expect.fail problem
        , test "the default is a PC" <|
            \_ ->
                case contextOpened of
                    Ok state ->
                        expectPcMenu (drawContext [] state)

                    Err problem ->
                        Expect.fail problem
        ]



-- SPLIT BUTTON


drawSplit : List (SplitButton.Attribute Msg) -> SplitButton.State -> Html Msg
drawSplit attributes state =
    SplitButton.view Split
        attributes
        { label = "Save", onClick = Picked, items = items }
        state


splitOpened : SplitButton.State
splitOpened =
    Tuple.first (SplitButton.open (SplitButton.init "order-save"))


splitButtonTests : Test
splitButtonTests =
    describe "SplitButton.settings"
        [ test "draws the keys of a Mac" <|
            \_ -> expectMacMenu (drawSplit [ SplitButton.settings mac ] splitOpened)
        , test "the default is a PC" <|
            \_ -> expectPcMenu (drawSplit [] splitOpened)
        ]



-- TABLE ROW MENU


type alias Order =
    { number : String
    , customer : String
    }


columns : List (Table.Column Order Msg)
columns =
    [ Table.text (Table.columnId "customer") "Customer" .customer [] ]


drawTable : List (Table.Attribute String Order Msg) -> Table.State String -> Html Msg
drawTable attributes state =
    Table.view TableMsg
        ([ Table.columns columns
         , Table.remote (Loaded [ { number = "A-1", customer = "Acme Supplies" } ])
         , Table.rowId Ids.strings .number
         , Table.ariaLabel "Orders"
         , Table.rowActions (\_ -> items)
         ]
            ++ attributes
        )
        state


{-| Enter on a row that has a menu opens it.
-}
tableOpened : Result String (Table.State String)
tableOpened =
    let
        closed =
            Table.init "orders"
    in
    drawTable [] closed
        |> Query.fromHtml
        |> Query.find [ Selector.id "orders-row-0" ]
        |> Event.simulate
            (Event.custom "keydown"
                (Encode.object
                    [ ( "key", Encode.string "Enter" )
                    , ( "ctrlKey", Encode.bool False )
                    , ( "metaKey", Encode.bool False )
                    , ( "altKey", Encode.bool False )
                    , ( "shiftKey", Encode.bool False )
                    , ( "target", Encode.object [ ( "id", Encode.string "orders-row-0" ) ] )
                    ]
                )
            )
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    TableMsg inner ->
                        Ok (Tuple.first (Table.update inner closed))

                    _ ->
                        Err "Enter on the row did not send a message of the table"
            )


tableTests : Test
tableTests =
    describe "Table.settings, for the row menu"
        [ test "draws the keys of a Mac" <|
            \_ ->
                case tableOpened of
                    Ok state ->
                        expectMacMenu (drawTable [ Table.settings mac ] state)

                    Err problem ->
                        Expect.fail problem
        , test "the default is a PC" <|
            \_ ->
                case tableOpened of
                    Ok state ->
                        expectPcMenu (drawTable [] state)

                    Err problem ->
                        Expect.fail problem
        ]



-- SEARCH INPUT


drawSearch : List (SearchInput.Attribute Msg) -> Html Msg
drawSearch attributes =
    SearchInput.view Search
        (SearchInput.settings (Settings.withLocale Locale.en Settings.default) :: SearchInput.shortcut (Shortcut.mod (Shortcut.char 'k')) :: attributes)
        (SearchInput.init "order-search")


searchInputTests : Test
searchInputTests =
    describe "SearchInput.settings"
        [ test "draws the key caps of a Mac" <|
            \_ ->
                drawSearch [ SearchInput.settings mac ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "⌘" ]
                        , Query.hasNot [ Selector.text "Ctrl" ]
                        ]
        , test "the default is a PC" <|
            \_ ->
                drawSearch []
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Ctrl" ]
        ]
