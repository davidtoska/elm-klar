module Klar.Kanban.ViewCard exposing (draw)

{-| One card of a column: its move button and its keys, the title, the content and the save line.
-}

import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness
import Klar.Kanban.Board as Board exposing (accepts, cardList, findStage, handleId, hasData, holdsSave, moreId, pageSize, readiness, regionId, retryId, saveId, saveRetryId, sizeWithout, stageOf, titleId, toggleId)
import Klar.Kanban.Say as Say
import Klar.Kanban.Types exposing (Action(..), CardSave(..), ColumnData, Env, Readiness(..), Reason(..), Session)
import Klar.Remote as Remote
import Klar.Skeleton as Skeleton
import Set


draw : Env cardId columnId card msg -> { colKey : String, movable : Bool } -> Int -> card -> ( String, Html msg )
draw { toMsg, c, data, state, current, good, available, sessionIntact, refusal } { colKey, movable } index card =
    let
        pick en nb =
            Say.pick c.locale en nb

        number =
            Say.number c.locale

        helpId =
            state.id ++ "-help"

        saveOfCard card_ =
            Board.saveOfCard c data card_

        key =
            Ids.toKey data.cardIds (data.cardId card)

        active =
            state.session |> Maybe.map (.card >> (==) key) |> Maybe.withDefault False

        session =
            { card = key, source = colKey, target = colKey, position = index, origin = index, title = data.title card, snapshot = current }

        canCommit =
            movable && sessionIntact

        -- Only the active card confirms, so `state.session` is there when it is used.
        confirm =
            state.session |> Maybe.map (Board.commit current refusal) |> Maybe.withDefault NoOp

        keys =
            if active then
                [ ( "Escape", toMsg Cancel ) ]
                    ++ (if canCommit then
                            [ ( "ArrowUp", toMsg (StepPosition -1) ), ( "ArrowDown", toMsg (StepPosition 1) ), ( "ArrowLeft", toMsg (StepColumn -1 current) ), ( "ArrowRight", toMsg (StepColumn 1 current) ), ( "Home", toMsg First ), ( "End", toMsg Last ), ( "Enter", toMsg confirm ), ( " ", toMsg confirm ) ]

                        else
                            []
                       )

            else
                []

        save =
            saveOfCard card

        -- A mark beside the title for every state of the save (a shape
        -- each, never a colour alone) with its word for a screen reader.
        saveMark =
            case save of
                Just known ->
                    let
                        ( modifier, icon, word ) =
                            case known of
                                Saving ->
                                    ( "saving", Icon.clock, pick "saving" "lagrer" )

                                Saved ->
                                    ( "saved", Icon.checkCircle, pick "saved" "lagret" )

                                NotSaved _ ->
                                    ( "not-saved", Icon.errorCircle, pick "not saved" "ikke lagret" )
                    in
                    Html.span [ Internal.cls [ "klar-kanban__save-mark", "klar-kanban__save-mark--" ++ modifier ] ]
                        [ Icon.view icon, Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (" (" ++ word ++ ")") ] ]

                Nothing ->
                    Html.text ""

        failure =
            case save of
                Just (NotSaved f) ->
                    Just f

                _ ->
                    Nothing

        -- On a board with duplicate ids the cards that share one are told
        -- apart by their place, so no two save lines share an id.
        domKey =
            if good then
                key

            else
                key ++ "-duplicate-" ++ String.fromInt index

        retryButtonId =
            saveRetryId state.id domKey

        saveLineId =
            saveId state.id domKey

        -- "Try again" sends the application's message from the button; the
        -- click bubbles to the card, whose handler (only for that button,
        -- and not while it is busy) moves the focus to the move button,
        -- as `update` has no `msg` to send and `Msg` holds no functions.
        -- The few levels cover the button's icon and label.
        onSaveRetryClick =
            let
                idAt path =
                    Decode.oneOf [ Decode.at (path ++ [ "id" ]) Decode.string, Decode.succeed "" ]
            in
            Decode.map3 (\a b d -> List.member retryButtonId [ a, b, d ])
                (idAt [ "target" ])
                (idAt [ "target", "parentElement" ])
                (idAt [ "target", "parentElement", "parentElement" ])
                |> Decode.andThen
                    (\clicked ->
                        if clicked then
                            Decode.succeed (toMsg (RetriedSave key))

                        else
                            Decode.fail "not the retry of this card's save"
                    )

        saveRetry =
            case ( failure, c.onRetrySave ) of
                ( Just f, Just toApp ) ->
                    -- A disabled board has no move button to take the focus
                    -- when the line goes, so it draws no "Try again" either.
                    if Remote.isRetryable f.problem && not c.disabled then
                        Just ( f, toApp )

                    else
                        Nothing

                _ ->
                    Nothing

        sentence words =
            if List.any (\end -> String.endsWith end words) [ ".", "!", "?" ] then
                words

            else
                words ++ "."

        saveLine =
            case failure of
                Just f ->
                    Html.div [ Internal.cls [ "klar-kanban__save-problem" ] ]
                        [ Html.p [ Attr.id saveLineId ]
                            [ Html.text
                                ([ pick "Not saved." "Ikke lagret."
                                 , sentence (Remote.title c.locale f.problem)
                                 , Remote.detail c.locale f.problem |> Maybe.withDefault ""
                                 ]
                                    |> List.filter ((/=) "")
                                    |> String.join " "
                                )
                            ]
                        , case saveRetry of
                            Just ( _, toApp ) ->
                                Button.view
                                    [ Button.small
                                    , Button.secondary
                                    , Button.id retryButtonId
                                    , Button.loading f.retrying
                                    , Button.onClick (toApp (data.cardId card))
                                    , Button.ariaLabel (pick "Try again: " "Prøv igjen: " ++ data.title card)
                                    , Button.htmlAttrs [ Attr.attribute "aria-describedby" saveLineId ]
                                    ]
                                    (pick "Try again" "Prøv igjen")

                            Nothing ->
                                Html.text ""
                        ]

                Nothing ->
                    Html.text ""

        refused =
            active && refusal /= Nothing

        busy =
            case save of
                Just Saving ->
                    True

                Just (NotSaved f) ->
                    f.retrying

                _ ->
                    False

        -- The moving card is also described by the panel's "Not allowed" line.
        describedBy =
            [ Just helpId
            , Maybe.map (always saveLineId) failure
            , if refused then
                Just (Board.refusalId state.id)

              else
                Nothing
            ]
                |> List.filterMap identity
                |> String.join " "
    in
    ( if good then
        key

      else
        key ++ "-duplicate-" ++ String.fromInt index
    , Html.li
        [ Internal.classes [ ( "klar-kanban__card", True ), ( "klar-kanban__card--moving", active ), ( "klar-kanban__card--refused", refused ), ( "klar-kanban__card--saving", busy ), ( "klar-kanban__card--not-saved", failure /= Nothing ) ]

        -- A card whose save is on its way (also sent again) is busy: its place is not settled yet.
        , Internal.attrIf busy (Attr.attribute "aria-busy" "true")
        , case saveRetry of
            Just ( f, _ ) ->
                Internal.attrIf (not f.retrying) (Event.on "click" onSaveRetryClick)

            Nothing ->
                Internal.attrIf False (Event.on "click" onSaveRetryClick)
        ]
        [ Html.div [ Internal.cls [ "klar-kanban__card-head" ] ]
            [ if good then
                Html.button
                    [ Attr.type_ "button"
                    , Attr.id (handleId state.id key)
                    , Internal.cls [ "klar-kanban__handle" ]
                    , Attr.attribute "aria-label" (pick "Move " "Flytt " ++ data.title card)
                    , Attr.attribute "aria-describedby" describedBy
                    , Attr.attribute "aria-pressed"
                        (if active then
                            "true"

                         else
                            "false"
                        )

                    -- Refreshing or old data: aria-disabled, not disabled, so a
                    -- button that has focus keeps it while the data settles.
                    , Attr.disabled (not movable && not active && c.disabled)
                    , Internal.attrIf (not movable && not active && not c.disabled) (Attr.attribute "aria-disabled" "true")

                    -- Event.on, not Events.onClick: the message carries the board's
                    -- snapshot, and Elm would compare it with the last view's in
                    -- full, card by card (every card id of the board, per card).
                    , Event.on "click"
                        (Decode.succeed <|
                            toMsg
                                (if active then
                                    if canCommit then
                                        confirm

                                    else
                                        Cancel

                                 else if movable then
                                    Begin session

                                 else
                                    NoOp
                                )
                        )
                    , Event.preventDefaultOn "keydown"
                        (Internal.keyEvent
                            |> Decode.andThen
                                (\event ->
                                    if active && event.key == "Tab" then
                                        Decode.succeed ( toMsg Leave, False )

                                    else if event.ctrl || event.meta || event.alt || event.shift then
                                        Decode.fail "modified key"

                                    else
                                        case List.filter (Tuple.first >> (==) event.key) keys |> List.head of
                                            Just ( _, message ) ->
                                                Decode.succeed ( message, True )

                                            Nothing ->
                                                Decode.fail "unhandled key"
                                )
                        )
                    ]
                    [ Icon.view Icon.move ]

              else
                Html.text ""
            , case c.onOpen of
                Just open ->
                    Html.button [ Attr.type_ "button", Attr.id (titleId state.id domKey), Internal.cls [ "klar-kanban__title" ], Events.onClick (open (data.cardId card)) ] [ Html.text (data.title card) ]

                Nothing ->
                    Html.strong [ Internal.cls [ "klar-kanban__card-title" ] ] [ Html.text (data.title card) ]
            , saveMark
            ]
        , data.content card
        , saveLine
        ]
    )
