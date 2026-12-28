module ComponentEdgesTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Chart as Chart
import Klar.CommentThread as Thread
import Klar.DataGrid as Grid
import Klar.Date as Date exposing (Date)
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.Diff as Diff
import Klar.FileDrop as FileDrop
import Klar.FilterBar as FilterBar
import Klar.Ids as Ids
import Klar.InlineEdit as InlineEdit
import Klar.Kanban as Kanban
import Klar.Locale as Locale
import Klar.MultiSelect as MultiSelect
import Klar.NotificationCenter as NotificationCenter
import Klar.Remote as Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TimeGrid as TimeGrid
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


suite : Test
suite =
    describe "Component edge cases"
        [ closingSuite
        , roleSuite
        ]


{-| Faults of the library that the closing round of the ten example applications found, a
few cases each. What needs a browser (where the focus goes, what is cut off) is in
`scripts/closing-round-browser.test.mjs`.
-}
closingSuite : Test
closingSuite =
    describe "What the closing round found"
        [ describe "InlineEdit.setValue while a refused text is open" <|
            [ test "the refused text stays in the editor" <|
                \_ -> refused conflict |> reopen |> InlineEdit.setValue "Theirs" |> shown |> Expect.equal "Mine"
            , test "the new text is what Escape goes back to" <|
                \_ -> refused conflict |> reopen |> InlineEdit.setValue "Theirs" |> key "Escape" |> InlineEdit.value |> Expect.equal "Theirs"
            , test "leaving it unchanged brings the failure back with the refused text" <|
                \_ -> refused conflict |> reopen |> InlineEdit.setValue "Theirs" |> leave |> (\s -> ( InlineEdit.isFailed s, InlineEdit.pending s )) |> Expect.equal ( True, Just "Mine" )
            , test "when the refused text turns out to be saved, there is nothing left to refuse" <|
                \_ -> refused conflict |> reopen |> InlineEdit.setValue "Mine" |> leave |> (\s -> ( InlineEdit.isFailed s, InlineEdit.isSaving s, InlineEdit.value s )) |> Expect.equal ( False, False, "Mine" )
            , test "a text nobody touched still follows the application" <|
                \_ -> InlineEdit.init "title" "Old" |> reopen |> InlineEdit.setValue "Theirs" |> shown |> Expect.equal "Theirs"
            ]
        , describe "InlineEdit after a conflict"
            [ test "cannot be sent again while the application holds the old record" <|
                \_ -> refused conflict |> tryAgain |> Expect.err
            , test "can be tried again once setValue has given the saved text" <|
                \_ -> refused conflict |> InlineEdit.setValue "Theirs" |> tryAgain |> Result.map (\s -> ( InlineEdit.isSaving s, InlineEdit.pending s )) |> Expect.equal (Ok ( True, Just "Mine" ))
            , test "also when only the version was new" <|
                \_ -> refused conflict |> InlineEdit.setValue "Old" |> tryAgain |> Result.map InlineEdit.isSaving |> Expect.equal (Ok True)
            , test "also when setValue came before failed" <|
                \_ -> sent |> InlineEdit.setValue "Theirs" |> InlineEdit.failed conflict |> tryAgain |> Result.map InlineEdit.isSaving |> Expect.equal (Ok True)
            , test "Enter on the refused text, opened again, sends it then" <|
                \_ -> refused conflict |> InlineEdit.setValue "Theirs" |> reopen |> key "Enter" |> (\s -> ( InlineEdit.isSaving s, InlineEdit.pending s )) |> Expect.equal ( True, Just "Mine" )
            , test "a second conflict asks for the saved text again" <|
                \_ -> refused conflict |> InlineEdit.setValue "Theirs" |> tryAgain |> Result.withDefault sent |> InlineEdit.failed conflict |> tryAgain |> Expect.err
            , test "a text the server found wrong stays wrong whatever setValue gives" <|
                \_ -> refused (Remote.problem Remote.validation) |> InlineEdit.setValue "Theirs" |> tryAgain |> Expect.err
            ]
        , describe "DatePicker.isEditing"
            [ test "no for a field nobody touched, with and without a date" <|
                \_ -> [ dayField, DatePicker.setValue (Date.fromIso "2026-03-02") dayField ] |> List.map DatePicker.isEditing |> Expect.equal [ False, False ]
            , test "yes for text that has not been read" <|
                \_ -> dayField |> DatePicker.setText "2" |> DatePicker.isEditing |> Expect.equal True
            , test "yes for a field just emptied, which text cannot tell from an untouched one" <|
                \_ ->
                    DatePicker.setValue (Date.fromIso "2026-03-02") dayField
                        |> DatePicker.setText ""
                        |> (\s -> ( DatePicker.text s, DatePicker.isEditing s ))
                        |> Expect.equal ( "", True )
            , test "no for an accepted date that new limits refuse" <|
                \_ ->
                    DatePicker.setValue (Date.fromIso "2026-03-02") dayField
                        |> DatePicker.setLimits (Date.fromIso "2026-04-01" |> Maybe.map (DatePicker.min >> List.singleton) |> Maybe.withDefault [])
                        |> (\s -> ( DatePicker.isValid s, DatePicker.isEditing s ))
                        |> Expect.equal ( False, False )
            ]
        , describe "DateRangePicker after a reversed period"
            [ test "the first key in the other field does not make it valid" <|
                \_ -> reversed |> typeIn "period-to" "2" |> (\s -> ( DateRangePicker.isValid s, DateRangePicker.value s )) |> Expect.equal ( False, Nothing )
            , test "nor in the same field" <|
                \_ -> reversed |> typeIn "period-from" "2" |> DateRangePicker.value |> Expect.equal Nothing
            , test "nor a text the application puts in" <|
                \_ -> reversed |> DateRangePicker.setText { from = "2026-10-01", to = "" } |> DateRangePicker.value |> Expect.equal Nothing
            , test "a whole date that puts it right does" <|
                \_ -> reversed |> typeIn "period-to" "2026-10-31" |> (\s -> ( DateRangePicker.isValid s, DateRangePicker.value s )) |> Expect.equal ( True, Just ( date 2026 10 1, date 2026 10 31 ) )
            , test "a period that is right keeps its value while the user types" <|
                \_ -> february |> typeIn "period-to" "2" |> DateRangePicker.value |> Expect.equal (Just ( date 2026 2 1, date 2026 2 28 ))
            ]
        , describe "MultiSelect.creatable when the list closes"
            [ test "a text that matches nothing is added when the focus leaves" <|
                \_ -> typing [] "sam@partner.example" |> focusLeaves [] |> outcome |> Expect.equal ( [ "sam@partner.example" ], False )
            , test "and with Tab" <|
                \_ -> typing [] "sam@partner.example" |> press [] "Tab" |> outcome |> Expect.equal ( [ "sam@partner.example" ], False )
            , test "and with a click on the field" <|
                \_ -> typing [] "sam@partner.example" |> clickField [] |> outcome |> Expect.equal ( [ "sam@partner.example" ], False )
            , test "Escape drops it" <|
                \_ -> typing [] "sam@partner.example" |> press [] "Escape" |> outcome |> Expect.equal ( [], False )
            , test "a text that only filters the options is not a new value" <|
                \_ -> typing [] "ada" |> focusLeaves [] |> outcome |> Expect.equal ( [], False )
            , test "a text that is an option chooses it" <|
                \_ -> typing [] "ada lovelace" |> focusLeaves [] |> outcome |> Expect.equal ( [ "p1" ], False )
            , test "an option chosen already stays chosen" <|
                \_ -> typing [] "ada lovelace" |> MultiSelect.setValues [ "p1" ] |> focusLeaves [] |> outcome |> Expect.equal ( [ "p1" ], False )
            , test "no more than maxSelected" <|
                \_ -> typing [ MultiSelect.maxSelected 1 ] "sam@partner.example" |> MultiSelect.setValues [ "p1" ] |> focusLeaves [ MultiSelect.maxSelected 1 ] |> outcome |> Expect.equal ( [ "p1" ], False )
            , test "with serverSearch, before the answer to it came" <|
                \_ -> typing [ MultiSelect.serverSearch ] "sam@partner.example" |> focusLeaves [ MultiSelect.serverSearch ] |> outcome |> Expect.equal ( [ "sam@partner.example" ], False )
            , test "without creatable the text is a search and nothing more" <|
                \_ -> typing [] "sam@partner.example" |> afterPlain |> outcome |> Expect.equal ( [], False )
            ]
        , describe "MultiSelect made read-only or disabled while its list is open"
            [ test "the focus goes to the field, which says that it is off but can hold the focus" <|
                \_ ->
                    typing [] ""
                        |> focusDropped [ MultiSelect.disabled True ]
                        |> guestField [ MultiSelect.disabled True ]
                        |> Query.fromHtml
                        |> Query.find [ S.id "guests" ]
                        |> Expect.all [ Query.has [ S.disabled False, S.attribute (Attr.attribute "aria-disabled" "true") ] ]
            , test "and is disabled as any other once the focus has left it" <|
                \_ ->
                    typing [] ""
                        |> focusDropped [ MultiSelect.disabled True ]
                        |> send [ MultiSelect.disabled True ] [ S.id "guests" ] (Event.custom "blur" (Encode.object []))
                        |> guestField [ MultiSelect.disabled True ]
                        |> Query.fromHtml
                        |> Query.find [ S.id "guests" ]
                        |> Query.has [ S.disabled True ]
            , test "the list is closed, also when the field is let go again" <|
                \_ -> typing [] "" |> focusDropped [ MultiSelect.readOnly True ] |> MultiSelect.isOpen |> Expect.equal False
            ]
        , describe "The buttons of a CommentThread keep the focus while they do nothing"
            (List.map
                (\( name, attributes, draft ) ->
                    test name <|
                        \_ ->
                            Thread.view (always ())
                                (Thread.onSubmit (always ()) :: attributes)
                                { label = "Discussion", ids = Ids.string, comments = Remote.Loaded [] }
                                (Thread.init "discussion" |> Thread.setDraft draft)
                                |> Query.fromHtml
                                |> Query.find [ S.tag "button", S.containing [ S.text "Post comment" ] ]
                                |> Expect.all
                                    [ Query.has [ S.disabled False, S.attribute (Attr.attribute "aria-disabled" "true") ]
                                    , Event.simulate Event.click >> Event.toResult >> Expect.err
                                    ]
                )
                [ ( "Post comment while it sends", [ Thread.sending True ], "Hello" )
                , ( "Post comment when the comment was sent and the box is empty", [], "" )
                , ( "Post comment over the limit", [ Thread.maxLength 2 ], "Hello" )
                ]
            )
        , describe "DataGrid.rejected with an empty problem"
            [ test "takes the mark away and leaves the typed text" <|
                \_ ->
                    typedNote
                        |> Grid.rejected grid [ { row = { id = "a", note = "Mine" }, column = note, problem = "Changed" } ]
                        |> Expect.all
                            [ Grid.canSave grid >> Expect.equal False
                            , Grid.rejected grid [ { row = { id = "a", note = "Mine" }, column = note, problem = "" } ]
                                >> Expect.all [ Grid.canSave grid >> Expect.equal True, Grid.problems grid >> Expect.equal [], Grid.changes grid >> List.map (.after >> .note) >> Expect.equal [ "Mine" ] ]
                            ]
            ]
        ]



