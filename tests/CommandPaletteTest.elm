module CommandPaletteTest exposing (suite)

{-| Benchmark run 1, T06: the listbox of the palette holds only options (axe
`aria-required-children`), the status of a remote section is announced politely,
and an item can declare the words that call it.
-}

import Expect
import Html.Attributes
import Json.Encode as Encode
import Klar.CommandPalette as CommandPalette
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote(..))
import Klar.Shortcut as Shortcut
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector
import Time


type Msg
    = Retry
    | Go
    | Run String
    | Palette CommandPalette.Msg


goToOrder : CommandPalette.Item Msg
goToOrder =
    CommandPalette.item "Go to order ..." Go
        |> CommandPalette.withCommand "go to order"


newOrder : CommandPalette.Item Msg
newOrder =
    CommandPalette.item "New order" Go


opened : String -> CommandPalette.State
opened text =
    CommandPalette.init "palette"
        |> CommandPalette.open "opener"
        |> Tuple.first
        |> CommandPalette.setQuery text


view : String -> Remote (List (CommandPalette.Item Msg)) -> Query.Single Msg
view text hits =
    CommandPalette.view Palette
        [ CommandPalette.sections
            [ CommandPalette.section "Actions" [ newOrder, goToOrder ]
            , CommandPalette.remote "Orders" hits |> CommandPalette.onRetry Retry
            ]
        ]
        (opened text)
        |> (\overlay -> Overlay.host { attributes = [], page = [], overlays = [ overlay ] })
        |> Query.fromHtml


role : String -> Selector.Selector
role name =
    Selector.attribute (Html.Attributes.attribute "role" name)


