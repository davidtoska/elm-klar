module Page.Ticket.Banner exposing (badges, collision, duplicate, merged)

{-| The parts of a ticket's header that the ticket page and the inbox's detail pane share:
the badges and the collision banner.
-}

import Api.Tickets as Api
import Copy
import Copy.Collision
import Copy.Topic
import Fmt
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Format as Format
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme as Theme
import Route exposing (Route(..))
import Ui


{-| Who else has the ticket open: avatars, what they do, and the time of a draft. A polite
live region, so a screen reader finishes its sentence first.
-}
collision : Settings -> List Api.Presence -> Html msg
collision settings others =
    let
        l =
            Settings.locale settings

        line other =
            Layout.stack [ Layout.gap 0 ]
                (Text.strong
                    (if other.mode == "replying" then
                        Copy.Collision.replyingLine l other.name

                     else
                        Copy.Collision.viewingLine l other.name
                    )
                    :: (case other.draftAt of
                            Just at ->
                                [ Text.caption (Copy.Collision.draftFrom l other.name (Format.time (Settings.zone settings) at)) ]

                            Nothing ->
                                []
                       )
                )
    in
    if List.isEmpty others then
        Html.text ""

    else
        Alert.viewWith
            [ Alert.tone Theme.Warning
            , Alert.polite
            , Alert.id "collision-banner"
            , Alert.settings settings
            ]
            [ Layout.row [ Layout.gap 3, Layout.alignCenter ]
                [ Avatar.group [ Avatar.maxShown 3, Avatar.settings settings ] (List.map (\o -> Avatar.entry o.name) others)
                , Layout.stack [ Layout.gap 2 ] (List.map line others)
                ]
            ]


{-| S31: "Possible duplicate: #n, 25 min earlier - Compare and merge". The link goes to the
merge screen of this ticket when the person may merge.
-}
duplicate : Settings -> Bool -> Int -> Maybe Api.Duplicate -> Html msg
duplicate settings canMerge ticketId hint =
    let
        l =
            Settings.locale settings
    in
    case hint of
        Nothing ->
            Html.text ""

        Just d ->
            Alert.viewWith
                [ Alert.tone Theme.Warning
                , Alert.id "duplicate-hint"
                , Alert.settings settings
                ]
                [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                    [ Text.strong
                        (Copy.p l
                            ("Mulig duplikat: #"
                                ++ String.fromInt d.id
                                ++ ", "
                                ++ String.fromInt d.minutes
                                ++ (if d.earlier then
                                        " min tidligere"

                                    else
                                        " min senere"
                                   )
                            )
                            ("Possible duplicate: #"
                                ++ String.fromInt d.id
                                ++ ", "
                                ++ String.fromInt d.minutes
                                ++ (if d.earlier then
                                        " min earlier"

                                    else
                                        " min later"
                                   )
                            )
                        )
                    , if canMerge then
                        Link.view [ Link.id "duplicate-merge-link", Link.settings settings ]
                            (Link.internal
                                (Route.href
                                    (if d.earlier then
                                        TicketMerge ticketId (Just d.id)

                                     else
                                        TicketMerge d.id (Just ticketId)
                                    )
                                )
                            )
                            (Copy.p l "Sammenlign og slå sammen" "Compare and merge")

                      else
                        Html.text ""
                    ]
                ]


{-| The alert that takes the place of the composer on a merged ticket: where it went.
-}
merged : Settings -> Maybe Int -> Html msg
merged settings target =
    let
        l =
            Settings.locale settings
    in
    case target of
        Nothing ->
            Html.text ""

        Just id ->
            Alert.viewWith
                [ Alert.tone Theme.Info, Alert.id "merged-alert", Alert.settings settings ]
                [ Layout.row [ Layout.gap 3, Layout.alignCenter, Layout.wrap ]
                    [ Text.strong (Copy.p l ("Denne saken er slått sammen med #" ++ String.fromInt id ++ ".") ("This ticket was merged into #" ++ String.fromInt id ++ "."))
                    , Link.view [ Link.id "merged-link", Link.settings settings ] (Link.internal (Route.href (Ticket id))) (Copy.p l ("Åpne #" ++ String.fromInt id) ("Open #" ++ String.fromInt id))
                    ]
                ]


badges : Settings -> Api.Ticket -> List (Html msg)
badges settings ticket =
    let
        l =
            Settings.locale settings
    in
    [ Badge.status (Fmt.statusTone ticket.status) (Copy.statusName l ticket.status)
    , Badge.status (Fmt.priorityTone ticket.priority) (Copy.priorityName l ticket.priority)
    , Ui.slaChip settings ticket
    ]
        ++ (case Copy.Topic.ofTicket l ticket of
                Just name ->
                    [ Badge.status Theme.Neutral name ]

                Nothing ->
                    []
           )
