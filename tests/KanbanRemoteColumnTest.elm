module KanbanRemoteColumnTest exposing (suite)

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids exposing (Ids)
import Klar.Kanban as Kanban
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)
import Time


type CardId
    = CardId Int


type StageId
    = Todo
    | Doing
    | Done


type alias Card =
    { id : CardId, title : String }


type Msg
    = BoardMsg Kanban.Msg
    | Reload StageId


cardIds : Ids CardId
cardIds =
    Ids.make { toKey = \(CardId n) -> String.fromInt n, fromKey = String.toInt >> Maybe.map CardId }


stageIds : Ids StageId
stageIds =
    Ids.list
        (\stage ->
            case stage of
                Todo ->
                    "todo"

                Doing ->
                    "doing"

                Done ->
                    "done"
        )
        [ Todo, Doing, Done ]


first : Card
first =
    { id = CardId 1, title = "Order 1" }


second : Card
second =
    { id = CardId 2, title = "Order 2" }


third : Card
third =
    { id = CardId 3, title = "Order 3" }


fourth : Card
fourth =
    { id = CardId 4, title = "Order 4" }


network : Remote.Problem
network =
    Remote.problem Remote.network


withCap : Int -> Kanban.Column StageId Card -> Kanban.Column StageId Card
withCap maximum col =
    Kanban.limit maximum |> Maybe.map (\cap -> Kanban.withLimit cap col) |> Maybe.withDefault col


{-| To do and In progress are loaded; Done has the given state.
-}
boardWith : Remote (List Card) -> List (Kanban.Column StageId Card)
boardWith done =
    [ Kanban.column Todo "To do" [ first, second ], Kanban.column Doing "In progress" [ third ], Kanban.remoteColumn Done "Done" done ]


data : List (Kanban.Column StageId Card) -> { label : String, columns : Remote (List (Kanban.Column StageId Card)), columnIds : Ids StageId, cardIds : Ids CardId, cardId : Card -> CardId, title : Card -> String, content : Card -> Html msg }
data columns =
    { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }


appWidget : List (Kanban.Column StageId Card) -> Html Msg
appWidget columns =
    Kanban.view BoardMsg [ Kanban.onRetryColumn stageIds Reload ] (data columns) (Kanban.init "board")


widgetIn : Locale -> List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widgetIn loc columns state =
    Kanban.view identity [ Kanban.settings (Settings.withLocale loc Settings.default) ] (data columns) state


widget : List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widget =
    widgetIn Locale.en


sendIn : Locale -> List Selector -> ( String, Encode.Value ) -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
sendIn loc selectors event columns state =
    widgetIn loc columns state |> Query.fromHtml |> Query.find selectors |> Event.simulate event |> Event.toResult |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


send : List Selector -> ( String, Encode.Value ) -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
send =
    sendIn Locale.en


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ])


handle : List Selector
handle =
    [ S.id "board-move-1" ]


pickIn : Locale -> List (Kanban.Column StageId Card) -> Result String Kanban.State
pickIn loc columns =
    sendIn loc handle Event.click columns (Kanban.init "board")


chooseIn : Locale -> String -> List (Kanban.Column StageId Card) -> Kanban.State -> Result String Kanban.State
chooseIn loc value columns state =
    widgetIn loc columns state |> Query.fromHtml |> Query.findAll [ S.tag "select" ] |> Query.index 0 |> Event.simulate (Event.input value) |> Event.toResult |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


{-| The polite status region of the board says the text.
-}
saysIn : Locale -> List (Kanban.Column StageId Card) -> String -> Result String Kanban.State -> Expect.Expectation
saysIn loc columns text result =
    case result of
        Ok state ->
            widgetIn loc columns state
                |> Query.fromHtml
                |> Query.findAll [ S.attribute (Attr.attribute "role" "status"), S.attribute (Attr.attribute "aria-live" "polite") ]
                |> Query.first
                |> Query.has [ S.text text ]

        Err problem ->
            Expect.fail problem


says : List (Kanban.Column StageId Card) -> String -> Result String Kanban.State -> Expect.Expectation
says =
    saysIn Locale.en