suite : Test
suite =
    describe "CommandPalette"
        [ describe "the listbox holds only options and their groups"
            (List.map
                (\( name, hits ) ->
                    test name <|
                        \_ ->
                            view "order" hits
                                |> Query.find [ role "listbox" ]
                                |> Expect.all
                                    [ Query.hasNot [ role "alert" ]
                                    , Query.hasNot [ Selector.tag "button" ]
                                    , Query.hasNot [ Selector.class "klar-skeleton" ]
                                    , Query.has [ role "option" ]
                                    ]
                )
                [ ( "loading", Loading )
                , ( "failed", Failed (Remote.problem Remote.server) )
                , ( "no results", Loaded [] )
                ]
            )
        , test "with no item at all there is no listbox, only the notice" <|
            \_ ->
                CommandPalette.view Palette
                    [ CommandPalette.sections [ CommandPalette.remote "Orders" (Failed (Remote.problem Remote.server)) |> CommandPalette.onRetry Retry ] ]
                    (opened "zzz")
                    |> (\overlay -> Overlay.host { attributes = [], page = [], overlays = [ overlay ] })
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ role "listbox" ]
                        , Query.has [ Selector.text "Try again" ]
                        ]
        , test "a failure is announced in the polite status, not as an alert" <|
            \_ ->
                view "order" (Failed (Remote.problem Remote.server))
                    |> Expect.all
                        [ Query.hasNot [ role "alert" ]
                        , Query.find [ role "status" ] >> Query.has [ Selector.text "Something went wrong on our side" ]
                        ]
        , describe "command words"
            [ test "the item stays while its words are followed by an argument" <|
                \_ ->
                    view "go to order 1001" (Loaded [])
                        |> Query.findAll [ role "option" ]
                        |> Query.count (Expect.equal 1)
            , test "an item without command words disappears when nothing matches" <|
                \_ ->
                    view "new order 1001" (Loaded [])
                        |> Query.hasNot [ role "option" ]
            , test "argument is what follows the words, as typed" <|
                \_ ->
                    CommandPalette.argument [ goToOrder ] (opened "Go to Order  A-1001 ")
                        |> Expect.equal "A-1001"
            , test "argument is the whole query when no command starts it" <|
                \_ ->
                    CommandPalette.argument [ goToOrder ] (opened "1001 go to order")
                        |> Expect.equal "1001 go to order"
            , test "argument of the words alone is empty" <|
                \_ ->
                    CommandPalette.argument [ goToOrder ] (opened "go to order")
                        |> Expect.equal ""
            , test "the longest command wins" <|
                \_ ->
                    CommandPalette.argument
                        [ goToOrder, CommandPalette.item "Go" Go |> CommandPalette.withCommand "go" ]
                        (opened "go to order 7")
                        |> Expect.equal "7"
            , test "a command must end at a word: 'go to orders' is not 'go to order' + 's'" <|
                \_ ->
                    CommandPalette.argument [ goToOrder ] (opened "go to orders")
                        |> Expect.equal "go to orders"
            ]
        , describe "the query waits for a pause in the typing"
            [ test "a typed text is not the query at once" <|
                \_ ->
                    typed "ada" (opened "")
                        |> Expect.equal (Ok "")
            , test "an emptied box is the query at once" <|
                \_ ->
                    typed "" (opened "ada")
                        |> Expect.equal (Ok "")
            , test "setQuery is the query at once, trimmed" <|
                \_ ->
                    CommandPalette.query (opened " ada ")
                        |> Expect.equal "ada"
            , test "setQuery does nothing to a closed palette, whose query stays empty" <|
                \_ ->
                    CommandPalette.init "palette"
                        |> CommandPalette.setQuery "ada"
                        |> CommandPalette.query
                        |> Expect.equal ""
            , test "closing empties the query, so a late answer is dropped" <|
                \_ ->
                    CommandPalette.close (opened "ada")
                        |> Tuple.first
                        |> CommandPalette.query
                        |> Expect.equal ""
            , test "the sections that the palette filters do not wait" <|
                \_ ->
                    let
                        state =
                            opened ""

                        afterTyping =
                            draw [ CommandPalette.sections [ CommandPalette.section "Actions" [ newOrder, goToOrder ] ] ] state
                                |> Query.find [ Selector.id "palette-input" ]
                                |> Event.simulate (Event.input "new")
                                |> Event.toResult
                    in
                    case afterTyping of
                        Ok (Palette inner) ->
                            draw [ CommandPalette.sections [ CommandPalette.section "Actions" [ newOrder, goToOrder ] ] ]
                                (Tuple.first (CommandPalette.update inner state))
                                |> Query.findAll [ role "option" ]
                                |> Query.count (Expect.equal 1)

                        _ ->
                            Expect.fail "the search box did not answer"
            ]
        , describe "remote sections in every state"
            [ test "old data says so in the heading of its group, not inside the listbox" <|
                \_ ->
                    view "order" (Remote.refreshWith (Loaded [ goToOrder ]) (Err (Remote.problem Remote.network)) (Time.millisToPosix 0))
                        |> Expect.all
                            [ Query.find [ role "listbox" ] >> Query.hasNot [ Selector.class "klar-palette__notice" ]
                            , Query.find [ Selector.id "palette-group-s1" ] >> Query.has [ Selector.text "Old data" ]
                            , Query.find [ role "status" ] >> Query.has [ Selector.text "Old data" ]
                            ]
            , test "data that is being refreshed is drawn busy" <|
                \_ ->
                    view "order" (Remote.refresh (Loaded [ goToOrder ]))
                        |> Query.find [ Selector.class "klar-refreshing" ]
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-busy" "true") ]
            , test "an empty remote section says the palette's emptyText" <|
                \_ ->
                    draw
                        [ CommandPalette.sections [ CommandPalette.remote "Orders" (Loaded []) ]
                        , CommandPalette.emptyText "Nothing here"
                        ]
                        (opened "zzz")
                        |> Query.has [ Selector.text "Nothing here" ]
            , test "a section still NotAsked once the typing has paused is left out: nothing was asked for this text" <|
                \_ ->
                    -- "go to order" is a command without its argument yet: the application asks nothing
                    view "go to order" NotAsked
                        |> Expect.all
                            [ Query.hasNot [ Selector.class "klar-skeleton" ]
                            , Query.hasNot [ Selector.text "Orders" ]
                            , Query.find [ role "status" ] >> Query.hasNot [ Selector.text "Searching" ]
                            , Query.find [ role "status" ] >> Query.has [ Selector.text "1 result" ]
                            ]
            , test "while the user is still typing, a NotAsked section shows the skeleton: the request is about to start" <|
                \_ ->
                    case typedState "ada" (opened "") of
                        Just state ->
                            draw [ CommandPalette.sections [ CommandPalette.remote "Orders" NotAsked ] ] state
                                |> Expect.all
                                    [ Query.has [ Selector.class "klar-skeleton" ]
                                    , Query.find [ role "status" ] >> Query.has [ Selector.text "Searching" ]
                                    ]

                        Nothing ->
                            Expect.fail "the search box did not answer"
            , test "an empty answer that is being refreshed is drawn busy" <|
                \_ ->
                    view "zzz" (Remote.refresh (Loaded []))
                        |> Query.find [ Selector.attribute (Html.Attributes.attribute "aria-labelledby" "palette-group-s1") ]
                        |> Expect.all
                            [ Query.has [ Selector.class "klar-refreshing" ]
                            , Query.has [ Selector.attribute (Html.Attributes.attribute "aria-busy" "true") ]
                            , Query.has [ Selector.text "No results" ]
                            ]
            , test "an empty answer whose refresh failed says Old data" <|
                \_ ->
                    view "zzz" (Remote.refreshWith (Loaded []) (Err (Remote.problem Remote.network)) (Time.millisToPosix 0))
                        |> Expect.all
                            [ Query.find [ Selector.id "palette-group-s1" ] >> Query.has [ Selector.text "Old data" ]
                            , Query.find [ role "status" ] >> Query.has [ Selector.text "Old data" ]
                            ]
            , test "withEmptyText wins over the palette's emptyText" <|
                \_ ->
                    draw
                        [ CommandPalette.sections [ CommandPalette.remote "Orders" (Loaded []) |> CommandPalette.withEmptyText "No orders found" ]
                        , CommandPalette.emptyText "Nothing here"
                        ]
                        (opened "zzz")
                        |> Query.has [ Selector.text "No orders found" ]
            ]
        , describe "items"
            [ test "withKeywords called twice keeps both sets of words" <|
                \_ ->
                    let
                        item =
                            CommandPalette.item "New order" Go
                                |> CommandPalette.withKeywords [ "create" ]
                                |> CommandPalette.withKeywords [ "register" ]

                        options text =
                            draw [ CommandPalette.sections [ CommandPalette.section "Actions" [ item ] ] ] (opened text)
                                |> Query.findAll [ role "option" ]
                    in
                    Expect.all
                        [ \_ -> options "create" |> Query.count (Expect.equal 1)
                        , \_ -> options "register" |> Query.count (Expect.equal 1)
                        ]
                        ()
            , test "the shortcut of an item is drawn by Kbd, with a spoken phrase" <|
                \_ ->
                    draw
                        [ CommandPalette.sections
                            [ CommandPalette.section "Actions"
                                [ newOrder |> CommandPalette.withShortcut (Shortcut.mod (Shortcut.char 'k')) ]
                            ]
                        ]
                        (opened "")
                        |> Query.find [ Selector.class "klar-palette__keys" ]
                        |> Query.has [ Selector.text "Control plus K" ]
            ]
        , describe "a disabled item"
            (let
                exportItem =
                    CommandPalette.item "Export the selection" Go
                        |> CommandPalette.withDisabled "Select some rows first"

                drawn =
                    draw [ CommandPalette.sections [ CommandPalette.section "Actions" [ exportItem, newOrder ] ] ] (opened "")
             in
             [ test "is shown with its reason and marked unavailable" <|
                \_ ->
                    drawn
                        |> Query.find [ Selector.id "palette-option-0" ]
                        |> Expect.all
                            [ Query.has [ Selector.attribute (Html.Attributes.attribute "aria-disabled" "true") ]
                            , Query.has [ Selector.text "Select some rows first" ]
                            ]
             , test "is never highlighted: the first item that can run is" <|
                \_ ->
                    drawn
                        |> Query.find [ Selector.id "palette-input" ]
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-activedescendant" "palette-option-1") ]
             , test "a click on it runs nothing" <|
                \_ ->
                    drawn
                        |> Query.find [ Selector.id "palette-option-0" ]
                        |> Event.simulate Event.click
                        |> Event.toResult
                        |> Expect.err
             , test "the arrow keys skip it" <|
                \_ ->
                    case
                        drawn
                            |> Query.find [ Selector.class "klar-palette__panel" ]
                            |> Event.simulate (keyDown "ArrowDown")
                            |> Event.toResult
                    of
                        Ok (Palette inner) ->
                            draw [ CommandPalette.sections [ CommandPalette.section "Actions" [ exportItem, newOrder ] ] ]
                                (Tuple.first (CommandPalette.update inner (opened "")))
                                |> Query.find [ Selector.id "palette-input" ]
                                |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-activedescendant" "palette-option-1") ]

                        _ ->
                            Expect.fail "the palette did not answer the arrow"
             ]
            )
        , describe "ranking and the keys"
            [ test "a match on the label ranks above a match on a keyword" <|
                \_ ->
                    draw
                        [ CommandPalette.sections
                            [ CommandPalette.section "Actions"
                                [ CommandPalette.item "New order" Go |> CommandPalette.withKeywords [ "invoice" ]
                                , CommandPalette.item "Invoices" Go
                                ]
                            ]
                        ]
                        (opened "invoice")
                        |> Query.find [ Selector.id "palette-option-0" ]
                        |> Query.hasNot [ Selector.text "New order" ]
            , test "the recent items show only while the query is empty" <|
                \_ ->
                    let
                        withRecent text =
                            draw [ CommandPalette.recent [ newOrder ], CommandPalette.sections [ CommandPalette.section "Actions" [ goToOrder ] ] ] (opened text)
                    in
                    Expect.all
                        [ \_ -> withRecent "" |> Query.has [ Selector.text "Recent" ]
                        , \_ -> withRecent "go" |> Query.hasNot [ Selector.text "Recent" ]
                        ]
                        ()
            , test "ArrowUp on the first item wraps around to the last" <|
                \_ ->
                    let
                        attributes =
                            [ CommandPalette.sections [ CommandPalette.section "Actions" [ newOrder, goToOrder ] ] ]
                    in
                    case
                        draw attributes (opened "")
                            |> Query.find [ Selector.class "klar-palette__panel" ]
                            |> Event.simulate (keyDown "ArrowUp")
                            |> Event.toResult
                    of
                        Ok (Palette inner) ->
                            draw attributes (Tuple.first (CommandPalette.update inner (opened "")))
                                |> Query.find [ Selector.id "palette-input" ]
                                |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-activedescendant" "palette-option-1") ]

                        _ ->
                            Expect.fail "the palette did not answer the arrow"
            ]
        , describe "focus stays in the search box"
            [ test "a press on the frame of the palette keeps focus where it is" <|
                \_ ->
                    view "" NotAsked
                        |> Query.find [ Selector.class "klar-palette__panel" ]
                        |> Event.simulate (mouseDownOn "DIV")
                        |> Event.expectPreventDefault
            , test "a press in the search box places the caret as usual" <|
                \_ ->
                    view "" NotAsked
                        |> Query.find [ Selector.class "klar-palette__panel" ]
                        |> Event.simulate (mouseDownOn "INPUT")
                        |> Event.toResult
                        |> Expect.err
            , test "the palette brings focus back when the focused element goes away" <|
                \_ ->
                    view "" NotAsked
                        |> Query.find [ Selector.class "klar-palette__panel" ]
                        |> Query.has [ Selector.class "klar-modal__guard" ]
            , test "the Enter that confirms the text of an input method runs nothing" <|
                \_ -> composingKeyRunsNothing [ ( "isComposing", Encode.bool True ) ]
            , test "nor does the Enter that Safari sends with the key code 229" <|
                \_ -> composingKeyRunsNothing [ ( "keyCode", Encode.int 229 ) ]
            , test "the footer is for the eye only" <|
                \_ ->
                    view "" NotAsked
                        |> Query.find [ Selector.class "klar-palette__footer" ]
                        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-hidden" "true") ]
            ]
        , describe "the highlight when the results change"
            (let
                -- the palette was opened and the user typed; the static
                -- section has no match, the customers come from the backend
                asked =
                    opened "lovelace"

                ada =
                    customer "Ada Lovelace"

                grace =
                    customer "Grace Hopper"

                linus =
                    customer "Linus Lovelace"
             in
             [ test "nothing is highlighted while the remote answer is loading" <|
                \_ ->
                    drawCustomers Loading asked
                        |> Query.find [ Selector.id "palette-input" ]
                        |> Query.hasNot [ Selector.attribute (Html.Attributes.attribute "aria-activedescendant" "palette-option-0") ]
             , test "a remote answer that arrives with nothing highlighted highlights its first item" <|
                \_ ->
                    drawCustomers (Loaded [ ada, grace ]) asked
                        |> Expect.all
                            [ highlighted "palette-option-0"
                            , Query.find [ Selector.id "palette-option-0" ]
                                >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-selected" "true") ]
                            ]
             , test "and Enter runs that item" <|
                \_ ->
                    drawCustomers (Loaded [ ada, grace ]) asked
                        |> pressEnter
                        |> Expect.equal (Ok (Run "Ada Lovelace"))
             , test "and Enter in the search box closes the palette" <|
                \_ ->
                    case
                        drawCustomers (Loaded [ ada, grace ]) asked
                            |> Query.find [ Selector.id "palette-input" ]
                            |> Event.simulate (keyDown "Enter")
                            |> Event.toResult
                    of
                        Ok (Palette inner) ->
                            CommandPalette.update inner asked
                                |> Tuple.first
                                |> CommandPalette.isOpen
                                |> Expect.equal False

                        _ ->
                            Expect.fail "Enter in the search box did nothing"
             , test "the item the user moved to stays highlighted when a result arrives above it" <|
                \_ ->
                    case pressKey "ArrowDown" (customerSections (Loaded [ ada, grace ])) asked of
                        Just moved ->
                            drawCustomers (Loaded [ linus, ada, grace ]) moved
                                |> Expect.all
                                    [ highlighted "palette-option-2"
                                    , pressEnter >> Expect.equal (Ok (Run "Grace Hopper"))
                                    ]

                        Nothing ->
                            Expect.fail "the palette did not answer the arrow"
             , test "the first item is highlighted when the one the user moved to goes away" <|
                \_ ->
                    case pressKey "ArrowDown" (customerSections (Loaded [ ada, grace ])) asked of
                        Just moved ->
                            drawCustomers (Loaded [ linus, ada ]) moved
                                |> Expect.all
                                    [ highlighted "palette-option-0"
                                    , pressEnter >> Expect.equal (Ok (Run "Linus Lovelace"))
                                    ]

                        Nothing ->
                            Expect.fail "the palette did not answer the arrow"
             , test "typing highlights the first match of the local items again" <|
                \_ ->
                    let
                        actions =
                            [ CommandPalette.sections
                                [ CommandPalette.section "Actions"
                                    [ CommandPalette.item "New order" (Run "New order")
                                    , CommandPalette.item "Go to orders" (Run "Go to orders")
                                    , CommandPalette.item "New customer" (Run "New customer")
                                    ]
                                ]
                            ]
                    in
                    case pressKey "ArrowDown" actions (opened "") |> Maybe.andThen (typedState "new") of
                        Just narrowed ->
                            draw actions narrowed
                                |> Expect.all
                                    [ highlighted "palette-option-0"
                                    , pressEnter >> Expect.equal (Ok (Run "New order"))
                                    ]

                        Nothing ->
                            Expect.fail "the palette did not answer the arrow or the typing"
             ]
            )
        ]


