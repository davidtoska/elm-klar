module Klar.Table.Bulk exposing (..)

{-| Bulk-selection controls and their announcement and export actions.
-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Json.Decode as Decode
import Klar.Button as Button
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Table.DomIds exposing (bulkDomId)
import Klar.Table.Export exposing (viewExportMenu)
import Klar.Table.Selection exposing (atLimit, everyRowCanBeSelected, isBlockTable, isPicked, selectableCount, selectableKeys, selectionText)
import Klar.Table.Types exposing (Ctx, Msg(..), Picked(..), Popup(..))
import Set exposing (Set)


viewBulkBar : Ctx row msg -> Html msg
viewBulkBar ctx =
    let
        t =
            ctx.t

        count =
            selectionText ctx

        -- a server that did not count (or a block table on its estimate) has only
        -- a lower bound: "all matching" is then said with no number
        matchingCounted =
            clientMode || ctx.data.totalKnown

        allPageSelected =
            not (List.isEmpty ctx.pageKeys) && List.all (isPicked ctx.model.selection) ctx.pageKeys

        -- a server table that scrolls over blocks has only some rows: as in server mode
        clientMode =
            ctx.config.server == Nothing && not (isBlockTable ctx)

        -- client mode: what "select all N matching" selects (matching rows that are not disabled)
        selectableTotal =
            if clientMode then
                selectableCount ctx

            else
                ctx.data.total

        allMatchingSelected =
            case ctx.model.selection of
                AllPicked except ->
                    Set.isEmpty except

                Picked keys ->
                    clientMode
                        && selectableTotal
                        > 0
                        && Set.size keys
                        >= selectableTotal
                        && (everyRowCanBeSelected ctx || List.all (\key -> Set.member key keys) (selectableKeys ctx))

        note value =
            Html.span [ Internal.cls [ "klar-table__bulk-note" ] ] [ Html.text value ]

        -- Selected rows the user cannot see. Client mode knows they are left out
        -- by the search or a filter. A server only gives the current page, so
        -- there it is "not on this page": other pages, or rows a new search
        -- or filter took away. Either way the count in the bar is not a
        -- surprise when a bulk action then acts on all of them.
        hiddenCount =
            -- a block table has only some of its rows: none is said to be out of sight
            if isBlockTable ctx then
                0

            else
                hiddenOutOfSight

        hiddenOutOfSight =
            case ( ctx.model.selection, ctx.config.server, ctx.config.rowId ) of
                ( Picked keys, Nothing, Just toId ) ->
                    if Set.isEmpty keys || ctx.data.total == ctx.data.available then
                        -- no row is left out, so none of the selected rows is out of sight
                        0

                    else
                        Set.size keys - ctx.data.countMatching (\_ row -> Set.member (toId row) keys)

                ( Picked keys, Just _, _ ) ->
                    Set.size keys - List.length (List.filter (\key -> Set.member key keys) ctx.pageKeys)

                _ ->
                    0

        hiddenNote =
            note
                (if clientMode then
                    t.hiddenSelected hiddenCount

                 else
                    t.selectedElsewhere hiddenCount
                )

        prompt =
            case ctx.config.maxSelection of
                Just most ->
                    -- no "Select all N matching" with a limit; at the limit the bar
                    -- says why the other boxes cannot be ticked
                    (if atLimit ctx then
                        [ note (t.selectionLimit most) ]

                     else
                        []
                    )
                        ++ (if hiddenCount > 0 then
                                [ hiddenNote ]

                            else
                                []
                           )

                Nothing ->
                    unlimitedPrompt

        unlimitedPrompt =
            if allMatchingSelected && selectableTotal > List.length ctx.pageKeys then
                note
                    (if matchingCounted then
                        t.allMatching selectableTotal

                     else
                        t.allMatchingUncounted
                    )
                    :: (if hiddenCount > 0 then
                            [ hiddenNote ]

                        else
                            []
                       )

            else if allPageSelected && selectableTotal > List.length ctx.pageKeys then
                [ note (t.allOnPage (List.length ctx.pageKeys))
                , Button.view
                    [ Button.link
                    , if clientMode then
                        -- the keys of every matching row are found when the button is
                        -- clicked, not on every render while it is shown
                        Button.htmlAttrs
                            [ Event.on "click"
                                (Decode.succeed ()
                                    |> Decode.map (\_ -> ctx.toMsg (MatchingSelected (selectableKeys ctx)))
                                )
                            ]

                      else
                        Button.onClick (ctx.toMsg AllMatchingPicked)
                    ]
                    (if matchingCounted then
                        t.selectAllMatching selectableTotal

                     else
                        t.selectAllMatchingUncounted
                    )
                ]

            else if hiddenCount > 0 then
                [ hiddenNote ]

            else
                []
    in
    Html.div
        [ Internal.cls [ "klar-table__bulk" ]
        , Attr.id (bulkDomId ctx.model.id)
        , Attr.tabindex -1
        , Attr.attribute "role" "region"
        , Attr.attribute "aria-label" count
        ]
        [ Html.span [ Internal.cls [ "klar-table__bulk-count", "klar-tabular" ] ] [ Html.text count ]
        , Html.div [ Internal.cls [ "klar-table__bulk-prompt" ] ] prompt
        , Html.div [ Internal.cls [ "klar-table__bulk-actions" ] ]
            ((case ctx.config.export of
                Just filename ->
                    [ viewExportMenu ctx BulkExportPopup filename ]

                Nothing ->
                    []
             )
                ++ ctx.config.bulkActions
                ++ [ Button.view
                        [ Button.small
                        , Button.ghost
                        , Button.onClick (ctx.toMsg (SelectionCleared (ctx.model.id ++ "-select-page")))
                        ]
                        t.clearSelection
                   ]
            )
        ]
