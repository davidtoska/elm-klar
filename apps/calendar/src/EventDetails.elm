module EventDetails exposing (isEditable, isGuest, view)

{-| The dialog that shows an event: when, where, who is invited and how they answered,
with the actions the person may take on it.
-}

import Copy.Event as Copy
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
import Klar.Locale as Locale
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Recurrence as Recurrence
import Klar.SegmentedControl as SegmentedControl
import Klar.Text as Text
import Klar.Theme as Theme
import Occurrence exposing (Occurrence)
import Ui


{-| The person is invited to it by somebody else.
-}
isGuest : Occurrence -> Bool
isGuest occ =
    Gcal.selfAttendee occ.event |> Maybe.map (not << .organizer) |> Maybe.withDefault False


{-| The person may change and delete it here.
-}
isEditable : Occurrence -> Bool
isEditable occ =
    Gcal.canEdit occ.calendar && not (isGuest occ) && occ.calendar.accessRole /= FreeBusyReader && not (Occurrence.isUnsupported occ)


view :
    { modal : Modal.State
    , onModal : Modal.Msg -> msg
    , onDelete : Occurrence -> msg
    , onEdit : Occurrence -> msg
    , onOpenPage : Occurrence -> msg
    , onRespond : Event -> ResponseStatus -> msg
    }
    -> Maybe Occurrence
    -> Overlay msg
view config details =
    case details of
        Nothing ->
            Modal.view config.onModal [] config.modal "Event" []

        Just occ ->
            let
                event =
                    occ.event

                busyOnly =
                    occ.calendar.accessRole == FreeBusyReader

                me =
                    Gcal.selfAttendee event

                openPage =
                    Button.view [ Button.ghost, Button.icon Icon.externalLink, Button.onClick (config.onOpenPage occ), Button.id "details-open-page" ]
                        (Copy.openPage Locale.en)

                line icon content =
                    Layout.row [ Layout.gap 2, Layout.alignStart ]
                        [ Html.span [ Attr.style "color" "var(--klar-text-muted)", Attr.style "padding-top" "2px" ] [ Icon.view icon ]
                        , Html.div [ Attr.style "min-width" "0", Attr.style "white-space" "pre-wrap", Attr.style "overflow-wrap" "anywhere" ] content
                        ]
            in
            Modal.view config.onModal
                [ Modal.subtitle (Format.dateLong Locale.en occ.date ++ " · " ++ Occurrence.timeRange occ)
                , Modal.medium
                , Modal.footerStart
                    (openPage
                        :: (if isEditable occ then
                                [ Button.view [ Button.danger, Button.ghost, Button.icon Icon.trash, Button.onClick (config.onDelete occ), Button.id "details-delete" ] "Delete" ]

                            else if isGuest occ then
                                [ Button.view [ Button.ghost, Button.icon Icon.trash, Button.onClick (config.onRespond event Declined), Button.id "details-delete" ] "Remove (declines)" ]

                            else
                                []
                           )
                    )
                , Modal.footer
                    (if isEditable occ then
                        [ Button.view [ Button.primary, Button.icon Icon.edit, Button.onClick (config.onEdit occ) ] "Edit" ]

                     else
                        []
                    )
                ]
                config.modal
                (if busyOnly then
                    "Busy"

                 else if event.summary == "" then
                    "(No title)"

                 else
                    event.summary
                )
                [ Layout.stack [ Layout.gap 3 ]
                    (List.filterMap identity
                        [ case Occurrence.rule event of
                            Just r ->
                                Just (line Icon.refresh [ Html.text (Recurrence.describe Locale.en r) ])

                            Nothing ->
                                if Ui.isRecurring event then
                                    Just (line Icon.refresh [ Html.text "Repeats (a rule this calendar cannot show)" ])

                                else
                                    Nothing
                        , Just
                            (line Icon.calendar
                                [ Html.text occ.calendar.summary ]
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
                                    Just (line Icon.user [ Html.text ("Organizer: " ++ Ui.nameOf o.displayName o.email) ])

                            Nothing ->
                                Nothing
                        , if List.isEmpty event.attendees || busyOnly then
                            Nothing

                          else
                            Just (viewGuests event)
                        , case me of
                            Just a ->
                                if a.organizer then
                                    Nothing

                                else
                                    Just
                                        (SegmentedControl.view
                                            [ SegmentedControl.label "Going?"
                                            , SegmentedControl.options
                                                [ SegmentedControl.option "accepted" "Yes"
                                                , SegmentedControl.option "tentative" "Maybe"
                                                , SegmentedControl.option "declined" "No"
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


viewGuests : Event -> Html msg
viewGuests event =
    let
        count status =
            List.length (List.filter (\a -> a.responseStatus == status) event.attendees)

        summary =
            [ ( count Accepted, "yes" ), ( count Tentative, "maybe" ), ( count Declined, "no" ), ( count NeedsAction, "awaiting" ) ]
                |> List.filter (\( n, _ ) -> n > 0)
                |> List.map (\( n, word ) -> String.fromInt n ++ " " ++ word)
                |> String.join ", "
    in
    Layout.stack [ Layout.gap 2 ]
        [ Layout.row [ Layout.gap 2, Layout.alignCenter ]
            [ Icon.view Icon.users
            , Text.strong (Format.plural Locale.en (List.length event.attendees) { one = "1 guest", other = String.fromInt (List.length event.attendees) ++ " guests" })
            , Text.muted summary
            ]
        , ListItem.list [ ListItem.density Theme.Compact, ListItem.ariaLabel "Guests" ]
            (List.map
                (\a ->
                    ListItem.view
                        [ ListItem.leading (Avatar.view [ Avatar.size Theme.Small ] (Ui.nameOf a.displayName a.email |> String.split " <" |> List.head |> Maybe.withDefault a.email))
                        , ListItem.secondary
                            (a.email
                                ++ (if a.organizer then
                                        " · organizer"

                                    else if a.optional then
                                        " · optional"

                                    else
                                        ""
                                   )
                            )
                        , ListItem.trailing [ answerBadge a.responseStatus ]
                        ]
                        (if a.displayName == "" then
                            a.email

                         else
                            a.displayName
                        )
                )
                event.attendees
            )
        ]


answerBadge : ResponseStatus -> Html msg
answerBadge status =
    case status of
        Accepted ->
            Badge.status Theme.Success "Going"

        Tentative ->
            Badge.status Theme.Warning "Maybe"

        Declined ->
            Badge.status Theme.Danger "Not going"

        NeedsAction ->
            Badge.status Theme.Neutral "Awaiting"
