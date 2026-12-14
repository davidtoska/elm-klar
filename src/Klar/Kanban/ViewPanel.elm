module Klar.Kanban.ViewPanel exposing (draw)

{-| The move panel of the board: the destination and position selectors with their buttons.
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
import Klar.Kanban.Board as Board exposing (accepts, cardList, findStage, handleId, hasData, holdsSave, moreId, pageSize, readiness, regionId, retryId, saveId, saveRetryId, sizeWithout, stageOf, toggleId)
import Klar.Kanban.Say as Say
import Klar.Kanban.Types exposing (Action(..), CardSave(..), ColumnData, Env, Readiness(..), Reason(..), Session)
import Klar.Remote as Remote
import Klar.Skeleton as Skeleton
import Set


draw : Env cardId columnId card msg -> List (ColumnData columnId card) -> Html msg
draw { toMsg, c, data, state, current, good, available, sessionIntact } columns =
    let
        pick en nb =
            Say.pick c.locale en nb

        number =
            Say.number c.locale

        stageLabel key =
            columns
                |> List.filterMap
                    (\col ->
                        if Ids.toKey data.columnIds col.id == key then
                            Just col.title

                        else
                            Nothing
                    )
                |> List.head
                |> Maybe.withDefault ""
    in
    case state.session of
        Nothing ->
            Html.text ""

        Just session ->
            let
                unchanged =
                    sessionIntact

                destination =
                    findStage session.target current

                maximum =
                    destination |> Maybe.map (sizeWithout session) |> Maybe.withDefault 0

                safe =
                    available && unchanged
            in
            Html.div [ Internal.cls [ "klar-kanban__move" ], Attr.attribute "role" "group", Attr.attribute "aria-label" (pick "Move " "Flytt " ++ session.title) ]
                [ Html.strong [] [ Html.text (pick "Moving: " "Flytter: " ++ session.title) ]
                , if unchanged then
                    Html.text ""

                  else
                    Html.p [] [ Html.text (Say.reasonText c.locale BoardChanged) ]
                , Html.label [ Internal.cls [ "klar-kanban__control" ] ]
                    [ Html.span [] [ Html.text (pick "Destination" "Mål") ]
                    , Html.select [ Attr.value session.target, Attr.disabled (not safe), Events.onInput (\key -> toMsg (SelectColumn key current)) ]
                        (List.map
                            (\col ->
                                let
                                    stage =
                                        stageOf data.cardIds data.columnIds data.cardId col

                                    key =
                                        stage.key

                                    open =
                                        accepts session stage

                                    capText =
                                        col.limit |> Maybe.map (\cap -> " / " ++ number cap) |> Maybe.withDefault ""

                                    -- A column without cards gets no invented count: its limit and its state.
                                    facts =
                                        if hasData stage.ready then
                                            number (List.length stage.cards)
                                                ++ capText
                                                ++ (if stage.ready /= Ready then
                                                        ", " ++ Say.readinessWord c.locale stage.ready

                                                    else if open then
                                                        ""

                                                    else
                                                        pick ", full" ", full"
                                                   )

                                        else
                                            (col.limit |> Maybe.map (\cap -> Say.limitText c.locale cap ++ ", ") |> Maybe.withDefault "")
                                                ++ Say.readinessWord c.locale stage.ready
                                in
                                Html.option [ Attr.value key, Attr.selected (key == session.target), Attr.disabled (not open) ]
                                    [ Html.text (col.title ++ " (" ++ facts ++ ")") ]
                            )
                            columns
                        )
                    ]
                , Html.label [ Internal.cls [ "klar-kanban__control" ] ]
                    [ Html.span [] [ Html.text (pick "Position" "Plassering") ]
                    , Html.select [ Attr.value (String.fromInt session.position), Attr.disabled (not safe), Events.onInput (String.toInt >> Maybe.map SelectPosition >> Maybe.withDefault NoOp >> toMsg) ]
                        (List.range 0 maximum |> List.map (\index -> Html.option [ Attr.value (String.fromInt index), Attr.selected (session.position == index) ] [ Html.text (number (index + 1) ++ pick " of " " av " ++ number (maximum + 1)) ]))
                    ]
                , Button.view [ Button.small, Button.primary, Button.disabled (not safe), Button.onClick (toMsg (Commit current)) ] (pick "Move here" "Flytt hit")
                , Button.view [ Button.small, Button.onClick (toMsg Cancel) ] (pick "Cancel" "Avbryt")
                , Html.span [ Internal.cls [ "klar-kanban__destination" ] ] [ Html.text (stageLabel session.target ++ " · " ++ pick "position " "plassering " ++ number (session.position + 1)) ]
                ]
