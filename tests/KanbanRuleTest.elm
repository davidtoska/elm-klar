module KanbanRuleTest exposing (suite)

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
import Test.Runner


type CardId
    = CardId Int


type StageId
    = Todo
    | Doing
    | Done


type alias Card =
    { id : CardId, title : String, stage : StageId }


cardIds : Ids CardId
cardIds =
    Ids.make { toKey = \(CardId id) -> String.fromInt id, fromKey = String.toInt >> Maybe.map CardId }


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


card : Int -> StageId -> Card
card n stage =
    { id = CardId n, title = "Order " ++ String.fromInt n, stage = stage }


board : List (Kanban.Column StageId Card)
board =
    [ Kanban.column Todo "To do" [ card 1 Todo, card 2 Todo ], Kanban.column Doing "In progress" [ card 3 Doing ], Kanban.column Done "Done" [] ]


{-| Nothing goes straight from To do to Done, and To do keeps its order.
-}
rule : Kanban.Move CardId StageId -> Maybe String
rule change =
    if Kanban.source change == Kanban.target change then
        Just "Orders keep their priority order."

    else if Kanban.source change == Todo && Kanban.target change == Done then
        Just "Start an order before it is done."

    else
        Nothing


widgetIn : Locale -> Kanban.State -> Html Kanban.Msg
widgetIn loc state =
    Kanban.view identity
        [ Kanban.settings (Settings.withLocale loc Settings.default), Kanban.validateMove stageIds rule ]
        { label = "Orders", columns = Remote.Loaded board, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        state


widget : Kanban.State -> Html Kanban.Msg
widget =
    widgetIn Locale.en


sendIn : Locale -> List Selector -> ( String, Encode.Value ) -> Kanban.State -> Result String Kanban.State
sendIn loc selectors event state =
    widgetIn loc state |> Query.fromHtml |> Query.find selectors |> Event.simulate event |> Event.toResult |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


send : List Selector -> ( String, Encode.Value ) -> Kanban.State -> Result String Kanban.State
send =
    sendIn Locale.en


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ])


handle : List Selector
handle =
    [ S.id "board-move-1" ]


{-| Picks card 1 and presses the keys on its move button.
-}
keys : List String -> Result String Kanban.State
keys names =
    List.foldl (\name result -> Result.andThen (send handle (key name)) result) (send handle Event.click (Kanban.init "board")) names


{-| The move request one more key makes, if any.
-}
requestAfter : String -> Kanban.State -> Result String (Maybe (Kanban.Move CardId StageId))
requestAfter name before =
    send handle (key name) before |> Result.map (\after -> Kanban.move cardIds stageIds before after)


status : Locale -> Kanban.State -> Query.Single Kanban.Msg
status loc state =
    widgetIn loc state |> Query.fromHtml |> Query.find [ S.attribute (Attr.attribute "aria-live" "polite") ]


