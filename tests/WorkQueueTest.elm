module WorkQueueTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut
import Klar.Theme exposing (Tone(..))
import Klar.WorkQueue as Queue
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S


type alias Order =
    { id : String, number : String, customer : String, sla : String }


orders : List Order
orders =
    [ { id = "1", number = "Order 1001", customer = "Ada", sla = "SLA 2 h" }
    , { id = "2", number = "Order 1002", customer = "Grace", sla = "Overdue" }
    ]


type Msg
    = QueueMsg Queue.Msg
    | Open String
    | Assign String
    | AssignShifted String
    | Moved String
    | Closed String
    | LoadMore


queueOf : List Order -> List (Queue.Attribute Order String Msg) -> Queue.State -> Html Msg
queueOf records attributes state =
    Queue.view QueueMsg
        attributes
        { label = "Orders"
        , items = Remote.Loaded records
        , ids = Ids.string
        , id = .id
        , title = .number
        , summary = .customer
        , detail = .number >> Html.text
        }
        state


queue : List (Queue.Attribute Order String Msg) -> Queue.State -> Html Msg
queue =
    queueOf orders


selectedFirst : Queue.State
selectedFirst =
    Queue.init "q" |> Queue.setSelected Ids.string (Just "1")


type alias Press =
    { key : String, code : String, ctrl : Bool, meta : Bool, shift : Bool }


plain : String -> Press
plain key =
    { key = key, code = "", ctrl = False, meta = False, shift = False }


event : Press -> Encode.Value
event p =
    Encode.object
        [ ( "key", Encode.string p.key )
        , ( "code", Encode.string p.code )
        , ( "ctrlKey", Encode.bool p.ctrl )
        , ( "metaKey", Encode.bool p.meta )
        , ( "shiftKey", Encode.bool p.shift )
        , ( "altKey", Encode.bool False )
        ]


facts : Order -> List { text : String, tone : Maybe Tone }
facts order =
    [ { text = order.sla, tone = Just Danger }, { text = "4 d", tone = Nothing } ]


keys : List { keys : Shortcut.Keys, label : String, onPress : String -> Msg }
keys =
    [ { keys = Shortcut.enter, label = "Open", onPress = Open }
    , { keys = Shortcut.char 'a', label = "Assign to me", onPress = Assign }
    , { keys = Shortcut.shift (Shortcut.char 'a'), label = "Assign shifted", onPress = AssignShifted }
    , { keys = Shortcut.mod (Shortcut.shift (Shortcut.char 'm')), label = "Move", onPress = Moved }
    , { keys = Shortcut.down, label = "Reserved", onPress = Moved }
    , { keys = Shortcut.escape, label = "Escape reserved", onPress = Closed }
    , { keys = Shortcut.space, label = "Space reserved", onPress = Closed }
    , { keys = Shortcut.sequence [ Shortcut.char 'g', Shortcut.char 'o' ], label = "Sequence", onPress = Moved }
    , { keys = Shortcut.enter, label = "Open twice", onPress = Closed }
    ]


row : String -> List (Queue.Attribute Order String Msg) -> Queue.State -> Query.Single Msg
row itemId attributes state =
    queue attributes state |> Query.fromHtml |> Query.find [ S.id itemId ]


pressOn : String -> Press -> List (Queue.Attribute Order String Msg) -> Result String Msg
pressOn itemId p attributes =
    row itemId attributes selectedFirst
        |> Event.simulate (Event.custom "keydown" (event p))
        |> Event.toResult


{-| No message of the application: nothing, or one of the queue's own (it remembers a
character it does not use, which can start a shortcut of two keys).
-}
notOfTheApplication : Result String Msg -> Expect.Expectation
notOfTheApplication result =
    case result of
        Ok (QueueMsg _) ->
            Expect.pass

        Ok msg ->
            Expect.fail ("sent " ++ Debug.toString msg)

        Err _ ->
            Expect.pass


aria : String -> String -> S.Selector
aria name value =
    S.attribute (Html.Attributes.attribute name value)


