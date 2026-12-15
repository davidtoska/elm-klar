module Page.Invitations exposing (pending, view)

{-| The invitations page: the events others have invited the person to, the ones
that wait for an answer first, and the notification inbox of the connections.

The page keeps no state of its own: the invitations are loaded by `Main` (the side
navigation shows their number) and an answer goes back to it as a message.

-}

import Context exposing (Context)
import Copy
import Gcal exposing (Event, ResponseStatus(..))
import Html exposing (Html)
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SegmentedControl as SegmentedControl
import Klar.Theme as Theme
import Route
import Ui


{-| The invitations that still wait for an answer from the person.
-}
pending : Remote (List Event) -> List Event
pending invites =
    Remote.toMaybe invites
        |> Maybe.withDefault []
        |> List.filter
            (\e ->
                case Gcal.selfAttendee e of
                    Just me ->
                        me.responseStatus == NeedsAction && not me.organizer

                    Nothing ->
                        False
            )


view :
    Context
    ->
        { invites : Remote (List Event)
        , inbox : Html msg
        , onAnswer : Event -> ResponseStatus -> msg
        , onRetry : msg
        }
    -> Html msg
view ctx config =
    let
        l =
            Context.locale ctx

        all =
            Remote.toMaybe config.invites |> Maybe.withDefault []

        invited =
            List.filter
                (\e ->
                    case Gcal.selfAttendee e of
                        Just a ->
                            not a.organizer

                        Nothing ->
                            False
                )
                all

        waiting =
            pending config.invites

        answered =
            List.filter (\e -> not (List.member e waiting)) invited
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.invitations l)
            , PageHeader.subtitle (Copy.invitationsSubtitle l)
            ]
        , config.inbox
        , Html.div []
            (RemoteView.view [ RemoteView.onRetry config.onRetry ]
                config.invites
                (\_ ->
                    if List.isEmpty invited then
                        [ EmptyState.view
                            [ EmptyState.icon Icon.mail
                            , EmptyState.title (Copy.noInvitations l)
                            , EmptyState.description (Copy.noInvitationsHelp l)
                            , EmptyState.actions [ Button.view [ Button.href (Link.internal (Route.href Route.Import)) ] (Copy.importInvitation l) ]
                            ]
                        ]

                    else
                        [ Layout.stack [ Layout.gap 4 ]
                            [ invitationList ctx config.onAnswer (Copy.waitingForAnswer l) waiting
                            , invitationList ctx config.onAnswer (Copy.answered l) answered
                            ]
                        ]
                )
            )
        ]


invitationList : Context -> (Event -> ResponseStatus -> msg) -> String -> List Event -> Html msg
invitationList ctx onAnswer title events =
    let
        l =
            Context.locale ctx
    in
    if List.isEmpty events then
        Html.text ""

    else
        Card.view [ Card.title title, Card.flush ]
            [ ListItem.list [ ListItem.ariaLabel title ]
                (List.map
                    (\event ->
                        let
                            me =
                                Gcal.selfAttendee event |> Maybe.map .responseStatus |> Maybe.withDefault NeedsAction
                        in
                        ListItem.view
                            [ ListItem.secondary
                                (Ui.describeTime l ctx event.start
                                    ++ (case event.organizer of
                                            Just o ->
                                                Copy.from l (Ui.nameOf o.displayName o.email)

                                            Nothing ->
                                                ""
                                       )
                                )
                            , ListItem.meta event.location
                            , ListItem.trailing
                                [ SegmentedControl.view
                                    [ SegmentedControl.options
                                        [ SegmentedControl.option "accepted" (Copy.yes l)
                                        , SegmentedControl.option "tentative" (Copy.maybe l)
                                        , SegmentedControl.option "declined" (Copy.no l)
                                        ]
                                    , SegmentedControl.selected
                                        (if me == NeedsAction then
                                            ""

                                         else
                                            Gcal.responseToString me
                                        )
                                    , SegmentedControl.onChange (\k -> onAnswer event (Gcal.responseFromString k))
                                    , SegmentedControl.label (Copy.goingTo l event.summary)
                                    , SegmentedControl.labelHidden
                                    , SegmentedControl.size Theme.Small
                                    ]
                                ]
                            ]
                            event.summary
                    )
                    events
                )
            ]