suite : Test
suite =
    describe "Klar.Kanban validateMove and replaceCard"
        [ edges
        , describe "a move refused by the application's rule"
            [ test "Enter on a refused stage makes no request and keeps the move open" <|
                \_ ->
                    keys [ "ArrowRight", "ArrowRight" ]
                        |> Result.andThen
                            (\before ->
                                send handle (key "Enter") before
                                    |> Result.map (\after -> ( Kanban.move cardIds stageIds before after, after ))
                            )
                        |> Result.map
                            (\( request, after ) ->
                                Expect.all
                                    [ \_ -> Expect.equal Nothing request
                                    , \_ -> widget after |> Query.fromHtml |> Query.findAll [ S.class "klar-kanban__move" ] |> Query.count (Expect.equal 1)
                                    ]
                                    ()
                            )
                        |> Result.withDefault (Expect.fail "events failed")
            , test "Enter on a refused place says the reason" <|
                \_ ->
                    keys [ "ArrowRight", "ArrowRight", "Enter" ]
                        |> Result.map (status Locale.en >> Query.has [ S.text "Not allowed: Start an order before it is done." ])
                        |> Result.withDefault (Expect.fail "events failed")
            , test "reaching a refused place says it with the place" <|
                \_ ->
                    keys [ "ArrowRight", "ArrowRight" ]
                        |> Result.map (status Locale.en >> Query.has [ S.text "Proposed: Done, position 1 of 1. Not allowed: Start an order before it is done." ])
                        |> Result.withDefault (Expect.fail "events failed")
            , test "an allowed stage still moves" <|
                \_ ->
                    keys [ "ArrowRight" ]
                        |> Result.andThen (requestAfter "Enter")
                        |> Result.map (Maybe.map Kanban.target)
                        |> Expect.equal (Ok (Just Doing))
            , test "a reorder within one stage can be refused" <|
                \_ ->
                    keys [ "ArrowDown" ]
                        |> Result.andThen (requestAfter "Enter")
                        |> Expect.equal (Ok Nothing)
            , test "the place the card started from is not asked about" <|
                \_ ->
                    keys [ "Enter" ]
                        |> Result.map (status Locale.en >> Query.has [ S.text "Order 1 stays where it was. Nothing was moved." ])
                        |> Result.withDefault (Expect.fail "events failed")
            , test "the panel shows the reason, disables Move here and marks the card" <|
                \_ ->
                    keys [ "ArrowRight", "ArrowRight" ]
                        |> Result.map
                            (widget
                                >> Query.fromHtml
                                >> Expect.all
                                    [ Query.find [ S.id "board-refusal" ] >> Query.has [ S.text "Not allowed: Start an order before it is done." ]
                                    , Query.find [ S.tag "button", S.containing [ S.text "Move here" ] ] >> Query.has [ S.disabled True ]
                                    , Query.find [ S.class "klar-kanban__destination" ] >> Query.has [ S.class "klar-kanban__destination--refused" ]
                                    , Query.find [ S.class "klar-kanban__card--moving" ] >> Query.has [ S.class "klar-kanban__card--refused" ]
                                    , Query.find handle >> Query.has [ S.attribute (Attr.attribute "aria-describedby" "board-help board-refusal") ]
                                    ]
                            )
                        |> Result.withDefault (Expect.fail "events failed")
            , test "an allowed place shows no refusal" <|
                \_ ->
                    keys [ "ArrowRight" ]
                        |> Result.map
                            (widget
                                >> Query.fromHtml
                                >> Expect.all
                                    [ Query.findAll [ S.id "board-refusal" ] >> Query.count (Expect.equal 0)
                                    , Query.find [ S.tag "button", S.containing [ S.text "Move here" ] ] >> Query.hasNot [ S.disabled True ]
                                    , Query.find handle >> Query.has [ S.attribute (Attr.attribute "aria-describedby" "board-help") ]
                                    ]
                            )
                        |> Result.withDefault (Expect.fail "events failed")
            , test "the destination selector marks the stage the rule refuses" <|
                \_ ->
                    keys []
                        |> Result.map
                            (widget
                                >> Query.fromHtml
                                >> Expect.all
                                    [ Query.find [ S.tag "option", S.attribute (Attr.value "done") ] >> Query.has [ S.text "Done (0, not allowed here)" ]
                                    , Query.find [ S.tag "option", S.attribute (Attr.value "doing") ] >> Query.has [ S.text "In progress (1)" ]
                                    ]
                            )
                        |> Result.withDefault (Expect.fail "events failed")
            , test "the reason is said in Norwegian" <|
                \_ ->
                    List.foldl (\name result -> Result.andThen (sendIn Locale.nb handle (key name)) result)
                        (sendIn Locale.nb handle Event.click (Kanban.init "board"))
                        [ "ArrowDown", "Enter" ]
                        |> Result.map (status Locale.nb >> Query.has [ S.text "Ikke tillatt: Orders keep their priority order." ])
                        |> Result.withDefault (Expect.fail "events failed")
            ]
        , describe "replaceCard"
            [ test "puts the newer copy in the card's place and keeps the order" <|
                \_ ->
                    Kanban.replaceCard cardIds .id { id = CardId 1, title = "Order 1 (v2)", stage = Todo } board
                        |> List.map (Kanban.cards >> List.map .title)
                        |> Expect.equal [ [ "Order 1 (v2)", "Order 2" ], [ "Order 3" ], [] ]
            , test "a card that is not on the board adds nothing" <|
                \_ ->
                    Kanban.replaceCard cardIds .id (card 9 Done) board
                        |> List.map (Kanban.cards >> List.map .title)
                        |> Expect.equal [ [ "Order 1", "Order 2" ], [ "Order 3" ], [] ]
            , test "updates the stage of the card applyMove moved" <|
                \_ ->
                    keys [ "ArrowRight" ]
                        |> Result.andThen
                            (\before ->
                                send handle (key "Enter") before
                                    |> Result.andThen (\after -> Kanban.move cardIds stageIds before after |> Result.fromMaybe "no move")
                            )
                        |> Result.andThen
                            (\change ->
                                Kanban.applyMove cardIds stageIds .id change board
                                    |> Result.mapError (Kanban.problemText Locale.en)
                                    |> Result.map (Kanban.replaceCard cardIds .id { id = CardId 1, title = "Order 1", stage = Kanban.target change })
                            )
                        |> Result.map (List.map (Kanban.cards >> List.map .stage))
                        |> Expect.equal (Ok [ [ Todo ], [ Doing, Doing ], [] ])
            , test "a kept move still applies after a card was replaced" <|
                \_ ->
                    keys [ "ArrowRight" ]
                        |> Result.andThen
                            (\before ->
                                send handle (key "Enter") before
                                    |> Result.andThen (\after -> Kanban.move cardIds stageIds before after |> Result.fromMaybe "no move")
                            )
                        |> Result.andThen
                            (\change ->
                                Kanban.applyMove cardIds stageIds .id change (Kanban.replaceCard cardIds .id { id = CardId 2, title = "Order 2 (v2)", stage = Todo } board)
                                    |> Result.mapError (Kanban.problemText Locale.en)
                            )
                        |> Result.map (List.map (Kanban.cards >> List.map .title))
                        |> Expect.equal (Ok [ [ "Order 2 (v2)" ], [ "Order 1", "Order 3" ], [] ])
            , test "replaces a card in a refreshing column" <|
                \_ ->
                    [ Kanban.remoteColumn Todo "To do" (Remote.refresh (Remote.Loaded [ card 1 Todo ])) ]
                        |> Kanban.replaceCard cardIds .id { id = CardId 1, title = "Order 1 (v2)", stage = Todo }
                        |> List.map Kanban.cards
                        |> Expect.equal [ [ { id = CardId 1, title = "Order 1 (v2)", stage = Todo } ] ]
            ]
        , describe "a card whose save is on its way"
            [ test "is busy and marked saving" <|
                \_ ->
                    savingBoard [ ( 1, Remote.Loading ) ]
                        |> cardOf 1
                        |> Expect.all
                            [ Query.has [ S.attribute (Attr.attribute "aria-busy" "true"), S.class "klar-kanban__card--saving" ]
                            , Query.has [ S.text "(saving)" ]
                            ]
            , test "is busy while a failed save is sent again" <|
                \_ ->
                    savingBoard [ ( 1, Remote.refresh (Remote.Failed (Remote.problem Remote.network)) ) ]
                        |> cardOf 1
                        |> Query.has [ S.attribute (Attr.attribute "aria-busy" "true") ]
            , test "is not busy once saved or not saved" <|
                \_ ->
                    savingBoard [ ( 1, Remote.Loaded () ), ( 2, Remote.Failed (Remote.problem Remote.network) ) ]
                        |> Query.fromHtml
                        |> Query.findAll [ S.attribute (Attr.attribute "aria-busy" "true") ]
                        |> Query.count (Expect.equal 0)
            ]
        ]


