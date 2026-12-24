module Copy.Pages exposing
    ( audit
    , bookingPages
    , calendar
    , calendars
    , dashboard
    , events
    , importing
    , invitations
    , meetingsReport
    , organization
    , people
    , roomList
    , roomRequests
    , rooms
    , roomsReport
    , settings
    , titleAudit
    , titleBookingEdit
    , titleBookingNew
    , titleBookingPages
    , titleCalendars
    , titleCalendarsNew
    , titleDashboard
    , titleDated
    , titleEventDetail
    , titleEventEdit
    , titleEventEditNew
    , titleEventFind
    , titleEvents
    , titleHome
    , titleImport
    , titleInvitations
    , titleMeetingsReport
    , titleNotFound
    , titleOrganization
    , titlePeople
    , titlePerson
    , titleRoomDetail
    , titleRoomDisplay
    , titleRoomEdit
    , titleRoomEditNew
    , titleRoomList
    , titleRoomRequests
    , titleRoomSign
    , titleRoomsBoard
    , titleRoomsReport
    , titleSearch
    , titleSettings
    , titleTeam
    , titleUsers
    , titleWorkplace
    , users
    , workplace
    )

{-| The names of the pages: in the navigation and as the title of the browser window. The English
ones are read by the frozen browser files, letter for letter.
-}

import Klar.Locale as Locale exposing (Locale)


t : String -> String -> Locale -> String
t en nb l =
    if l == Locale.nb then
        nb

    else
        en


titleHome : Locale -> String
titleHome =
    t "Calendar" "Kalender"


titleDated : Locale -> String
titleDated =
    t "Calendar" "Kalender"


titleWorkplace : Locale -> String
titleWorkplace =
    t "Company workspace · Northstar" "Bedriftsområde · Northstar"


titleInvitations : Locale -> String
titleInvitations =
    t "Invitations · Calendar" "Invitasjoner · Kalender"


titleImport : Locale -> String
titleImport =
    t "Import · Calendar" "Import · Kalender"


titleEvents : Locale -> String
titleEvents =
    t "Events · Calendar" "Hendelser · Kalender"


titleRoomsBoard : Locale -> String
titleRoomsBoard =
    t "Rooms · Calendar" "Rom · Kalender"


titleBookingPages : Locale -> String
titleBookingPages =
    t "Booking pages · Calendar" "Bestillingssider · Kalender"


titleBookingNew : Locale -> String
titleBookingNew =
    t "New booking page · Calendar" "Ny bestillingsside · Kalender"


titleBookingEdit : Locale -> String
titleBookingEdit =
    t "Edit booking page · Calendar" "Rediger bestillingsside · Kalender"


titleTeam : Locale -> String
titleTeam =
    t "Team day · Calendar" "Teamets dag · Kalender"


titleRoomRequests : Locale -> String
titleRoomRequests =
    t "Room requests · Calendar" "Romforespørsler · Kalender"


titleEventDetail : Locale -> String
titleEventDetail =
    t "Event · Calendar" "Hendelse · Kalender"


titleEventEdit : Locale -> String
titleEventEdit =
    t "New event · Calendar" "Ny hendelse · Kalender"


titleEventEditNew : Locale -> String
titleEventEditNew =
    t "Edit event · Calendar" "Rediger hendelse · Kalender"


titleEventFind : Locale -> String
titleEventFind =
    t "Find a time · Calendar" "Finn et tidspunkt · Kalender"


titleSearch : Locale -> String
titleSearch =
    t "Search · Calendar" "Søk · Kalender"


titleDashboard : Locale -> String
titleDashboard =
    t "Dashboard · Calendar" "Dashbord · Kalender"


titlePeople : Locale -> String
titlePeople =
    t "People · Calendar" "Personer · Kalender"


titlePerson : Locale -> String
titlePerson =
    t "Person · Calendar" "Person · Kalender"


titleSettings : Locale -> String
titleSettings =
    t "Settings · Calendar" "Innstillinger · Kalender"


titleOrganization : Locale -> String
titleOrganization =
    t "Organisation · Calendar" "Organisasjon · Kalender"


titleUsers : Locale -> String
titleUsers =
    t "Users and roles · Calendar" "Brukere og roller · Kalender"


titleRoomList : Locale -> String
titleRoomList =
    t "Room list · Calendar" "Romliste · Kalender"


titleRoomDetail : Locale -> String
titleRoomDetail =
    t "Room · Calendar" "Rom · Kalender"


titleRoomEdit : Locale -> String
titleRoomEdit =
    t "New room · Calendar" "Nytt rom · Kalender"


titleRoomEditNew : Locale -> String
titleRoomEditNew =
    t "Edit room · Calendar" "Rediger rom · Kalender"


titleRoomDisplay : Locale -> String
titleRoomDisplay =
    t "Door display · Calendar" "Dørskjerm · Kalender"


titleRoomSign : Locale -> String
titleRoomSign =
    t "Door sign · Calendar" "Dørskilt · Kalender"


titleMeetingsReport : Locale -> String
titleMeetingsReport =
    t "Meeting load · Calendar" "Møtebelastning · Kalender"


titleRoomsReport : Locale -> String
titleRoomsReport =
    t "Room utilisation · Calendar" "Rombruk · Kalender"


titleAudit : Locale -> String
titleAudit =
    t "Audit log · Calendar" "Revisjonslogg · Kalender"


titleCalendars : Locale -> String
titleCalendars =
    t "Calendars · Calendar" "Kalendere · Kalender"


titleCalendarsNew : Locale -> String
titleCalendarsNew =
    t "One calendar · Calendar" "En kalender · Kalender"


titleNotFound : Locale -> String
titleNotFound =
    t "Page not found · Calendar" "Siden finnes ikke · Kalender"


calendar : Locale -> String
calendar =
    t "Calendar" "Kalender"


dashboard : Locale -> String
dashboard =
    t "Dashboard" "Dashbord"


events : Locale -> String
events =
    t "Events" "Hendelser"


rooms : Locale -> String
rooms =
    t "Rooms" "Rom"


roomList : Locale -> String
roomList =
    t "Room list" "Romliste"


roomRequests : Locale -> String
roomRequests =
    t "Room requests" "Romforespørsler"


people : Locale -> String
people =
    t "People" "Personer"


workplace : Locale -> String
workplace =
    t "Company workspace" "Bedriftsområde"


invitations : Locale -> String
invitations =
    t "Invitations" "Invitasjoner"


importing : Locale -> String
importing =
    t "Connections and import" "Tilkoblinger og import"


calendars : Locale -> String
calendars =
    t "Calendars" "Kalendere"


bookingPages : Locale -> String
bookingPages =
    t "Booking pages" "Bestillingssider"


settings : Locale -> String
settings =
    t "Settings" "Innstillinger"


meetingsReport : Locale -> String
meetingsReport =
    t "Meeting load" "Møtebelastning"


roomsReport : Locale -> String
roomsReport =
    t "Room utilisation" "Rombruk"


organization : Locale -> String
organization =
    t "Organisation" "Organisasjon"


users : Locale -> String
users =
    t "Users and roles" "Brukere og roller"


audit : Locale -> String
audit =
    t "Audit log" "Revisjonslogg"