suite : Test
suite =
    describe "Klar.WorkQueue"
        [ describe "meta"
            [ test "draws the facts at the end of every row, a toned one as a status" <|
                \_ ->
                    row "q-item-2" [ Queue.meta facts ] selectedFirst
                        |> Query.find [ S.id "q-meta-2" ]
                        |> Expect.all
                            [ Query.has [ S.class "klar-work-queue__meta" ]
                            , Query.has [ S.containing [ S.class "klar-status--danger", S.containing [ S.text "Overdue" ] ] ]
                            , Query.has [ S.containing [ S.class "klar-work-queue__fact", S.text "4 d" ] ]
                            ]
            , test "a row with facts has the modifier for the second column" <|
                \_ ->
                    row "q-item-1" [ Queue.meta facts ] selectedFirst
                        |> Query.has [ S.class "klar-work-queue__item--meta" ]
            , test "the row is named by its title and described by summary and facts" <|
                \_ ->
                    row "q-item-1" [ Queue.meta facts ] selectedFirst
                        |> Query.has [ aria "aria-labelledby" "q-title-1", aria "aria-describedby" "q-summary-1 q-meta-1" ]
            , test "the ids the row refers to exist" <|
                \_ ->
                    row "q-item-1" [ Queue.meta facts ] selectedFirst
                        |> Expect.all
                            [ Query.has [ S.containing [ S.id "q-title-1", S.text "Order 1001" ] ]
                            , Query.has [ S.containing [ S.id "q-summary-1", S.text "Ada" ] ]
                            , Query.has [ S.containing [ S.id "q-meta-1", S.containing [ S.text "SLA 2 h" ] ] ]
                            ]
            , test "without meta there is no meta part, no modifier and no reference to one" <|
                \_ ->
                    row "q-item-1" [] selectedFirst
                        |> Expect.all
                            [ Query.hasNot [ S.containing [ S.class "klar-work-queue__meta" ] ]
                            , Query.hasNot [ S.class "klar-work-queue__item--meta" ]
                            , Query.has [ aria "aria-describedby" "q-summary-1" ]
                            ]
            , test "an empty list draws no part" <|
                \_ ->
                    row "q-item-1" [ Queue.meta (always []) ] selectedFirst
                        |> Query.hasNot [ S.containing [ S.class "klar-work-queue__meta" ] ]
            , test "search matches the facts" <|
                \_ ->
                    searching "overdue" (Queue.init "q") <|
                        \searched ->
                            queue [ Queue.searchable, Queue.meta facts ] searched
                                |> Query.fromHtml
                                |> Query.findAll [ S.class "klar-work-queue__item" ]
                                |> Query.count (Expect.equal 1)
            , test "ids of keys that look like parts stay unique" <|
                \_ ->
                    queueOf
                        [ { id = "a", number = "A", customer = "Ada", sla = "x" }
                        , { id = "a-title", number = "B", customer = "Bo", sla = "y" }
                        , { id = "title-a", number = "C", customer = "Cy", sla = "z" }
                        ]
                        [ Queue.meta facts ]
                        (Queue.init "q")
                        |> Query.fromHtml
                        |> Expect.all
                            (List.map (\id -> Query.findAll [ S.id id ] >> Query.count (Expect.equal 1))
                                [ "q-item-a", "q-title-a", "q-summary-a", "q-meta-a", "q-item-a-title", "q-title-a-title", "q-item-title-a", "q-title-title-a" ]
                            )
            ]
        , describe "onKey"
            [ test "Enter on the selected row sends the first binding's message" <|
                \_ ->
                    pressOn "q-item-1" (plain "Enter") [ Queue.onKey keys ] |> Expect.equal (Ok (Open "1"))
            , test "a letter on the selected row sends its message" <|
                \_ ->
                    pressOn "q-item-1" (plain "a") [ Queue.onKey keys ] |> Expect.equal (Ok (Assign "1"))
            , test "with Caps Lock a letter is still the letter, not Shift and the letter" <|
                \_ ->
                    pressOn "q-item-1" (plain "A") [ Queue.onKey keys ] |> Expect.equal (Ok (Assign "1"))
            , test "Shift and a letter is the shifted binding" <|
                \_ ->
                    pressOn "q-item-1" { key = "A", code = "KeyA", ctrl = False, meta = False, shift = True } [ Queue.onKey keys ]
                        |> Expect.equal (Ok (AssignShifted "1"))
            , test "Ctrl, Shift and a letter match mod and shift" <|
                \_ ->
                    pressOn "q-item-1" { key = "M", code = "KeyM", ctrl = True, meta = False, shift = True } [ Queue.onKey keys ]
                        |> Expect.equal (Ok (Moved "1"))
            , test "Cmd (metaKey) fires a mod binding" <|
                \_ ->
                    pressOn "q-item-1" { key = "m", code = "KeyM", ctrl = False, meta = True, shift = True } [ Queue.onKey keys ]
                        |> Expect.equal (Ok (Moved "1"))
            , test "mod with a letter is found by the place of its key on another layout" <|
                \_ ->
                    pressOn "q-item-1" { key = "ь", code = "KeyM", ctrl = True, meta = False, shift = True } [ Queue.onKey keys ]
                        |> Expect.equal (Ok (Moved "1"))
            , test "a row that is not selected does not take the application's keys" <|
                \_ ->
                    pressOn "q-item-2" (plain "a") [ Queue.onKey keys ] |> notOfTheApplication
            , test "Escape and Space are reserved" <|
                \_ ->
                    Expect.all
                        [ \_ -> pressOn "q-item-1" (plain "Escape") [ Queue.onKey keys ] |> Expect.err
                        , \_ -> pressOn "q-item-1" (plain " ") [ Queue.onKey keys ] |> Expect.err
                        ]
                        ()
            , test "a reserved key keeps moving through the queue" <|
                \_ ->
                    pressOn "q-item-1" (plain "ArrowDown") [ Queue.onKey keys ]
                        |> Result.map
                            (\msg ->
                                case msg of
                                    QueueMsg inner ->
                                        Queue.update inner selectedFirst |> Tuple.first |> Queue.selected Ids.string

                                    _ ->
                                        Nothing
                            )
                        |> Expect.equal (Ok (Just "2"))
            , test "j with Caps Lock moves too" <|
                \_ ->
                    pressOn "q-item-1" (plain "J") []
                        |> Result.map
                            (\msg ->
                                case msg of
                                    QueueMsg inner ->
                                        Queue.update inner selectedFirst |> Tuple.first |> Queue.selected Ids.string

                                    _ ->
                                        Nothing
                            )
                        |> Expect.equal (Ok (Just "2"))
            , test "aria-keyshortcuts lists each usable key once, without reserved keys and sequences" <|
                \_ ->
                    row "q-item-1" [ Queue.onKey keys ] selectedFirst
                        |> Query.has [ aria "aria-keyshortcuts" "Enter A Shift+A Control+Shift+M" ]
            , test "aria-keyshortcuts names Meta on a Mac" <|
                \_ ->
                    row "q-item-1" [ Queue.onKey keys, Queue.settings (Settings.withPlatform Settings.mac Settings.default) ] selectedFirst
                        |> Query.has [ aria "aria-keyshortcuts" "Enter A Shift+A Meta+Shift+M" ]
            , test "aria-keyshortcuts names Shift+Enter and Space" <|
                \_ ->
                    row "q-item-1"
                        [ Queue.onKey
                            [ { keys = Shortcut.shift Shortcut.enter, label = "Open in new pane", onPress = Open }
                            , { keys = Shortcut.shift Shortcut.space, label = "Peek", onPress = Open }
                            ]
                        ]
                        selectedFirst
                        |> Query.has [ aria "aria-keyshortcuts" "Shift+Enter Shift+Space" ]
            , test "Shift+Enter fires its binding" <|
                \_ ->
                    pressOn "q-item-1"
                        { key = "Enter", code = "Enter", ctrl = False, meta = False, shift = True }
                        [ Queue.onKey [ { keys = Shortcut.shift Shortcut.enter, label = "Open in new pane", onPress = Open } ] ]
                        |> Expect.equal (Ok (Open "1"))
            , test "a row that is not selected has no aria-keyshortcuts" <|
                \_ ->
                    row "q-item-2" [ Queue.onKey keys ] selectedFirst
                        |> Query.hasNot [ aria "aria-keyshortcuts" "Enter A Shift+A Control+Shift+M" ]
            , test "the help line lists the usable keys with their labels once" <|
                \_ ->
                    queue [ Queue.onKey keys ] selectedFirst
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-work-queue__help" ]
                        |> Expect.all
                            [ Query.has [ S.containing [ S.text "Open" ], S.containing [ S.text "Assign to me" ] ]
                            , Query.hasNot [ S.containing [ S.text "Reserved" ] ]
                            , Query.hasNot [ S.containing [ S.text "Sequence" ] ]
                            , Query.hasNot [ S.containing [ S.text "Open twice" ] ]
                            ]
            , test "with no row selected the keys are not listed" <|
                \_ ->
                    queue [ Queue.onKey keys ] (Queue.init "q")
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-work-queue__help" ]
                        |> Query.hasNot [ S.containing [ S.text "Assign to me" ] ]
            , test "a selected row hidden by search takes no keys and lists none" <|
                \_ ->
                    searching "grace" selectedFirst <|
                        \searched ->
                            let
                                html =
                                    queue [ Queue.searchable, Queue.onKey keys ] searched |> Query.fromHtml
                            in
                            Expect.all
                                [ \_ -> html |> Query.find [ S.class "klar-work-queue__help" ] |> Query.hasNot [ S.containing [ S.text "Assign to me" ] ]
                                , \_ -> html |> Query.findAll [ aria "aria-keyshortcuts" "Enter A Shift+A Control+Shift+M" ] |> Query.count (Expect.equal 0)
                                , \_ -> html |> Query.findAll [ S.class "klar-work-queue__item" ] |> Query.count (Expect.equal 1)
                                , \_ -> html |> Query.find [ S.id "q-item-2" ] |> Event.simulate (Event.custom "keydown" (event (plain "a"))) |> Event.toResult |> notOfTheApplication
                                ]
                                ()
            , test "the built-in help stays in Norwegian with keys" <|
                \_ ->
                    queue [ Queue.onKey keys, Queue.settings (Settings.withLocale Locale.nb Settings.default) ] selectedFirst
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-work-queue__help" ]
                        |> Query.has [ S.containing [ S.text "Tab for detaljer" ], S.containing [ S.text "Assign to me" ] ]
            ]
        , describe "paging"
            [ test "without a total the status counts the loaded records" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore ] selectedFirst
                        |> status
                        |> Query.has [ S.text "2 of 2 loaded" ]
            , test "with a total the status adds it" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore, Queue.totalCount 1340 ] selectedFirst
                        |> status
                        |> Query.has [ S.text "2 of 2 loaded · 1,340 in queue" ]
            , test "and in Norwegian, with the Norwegian number format" <|
                \_ ->
                    queue [ Queue.totalCount 1340, Queue.settings (Settings.withLocale Locale.nb Settings.default) ] selectedFirst
                        |> status
                        |> Query.has [ S.text "2 av 2 innlastet · 1\u{00A0}340 i køen" ]
            , test "Load more sends its message while records are missing" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore, Queue.totalCount 40 ] selectedFirst
                        |> Query.fromHtml
                        |> Query.find [ S.tag "button", S.containing [ S.text "Load more" ] ]
                        |> Event.simulate Event.click
                        |> Event.toResult
                        |> Expect.equal (Ok LoadMore)
            , test "while a page is on its way (loadingMore) Load more is busy and ignores a second press" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore, Queue.loadingMore True, Queue.totalCount 40 ] selectedFirst
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-workbench__more" ]
                        |> Query.find [ S.tag "button" ]
                        |> Expect.all
                            [ Query.has [ S.text "Load more", aria "aria-busy" "true", aria "aria-disabled" "true" ]
                            , Query.hasNot [ S.attribute (Html.Attributes.disabled True) ]
                            , Event.simulate Event.click >> Event.toResult >> Expect.err
                            ]
            , test "without loadingMore Load more is pressable, the same button" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore, Queue.loadingMore False, Queue.totalCount 40 ] selectedFirst
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-workbench__more" ]
                        |> Query.find [ S.tag "button" ]
                        |> Expect.all
                            [ Query.hasNot [ aria "aria-busy" "true" ]
                            , Query.hasNot [ aria "aria-disabled" "true" ]
                            , Event.simulate Event.click >> Event.toResult >> Expect.equal (Ok LoadMore)
                            ]
            , test "the Load more of an empty first page is busy too while loadingMore" <|
                \_ ->
                    queueOf [] [ Queue.onLoadMore LoadMore, Queue.loadingMore True, Queue.totalCount 5 ] (Queue.init "q")
                        |> Query.fromHtml
                        |> Query.find [ S.tag "button", S.containing [ S.text "Load more" ] ]
                        |> Expect.all
                            [ Query.has [ aria "aria-busy" "true", aria "aria-disabled" "true" ]
                            , Event.simulate Event.click >> Event.toResult >> Expect.err
                            ]
            , test "once the total is loaded the button stays, unavailable, so focus on it survives" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore, Queue.totalCount 2 ] selectedFirst
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-workbench__more" ]
                        |> Query.find [ S.tag "button" ]
                        |> Expect.all
                            [ Query.has [ S.text "All loaded", aria "aria-disabled" "true" ]
                            , Query.hasNot [ S.attribute (Html.Attributes.disabled True) ]
                            , Event.simulate Event.click >> Event.toResult >> Expect.err
                            ]
            , test "the button is the same element before and after the last page" <|
                \_ ->
                    Expect.all
                        (List.map
                            (\count _ ->
                                queue [ Queue.onLoadMore LoadMore, Queue.totalCount count ] selectedFirst
                                    |> Query.fromHtml
                                    |> Query.findAll [ S.class "klar-workbench__more", S.containing [ S.tag "button" ] ]
                                    |> Query.count (Expect.equal 1)
                            )
                            [ 40, 2 ]
                        )
                        ()
            , test "All loaded in Norwegian" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore, Queue.totalCount 2, Queue.settings (Settings.withLocale Locale.nb Settings.default) ] selectedFirst
                        |> Query.fromHtml
                        |> Query.find [ S.class "klar-workbench__more" ]
                        |> Query.has [ S.text "Alt er lastet inn" ]
            , test "a total below the loaded count is ignored" <|
                \_ ->
                    queue [ Queue.onLoadMore LoadMore, Queue.totalCount 1 ] selectedFirst
                        |> Expect.all
                            [ status >> Query.hasNot [ S.containing [ S.text "in queue" ] ]
                            , Query.fromHtml >> Query.has [ S.containing [ S.text "Load more" ] ]
                            ]
            , test "an empty queue with a zero total offers no Load more" <|
                \_ ->
                    queueOf [] [ Queue.onLoadMore LoadMore, Queue.totalCount 0 ] (Queue.init "q")
                        |> Query.fromHtml
                        |> Query.hasNot [ S.containing [ S.text "Load more" ] ]
            , test "an empty queue with records on the server offers Load more" <|
                \_ ->
                    queueOf [] [ Queue.onLoadMore LoadMore, Queue.totalCount 5 ] (Queue.init "q")
                        |> Query.fromHtml
                        |> Query.has [ S.containing [ S.text "Load more" ] ]
            ]
        ]


{-| The visible status above the list.
-}
status : Html Msg -> Query.Single Msg
status html =
    html
        |> Query.fromHtml
        |> Query.find [ S.class "klar-workbench__bar" ]
        |> Query.find [ aria "role" "status" ]


{-| The search message, taken from the search field as a person would type.
-}
searchMsg : String -> Result String Queue.Msg
searchMsg text =
    Queue.view identity
        [ Queue.searchable ]
        { label = "Orders", items = Remote.Loaded orders, ids = Ids.string, id = .id, title = .number, summary = .customer, detail = always (Html.text "") }
        (Queue.init "q")
        |> Query.fromHtml
        |> Query.find [ S.tag "input" ]
        |> Event.simulate (Event.input text)
        |> Event.toResult


{-| The queue state after typing this search text into it.
-}
searching : String -> Queue.State -> (Queue.State -> Expect.Expectation) -> Expect.Expectation
searching text state expectation =
    case searchMsg text of
        Ok msg ->
            expectation (Queue.update msg state |> Tuple.first)

        Err problem ->
            Expect.fail problem
