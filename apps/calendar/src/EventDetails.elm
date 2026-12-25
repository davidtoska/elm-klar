module EventDetails exposing (answers, isEditable, view)

{-| The dialog that shows an event: when, where, who is invited and how they answered,
with the actions the person may take on it.
-}

import Context exposing (Context)
import Copy.Calendar as Copy
import Copy.Event
import Gcal exposing (AccessRole(..), Event, ResponseStatus(..))
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Recurrence as Recurrence
import Klar.SegmentedControl as SegmentedControl
import Klar.Text as Text
import Klar.Theme as Theme
import Occurrence exposing (Occurrence)
import Ui


{-| The person is invited to it by somebody else, and may answer.
-}
answers : { a | permissions : List String } -> Occurrence -> Bool
answers ctx occ =
    Context.mayWrite ctx && isGuest occ


isGuest : Occurrence -> Bool
isGuest occ =
    Gcal.selfAttendee occ.event |> Maybe.map (not << .organizer) |> Maybe.withDefault False


{-| The person may change and delete it here. `ctx` has the permissions of the person's role.
-}
isEditable : { a | permissions : List String } -> Occurrence -> Bool
isEditable ctx occ =
    Context.mayWrite ctx && Gcal.canEdit occ.calendar && not (isGuest occ) && occ.calendar.accessRole /= FreeBusyReader && not (Occurrence.isUnsupported occ)


view :
    Context
    ->
        { modal : Modal.State
        , onModal : Modal.Msg -> msg
        , onDelete : Occurrence -> msg
        , onEdit : Occurrence -> msg
        , onOpenPage : Occurrence -> msg
        , onRespond : Event -> ResponseStatus -> msg
        }
    -> Maybe Occurrence
    -> Overlay msg
view ctx config details =
    let
        l =
            Context.locale ctx
    in
    case details of
        Nothing ->
            Modal.view config.onModal [ Modal.settings ctx.settings ] config.modal (Copy.event l) []

        Just occ ->
            let
                event =
                    occ.event

                busyOnly =
                    occ.calendar.accessRole == FreeBusyReader

                me =
                    Gcal.selfAttendee event

                openPage =
                    Button.view [ Button.settings ctx.settings, Button.ghost, Button.icon Icon.externalLink, Button.onClick (config.onOpenPage occ), Button.id "details-open-page" ]
                        (Copy.Event.openPage l)

                line icon content =
                    Layout.row [ Layout.gap 2, Layout.alignStart ]
                        [ Html.span [ Attr.style "color" "var(--klar-text-muted)", Attr.style "padding-top" "2px" ] [ Icon.view icon ]
                        , Html.div [ Attr.style "min-width" "0", Attr.style "white-space" "pre-wrap", Attr.style "overflow-wrap" "anywhere" ] content
                        ]
            in
            Modal.view config.onModal
                [ Modal.settings ctx.settings
                , Modal.subtitle (Format.dateLong l occ.date ++ " · " ++ Occurrence.timeRange l occ)
                , Modal.medium
                , Modal.footerStart
                    (openPage
                        :: (if isEditable ctx occ then
                                [ Button.view [ Button.settings ctx.settings, Button.danger, Button.ghost, Button.icon Icon.trash, Button.onClick (config.onDelete occ), Button.id "details-delete" ] (Copy.delete l) ]

                            else if answers ctx occ then
                                [ Button.view [ Button.settings ctx.settings, Button.ghost, Button.icon Icon.trash, Button.onClick (config.onRespond event Declined), Button.id "details-delete" ] (Copy.removeDeclines l) ]

                            else
                                []
                           )
                    )
                , Modal.footer
                    (if isEditable ctx occ then
                        [ Button.view [ Button.settings ctx.settings, Button.primary, Button.icon Icon.edit, Button.onClick (config.onEdit occ) ] (Copy.edit l) ]

                     else
                        []
                    )
                ]
                config.modal
                (if busyOnly then
                    Copy.busy l

                 else if event.summary == "" then
                    Copy.noTitle l

                 else
                    event.summary
                )
                [ Layout.stack [ Layout.gap 3 ]
                    (List.filterMap identity
                        [ case Occurrence.rule event of
                            Just r ->
                                Just (line Icon.refresh [ Html.text (Recurrence.describe l r) ])

                            Nothing ->
                                if Ui.isRecurring event then
                                    Just (line Icon.refresh [ Html.text (Copy.unknownRule l) ])

                                else
                                    Nothing
                        , Just
                            (line Icon.calendar
                                [ Html.text (Occurrence.calendarName l occ) ]
                            )
                        , if event.location == "" || busyOnly then
                            Nothing

                          else
                            Just (line Icon.mapPin [ Html.text event.location ])
                        , if event.description == "" || busyOnly then
                            Nothing

                          else
                            Just (line Icon.fileText [ Html.text event.description ])
                        , case event.organizer of
                            Just o ->
                                if busyOnly then
                                    Nothing

                                else
                                    Just (line Icon.user [ Html.text (Copy.organizer l (Ui.nameOf o.displayName o.email)) ])

                            Nothing ->
                                Nothing
                        , if List.isEmpty event.attendees || busyOnly then
                            Nothing

                          else
                            Just (viewGuests ctx event)
                        , case me of
                            Just a ->
                                if not (answers ctx occ) then
                                    Nothing

                                else
                                    Just
                                        (SegmentedControl.view
                                            [ SegmentedControl.settings ctx.settings
                                            , SegmentedControl.label (Copy.going l)
                                            , SegmentedControl.options
                                                [ SegmentedControl.option "accepted" (Copy.yes l)
                                                , SegmentedControl.option "tentative" (Copy.maybe l)
                                                , SegmentedControl.option "declined" (Copy.no l)
                                                ]
                                            , SegmentedControl.selected
                                                (if a.responseStatus == NeedsAction then
                                                    ""

                                                 else
                                                    Gcal.responseToString a.responseStatus
                                                )
                                            , SegmentedControl.onChange (\k -> config.onRespond event (Gcal.responseFromString k))
                                            , SegmentedControl.id "details-answer"
                                            ]
                                        )

                            Nothing ->
                                Nothing
                        ]
                    )
                ]


