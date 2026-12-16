module Navigation exposing (entries, keys)

{-| The side navigation: the four pages, with the number of invitations waiting on the
invitations page.
-}

import Klar.Icon as Icon
import Klar.Ids as Ids exposing (Ids)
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

                -- Not entries of the navigation: `Route.navPage` stands another page in for them.
                EventPage ->
                    "event"

                EventEditPage ->
                    "event-edit"

                NotFoundPage ->
                    "not-found"
        )
        [ CalendarPage, EventsPage, WorkplacePage, InvitationsPage, ImportPage ]


entries : Int -> List (SideNav.Entry Page msg)
entries invitations =
    [ SideNav.item keys { key = CalendarPage, label = "Calendar", href = "#/" } |> SideNav.withIcon Icon.calendar
    , SideNav.item keys { key = EventsPage, label = "Events", href = "#/events" } |> SideNav.withIcon Icon.list
    , SideNav.item keys { key = WorkplacePage, label = "Company workspace", href = "#/workplace" }
    , SideNav.item keys { key = InvitationsPage, label = "Invitations", href = "#/invitations" }
        |> SideNav.withIcon Icon.mail
        |> (if invitations > 0 then
                SideNav.withCount invitations

            else
                identity
           )
    , SideNav.item keys { key = ImportPage, label = "Connections and import", href = "#/import" } |> SideNav.withIcon Icon.upload
    ]
