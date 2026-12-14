module KanbanOverrideTest exposing (suite)

{-| `Kanban.allowOverLimit`: a lead may move a card into a full stage; the stage is still
shown and announced as over its limit. Without the attribute a full stage refuses.
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Ids as Ids exposing (Ids)
import Klar.Internal.Css.Kanban as KanbanCss
import Klar.Kanban as Kanban
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as S exposing (Selector)


type CardId
    = CardId Int


type StageId
    = Todo
    | Doing
    | Done


type alias Card =
    { id : CardId, title : String }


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


card : Int -> Card
card n =
    { id = CardId n, title = "Order " ++ String.fromInt n }


{-| In progress holds one card and has a limit of one.
-}
columns : List (Kanban.Column StageId Card)
columns =
    [ Kanban.column Todo "To do" [ card 1, card 2 ]
    , Kanban.column Doing "In progress" [ card 3 ] |> withCap 1
    , Kanban.column Done "Done" []
    ]


withCap : Int -> Kanban.Column StageId Card -> Kanban.Column StageId Card
withCap n col =
    Kanban.limit n |> Maybe.map (\cap -> Kanban.withLimit cap col) |> Maybe.withDefault col


widgetWith : Bool -> Locale -> List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widgetWith override loc cols state =
    widgetRule False override loc cols state


widgetRule : Bool -> Bool -> Locale -> List (Kanban.Column StageId Card) -> Kanban.State -> Html Kanban.Msg
widgetRule withRule override loc cols state =
    Kanban.view identity
        ((if override then
            [ Kanban.allowOverLimit ]

          else
            []
         )
            ++ (if withRule then
                    [ Kanban.validateMove stageIds (\_ -> Just "Not this one.") ]

                else
                    []
               )
            ++ [ Kanban.settings (Settings.withLocale loc Settings.default) ]
        )
        { label = "Orders", columns = Remote.Loaded cols, columnIds = stageIds, cardIds = cardIds, cardId = .id, title = .title, content = always (Html.text "") }
        state


send : Bool -> Locale -> ( String, Encode.Value ) -> Kanban.State -> Result String Kanban.State
send override loc event state =
    widgetWith override loc columns state
        |> Query.fromHtml
        |> Query.find [ S.id "board-move-1" ]
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)


key : String -> ( String, Encode.Value )
key name =
    Event.custom "keydown" (Encode.object [ ( "key", Encode.string name ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ) ])


keys : Bool -> Locale -> List String -> Result String Kanban.State
keys override loc names =
    List.foldl (\name result -> Result.andThen (send override loc (key name)) result) (send override loc Event.click (Kanban.init "board")) names


status : Bool -> Locale -> Kanban.State -> Query.Single Kanban.Msg
status override loc state =
    widgetWith override loc columns state |> Query.fromHtml |> Query.find [ S.attribute (Attr.attribute "aria-live" "polite") ]


requestAfter : Bool -> List String -> Result String (Maybe (Kanban.Move CardId StageId))
requestAfter override names =
    keys override Locale.en names
        |> Result.andThen
            (\before ->
                send override Locale.en (key "Enter") before
                    |> Result.map (\after -> Kanban.move cardIds stageIds before after)
            )


