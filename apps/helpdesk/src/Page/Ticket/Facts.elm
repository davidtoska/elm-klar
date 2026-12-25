module Page.Ticket.Facts exposing (customer, details, history, organisation, related)

{-| The read-only parts of the ticket page: the plain facts, the customer and organisation
cards, and the content of the History and Related tabs.
-}

import Api
import Api.Session as Api
import Api.Tickets as Api
import Copy
import Copy.Names as Names
import Copy.NewTicket
import Copy.Properties as Props
import Copy.Session as Copy
import Copy.Sla
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Route exposing (Route(..))
import Sla
import Trail


details : Settings -> Api.Ticket -> Html msg
details settings ticket =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (Copy.details l), Card.headingLevel 2 ]
        [ DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.text (Copy.channel l) (Copy.NewTicket.channelName l ticket.channel)
            , DescriptionList.text (Copy.firstResponse l)
                (case ticket.firstRespondedAt of
                    Just at ->
                        Copy.Sla.answeredAt l ++ " " ++ Fmt.dateTime settings at

                    Nothing ->
                        Copy.Sla.due l (Fmt.dateTime settings ticket.firstResponseDueAt)
                )
            , DescriptionList.text (Copy.resolution l)
                (case ticket.resolvedAt of
                    Just at ->
                        Copy.Sla.solvedAt l ++ " " ++ Fmt.dateTime settings at

                    Nothing ->
                        -- The stored due time is not the one it will have when the ticket opens again.
                        if Sla.paused ticket.slaInfo then
                            Copy.Sla.dueWhilePaused l

                        else
                            Copy.Sla.due l (Fmt.dateTime settings ticket.resolutionDueAt)
                )
            , DescriptionList.text (Copy.createdAt l) (Fmt.dateTime settings ticket.createdAt)
            , DescriptionList.text (Copy.updatedAt l) (Fmt.dateTime settings ticket.updatedAt)
            ]
        ]


customer : Settings -> Api.Customer -> Html msg
customer settings who =
    let
        l =
            Settings.locale settings
    in
    Card.view [ Card.title (Copy.customer l), Card.headingLevel 2, Card.subtitle (Copy.customerTickets l who.tickets who.open) ]
        [ DescriptionList.view [ DescriptionList.settings settings ]
            [ DescriptionList.values (Locale.pick l { nb = "Navn", en = "Name" })
                [ Html.a [ Attr.href (Route.href (Customer who.id)), Attr.id "customer-link" ] [ Html.text who.name ] ]
            , DescriptionList.text (Copy.email l) who.email
            , DescriptionList.text (Copy.phone l) who.phone
            ]
        ]


organisation : Settings -> Api.Customer -> Html msg
organisation settings who =
    Card.view [ Card.title (Props.organisation (Settings.locale settings)), Card.headingLevel 2 ]
        [ Html.a [ Attr.href (Route.href (Organisation who.orgId)), Attr.id "organisation-link" ] [ Html.text who.org ] ]


{-| The History tab: the ticket's audit trail, newest first.
-}
history : Settings -> Api.Detail -> Html msg
history settings detail =
    let
        l =
            Settings.locale settings

        entry index h =
            AuditLog.entry { id = index, actor = Names.actor l h.actor, action = Names.action l h.action, at = h.at }
                |> (case Trail.sentence settings h of
                        "" ->
                            identity

                        said ->
                            AuditLog.withDetail said
                   )
    in
    AuditLog.view [ AuditLog.id "ticket-history", AuditLog.settings settings ]
        { label = Props.historyLabel l
        , ids = Ids.int
        , entries = Remote.Loaded (List.indexedMap entry detail.history)
        }


{-| The Related tab: other tickets of the customer and of the organisation.
-}
related : Settings -> Api.Detail -> Html msg
related settings detail =
    let
        l =
            Settings.locale settings

        group title briefs =
            Card.view [ Card.title title, Card.headingLevel 2 ]
                (if List.isEmpty briefs then
                    [ Text.muted (Props.noneYet l) ]

                 else
                    [ Layout.stack [ Layout.gap 2 ]
                        (List.map
                            (\b ->
                                Layout.row [ Layout.gap 2, Layout.alignBaseline ]
                                    [ Html.a [ Attr.href (Route.href (Ticket b.id)) ] [ Html.text ("#" ++ String.fromInt b.id ++ " " ++ b.subject) ]
                                    , Badge.status (Fmt.statusTone b.status) (Copy.statusName l b.status)
                                    ]
                            )
                            briefs
                        )
                    ]
                )
    in
    Layout.stack [ Layout.gap 4, Layout.id "ticket-related" ]
        [ group (Props.customerTickets l) detail.related
        , group (Props.organisationTickets l) detail.orgRelated
        , Card.view [ Card.title (Locale.pick l { nb = "Lenkede artikler", en = "Linked articles" }), Card.headingLevel 2, Card.id "ticket-articles" ]
            (if List.isEmpty detail.articles then
                [ Text.muted (Locale.pick l { nb = "Ingen svar har lenket til en artikkel.", en = "No reply has linked an article." }) ]

             else
                [ Layout.stack [ Layout.gap 2 ]
                    (List.map (\a -> Html.a [ Attr.href (Route.href (KbArticle a.id)) ] [ Html.text a.title ]) detail.articles)
                ]
            )
        ]