-- INLINE EDIT


conflict : Problem
conflict =
    Remote.problem Remote.conflict


edit : List Selector -> ( String, Encode.Value ) -> InlineEdit.State -> Result String InlineEdit.State
edit selectors event state =
    InlineEdit.view identity [] state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (InlineEdit.update msg state))


reopen : InlineEdit.State -> InlineEdit.State
reopen state =
    edit [ S.class "klar-inline-edit__display" ] Event.click state |> Result.withDefault state


key : String -> InlineEdit.State -> InlineEdit.State
key name state =
    edit [ S.tag "input" ] (keydown name) state |> Result.withDefault state


leave : InlineEdit.State -> InlineEdit.State
leave state =
    edit [ S.tag "input" ] (Event.custom "blur" (Encode.object [])) state |> Result.withDefault state


tryAgain : InlineEdit.State -> Result String InlineEdit.State
tryAgain =
    edit [ S.tag "button", S.containing [ S.text "Try again" ] ] Event.click


{-| "Mine" on its way to the server, over "Old".
-}
sent : InlineEdit.State
sent =
    let
        opened =
            InlineEdit.init "title" "Old" |> reopen
    in
    edit [ S.tag "input" ] (Event.input "Mine") opened |> Result.withDefault opened |> key "Enter"


refused : Problem -> InlineEdit.State
refused problem =
    InlineEdit.failed problem sent