suite : Test
suite =
    describe "Kanban.allowOverLimit"
        [ test "without it Right skips the full stage and says so" <|
            \_ ->
                keys False Locale.en [ "ArrowRight" ]
                    |> Result.map (status False Locale.en >> Query.has [ S.text "Skipped full stages: In progress." ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "with it Right lands in the full stage and announces the limit" <|
            \_ ->
                keys True Locale.en [ "ArrowRight" ]
                    |> Result.map (status True Locale.en >> Query.has [ S.text "Proposed: In progress", S.text "Over the work-in-progress limit of 1." ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "the announcement is in Norwegian too" <|
            \_ ->
                keys True Locale.nb [ "ArrowRight" ]
                    |> Result.map (status True Locale.nb >> Query.has [ S.text "Over grensen for pågående arbeid på 1." ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "an ordinary stage with room says nothing about the limit" <|
            \_ ->
                keys True Locale.en [ "ArrowRight", "ArrowRight" ]
                    |> Result.map (status True Locale.en >> Query.hasNot [ S.text "Over the work-in-progress limit" ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "the destination selector lists the full stage as over limit if chosen" <|
            \_ ->
                keys True Locale.en [ "ArrowRight" ]
                    |> Result.map
                        (\state ->
                            widgetWith True Locale.en columns state
                                |> Query.fromHtml
                                |> Query.has [ S.text "In progress (1 / 1, full, over limit if chosen)" ]
                        )
                    |> Result.withDefault (Expect.fail "events failed")
        , test "Enter makes a request into the full stage" <|
            \_ ->
                requestAfter True [ "ArrowRight" ]
                    |> Result.map (Maybe.map Kanban.target)
                    |> Expect.equal (Ok (Just Doing))
        , test "applyMove accepts that request and the stage is over its limit and marked" <|
            \_ ->
                requestAfter True [ "ArrowRight" ]
                    |> Result.andThen (Result.fromMaybe "no request")
                    |> Result.andThen (\change -> Kanban.applyMove cardIds stageIds .id change columns |> Result.mapError (Kanban.problemText Locale.en))
                    |> Result.map
                        (\moved ->
                            widgetWith True Locale.en moved (Kanban.init "board")
                                |> Query.fromHtml
                                |> Expect.all
                                    [ Query.has [ S.class "klar-kanban__count--over" ]
                                    , Query.has [ S.text "WIP limit exceeded" ]
                                    , Query.has [ S.text "2 / 1" ]
                                    ]
                        )
                    |> Result.withDefault (Expect.fail "applyMove failed")
        , test "the full stage is shown as full without over when it is exactly at its limit" <|
            \_ ->
                widgetWith True Locale.en columns (Kanban.init "board")
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ S.class "klar-kanban__count--full" ]
                        , Query.hasNot [ S.class "klar-kanban__count--over" ]
                        , Query.has [ S.text "WIP limit reached" ]
                        ]
        , test "choosing the full stage in the panel selector is refused without the attribute" <|
            \_ ->
                keys False Locale.en []
                    |> Result.andThen (selectStage False "doing")
                    |> Result.map (status False Locale.en >> Query.has [ S.text "In progress: The destination has reached its work-in-progress limit." ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "choosing the full stage in the panel selector works with the attribute" <|
            \_ ->
                keys True Locale.en []
                    |> Result.andThen (selectStage True "doing")
                    |> Result.map (status True Locale.en >> Query.has [ S.text "Over the work-in-progress limit of 1." ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "stepping the position inside the full stage repeats the limit" <|
            \_ ->
                keys True Locale.en [ "ArrowRight", "ArrowDown" ]
                    |> Result.map (status True Locale.en >> Query.has [ S.text "Over the work-in-progress limit of 1." ])
                    |> Result.withDefault (Expect.fail "events failed")
        , test "a rule that refuses the card is still said next to the over-limit wording" <|
            \_ ->
                keys True Locale.en [ "ArrowRight" ]
                    |> Result.map
                        (\state ->
                            widgetRule True True Locale.en columns state
                                |> Query.fromHtml
                                |> Query.has [ S.text "In progress (1 / 1, full, over limit if chosen, not allowed here)" ]
                        )
                    |> Result.withDefault (Expect.fail "events failed")
        , test "a column over its limit says so in Norwegian" <|
            \_ ->
                widgetWith False Locale.nb [ Kanban.column Todo "To do" [ card 1, card 2 ] |> withCap 1 ] (Kanban.init "board")
                    |> Query.fromHtml
                    |> Query.has [ S.text "Grensen for pågående arbeid er overskredet" ]
        , test "the red over colour is written after the amber full colour so that it wins" <|
            \_ ->
                let
                    at needle =
                        String.indices needle KanbanCss.css |> List.head |> Maybe.withDefault -1
                in
                Expect.all
                    [ \_ -> Expect.greaterThan 0 (at ".klar-kanban__count--full {")
                    , \_ -> Expect.greaterThan (at ".klar-kanban__count--full {") (at ".klar-kanban__count--over {")
                    ]
                    ()
        ]


selectStage : Bool -> String -> Kanban.State -> Result String Kanban.State
selectStage override value state =
    widgetWith override Locale.en columns state
        |> Query.fromHtml
        |> Query.findAll [ S.tag "select" ]
        |> Query.index 0
        |> Event.simulate (Event.input value)
        |> Event.toResult
        |> Result.map (\msg -> Kanban.update msg state |> Tuple.first)