viewGuests : Context -> Event -> Html msg
viewGuests ctx event =
    let
        l =
            Context.locale ctx

        -- A room is a place, not somebody who comes; the event page counts the same people.
        ( rooms, people ) =
            List.partition .resource event.attendees

        count status =
            List.length (List.filter (\a -> a.responseStatus == status) people)

        summary =
            [ ( count Accepted, Copy.yes l ), ( count Tentative, Copy.maybe l ), ( count Declined, Copy.no l ), ( count NeedsAction, Copy.awaiting l ) ]
                |> List.filter (\( n, _ ) -> n > 0)
                |> List.map (\( n, word ) -> String.fromInt n ++ " " ++ String.toLower word)
                |> String.join ", "
    in
    Layout.stack [ Layout.gap 2 ]
        [ Layout.stack [ Layout.gap 1 ]
            (List.map
                (\room ->
                    Layout.row [ Layout.gap 2, Layout.alignCenter ]
                        [ Icon.view Icon.building
                        , Html.text
                            (if room.displayName == "" then
                                room.email

                             else
                                room.displayName
                            )
                        , Text.muted (Copy.Event.roomAnswer l (Gcal.responseToString room.responseStatus))
                        ]
                )
                rooms
            )
        , Layout.row [ Layout.gap 2, Layout.alignCenter ]
            [ Icon.view Icon.users
            , Text.strong (Copy.Event.guestCount l (List.length people))
            , Text.muted summary
            ]
        , ListItem.list [ ListItem.density Theme.Compact, ListItem.ariaLabel (Copy.guests l) ]
            (List.map
                (\a ->
                    ListItem.view
                        [ ListItem.leading (Avatar.view [ Avatar.settings ctx.settings, Avatar.size Theme.Small ] (Ui.nameOf a.displayName a.email |> String.split " <" |> List.head |> Maybe.withDefault a.email))
                        , ListItem.secondary
                            (a.email
                                ++ (if a.organizer then
                                        Copy.isOrganizer l

                                    else if a.optional then
                                        " · " ++ Copy.Event.optional l

                                    else
                                        ""
                                   )
                            )
                        , ListItem.trailing [ answerBadge l a.responseStatus ]
                        ]
                        (if a.displayName == "" then
                            a.email

                         else
                            a.displayName
                        )
                )
                people
            )
        ]


answerBadge : Locale -> ResponseStatus -> Html msg
answerBadge l status =
    case status of
        Accepted ->
            Badge.status Theme.Success (Copy.isGoing l)

        Tentative ->
            Badge.status Theme.Warning (Copy.maybe l)

        Declined ->
            Badge.status Theme.Danger (Copy.notGoing l)

        NeedsAction ->
            Badge.status Theme.Neutral (Copy.awaiting l)