{-| The text in the editor.
-}
shown : InlineEdit.State -> String
shown state =
    [ "Mine", "Theirs", "Old" ]
        |> List.filter
            (\text ->
                InlineEdit.view identity [] state
                    |> Query.fromHtml
                    |> Query.has [ S.tag "input", S.attribute (Attr.value text) ]
                    |> (==) Expect.pass
            )
        |> String.join ","


keydown : String -> ( String, Encode.Value )
keydown name =
    Event.custom "keydown"
        (Encode.object
            (( "key", Encode.string name )
                :: List.map (\modifier -> ( modifier, Encode.bool False )) [ "ctrlKey", "metaKey", "shiftKey", "altKey" ]
            )
        )



-- DATE RANGE PICKER


date : Int -> Int -> Int -> Date
date year month dayOfMonth =
    Date.fromParts year month dayOfMonth |> Maybe.withDefault (Date.fromEpochDay 0)


february : DateRangePicker.State
february =
    DateRangePicker.init "period" |> DateRangePicker.setValue (Just ( date 2026 2 1, date 2026 2 28 ))


{-| 1 October typed as the start of a period that ends in February.
-}
reversed : DateRangePicker.State
reversed =
    february |> typeIn "period-from" "2026-10-01"


typeIn : String -> String -> DateRangePicker.State -> DateRangePicker.State
typeIn id text state =
    DateRangePicker.view identity [ DateRangePicker.label "Period" ] state
        |> Query.fromHtml
        |> Query.find [ S.id id ]
        |> Event.simulate (Event.input text)
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (DateRangePicker.update msg state))
        |> Result.withDefault state