customer : String -> CommandPalette.Item Msg
customer name =
    CommandPalette.item name (Run name)


customerSections : Remote (List (CommandPalette.Item Msg)) -> List (CommandPalette.Attribute Msg)
customerSections hits =
    [ CommandPalette.sections
        [ CommandPalette.section "Actions" [ newOrder, goToOrder ]
        , CommandPalette.remote "Customers" hits
        ]
    ]


drawCustomers : Remote (List (CommandPalette.Item Msg)) -> CommandPalette.State -> Query.Single Msg
drawCustomers hits state =
    draw (customerSections hits) state


{-| The search box names this option as its `aria-activedescendant`.
-}
highlighted : String -> Query.Single Msg -> Expect.Expectation
highlighted optionId drawn =
    drawn
        |> Query.find [ Selector.id "palette-input" ]
        |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-activedescendant" optionId) ]


{-| The message of the `Enter` on the panel: the highlighted item's own.
-}
pressEnter : Query.Single Msg -> Result String Msg
pressEnter drawn =
    drawn
        |> Query.find [ Selector.class "klar-palette__panel" ]
        |> Event.simulate (keyDown "Enter")
        |> Event.toResult


{-| The state after a key on the panel of the palette drawn with these attributes.
-}
pressKey : String -> List (CommandPalette.Attribute Msg) -> CommandPalette.State -> Maybe CommandPalette.State
pressKey key attributes state =
    case
        draw attributes state
            |> Query.find [ Selector.class "klar-palette__panel" ]
            |> Event.simulate (keyDown key)
            |> Event.toResult
    of
        Ok (Palette inner) ->
            Just (Tuple.first (CommandPalette.update inner state))

        _ ->
            Nothing


