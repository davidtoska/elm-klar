module Klar.Kanban.ViewColumn exposing (draw)

{-| One stage of the board: its header or strip, its count, its cards and the retry of a failed load.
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
import Klar.Kanban.ViewCard as ViewCard
import Klar.Remote as Remote
import Klar.Skeleton as Skeleton
import Set


draw : Env cardId columnId card msg -> Int -> ColumnData columnId card -> ( String, Html msg )
draw env columnIndex col =
    let
        { toMsg, c, data, state, current, good, available, sessionIntact } =
            env
    in
    let
        pick en nb =
            Say.pick c.locale en nb

        number =
            Say.number c.locale

        saveOfCard card =
            Board.saveOfCard c data card

        drawCard =
            ViewCard.draw env { colKey = colKey, movable = movable }

        colKey =
            Ids.toKey data.columnIds col.id

        titleId =
            state.id ++ "-column-" ++ String.fromInt columnIndex

        items =
            cardList col

        ready =
            readiness col.cards

        count =
            List.length items

        -- The server's count (`withTotalCount`): the cards given and those it cut.
        unloaded =
            Board.unloadedOf col

        known =
            count + unloaded

        -- The end of a column the server cut: how many cards it has that the board was not given.
        unloadedLine =
            if unloaded > 0 then
                Html.p [ Internal.cls [ "klar-kanban__unloaded" ] ]
                    [ Html.text
                        (number unloaded
                            ++ (if unloaded == 1 then
                                    pick " more card not loaded" " kort til er ikke lastet"

                                else
                                    pick " more cards not loaded" " kort til er ikke lastet"
                               )
                            ++ " ("
                            ++ number count
                            ++ pick " of " " av "
                            ++ number known
                            ++ pick " loaded)" " lastet)"
                        )
                    ]

            else
                Html.text ""

        -- A column without cards is never full: its count is not known.
        full =
            hasData ready && (col.limit |> Maybe.map (\maximum -> known >= maximum) |> Maybe.withDefault False)

        over =
            hasData ready && (col.limit |> Maybe.map (\maximum -> known > maximum) |> Maybe.withDefault False)

        movable =
            available && ready == Ready

        holdsMoving =
            Maybe.map .source state.session == Just colKey

        collapsedNow =
            Set.member colKey state.collapsed && not holdsMoving

        -- Only what is known: the count once there are cards, else the limit alone.
        countBadge strip =
            let
                state_ =
                    if strip && ready /= Ready then
                        [ Html.span [ Internal.cls [ "klar-kanban__state" ] ] [ Html.text (Say.readinessWord c.locale ready) ] ]

                    else
                        []
            in
            if hasData ready then
                Html.span [ Internal.classes [ ( "klar-kanban__count", True ), ( "klar-kanban__count--full", full ), ( "klar-kanban__count--over", over ) ] ]
                    ([ Html.text (number known ++ (col.limit |> Maybe.map (\cap -> " / " ++ number cap) |> Maybe.withDefault ""))
                     , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text (pick " cards" " kort") ]
                     ]
                        ++ state_
                    )

            else
                case ( col.limit, strip ) of
                    ( Nothing, False ) ->
                        Html.text ""

                    _ ->
                        Html.span [ Internal.cls [ "klar-kanban__count" ] ]
                            ((col.limit |> Maybe.map (\cap -> [ Html.text (Say.limitText c.locale cap) ]) |> Maybe.withDefault []) ++ state_)

        -- The card being moved and the last moved card are always drawn, so
        -- their move buttons exist for the keyboard and for focus after a move;
        -- so is a card whose save is on its way or failed (`saves`).
        pinned =
            [ Maybe.map .card state.session, Maybe.map .card state.last ] |> List.filterMap identity

        pinnedEnd =
            items
                |> List.indexedMap (\index card -> ( index, card ))
                |> List.filter (\( _, card ) -> List.member (Ids.toKey data.cardIds (data.cardId card)) pinned || holdsSave (saveOfCard card))
                |> List.map (Tuple.first >> (+) 1)
                |> List.maximum
                |> Maybe.withDefault 0

        drawn =
            min count (max pinnedEnd (Dict.get colKey state.shown |> Maybe.withDefault pageSize))

        hidden =
            count - drawn

        showMore =
            if hidden > 0 then
                let
                    firstNew =
                        items |> List.drop drawn |> List.head |> Maybe.map (data.cardId >> Ids.toKey data.cardIds) |> Maybe.withDefault ""

                    focusId =
                        if good && movable then
                            handleId state.id firstNew

                        else if hidden > pageSize then
                            moreId state.id colKey

                        else
                            state.id
                in
                Html.div [ Internal.cls [ "klar-kanban__more" ] ]
                    [ Button.view [ Button.small, Button.id (moreId state.id colKey), Button.onClick (toMsg (ShowMore colKey drawn focusId)) ]
                        (pick "Show " "Vis " ++ number (min pageSize hidden) ++ pick " more" " til")
                    , Html.span [ Internal.cls [ "klar-kanban__hidden" ] ]
                        [ Html.text (number drawn ++ pick " of " " av " ++ number count ++ pick " shown" " vist") ]
                    ]

            else
                Html.text ""

        -- The body of an open column is one `Freshness.region` in every state of its
        -- cards, so focus after "Try again" (whose button goes away) lands on it.
        -- Its status line says once that the column loads, failed or is old.
        retryMsg =
            c.onRetryColumn |> Maybe.andThen (\toApp -> toApp colKey)

        buttonId =
            retryId state.id colKey

        -- A retry click bubbles up to the column: the application's message from
        -- the button, then the board's, which moves focus to the column's body
        -- (or its expand button) once the button has gone. Both retry buttons
        -- count: this column's own (by id) and the old-data marker's (by the
        -- class of the span around it). The few levels cover the button's
        -- icon and label.
        onRetryClick =
            let
                at path =
                    Decode.map2 Tuple.pair
                        (Decode.oneOf [ Decode.at (path ++ [ "id" ]) Decode.string, Decode.succeed "" ])
                        (Decode.oneOf [ Decode.at (path ++ [ "className" ]) Decode.string, Decode.succeed "" ])

                isRetry ( elementId, className ) =
                    elementId == buttonId || List.member "klar-stale__action" (String.words className)
            in
            Decode.map4 (\a b d e -> List.any isRetry [ a, b, d, e ])
                (at [ "target" ])
                (at [ "target", "parentElement" ])
                (at [ "target", "parentElement", "parentElement" ])
                (at [ "target", "parentElement", "parentElement", "parentElement" ])
                |> Decode.andThen
                    (\clicked ->
                        if clicked && retryMsg /= Nothing then
                            Decode.succeed (toMsg (Retried colKey))

                        else
                            Decode.fail "not a retry button"
                    )

        retryButton problem compact =
            case ( retryMsg, Remote.isRetryable problem ) of
                ( Just msg, True ) ->
                    if compact then
                        -- A collapsed strip has room for the icon only.
                        Button.iconOnly
                            [ Button.small
                            , Button.ghost
                            , Button.id buttonId
                            , Button.loading (Remote.isRefreshing col.cards)
                            , Button.onClick msg
                            ]
                            Icon.refresh
                            (pick "Try again: " "Prøv igjen: " ++ col.title)

                    else
                        Button.view
                            [ Button.small
                            , Button.id buttonId
                            , Button.icon Icon.refresh
                            , Button.loading (Remote.isRefreshing col.cards)
                            , Button.onClick msg
                            , Button.ariaLabel (pick "Try again: " "Prøv igjen: " ++ col.title)
                            ]
                            (pick "Try again" "Prøv igjen")

                _ ->
                    Html.text ""

        -- The moving card's own column lost its cards: this invisible element's
        -- animation start (it does nothing visible) ends the move.
        lostSignal =
            if holdsMoving then
                Html.span
                    [ Internal.cls [ "klar-kanban__lost" ]
                    , Attr.attribute "aria-hidden" "true"
                    , Event.on "animationstart"
                        (Decode.field "animationName" Decode.string
                            |> Decode.andThen
                                (\name ->
                                    -- The keyframes share the element's class name.
                                    if name == "klar-kanban__lost" then
                                        Decode.succeed (toMsg (SourceLost colKey))

                                    else
                                        Decode.fail "another animation"
                                )
                        )
                    ]
                    []

            else
                Html.text ""

        drawBody =
            let
                ( settled, freshness ) =
                    Freshness.settle col.cards

                spoken =
                    case settled of
                        Remote.Loaded _ ->
                            if ready == Old then
                                col.title ++ ": " ++ Freshness.announcement c.locale c.settings freshness

                            else
                                ""

                        Remote.Failed problem ->
                            col.title ++ ": " ++ Remote.title c.locale problem

                        _ ->
                            pick "Loading cards in " "Laster kort i " ++ col.title
            in
            Freshness.region (regionId state.id colKey)
                [ Internal.cls [ "klar-kanban__body" ], Internal.attrIf (ready == Waiting) (Attr.attribute "aria-busy" "true") ]
                spoken
                (case settled of
                    Remote.Loaded _ ->
                        [ Freshness.wrap { locale = c.locale, settings = c.settings, onRetry = retryMsg, inline = True }
                            []
                            freshness
                            [ if full then
                                Html.p [ Internal.cls [ "klar-kanban__limit" ] ]
                                    [ Html.text
                                        (if over then
                                            pick "WIP limit exceeded" "Grensen for pågående arbeid er overskredet"

                                         else
                                            pick "WIP limit reached" "Grensen for pågående arbeid er nådd"
                                        )
                                    ]

                              else
                                Html.text ""
                            , if List.isEmpty items then
                                if unloaded > 0 then
                                    Html.text ""

                                else
                                    Html.p [ Internal.cls [ "klar-kanban__empty" ] ] [ Html.text (pick "No cards" "Ingen kort") ]

                              else
                                Keyed.ol [ Internal.cls [ "klar-kanban__cards" ] ] (List.indexedMap drawCard (List.take drawn items))
                            , showMore
                            , unloadedLine
                            ]
                        ]

                    Remote.Failed problem ->
                        [ Html.div [ Internal.cls [ "klar-kanban__failed" ] ]
                            [ Html.p [ Internal.cls [ "klar-kanban__problem" ] ]
                                [ Icon.view Icon.errorCircle
                                , Html.span [] [ Html.text (Remote.title c.locale problem) ]
                                ]
                            , case Remote.detail c.locale problem of
                                Just detail ->
                                    Html.p [ Internal.cls [ "klar-kanban__detail" ] ] [ Html.text detail ]

                                Nothing ->
                                    Html.text ""
                            , retryButton problem False
                            , lostSignal
                            ]
                        ]

                    _ ->
                        [ Html.ol [ Internal.cls [ "klar-kanban__cards", "klar-kanban__skeleton" ], Attr.attribute "aria-hidden" "true" ]
                            (List.repeat 3 (Html.li [ Internal.cls [ "klar-kanban__card" ] ] [ Skeleton.lines 2 ]))
                        , lostSignal
                        ]
                )
    in
    ( if good then
        colKey

      else
        colKey ++ "-duplicate-" ++ String.fromInt columnIndex
    , if collapsedNow then
        -- A narrow strip: the heading holds the one button, named by the title and count.
        Html.section [ Internal.classes [ ( "klar-kanban__column", True ), ( "klar-kanban__column--collapsed", True ) ], Attr.attribute "aria-labelledby" titleId, Event.on "click" onRetryClick ]
            [ Internal.heading c.headingLevel
                [ Attr.id titleId, Internal.cls [ "klar-kanban__strip-heading" ] ]
                [ Html.button
                    [ Attr.type_ "button"
                    , Attr.id (toggleId state.id colKey)
                    , Internal.cls [ "klar-kanban__strip" ]
                    , Attr.attribute "aria-expanded" "false"
                    , Attr.title (pick "Expand stage" "Vis kolonnen")
                    , Events.onClick (toMsg (Toggle colKey))
                    ]
                    [ Icon.view Icon.chevronRight
                    , Html.span [ Internal.cls [ "klar-kanban__strip-title" ] ] [ Html.text col.title ]
                    , countBadge True
                    ]
                ]

            -- A failed column can be tried again without opening it.
            , case col.cards of
                Remote.Failed problem ->
                    Html.div [ Internal.cls [ "klar-kanban__strip-retry" ] ] [ retryButton problem True ]

                _ ->
                    Html.text ""
            ]

      else
        Html.section [ Internal.cls [ "klar-kanban__column" ], Attr.attribute "aria-labelledby" titleId, Event.on "click" onRetryClick ]
            [ Html.header [ Internal.cls [ "klar-kanban__column-head" ] ]
                [ Internal.heading c.headingLevel [ Attr.id titleId ] [ Html.text col.title ]
                , countBadge False
                , Html.button
                    [ Attr.type_ "button"
                    , Attr.id (toggleId state.id colKey)
                    , Internal.cls [ "klar-kanban__toggle" ]
                    , Attr.attribute "aria-expanded" "true"
                    , Attr.attribute "aria-label" (pick "Collapse " "Fold sammen " ++ col.title)
                    , Attr.title (pick "Collapse stage" "Fold sammen kolonnen")
                    , Attr.disabled holdsMoving
                    , Events.onClick (toMsg (Toggle colKey))
                    ]
                    [ Icon.view Icon.chevronLeft ]
                ]
            , drawBody
            ]
    )
