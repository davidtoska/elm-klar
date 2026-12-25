module Keys exposing (shortcuts)

{-| The keys of the application (plan section 7): those that work everywhere, and those of the
page on screen. One list for the listener, the subscription, the update and the help sheet.
-}

import App exposing (Model, Msg(..), contextOf, isSignedIn)
import Copy.Search as Copy
import Dialogs
import Klar.Settings as Settings
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Navigation
import Page.Calendar as Calendar
import Page.Inbox as Inbox
import Page.Rooms.Requests as RoomRequests
import Route exposing (Page(..))


shortcuts : Model -> List (Shortcut Msg)
shortcuts model =
    if isSignedIn model then
        case Dialogs.shortcuts DialogsMsg { locale = Settings.locale model.settings, permissions = model.permissions } model.dialogs of
            [] ->
                general model ++ ofPage model

            ofDialog ->
                general model ++ ofDialog

    else
        []


general : Model -> List (Shortcut Msg)
general model =
    let
        l =
            Settings.locale model.settings

        go place =
            place.key
                |> Maybe.map
                    (\char ->
                        Shortcut.shortcut (Shortcut.sequence [ Shortcut.char 'g', Shortcut.char char ]) (Copy.goTo l) place.label (Visit place.href)
                    )
    in
    [ Shortcut.shortcut (Shortcut.mod (Shortcut.char 'k')) (Copy.general l) (Copy.openPalette l) (OpenPalette "") |> Shortcut.inInputs
    , Shortcut.shortcut (Shortcut.char '/') (Copy.general l) (Copy.openSearch l) (Visit "#/search")
    , Shortcut.shortcut (Shortcut.char '?') (Copy.general l) (Copy.showKeys l) (OpenKeys "")
    ]
        ++ List.filterMap go (Navigation.places { permissions = model.permissions, locale = l })


{-| `Shortcut` does not fire these in a field or while a dialog is open.
-}
ofPage : Model -> List (Shortcut Msg)
ofPage model =
    case ( model.page, contextOf model ) of
        ( InvitationsPage, Just ctx ) ->
            Inbox.shortcuts InboxMsg ctx model.inbox

        ( RoomRequestsPage, Just ctx ) ->
            RoomRequests.shortcuts RoomRequestsMsg ctx model.roomRequests

        ( CalendarPage, Just _ ) ->
            calendar model

        _ ->
            []


calendar : Model -> List (Shortcut Msg)
calendar model =
    let
        l =
            Settings.locale model.settings

        on key label msg =
            Shortcut.shortcut (Shortcut.char key) (Copy.calendarGroup l) (label l) (CalendarMsg msg)
    in
    (if List.member "calendar.write" model.permissions then
        [ on 'c' Copy.createEvent Calendar.OpenNew ]

     else
        []
    )
        ++ [ on 't' Copy.goToday Calendar.GoToday
           , on 'j' Copy.nextPeriod Calendar.GoNext
           , on 'n' Copy.nextPeriod Calendar.GoNext
           , on 'k' Copy.previousPeriod Calendar.GoPrevious
           , on 'p' Copy.previousPeriod Calendar.GoPrevious
           , on 'd' Copy.day (Calendar.SetMode "day")
           , on 'x' Copy.workWeek (Calendar.SetMode "workweek")
           , on 'w' Copy.week (Calendar.SetMode "week")
           , on 'm' Copy.month (Calendar.SetMode "month")
           , on 'a' Copy.agenda (Calendar.SetMode "agenda")
           , Shortcut.shortcut (Shortcut.char 'r') (Copy.calendarGroup l) (Copy.refresh l) Reload
           ]