-- MULTI SELECT


guestField : List (MultiSelect.Attribute String (MultiSelect.Msg String)) -> MultiSelect.State String -> Html (MultiSelect.Msg String)
guestField attributes =
    MultiSelect.view identity
        ([ MultiSelect.label "Guests"
         , MultiSelect.options [ Select.option "p1" "Ada Lovelace", Select.option "p2" "Grace Hopper" ]
         , MultiSelect.creatable identity
         ]
            ++ attributes
        )


send : List (MultiSelect.Attribute String (MultiSelect.Msg String)) -> List Selector -> ( String, Encode.Value ) -> MultiSelect.State String -> MultiSelect.State String
send attributes selectors event state =
    guestField attributes state
        |> Query.fromHtml
        |> Query.find selectors
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (MultiSelect.update msg state))
        |> Result.withDefault state


typing : List (MultiSelect.Attribute String (MultiSelect.Msg String)) -> String -> MultiSelect.State String
typing attributes text =
    MultiSelect.init "guests" |> MultiSelect.open |> Tuple.first |> send attributes [ S.class "klar-select__search-input" ] (Event.input text)


press : List (MultiSelect.Attribute String (MultiSelect.Msg String)) -> String -> MultiSelect.State String -> MultiSelect.State String
press attributes name =
    send attributes [ S.class "klar-select__search-input" ] (keydown name)