{-| The body of the Done column.
-}
doneBody : Html msg -> Query.Single msg
doneBody html =
    html |> Query.fromHtml |> Query.find [ S.id "board-stage-done" ]


{-| The section of the Done column (the retry clicks bubble up to it).
-}
doneColumn : Html msg -> Query.Single msg
doneColumn html =
    html |> Query.fromHtml |> Query.find [ S.class "klar-kanban__column", S.containing [ S.id "board-stage-done" ] ]


{-| To do loads on its own and holds the card that is moved; Done is loaded and empty.
-}
sourceBoard : Remote (List Card) -> List (Kanban.Column StageId Card)
sourceBoard todo =
    [ Kanban.remoteColumn Todo "To do" todo, Kanban.column Doing "In progress" [ third ], Kanban.column Done "Done" [] ]


suite : Test
suite =
    describe "Klar.Kanban remote columns"
        [ describe "States of one column"
            [ test "a loading column shows placeholder cards, busy, and says it loads" <|
                \_ ->
                    widget (boardWith Remote.Loading) (Kanban.init "board")
                        |> doneBody
                        |> Expect.all
                            [ Query.has [ S.attribute (Attr.attribute "aria-busy" "true"), S.attribute (Attr.tabindex -1) ]
                            , Query.findAll [ S.class "klar-kanban__skeleton" ] >> Query.count (Expect.equal 1)
                            , Query.findAll [ S.class "klar-kanban__handle" ] >> Query.count (Expect.equal 0)
                            , Query.findAll [ S.attribute (Attr.attribute "role" "status") ] >> Query.first >> Query.has [ S.text "Loading cards in Done" ]
                            ]
            , test "not asked draws the same as loading" <|
                \_ -> widget (boardWith Remote.NotAsked) (Kanban.init "board") |> doneBody |> Query.findAll [ S.class "klar-kanban__skeleton" ] |> Query.count (Expect.equal 1)
            , test "the loaded columns beside a loading one stay movable" <|
                \_ ->
                    widget (boardWith Remote.Loading) (Kanban.init "board")
                        |> Query.fromHtml
                        |> Query.findAll [ S.class "klar-kanban__handle", S.disabled False ]
                        |> Query.count (Expect.equal 3)
            , test "a failed column shows the problem and Try again sends the column id" <|
                \_ ->
                    appWidget (boardWith (Remote.Failed network))
                        |> doneBody
                        |> Query.find [ S.tag "button", S.containing [ S.text "Try again" ] ]
                        |> Event.simulate Event.click
                        |> Event.expect (Reload Done)
            , test "the retry button is named by its column" <|
                \_ ->
                    appWidget (boardWith (Remote.Failed network))
                        |> doneBody
                        |> Query.find [ S.id "board-retry-done" ]
                        |> Query.has [ S.attribute (Attr.attribute "aria-label" "Try again: Done") ]
            , test "the retry click also reaches the board, which moves focus to the column body" <|
                \_ ->
                    appWidget (boardWith (Remote.Failed network))
                        |> doneColumn
                        |> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "id", Encode.string "board-retry-done" ) ] ) ]))
                        |> Event.toResult
                        |> Result.map (always ())
                        |> Expect.equal (Ok ())
            , test "the old-data marker's Try again also reaches the board (M1)" <|
                \_ ->
                    appWidget (boardWith (Remote.refreshWith (Remote.Loaded [ fourth ]) (Err network) (Time.millisToPosix 0)))
                        |> doneColumn
                        |> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "id", Encode.string "" ), ( "className", Encode.string "klar-button" ), ( "parentElement", Encode.object [ ( "className", Encode.string "klar-stale__action" ) ] ) ] ) ]))
                        |> Event.toResult
                        |> Result.map (always ())
                        |> Expect.equal (Ok ())
            , test "the old-data marker's button sends the column's retry" <|
                \_ ->
                    appWidget (boardWith (Remote.refreshWith (Remote.Loaded [ fourth ]) (Err network) (Time.millisToPosix 0)))
                        |> doneBody
                        |> Query.find [ S.class "klar-stale__action" ]
                        |> Query.find [ S.tag "button" ]
                        |> Event.simulate Event.click
                        |> Event.expect (Reload Done)
            , test "a collapsed failed column offers Try again on its strip (L2)" <|
                \_ ->
                    Kanban.view BoardMsg [ Kanban.onRetryColumn stageIds Reload ] (data (boardWith (Remote.Failed network))) (Kanban.init "board" |> Kanban.setCollapsedIds stageIds [ Done ])
                        |> Query.fromHtml
                        |> Query.find [ S.id "board-retry-done" ]
                        |> Event.simulate Event.click
                        |> Event.expect (Reload Done)
            , test "a click elsewhere in the failure is not a retry" <|
                \_ ->
                    appWidget (boardWith (Remote.Failed network))
                        |> doneColumn
                        |> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "id", Encode.string "" ) ] ) ]))
                        |> Event.toResult
                        |> Result.map (always ())
                        |> Expect.notEqual (Ok ())
            , test "the column body has the same id and focus target loading, failed and loaded" <|
                \_ ->
                    Expect.all
                        (List.map (\done () -> widget (boardWith done) (Kanban.init "board") |> doneBody |> Query.has [ S.class "klar-region", S.attribute (Attr.tabindex -1) ])
                            [ Remote.Loading, Remote.Failed network, Remote.Loaded [ fourth ], Remote.refresh (Remote.Loaded [ fourth ]) ]
                        )
                        ()
            , test "without onRetryColumn a failed column has no button" <|
                \_ -> widget (boardWith (Remote.Failed network)) (Kanban.init "board") |> doneBody |> Query.findAll [ S.tag "button" ] |> Query.count (Expect.equal 0)
            , test "a loaded empty remote column says No cards" <|
                \_ -> widget (boardWith (Remote.Loaded [])) (Kanban.init "board") |> doneBody |> Query.has [ S.text "No cards" ]
            , test "a refreshing column keeps its cards, which cannot be moved" <|
                \_ ->
                    widget (boardWith (Remote.refresh (Remote.Loaded [ fourth ]))) (Kanban.init "board")
                        |> doneBody
                        |> Expect.all
                            [ Query.has [ S.text "Order 4" ]
                            , Query.find [ S.id "board-move-4" ] >> Query.has [ S.attribute (Attr.attribute "aria-disabled" "true"), S.disabled False ]
                            ]
            , test "a card button of a refreshing column keeps focus but starts no move (L3)" <|
                \_ ->
                    let
                        columns =
                            boardWith (Remote.refresh (Remote.Loaded [ fourth ]))
                    in
                    send [ S.id "board-move-4" ] Event.click columns (Kanban.init "board")
                        |> Result.map (widget columns >> Query.fromHtml >> Query.findAll [ S.tag "select" ] >> Query.count (Expect.equal 0))
                        |> Result.withDefault (Expect.fail "no message")
            , test "an old column keeps its cards and says it is old" <|
                \_ ->
                    widget (boardWith (Remote.refreshWith (Remote.Loaded [ fourth ]) (Err network) (Time.millisToPosix 0))) (Kanban.init "board")
                        |> doneBody
                        |> Expect.all
                            [ Query.has [ S.text "Order 4" ]
                            , Query.find [ S.id "board-move-4" ] >> Query.has [ S.attribute (Attr.attribute "aria-disabled" "true") ]
                            , Query.findAll [ S.attribute (Attr.attribute "role" "status") ] >> Query.first >> Query.has [ S.text "Done: " ]
                            ]
            , test "cards of a column without data is empty" <|
                \_ -> Kanban.cards (Kanban.remoteColumn Done "Done" (Remote.Failed network)) |> Expect.equal []
            ]
        , describe "Counts say nothing invented"
            [ test "a loading column with a limit shows the limit, no count and never full" <|
                \_ ->
                    widget [ Kanban.column Todo "To do" [ first ], withCap 0 (Kanban.remoteColumn Done "Done" Remote.Loading) ] (Kanban.init "board")
                        |> Query.fromHtml
                        |> Expect.all
                            [ Query.has [ S.text "limit 0" ]
                            , Query.hasNot [ S.text "WIP limit reached" ]
                            , Query.findAll [ S.class "klar-kanban__count--full" ] >> Query.count (Expect.equal 0)
                            , Query.hasNot [ S.text "0 / 0" ]
                            ]
            , test "a loading column without a limit has no count badge" <|
                \_ ->
                    widget [ Kanban.remoteColumn Done "Done" Remote.Loading ] (Kanban.init "board")
                        |> Query.fromHtml
                        |> Query.findAll [ S.class "klar-kanban__count" ]
                        |> Query.count (Expect.equal 0)
            , test "a collapsed loading column says its state in the strip" <|
                \_ ->
                    widget (boardWith Remote.Loading) (Kanban.init "board" |> Kanban.setCollapsedIds stageIds [ Done ])
                        |> Query.fromHtml
                        |> Query.find [ S.id "board-toggle-done" ]
                        |> Query.has [ S.text "loading" ]
            , test "the destination list shows a not-loaded column disabled with its state" <|
                \_ ->
                    pickIn Locale.en (boardWith (Remote.Failed network))
                        |> Result.map (widget (boardWith (Remote.Failed network)) >> Query.fromHtml >> Query.find [ S.tag "option", S.attribute (Attr.value "done") ] >> Query.has [ S.text "Done (not loaded)", S.disabled True ])
                        |> Result.withDefault (Expect.fail "no state")
            ]
        , describe "Moves and columns that are not ready"
            [ test "choosing a loading column is refused with a spoken reason" <|
                \_ ->
                    pickIn Locale.en (boardWith Remote.Loading)
                        |> Result.andThen (chooseIn Locale.en "done" (boardWith Remote.Loading))
                        |> says (boardWith Remote.Loading) "Done is still loading. Cards cannot be moved there yet."
            , test "choosing a failed column is refused with a spoken reason" <|
                \_ ->
                    pickIn Locale.en (boardWith (Remote.Failed network))
                        |> Result.andThen (chooseIn Locale.en "done" (boardWith (Remote.Failed network)))
                        |> says (boardWith (Remote.Failed network)) "Done could not be loaded. Cards cannot be moved there."
            , test "the refusal is said in Norwegian too" <|
                \_ ->
                    pickIn Locale.nb (boardWith Remote.Loading)
                        |> Result.andThen (chooseIn Locale.nb "done" (boardWith Remote.Loading))
                        |> saysIn Locale.nb (boardWith Remote.Loading) "Done lastes fortsatt inn. Kort kan ikke flyttes dit ennå."
            , test "the loading text is in Norwegian too" <|
                \_ -> widgetIn Locale.nb (boardWith Remote.Loading) (Kanban.init "board") |> doneBody |> Query.has [ S.text "Laster kort i Done" ]
            , test "the arrow keys pass over a column that is not loaded and say so" <|
                \_ ->
                    let
                        columns =
                            [ Kanban.column Todo "To do" [ first, second ], Kanban.remoteColumn Doing "In progress" Remote.Loading, Kanban.column Done "Done" [] ]
                    in
                    pickIn Locale.en columns
                        |> Result.andThen (send handle (key "ArrowRight") columns)
                        |> says columns "Proposed: Done, position 1 of 1. Skipped stages that are not ready: In progress."
            , test "with nothing ready in that direction the arrow key says why" <|
                \_ ->
                    pickIn Locale.en (boardWith Remote.Loading)
                        |> Result.andThen (send handle (key "ArrowRight") (boardWith Remote.Loading))
                        |> Result.andThen (send handle (key "ArrowRight") (boardWith Remote.Loading))
                        |> says (boardWith Remote.Loading) "No available stage in that direction. Skipped stages that are not ready: Done."
            , test "a column that starts refreshing during a move refuses the card" <|
                \_ ->
                    pickIn Locale.en (boardWith (Remote.Loaded []))
                        |> Result.andThen (chooseIn Locale.en "done" (boardWith (Remote.refresh (Remote.Loaded []))))
                        |> says (boardWith (Remote.refresh (Remote.Loaded []))) "Done is being refreshed. Cards cannot be moved there until it is done."
            ]
        , describe "A column that finishes loading during a move"
            [ test "does not cancel the move and becomes a destination" <|
                \_ ->
                    let
                        before =
                            boardWith Remote.Loading

                        after =
                            boardWith (Remote.Loaded [ fourth ])
                    in
                    pickIn Locale.en before
                        |> Result.andThen (send handle (key "ArrowRight") after)
                        |> Result.andThen (send handle (key "ArrowRight") after)
                        |> Result.andThen
                            (\moving ->
                                send handle (key "Enter") after moving
                                    |> Result.map (\done -> Kanban.move cardIds stageIds moving done)
                            )
                        |> Result.map (Maybe.map (\change -> ( Kanban.target change, Kanban.applyMove cardIds stageIds .id change after |> Result.map (List.map (Kanban.cards >> List.map .id)) |> Result.mapError (Kanban.problemText Locale.en) )))
                        |> Expect.equal (Ok (Just ( Done, Ok [ [ CardId 2 ], [ CardId 3 ], [ CardId 1, CardId 4 ] ] )))
            , test "the board does not report a change" <|
                \_ ->
                    pickIn Locale.en (boardWith Remote.Loading)
                        |> Result.map (widget (boardWith (Remote.Loaded [ fourth ])) >> Query.fromHtml >> Query.find [ S.attribute (Attr.attribute "role" "alert") ] >> Query.hasNot [ S.text "The board changed" ])
                        |> Result.withDefault (Expect.fail "no state")
            , test "a move between loaded columns applies after a third column loaded" <|
                \_ ->
                    let
                        before =
                            boardWith Remote.Loading

                        after =
                            boardWith (Remote.Loaded [ fourth ])
                    in
                    pickIn Locale.en before
                        |> Result.andThen (send handle (key "ArrowRight") before)
                        |> Result.andThen (\moving -> send handle (key "Enter") before moving |> Result.map (Kanban.move cardIds stageIds moving))
                        |> Result.map (Maybe.map (\change -> Kanban.applyMove cardIds stageIds .id change after |> Result.map (List.map (Kanban.cards >> List.map .id)) |> Result.mapError (Kanban.problemText Locale.en)))
                        |> Expect.equal (Ok (Just (Ok [ [ CardId 2 ], [ CardId 1, CardId 3 ], [ CardId 4 ] ])))
            , test "a loaded column that changes its cards during a move still cancels it" <|
                \_ ->
                    let
                        before =
                            boardWith (Remote.Loaded [])

                        after =
                            boardWith (Remote.Loaded [ fourth ])
                    in
                    pickIn Locale.en before
                        |> Result.map (widget after >> Query.fromHtml >> Query.find [ S.attribute (Attr.attribute "role" "alert") ] >> Query.has [ S.text "The board changed. Cancel this move and choose again." ])
                        |> Result.withDefault (Expect.fail "no state")
            , test "applying into a column that is loading again is refused" <|
                \_ ->
                    let
                        before =
                            boardWith (Remote.Loaded [])
                    in
                    pickIn Locale.en before
                        |> Result.andThen (chooseIn Locale.en "done" before)
                        |> Result.andThen (\moving -> send [ S.tag "button", S.containing [ S.text "Move here" ] ] Event.click before moving |> Result.map (Kanban.move cardIds stageIds moving))
                        |> Result.map (Maybe.map (\change -> Kanban.applyMove cardIds stageIds .id change (boardWith Remote.Loading) |> Result.map (always ()) |> Result.mapError (Kanban.problemText Locale.en)))
                        |> Expect.equal (Ok (Just (Err "The card or destination is no longer available.")))
            , test "applying keeps the Remote state of the column" <|
                \_ ->
                    let
                        before =
                            boardWith (Remote.Loaded [])

                        later =
                            boardWith (Remote.refresh (Remote.Loaded []))
                    in
                    pickIn Locale.en before
                        |> Result.andThen (chooseIn Locale.en "done" before)
                        |> Result.andThen (\moving -> send [ S.tag "button", S.containing [ S.text "Move here" ] ] Event.click before moving |> Result.map (Kanban.move cardIds stageIds moving))
                        |> Result.andThen (Result.fromMaybe "no move")
                        |> Result.andThen (\change -> Kanban.applyMove cardIds stageIds .id change later |> Result.mapError (Kanban.problemText Locale.en))
                        |> Result.map (\columns -> widget columns (Kanban.init "board") |> Query.fromHtml |> Query.find [ S.id "board-move-1" ] |> Query.has [ S.attribute (Attr.attribute "aria-disabled" "true") ])
                        |> Result.withDefault (Expect.fail "no move applied")
            , test "the position is clamped again when the destination reloads with fewer cards (L6)" <|
                \_ ->
                    let
                        full =
                            boardWith (Remote.Loaded [ fourth, { id = CardId 5, title = "Order 5" } ])

                        reloading =
                            boardWith Remote.Loading

                        fewer =
                            boardWith (Remote.Loaded [])
                    in
                    pickIn Locale.en full
                        |> Result.andThen (chooseIn Locale.en "done" full)
                        |> Result.andThen (send handle (key "End") full)
                        |> Result.andThen (send handle (key "ArrowRight") reloading)
                        |> Result.andThen (\moving -> send handle (key "Enter") fewer moving |> Result.map (Kanban.move cardIds stageIds moving))
                        |> Result.map (Maybe.map (\change -> ( Kanban.position change, Kanban.applyMove cardIds stageIds .id change fewer |> Result.map (always ()) |> Result.mapError (Kanban.problemText Locale.en) )))
                        |> Expect.equal (Ok (Just ( 0, Ok () )))
            ]
        , describe "The moving card's column loses its cards (M3)"
            [ test "the board says it changed" <|
                \_ ->
                    pickIn Locale.en (sourceBoard (Remote.Loaded [ first, second ]))
                        |> Result.map (widget (sourceBoard Remote.Loading) >> Query.fromHtml >> Query.find [ S.attribute (Attr.attribute "role" "alert") ] >> Query.has [ S.text "The board changed. Cancel this move and choose again." ])
                        |> Result.withDefault (Expect.fail "no state")
            , test "the column's signal ends the move" <|
                \_ ->
                    pickIn Locale.en (sourceBoard (Remote.Loaded [ first, second ]))
                        |> Result.andThen
                            (send [ S.class "klar-kanban__lost" ]
                                (Event.custom "animationstart" (Encode.object [ ( "animationName", Encode.string "klar-kanban__lost" ) ]))
                                (sourceBoard Remote.Loading)
                            )
                        |> Result.map (widget (sourceBoard (Remote.Loaded [ first, second ])) >> Query.fromHtml >> Query.findAll [ S.tag "select" ] >> Query.count (Expect.equal 0))
                        |> Result.withDefault (Expect.fail "no state")
            , test "a failed source column ends the move the same way" <|
                \_ ->
                    pickIn Locale.en (sourceBoard (Remote.Loaded [ first, second ]))
                        |> Result.andThen
                            (send [ S.class "klar-kanban__lost" ]
                                (Event.custom "animationstart" (Encode.object [ ( "animationName", Encode.string "klar-kanban__lost" ) ]))
                                (sourceBoard (Remote.Failed network))
                            )
                        |> says (sourceBoard (Remote.Failed network)) "The board changed. Cancel this move and choose again."
            , test "the panel's destination choice also ends the move" <|
                \_ ->
                    pickIn Locale.en (sourceBoard (Remote.Loaded [ first, second ]))
                        |> Result.andThen (chooseIn Locale.en "done" (sourceBoard Remote.Loading))
                        |> Result.map (widget (sourceBoard (Remote.Loaded [ first, second ])) >> Query.fromHtml >> Query.findAll [ S.tag "select" ] >> Query.count (Expect.equal 0))
                        |> Result.withDefault (Expect.fail "no state")
            , test "no signal while no card of the column is moved" <|
                \_ -> widget (sourceBoard Remote.Loading) (Kanban.init "board") |> Query.fromHtml |> Query.findAll [ S.class "klar-kanban__lost" ] |> Query.count (Expect.equal 0)
            ]
        ]
