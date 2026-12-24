module Agenda exposing (openerId, view)

{-| The agenda: the events of the next days as lists, a heading for each day
that has any. `Klar.TimeGrid` draws the day, the weeks and the month; a list of
days is not a grid, so it is `Klar.ListItem` rows.
-}

import Context exposing (Context)
import Copy.Calendar as Copy
import Copy.Views
import Gcal exposing (AccessRole(..))
import Html exposing (Html)
import Klar.Button as Button
import Klar.ContextMenu as ContextMenu
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Text as Text
import Occurrence exposing (Occurrence)


{-| The DOM id of the row that opens an occurrence, so the details dialog can
give the focus back to it when it closes.
-}
openerId : Occurrence -> String
openerId occ =
    "occurrence-" ++ String.replace " " "-" (String.replace "/" "-" occ.key)


{-| The id of a row: an occurrence that spans days has one row for each day, and only the
row of its first day has the id of `openerId`.
-}
rowId : Date -> Occurrence -> String
rowId day o =
    if floor (toFloat o.start / 1440) == Date.toEpochDay day then
        openerId o

    else
        openerId o ++ "-" ++ Date.toIso day


{-| `onMore` asks for the next 30 days; `context` is the state of the one context menu of the page
(its target is the key of the occurrence).
-}
view :
    Context
    ->
        { onOpen : Occurrence -> msg
        , onMore : msg
        , toContext : ContextMenu.Msg String -> msg
        , context : ContextMenu.State String
        }
    -> Date
    -> Int
    -> List Occurrence
    -> Html msg
view ctx config from days occurrences =
    let
        l =
            Context.locale ctx

        dates =
            List.map (\i -> Date.addDays i from) (List.range 0 (days - 1))

        ofDay day =
            let
                start =
                    Date.toEpochDay day * 1440
            in
            occurrences
                |> List.filter (Occurrence.covers start (start + 1440))
                |> List.sortBy (\o -> ( o.start, o.event.summary ))

        heading day =
            Format.dateLong l day
                ++ (if day == ctx.today then
                        " · " ++ Copy.Views.today l

                    else
                        ""
                   )

        -- KLAR GAP: a ListItem row takes no context menu, so each row is its own list inside a ContextMenu.area.
        row day o =
            ContextMenu.area config.toContext
                config.context
                { id = "agenda-row-" ++ rowId day o, target = o.key }
                [ ListItem.list [ ListItem.bordered, ListItem.ariaLabel (Occurrence.title l o ++ ", " ++ Occurrence.timeRange l o) ] [ rowView day o ] ]

        rowView day o =
            ListItem.view
                [ ListItem.icon
                    (if o.allDay then
                        Icon.calendar

                     else
                        Icon.clock
                    )
                , ListItem.secondary
                    (String.join " · "
                        (List.filter ((/=) "")
                            [ Occurrence.calendarName l o
                            , if o.calendar.accessRole == FreeBusyReader then
                                ""

                              else
                                o.event.location
                            ]
                        )
                    )
                , ListItem.meta (Occurrence.timeRange l o)
                , ListItem.onClick (config.onOpen o)
                , ListItem.id (rowId day o)
                ]
                (Occurrence.title l o)

        sections =
            List.filterMap
                (\day ->
                    case ofDay day of
                        [] ->
                            Nothing

                        occs ->
                            Just
                                (Layout.stack [ Layout.gap 2 ]
                                    [ Text.heading (heading day)
                                    , Layout.stack [ Layout.gap 1 ] (List.map (row day) occs)
                                    ]
                                )
                )
                dates
    in
    Layout.stack [ Layout.gap 4 ]
        [ if List.isEmpty sections then
            EmptyState.view
                [ EmptyState.settings ctx.settings
                , EmptyState.icon Icon.calendar
                , EmptyState.title (Copy.agendaEmpty l)
                , EmptyState.description (Copy.agendaEmptyHelp l days (Format.dateLong l from))
                ]

          else
            Layout.stack [ Layout.gap 4 ] sections
        , Button.view [ Button.settings ctx.settings, Button.onClick config.onMore, Button.id "agenda-more" ] (Copy.agendaMore l)
        ]