focusLeaves : List (MultiSelect.Attribute String (MultiSelect.Msg String)) -> MultiSelect.State String -> MultiSelect.State String
focusLeaves attributes =
    send attributes [ S.id "guests-anchor" ] (Event.custom "focusout" (Encode.object [ ( "relatedTarget", Encode.null ) ]))


clickField : List (MultiSelect.Attribute String (MultiSelect.Msg String)) -> MultiSelect.State String -> MultiSelect.State String
clickField attributes =
    send attributes [ S.class "klar-select__control" ] ( "click", Encode.object [ ( "target", Encode.object [ ( "id", Encode.string "guests" ), ( "className", Encode.string "" ), ( "parentElement", Encode.null ) ] ) ] )


{-| The focus leaves a field that takes only its options.
-}
afterPlain : MultiSelect.State String -> MultiSelect.State String
afterPlain state =
    MultiSelect.view identity [ MultiSelect.label "Guests", MultiSelect.options [ Select.option "p1" "Ada Lovelace" ] ] state
        |> Query.fromHtml
        |> Query.find [ S.id "guests-anchor" ]
        |> Event.simulate (Event.custom "focusout" (Encode.object [ ( "relatedTarget", Encode.null ) ]))
        |> Event.toResult
        |> Result.map (\msg -> Tuple.first (MultiSelect.update msg state))
        |> Result.withDefault state


{-| The watch of the field finds that its list went away with the focus.
-}
focusDropped : List (MultiSelect.Attribute String (MultiSelect.Msg String)) -> MultiSelect.State String -> MultiSelect.State String
focusDropped attributes =
    send attributes [ S.class "klar-modal__guard" ] (Event.custom "animationstart" (Encode.object [ ( "animationName", Encode.string "klar-focus-lost" ) ]))


outcome : MultiSelect.State String -> ( List String, Bool )
outcome state =
    ( MultiSelect.values state, MultiSelect.isOpen state )



-- DATE PICKER


dayField : DatePicker.State
dayField =
    DatePicker.init "day"



-- DATA GRID


type alias Row =
    { id : String, note : String }


note : Grid.ColumnId
note =
    Grid.columnId "note"


grid : List (Grid.Attribute String Row Grid.Msg)
grid =
    [ Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded [ { id = "a", note = "" } ])
    , Grid.columns [ Grid.text note { header = "Note", get = .note, set = \v r -> { r | note = v } } ]
    ]


typedNote : Grid.State String
typedNote =
    Grid.init "sheet" |> Grid.setCells grid [ { id = "a", column = note, text = "Mine" } ]


