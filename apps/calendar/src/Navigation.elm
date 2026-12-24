module Navigation exposing (entries, keys)

{-| The side navigation: the pages a person may open, with the number of invitations waiting on
the invitations page. The room requests are only listed for those who decide them.
-}

import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale exposing (Locale)
import Klar.SideNav as SideNav
import Route exposing (Page(..))


keys : Ids Page
keys =
    Ids.list
        (\page ->
            case page of
                CalendarPage ->
                    "calendar"

                WorkplacePage ->
                    "workplace"

                InvitationsPage ->
                    "invitations"

                ImportPage ->
                    "import"

                EventsPage ->
                    "events"

                RoomsPage ->
                    "rooms"

                RoomRequestsPage ->
                    "room-requests"

                -- Not entries of the navigation: `Route.navPage` stands another page in for them.
                EventPage ->
                    "event"

                EventEditPage ->
                    "event-edit"

                NotFoundPage ->
                    "not-found"
        )
        [ CalendarPage, EventsPage, RoomsPage, RoomRequestsPage, WorkplacePage, InvitationsPage, ImportPage ]


entries : { invitations : Int, permissions : List String, locale : Locale } -> List (SideNav.Entry Page msg)
entries config =
    let
        item page en nb href =
            SideNav.item keys { key = page, label = Locale.pick config.locale { en = en, nb = nb }, href = href }
    in
    List.concat
        [ [ item CalendarPage "Calendar" "Kalender" "#/" |> SideNav.withIcon Icon.calendar
          , item EventsPage "Events" "Hendelser" "#/events" |> SideNav.withIcon Icon.list
          , item RoomsPage "Rooms" "Rom" "#/rooms" |> SideNav.withIcon Icon.building
          ]
        , if List.member "room.decide" config.permissions then
            [ item RoomRequestsPage "Room requests" "Romforespørsler" "#/room-requests" |> SideNav.withIcon Icon.inbox ]

          else
            []
        , [ item WorkplacePage "Company workspace" "Bedriftsområde" "#/workplace" |> SideNav.withIcon Icon.briefcase
          , item InvitationsPage "Invitations" "Invitasjoner" "#/invitations"
                |> SideNav.withIcon Icon.mail
                |> (if config.invitations > 0 then
                        SideNav.withCount config.invitations

                    else
                        identity
                   )
          , item ImportPage "Connections and import" "Tilkoblinger og import" "#/import" |> SideNav.withIcon Icon.upload
          ]
        ]