savingBoard : List ( Int, Remote () ) -> Html Kanban.Msg
savingBoard savesOf =
    Kanban.view identity
        [ Kanban.saves (\(CardId n) -> List.filter (Tuple.first >> (==) n) savesOf |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault Remote.NotAsked) ]
        { label = "Orders", columns = Remote.Loaded board, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        (Kanban.init "board")


cardOf : Int -> Html msg -> Query.Single msg
cardOf n html =
    html |> Query.fromHtml |> Query.find [ S.class "klar-kanban__card", S.containing [ S.id ("board-move-" ++ String.fromInt n) ] ]


{-| Picks card `n` and presses the keys on its move button.
-}
keysOn : Int -> List String -> Result String Kanban.State
keysOn n names =
    let
        button =
            [ S.id ("board-move-" ++ String.fromInt n) ]
    in
    List.foldl (\name result -> Result.andThen (send button (key name)) result) (send button Event.click (Kanban.init "board")) names


{-| The same board with In progress full (limit 1) and a rule that refuses every move.
-}
fullWidget : Kanban.State -> Html Kanban.Msg
fullWidget state =
    let
        full =
            Kanban.limit 1 |> Maybe.map (\cap -> Kanban.withLimit cap (Kanban.column Doing "In progress" [ card 3 Doing ])) |> Maybe.withDefault (Kanban.column Doing "In progress" [ card 3 Doing ])
    in
    Kanban.view identity
        [ Kanban.validateMove stageIds (\_ -> Just "Nothing moves today.") ]
        { label = "Orders", columns = Remote.Loaded [ Kanban.column Todo "To do" [ card 1 Todo, card 2 Todo ], full, Kanban.column Done "Done" [] ], columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        state


option : String -> Kanban.State -> Query.Single Kanban.Msg
option value state =
    widget state |> Query.fromHtml |> Query.find [ S.tag "option", S.attribute (Attr.value value) ]


{-| A `focusout` whose next focused element is this chain of elements (innermost first).
-}
focusOutTo : Maybe (List String) -> ( String, Encode.Value )
focusOutTo chain =
    let
        element ids =
            case ids of
                id :: rest ->
                    Encode.object [ ( "id", Encode.string id ), ( "parentElement", element rest ) ]

                [] ->
                    Encode.null
    in
    Event.custom "focusout" (Encode.object [ ( "relatedTarget", chain |> Maybe.map element |> Maybe.withDefault Encode.null ) ])


edges : Test
edges =
    describe "edges of the rule and the focus"
        [ test "a full stage is said to be full, not refused by the rule" <|
            \_ ->
                fullWidget (Kanban.init "board")
                    |> Query.fromHtml
                    |> Query.find [ S.id "board-move-1" ]
                    |> Event.simulate Event.click
                    |> Event.toResult
                    |> Result.map (\msg -> Kanban.update msg (Kanban.init "board") |> Tuple.first)
                    |> Result.map (fullWidget >> Query.fromHtml >> Query.find [ S.tag "option", S.attribute (Attr.value "doing") ] >> Query.has [ S.text "In progress (1 / 1, full)" ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "the pointer path: a refused stage chosen in the panel, then the move button" <|
            \_ ->
                send handle Event.click (Kanban.init "board")
                    |> Result.andThen
                        (\picked ->
                            widget picked |> Query.fromHtml |> Query.findAll [ S.tag "select" ] |> Query.first |> Event.simulate (Event.input "done") |> Event.toResult |> Result.map (\msg -> Kanban.update msg picked |> Tuple.first)
                        )
                    |> Result.andThen (\before -> send handle Event.click before |> Result.map (\after -> ( Kanban.move cardIds stageIds before after, after )))
                    |> Result.map
                        (\( request, after ) ->
                            Expect.all
                                [ \_ -> Expect.equal Nothing request
                                , \_ -> status Locale.en after |> Query.has [ S.text "Not allowed: Start an order before it is done." ]
                                , \_ -> widget after |> Query.fromHtml |> Query.findAll [ S.class "klar-kanban__move" ] |> Query.count (Expect.equal 1)
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "events failed")
        , test "the destination selector says not allowed in Norwegian" <|
            \_ ->
                sendIn Locale.nb handle Event.click (Kanban.init "board")
                    |> Result.map (widgetIn Locale.nb >> Query.fromHtml >> Query.find [ S.tag "option", S.attribute (Attr.value "done") ] >> Query.has [ S.text "Done (0, ikke tillatt her)" ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "a stage is marked by the place it would propose, not by the stage alone" <|
            \_ ->
                -- Order 2 starts at position 2 of To do. From In progress, position 2 keeps
                -- To do at its start place (allowed); position 1 would reorder it (refused).
                Result.map2
                    (\atTwo atOne ->
                        Expect.all
                            [ \_ -> option "todo" atTwo |> Query.has [ S.text "To do (2)" ]
                            , \_ -> option "todo" atOne |> Query.has [ S.text "To do (2, not allowed here)" ]
                            ]
                            ()
                    )
                    (keysOn 2 [ "ArrowRight" ])
                    (keysOn 2 [ "ArrowRight", "ArrowUp" ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "Enter from an older view does not confirm a newer place with its verdict" <|
            \_ ->
                -- The Enter handler drawn for the start place (no verdict), used after ArrowDown
                -- moved the proposal to a place the rule refuses: two keys in one frame.
                send handle Event.click (Kanban.init "board")
                    |> Result.andThen
                        (\picked ->
                            Result.map2 Tuple.pair
                                (widget picked |> Query.fromHtml |> Query.find handle |> Event.simulate (key "Enter") |> Event.toResult)
                                (send handle (key "ArrowDown") picked)
                        )
                    |> Result.map
                        (\( oldEnter, moved ) ->
                            let
                                after =
                                    Kanban.update oldEnter moved |> Tuple.first
                            in
                            Expect.all
                                [ \_ -> Expect.equal Nothing (Kanban.move cardIds stageIds moved after)
                                , \_ -> widget after |> Query.fromHtml |> Query.findAll [ S.class "klar-kanban__move" ] |> Query.count (Expect.equal 1)
                                , \_ -> status Locale.en after |> Query.has [ S.text "Proposed: To do, position 2 of 2." ]
                                ]
                                ()
                        )
                    |> Result.withDefault (Expect.fail "events failed")
        , test "after a refusal another place can be chosen and confirmed" <|
            \_ ->
                keys [ "ArrowDown", "Enter", "ArrowRight" ]
                    |> Result.andThen (requestAfter "Enter")
                    |> Result.map (Maybe.map Kanban.target)
                    |> Expect.equal (Ok (Just Doing))
        , test "a second Enter on a refused place changes the status text, so it is said again" <|
            \_ ->
                Result.map2 (\once twice -> Expect.notEqual (statusText once) (statusText twice))
                    (keys [ "ArrowDown", "Enter" ])
                    (keys [ "ArrowDown", "Enter", "Enter" ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "the focus leaving for another element of the page is heard" <|
            \_ ->
                widget (Kanban.init "board")
                    |> Query.fromHtml
                    |> Event.simulate (focusOutTo (Just [ "search", "toolbar" ]))
                    |> Event.toResult
                    |> Result.map (\msg -> Kanban.update msg (Kanban.init "board") |> Tuple.first)
                    |> Result.andThen (widget >> Query.fromHtml >> Event.simulate (Event.custom "focusin" (Encode.object [])) >> Event.toResult)
                    |> Result.map (always Expect.pass)
                    |> Result.withDefault (Expect.fail "no focusin handler after the focus left")
        , test "focus moving inside the board or to nowhere is not leaving" <|
            \_ ->
                Expect.all
                    [ \_ -> widget (Kanban.init "board") |> Query.fromHtml |> Event.simulate (focusOutTo (Just [ "board-move-2", "x", "board", "page" ])) |> Event.toResult |> Expect.err
                    , \_ -> widget (Kanban.init "board") |> Query.fromHtml |> Event.simulate (focusOutTo Nothing) |> Event.toResult |> Expect.err
                    , \_ -> widget (Kanban.init "board") |> Query.fromHtml |> Event.simulate (Event.custom "focusin" (Encode.object [])) |> Event.toResult |> Expect.err
                    ]
                    ()
        ]


{-| Which of the two refusal texts the polite region holds: the repeat ends in a no-break space.
-}
statusText : Kanban.State -> String
statusText state =
    case
        status Locale.en state
            |> Query.has [ S.text "Not allowed: Orders keep their priority order.\u{00A0}" ]
            |> Test.Runner.getFailureReason
    of
        Nothing ->
            "repeat"

        Just _ ->
            "first"