{-| Small faults that the role test of the ten example applications found, one case each.
-}
roleSuite : Test
roleSuite =
    describe "What the role test found"
        [ describe "FilterBar.matchCount"
            [ test "one row is one match" <|
                \_ -> count [ FilterBar.matchCount (Remote.Loaded 1) ] |> Expect.all [ Query.has [ S.text " match" ], Query.hasNot [ S.text " matches" ] ]
            , test "none and several are matches" <|
                \_ ->
                    Expect.all
                        [ \_ -> count [ FilterBar.matchCount (Remote.Loaded 0) ] |> Query.has [ S.text " matches" ]
                        , \_ -> count [ FilterBar.matchCount (Remote.Loaded 2) ] |> Query.has [ S.text " matches" ]
                        ]
                        ()
            , test "of a total, the total decides" <|
                \_ -> count [ FilterBar.matchCount (Remote.Loaded 1), FilterBar.totalCount 3000 ] |> Query.has [ S.text " of 3,000 matches" ]
            , test "in Norwegian the word is the same" <|
                \_ -> count [ FilterBar.matchCount (Remote.Loaded 1), FilterBar.settings (Settings.withLocale Locale.nb Settings.default) ] |> Query.has [ S.text " treff" ]
            ]
        , describe "Kanban.disabled"
            [ test "a board nobody can move cards on does not tell how to move them" <|
                \_ -> board True |> Expect.all [ Query.hasNot [ S.text howTo ], Query.has [ S.text "Cards cannot be moved now." ] ]
            , test "a movable board does" <|
                \_ -> board False |> Query.has [ S.text howTo ]
            ]
        , describe "The help of a TimeGrid"
            [ test "does not promise Enter without onOpen" <|
                \_ -> roleGrid [] |> Expect.all [ Query.hasNot [ S.text "Enter opens" ], Query.has [ S.text "Enter starts a new event" ] ]
            , test "says it with onOpen" <|
                \_ -> roleGrid [ TimeGrid.onOpen Open ] |> Query.has [ S.text "Enter opens, Space picks one up" ]
            , test "a read-only roleGrid promises neither" <|
                \_ ->
                    roleGrid [ TimeGrid.readOnly True ]
                        |> Expect.all
                            [ Query.hasNot [ S.text "Enter opens" ], Query.hasNot [ S.text "Enter starts" ], Query.hasNot [ S.text "Space picks" ] ]
            ]
        , describe "Diff.lines of two texts without a last line end"
            [ test "says so, as for a file" <|
                \_ -> diffOf "A\nB" "B\nA" |> Query.has [ S.text noNewline ]
            , test "says nothing when the application ends both, as the docs of lines tell" <|
                \_ -> diffOf "A\nB\n" "B\nA\n" |> Query.hasNot [ S.text noNewline ]
            ]
        , describe "The axis of Chart.dates"
            [ test "has the year when the dates are years apart" <|
                \_ -> dates [ day 2021 7 10, day 2024 4 13 ] |> Query.has [ S.text "2021-07-10" ]
            , test "is short within a year" <|
                \_ -> dates [ day 2024 4 12, day 2024 4 13 ] |> Query.has [ S.text "12 Apr" ]
            ]
        , test "NotificationCenter: the button that marks all as read keeps the focus when it is done" <|
            \_ ->
                NotificationCenter.view [ NotificationCenter.onReadAll identity ] { label = "Notifications", ids = Ids.string, items = Remote.Loaded [ NotificationCenter.notification { id = "a", title = "Paid", body = "", at = Time.millisToPosix 0, unread = False } ] }
                    |> Query.fromHtml
                    |> Query.find [ S.tag "button", S.containing [ S.text "Mark loaded as read" ] ]
                    |> Expect.all [ Query.has [ S.attribute (Attr.attribute "aria-disabled" "true") ], Query.has [ S.disabled False ] ]
        , describe "UploadQueue with a refused file beside accepted ones"
            [ test "the refused files alone come in a second message, which the first makes void" <|
                \_ ->
                    let
                        ( fromField, fromZone ) =
                            choose [ good, bad ] (FileDrop.init "files")

                        once =
                            FileDrop.init "files" |> after fromField
                    in
                    Expect.all
                        [ \_ -> FileDrop.values once |> Expect.equal [ good ]
                        , \_ -> FileDrop.rejected once |> List.map Tuple.first |> Expect.equal [ bad ]
                        , \_ -> once |> after fromZone |> Expect.equal once
                        , \_ -> FileDrop.init "files" |> after fromZone |> FileDrop.values |> Expect.equal []
                        , \_ -> FileDrop.init "files" |> after fromZone |> FileDrop.rejected |> List.map Tuple.first |> Expect.equal [ bad ]
                        ]
                        ()
            , test "a choice with nothing to set aside is one message" <|
                \_ ->
                    Expect.all
                        [ \_ -> choose [ good ] (FileDrop.init "files") |> Tuple.second |> Expect.err
                        , \_ -> choose [ bad ] (FileDrop.init "files") |> Tuple.second |> Expect.err
                        ]
                        ()
            , test "a refused file that is chosen again is judged again, in its old place" <|
                \_ ->
                    let
                        chosen =
                            FileDrop.init "files" |> after (choose [ bad ] (FileDrop.init "files") |> Tuple.first)
                    in
                    chosen
                        |> after (choose [ bad ] chosen |> Tuple.first)
                        |> FileDrop.rejected
                        |> List.map (Tuple.mapSecond FileDrop.isWrongType)
                        |> Expect.equal [ ( bad, True ) ]
            ]
        ]