draw : List (CommandPalette.Attribute Msg) -> CommandPalette.State -> Query.Single Msg
draw attributes state =
    CommandPalette.view Palette attributes state
        |> (\overlay -> Overlay.host { attributes = [], page = [], overlays = [ overlay ] })
        |> Query.fromHtml


{-| The query after the user typed this text into the search box.
-}
typed : String -> CommandPalette.State -> Result String String
typed text state =
    draw [] state
        |> Query.find [ Selector.id "palette-input" ]
        |> Event.simulate (Event.input text)
        |> Event.toResult
        |> Result.andThen
            (\msg ->
                case msg of
                    Palette inner ->
                        Ok (CommandPalette.query (Tuple.first (CommandPalette.update inner state)))

                    _ ->
                        Err "not a message of the palette"
            )


{-| The state after the user typed this text into the search box, before the
pause in the typing.
-}
typedState : String -> CommandPalette.State -> Maybe CommandPalette.State
typedState text state =
    case
        draw [] state
            |> Query.find [ Selector.id "palette-input" ]
            |> Event.simulate (Event.input text)
            |> Event.toResult
    of
        Ok (Palette inner) ->
            Just (Tuple.first (CommandPalette.update inner state))

        _ ->
            Nothing


{-| An `Enter` in the search box that belongs to the composition of an input
method: either the palette does not take it at all, or it keeps it from the
panel (which would run the item) and stays open.
-}
composingKeyRunsNothing : List ( String, Encode.Value ) -> Expect.Expectation
composingKeyRunsNothing fields =
    let
        state =
            opened "new"

        searchBox =
            draw [ CommandPalette.sections [ CommandPalette.section "Actions" [ newOrder ] ] ] state
                |> Query.find [ Selector.id "palette-input" ]

        enter =
            Event.custom "keydown"
                (Encode.object
                    ([ ( "key", Encode.string "Enter" )
                     , ( "ctrlKey", Encode.bool False )
                     , ( "metaKey", Encode.bool False )
                     , ( "shiftKey", Encode.bool False )
                     , ( "altKey", Encode.bool False )
                     ]
                        ++ fields
                    )
                )
    in
    case Event.simulate enter searchBox |> Event.toResult of
        Err _ ->
            Expect.pass

        Ok (Palette inner) ->
            Expect.all
                [ \_ -> CommandPalette.isOpen (Tuple.first (CommandPalette.update inner state)) |> Expect.equal True
                , \_ -> Event.simulate enter searchBox |> Event.expectStopPropagation
                ]
                ()

        Ok _ ->
            Expect.fail "the highlighted item ran"


keyDown : String -> ( String, Encode.Value )
keyDown key =
    Event.custom "keydown"
        (Encode.object
            [ ( "key", Encode.string key )
            , ( "ctrlKey", Encode.bool False )
            , ( "metaKey", Encode.bool False )
            , ( "shiftKey", Encode.bool False )
            , ( "altKey", Encode.bool False )
            ]
        )


mouseDownOn : String -> ( String, Encode.Value )
mouseDownOn tag =
    Event.custom "mousedown" (Encode.object [ ( "target", Encode.object [ ( "tagName", Encode.string tag ) ] ) ])
