module KeysTest exposing (suite)

{-| Every page and dialog makes the keys of its own writes, all from the one seed of the visit. The server takes a
key it knows with another body for a mistake (422), so no two of them may count from the same word.
-}

import Api
import Api.Away as AwayApi
import Away
import CalendarSettings
import Connections
import Context exposing (Context)
import DeleteConfirm
import Event.Quick as Quick
import Expect
import Klar.Api as KlarApi
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.Settings as Settings
import Notices
import Page.Admin.Organization as Organization
import Page.Admin.Users as Users
import Page.Book as Book
import Page.BookManage as BookManage
import Page.Booking.Detail as BookingPage
import Page.Booking.List as BookingList
import Page.Booking.Wizard as BookingWizard
import Page.Calendar.State as CalendarState
import Page.Calendars as Calendars
import Page.Event as EventPage
import Page.EventEdit as EventEdit
import Page.Events as Events
import Page.Inbox as Inbox
import Page.People.Detail as PersonPage
import Page.Rooms.Board as Board
import Page.Rooms.Detail as Room
import Page.Rooms.Display as Door
import Page.Rooms.Edit as RoomEdit
import Page.Rooms.List as RoomList
import Page.Rooms.Requests as Requests
import Page.Settings as SettingsPage
import Page.Team as Team
import Preferences
import Route
import Set
import Test exposing (Test, describe, test)
import Time
import Workplace


{-| The keys of everything `Session.forget` and `Main.init` make from one seed. `Delegates.removing` has none until
its dialog is opened.
-}
all : String -> List KlarApi.Keys
all seed =
    let
        calendar =
            CalendarState.init seed Route.Home

        board =
            Board.init seed

        team =
            Team.init seed

        calendars =
            Calendars.init seed

        settings =
            SettingsPage.init seed

        organization =
            Organization.init seed

        users =
            Users.init seed

        events =
            Events.init seed

        quick =
            Quick.init seed

        confirm =
            DeleteConfirm.init seed

        dialog =
            CalendarSettings.init seed

        away =
            Away.init seed

        bookingPage =
            BookingPage.init seed

        editor =
            EventEdit.init seed

        door =
            Door.init seed

        roomList =
            RoomList.init seed

        requests =
            Requests.init seed
    in
    [ calendar.move.keys
    , calendar.move.openings
    , calendar.choices.keys
    , board.keys
    , board.openings
    , board.move.keys
    , board.move.openings
    , team.move.keys
    , team.move.openings
    , calendars.keys
    , calendars.form.keys
    , calendars.form.openings
    , calendars.feeds.keys
    , calendars.feeds.removing
    , calendars.feeds.openings
    , settings.keys
    , settings.hours.keys
    , settings.delegates.keys
    , settings.delegates.openings
    , (PersonPage.init seed).hours.keys
    , organization.keys
    , organization.siteKeys
    , organization.siteOpenings
    , users.keys
    , users.dialogs.keys
    , users.dialogs.openings
    , events.keys
    , events.cancel.keys
    , events.cancel.openings
    , (EventPage.init seed).reply.keys
    , quick.keys
    , quick.openings
    , confirm.keys
    , confirm.openings
    , dialog.keys
    , dialog.openings
    , away.keys
    , away.openings
    , bookingPage.keys
    , bookingPage.openings
    , (BookingList.init seed).keys
    , (BookingWizard.init seed).keys
    , (Book.init seed).keys
    , (BookManage.init seed).keys
    , editor.keys
    , editor.openings
    , (Inbox.init seed).keys
    , (Room.init seed).keys
    , (RoomEdit.init seed).keys
    , door.keys
    , door.openings
    , roomList.keys
    , roomList.openings
    , requests.keys
    , requests.openings
    , (Notices.init seed).keys
    , (Preferences.init seed).keys
    , (Connections.init seed).keys
    , (Workplace.init seed).keys
    ]


context : Context
context =
    { settings = Settings.default
    , user = { name = "Bob Hansen", email = "bob@example.com" }
    , zone = Time.utc
    , zoneName = "Europe/Oslo"
    , now = Time.millisToPosix 0
    , today = Date.fromEpochDay 20000
    , calendars = []
    , people = []
    , permissions = []
    , eventMinutes = 30
    , address = ""
    , page = Route.CalendarPage
    }


{-| The request of a write as the dialog sent it: the same keys, address and body give the same key.
-}
sent : Api.Write a -> Away.Model -> KlarApi.Request (KlarApi.Reply a)
sent w model =
    KlarApi.write { method = w.method, url = w.path, body = Just w.body } w.decoder model.keys |> Tuple.second


keyOf : KlarApi.Request a -> String
keyOf request =
    List.map Tuple.second request.headers |> String.concat


set : Api.Write Int
set =
    AwayApi.set { from = Date.fromEpochDay 20001, to = Date.fromEpochDay 20002, note = "" }


press : Away.Msg -> Away.Model -> Away.Model
press msg model =
    let
        ( next, _, _ ) =
            Away.update context msg model
    in
    next


{-| The dialog is open, days were set, and the answer was lost.
-}
lost : Away.Model
lost =
    let
        opened =
            Away.open "" (Away.init "S") |> Tuple.first

        saving =
            press Away.Save { opened | days = DateRangePicker.setValue (Just ( Date.fromEpochDay 20001, Date.fromEpochDay 20002 )) opened.days }
    in
    press (Away.Saved ((sent set saving).read KlarApi.NoAnswer)) saving


suite : Test
suite =
    describe "The keys of the writes"
        [ test "no two pages or dialogs of a visit make the same key" <|
            \_ ->
                let
                    first =
                        List.map (KlarApi.newKey >> Tuple.second) (all "S")
                in
                first
                    |> List.filter (\key -> List.length (List.filter ((==) key) first) > 1)
                    |> Set.fromList
                    |> Expect.equal Set.empty
        , test "all of them have a seed" <|
            \_ ->
                List.filter (KlarApi.newKey >> Tuple.second >> (==) "") (all "S") |> List.length |> Expect.equal 0
        , test "days away sent again after a lost answer are the same write" <|
            \_ ->
                ( lost.sending, keyOf (sent set (press Away.Save lost)) )
                    |> Expect.equal ( False, keyOf (sent set lost) )
        , test "days away set again after they were ended are another write, also when the answer to the first was lost" <|
            \_ ->
                let
                    ending =
                        press (Away.Remove "a1") lost

                    ended =
                        press (Away.Removed ((sent (AwayApi.end "a1") ending).read (KlarApi.Answered 200 "{}"))) ending
                in
                ( ended.sending, keyOf (sent set (press Away.Save ended)) == keyOf (sent set lost) )
                    |> Expect.equal ( False, False )
        ]