howTo : String
howTo =
    "Choose a move button. Arrow keys choose a stage and position; Enter confirms, Escape or Tab cancels. Destination controls also work with a pointer."


count : List (FilterBar.Attribute String ()) -> Query.Single ()
count attributes =
    FilterBar.view (always ()) (FilterBar.fields [ Rule.textField "name" "Name" identity ] :: attributes) (FilterBar.init "filters")
        |> Query.fromHtml
        |> Query.find [ S.class "klar-rule-count" ]


board : Bool -> Query.Single ()
board disabled =
    Kanban.view (always ())
        [ Kanban.disabled disabled ]
        { label = "Orders"
        , columns = Remote.Loaded [ Kanban.column "new" "New" [ "Order 1" ] ]
        , columnIds = Ids.string
        , cardIds = Ids.string
        , cardId = identity
        , title = identity
        , content = always (Html.text "")
        }
        (Kanban.init "board")
        |> Query.fromHtml
        |> Query.find [ S.id "board-help" ]


good : FileDrop.FileInfo
good =
    { name = "door.png", size = 1200, mime = "image/png" }


bad : FileDrop.FileInfo
bad =
    { name = "notes.txt", size = 12, mime = "text/plain" }


{-| The two messages of one choice: the input's own, and the one its wrapper sends as the event bubbles.
-}
choose : List FileDrop.FileInfo -> FileDrop.State -> ( Result String FileDrop.Msg, Result String FileDrop.Msg )
choose incoming state =
    let
        html =
            FileDrop.view identity [ FileDrop.multiple, FileDrop.accept [ "image/*" ] ] state |> Query.fromHtml

        file info =
            Encode.object [ ( "name", Encode.string info.name ), ( "size", Encode.int info.size ), ( "type", Encode.string info.mime ) ]

        event =
            Event.custom "change" (Encode.object [ ( "target", Encode.object [ ( "files", Encode.list file incoming ) ] ) ])
    in
    ( html |> Query.find [ S.tag "input" ] |> Event.simulate event |> Event.toResult
    , html |> Query.find [ S.class "klar-filedrop" ] |> Event.simulate event |> Event.toResult
    )


after : Result String FileDrop.Msg -> FileDrop.State -> FileDrop.State
after sentEvent state =
    case sentEvent of
        Ok message ->
            FileDrop.update message state |> Tuple.first

        Err _ ->
            state


type GridMsg
    = Open String
    | Inside TimeGrid.Msg


roleGrid : List (TimeGrid.Attribute String GridMsg) -> Query.Single GridMsg
roleGrid attributes =
    TimeGrid.init "roleGrid"
        |> TimeGrid.showDate (day 2024 4 12)
        |> TimeGrid.view Inside attributes
        |> Query.fromHtml


noNewline : String
noNewline =
    "No newline at end of file"


diffOf : String -> String -> Query.Single msg
diffOf old new =
    Diff.viewStatic [] (Diff.lines [] old new) |> Query.fromHtml


dates : List Date -> Query.Single msg
dates days =
    Chart.line [ Chart.dates days ] [ Chart.series "Level" (List.map (Date.toEpochDay >> toFloat) days) ]
        |> Query.fromHtml
        |> Query.find [ S.class "klar-chart__x" ]


day : Int -> Int -> Int -> Date
day year month number =
    Date.fromParts year month number |> Maybe.withDefault (Date.fromEpochDay 0)
