module KanbanSaveTest exposing (suite)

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
import Test.Html.Selector as S


type CardId
    = CardId Int


type StageId
    = Todo
    | Done


type alias Card =
    { id : CardId, title : String }


type Msg
    = BoardMsg Kanban.Msg
    | RetrySave CardId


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

                Done ->
                    "done"
        )
        [ Todo, Done ]


card : Int -> Card
card n =
    { id = CardId n, title = "Order " ++ String.fromInt n }


columns : List (Kanban.Column StageId Card)
columns =
    [ Kanban.column Todo "To do" [ card 1, card 2 ], Kanban.column Done "Done" [ card 3 ] ]


network : Remote.Problem
network =
    Remote.problem Remote.network


{-| A board whose cards have the given saves (by card number); the others have none.
-}
boardIn : Locale -> List (Kanban.Column StageId Card) -> List ( Int, Remote () ) -> Html Msg
boardIn loc cols savesOf =
    Kanban.view BoardMsg
        [ Kanban.settings (Settings.withLocale loc Settings.default)
        , Kanban.saves (\(CardId n) -> List.filter (Tuple.first >> (==) n) savesOf |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault Remote.NotAsked)
        , Kanban.onRetrySave RetrySave
        ]
        { label = "Orders", columns = Remote.Loaded cols, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        (Kanban.init "board")


board : List ( Int, Remote () ) -> Html Msg
board =
    boardIn Locale.en columns


{-| The card of the given number (its list item).
-}
cardOf : Int -> Html msg -> Query.Single msg
cardOf n html =
    html |> Query.fromHtml |> Query.find [ S.class "klar-kanban__card", S.containing [ S.id ("board-move-" ++ String.fromInt n) ] ]


saveStatus : Html msg -> Query.Single msg
saveStatus html =
    html |> Query.fromHtml |> Query.find [ S.class "klar-kanban__save-status" ]


ifCard : Int -> CardId -> Remote () -> Remote ()
ifCard n (CardId m) save =
    if n == m then
        save

    else
        Remote.NotAsked


suite : Test
suite =
    describe "Klar.Kanban saves"
        [ test "without saves nothing is marked and the status line is empty" <|
            \_ ->
                Kanban.view BoardMsg [] { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") } (Kanban.init "board")
                    |> Expect.all
                        [ Query.fromHtml >> Query.findAll [ S.class "klar-kanban__save-mark" ] >> Query.count (Expect.equal 0)
                        , saveStatus >> Query.has [ S.attribute (Attr.attribute "role" "status") ]
                        , saveStatus >> Query.hasNot [ S.text "card" ]
                        ]
        , test "the title button of onOpen has an id, so a dialog opened from it can give focus back" <|
            \_ ->
                Kanban.view BoardMsg [ Kanban.onOpen RetrySave ] { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") } (Kanban.init "board")
                    |> cardOf 1
                    |> Query.find [ S.id "board-title-1" ]
                    |> Query.has [ S.tag "button", S.class "klar-kanban__title" ]
        , test "a card not saved shows why, a warning mark and Try again named by the card" <|
            \_ ->
                board [ ( 1, Remote.Failed network ) ]
                    |> cardOf 1
                    |> Expect.all
                        [ Query.has [ S.class "klar-kanban__card--not-saved" ]
                        , Query.find [ S.class "klar-kanban__save-mark--not-saved" ] >> Query.has [ S.text "(not saved)" ]
                        , Query.find [ S.id "board-save-1" ] >> Query.has [ S.text ("Not saved. " ++ Remote.title Locale.en network) ]
                        , Query.find [ S.id "board-save-retry-1" ] >> Query.has [ S.attribute (Attr.attribute "aria-label" "Try again: Order 1") ]
                        , Query.find [ S.id "board-move-1" ] >> Query.has [ S.attribute (Attr.attribute "aria-describedby" "board-help board-save-1") ]
                        ]
        , test "the server's detail is part of the line" <|
            \_ ->
                board [ ( 1, Remote.Failed (Remote.withDetail "Order 1 is locked by Kari." network) ) ]
                    |> cardOf 1
                    |> Query.find [ S.id "board-save-1" ]
                    |> Query.has [ S.text "Order 1 is locked by Kari." ]
        , test "the other cards are not marked" <|
            \_ ->
                board [ ( 1, Remote.Failed network ) ]
                    |> cardOf 2
                    |> Expect.all
                        [ Query.findAll [ S.class "klar-kanban__save-mark" ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.id "board-move-2" ] >> Query.has [ S.attribute (Attr.attribute "aria-describedby" "board-help") ]
                        ]
        , test "Try again sends onRetrySave with the card's id" <|
            \_ ->
                board [ ( 1, Remote.Failed network ) ]
                    |> Query.fromHtml
                    |> Query.find [ S.id "board-save-retry-1" ]
                    |> Event.simulate Event.click
                    |> Event.expect (RetrySave (CardId 1))
        , test "the click of Try again bubbles to the card, which moves the focus to the move button" <|
            \_ ->
                board [ ( 1, Remote.Failed network ) ]
                    |> cardOf 1
                    |> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "id", Encode.string "board-save-retry-1" ) ] ) ]))
                    |> Event.toResult
                    |> Result.map (\_ -> ())
                    |> Expect.equal (Ok ())
        , test "a click elsewhere in the card sends nothing" <|
            \_ ->
                board [ ( 1, Remote.Failed network ) ]
                    |> cardOf 1
                    |> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "id", Encode.string "something-else" ) ] ) ]))
                    |> Event.toResult
                    |> Expect.err
        , test "a problem not worth retrying has no button" <|
            \_ ->
                board [ ( 1, Remote.Failed (Remote.problem Remote.conflict) ) ]
                    |> cardOf 1
                    |> Expect.all
                        [ Query.findAll [ S.id "board-save-retry-1" ] >> Query.count (Expect.equal 0)
                        , Query.find [ S.id "board-save-1" ] >> Query.has [ S.text "Not saved." ]
                        ]
        , test "a failure sent again keeps the line with its button busy, and counts as saving" <|
            \_ ->
                board [ ( 1, Remote.refresh (Remote.Failed network) ) ]
                    |> Expect.all
                        [ cardOf 1 >> Query.find [ S.id "board-save-retry-1" ] >> Query.has [ S.attribute (Attr.attribute "aria-busy" "true") ]
                        , saveStatus >> Query.has [ S.text "Saving 1 card." ]
                        , cardOf 1 >> Event.simulate (Event.custom "click" (Encode.object [ ( "target", Encode.object [ ( "id", Encode.string "board-save-retry-1" ) ] ) ])) >> Event.toResult >> Expect.err
                        ]
        , test "saving and saved cards are marked with words" <|
            \_ ->
                board [ ( 1, Remote.Loading ), ( 3, Remote.Loaded () ) ]
                    |> Expect.all
                        [ cardOf 1 >> Query.find [ S.class "klar-kanban__save-mark--saving" ] >> Query.has [ S.text "(saving)" ]
                        , cardOf 3 >> Query.find [ S.class "klar-kanban__save-mark--saved" ] >> Query.has [ S.text "(saved)" ]
                        , cardOf 1 >> Query.findAll [ S.class "klar-kanban__save-problem" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the status line counts saving and failed cards, and the saved ones only when nothing is saving" <|
            \_ ->
                Expect.all
                    [ \_ -> board [ ( 1, Remote.Loading ), ( 2, Remote.Failed network ), ( 3, Remote.Loaded () ) ] |> saveStatus |> Query.has [ S.text "Saving 1 card. 1 card not saved." ]
                    , \_ -> board [ ( 1, Remote.Loaded () ), ( 3, Remote.Loaded () ) ] |> saveStatus |> Query.has [ S.text "Saved 2 cards." ]
                    , \_ -> board [ ( 1, Remote.Failed network ), ( 2, Remote.Failed network ) ] |> saveStatus |> Query.has [ S.text "2 cards not saved." ]
                    ]
                    ()
        , test "Norwegian text" <|
            \_ ->
                boardIn Locale.nb columns [ ( 1, Remote.Failed network ), ( 2, Remote.Loading ) ]
                    |> Expect.all
                        [ saveStatus >> Query.has [ S.text "Lagrer 1 kort. 1 kort ikke lagret." ]
                        , cardOf 1 >> Query.find [ S.id "board-save-1" ] >> Query.has [ S.text "Ikke lagret." ]
                        , cardOf 1 >> Query.find [ S.id "board-save-retry-1" ] >> Query.has [ S.attribute (Attr.attribute "aria-label" "Prøv igjen: Order 1") ]
                        , cardOf 2 >> Query.find [ S.class "klar-kanban__save-mark" ] >> Query.has [ S.text "(lagrer)" ]
                        ]
        , test "a card not saved is drawn past the first 50 of a long column" <|
            \_ ->
                boardIn Locale.en [ Kanban.column Todo "To do" (List.map card (List.range 1 120)), Kanban.column Done "Done" [] ] [ ( 90, Remote.Failed network ) ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.id "board-save-90" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ S.id "board-move-91" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a saved card past the first 50 stays drawn, so the focus on it is not lost" <|
            \_ ->
                boardIn Locale.en [ Kanban.column Todo "To do" (List.map card (List.range 1 120)), Kanban.column Done "Done" [] ] [ ( 90, Remote.Loaded () ) ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.id "board-move-90" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ S.id "board-move-91" ] >> Query.count (Expect.equal 0)
                        ]
        , test "a card whose save was dropped goes back into the page" <|
            \_ ->
                boardIn Locale.en [ Kanban.column Todo "To do" (List.map card (List.range 1 120)), Kanban.column Done "Done" [] ] []
                    |> Query.fromHtml
                    |> Query.findAll [ S.id "board-move-90" ]
                    |> Query.count (Expect.equal 0)
        , test "Try again is a secondary button described by the problem line" <|
            \_ ->
                board [ ( 1, Remote.Failed network ) ]
                    |> cardOf 1
                    |> Query.find [ S.id "board-save-retry-1" ]
                    |> Expect.all
                        [ Query.has [ S.attribute (Attr.attribute "aria-describedby" "board-save-1") ]
                        , Query.has [ S.class "klar-button--secondary" ]
                        ]
        , test "cards that share an id on a bad board do not share the id of their save line" <|
            \_ ->
                boardIn Locale.en [ Kanban.column Todo "To do" [ card 1, card 1 ], Kanban.column Done "Done" [] ] [ ( 1, Remote.Failed network ) ]
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.id "board-save-1-duplicate-0" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ S.id "board-save-1-duplicate-1" ] >> Query.count (Expect.equal 1)
                        ]
        , test "a disabled board draws the problem but no Try again, as no move button could take the focus" <|
            \_ ->
                Kanban.view BoardMsg
                    [ Kanban.disabled True
                    , Kanban.saves (\id -> ifCard 1 id (Remote.Failed network))
                    , Kanban.onRetrySave RetrySave
                    ]
                    { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
                    (Kanban.init "board")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ S.id "board-save-1" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ S.id "board-save-retry-1" ] >> Query.count (Expect.equal 0)
                        ]
        , test "the line goes away when the failure is saved, and the card stays with its move button" <|
            \_ ->
                let
                    after =
                        board [ ( 1, Remote.Loaded () ) ]
                in
                Expect.all
                    [ Query.fromHtml >> Query.findAll [ S.id "board-save-1" ] >> Query.count (Expect.equal 0)
                    , Query.fromHtml >> Query.findAll [ S.id "board-save-retry-1" ] >> Query.count (Expect.equal 0)
                    , Query.fromHtml >> Query.findAll [ S.id "board-move-1" ] >> Query.count (Expect.equal 1)
                    , saveStatus >> Query.has [ S.text "Saved 1 card." ]
                    ]
                    after
        , test "a card in a collapsed column is counted" <|
            \_ ->
                Kanban.view BoardMsg
                    [ Kanban.saves
                        (\id ->
                            if id == CardId 3 then
                                Remote.Failed network

                            else
                                Remote.NotAsked
                        )
                    ]
                    { label = "Orders", columns = Remote.Loaded columns, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
                    (Kanban.init "board" |> Kanban.setCollapsedIds stageIds [ Done ])
                    |> saveStatus
                    |> Query.has [ S.text "1 card not saved." ]
        , test "a board of 2 x 2000 cards draws 50 cards per column" <|
            \_ ->
                let
                    many =
                        List.map
                            (\c ->
                                Kanban.column
                                    (modBy 2 c
                                        |> (\n ->
                                                if n == 0 then
                                                    Todo

                                                else
                                                    Done
                                           )
                                    )
                                    "Stage"
                                    (List.map (\i -> card (c * 10000 + i)) (List.range 1 2000))
                            )
                            [ 0, 1 ]
                in
                boardIn Locale.en many []
                    |> Query.fromHtml
                    |> Query.findAll [ S.class "klar-kanban__card" ]
                    |> Query.count (Expect.equal 100)
        ]
