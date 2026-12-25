module Context exposing (Context, Out(..), Undoable, Visitor, locale, mayWrite)

{-| What every signed-in page is given, and what a page may ask of the shell. `eventMinutes` is how
long a new event is: the person's own choice, shortened by "speedy meetings". `page` is the page that is
open: an answer may reach a page the person has left.

`Out` is the small union of COMMON 1.15: a page never reaches into `Main`'s model, it
returns what it wants done.

-}

import Api exposing (User)
import Editor exposing (Editor)
import Gcal exposing (CalendarEntry, Event, ResponseStatus)
import Klar.Date exposing (Date)
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Occurrence exposing (Occurrence)
import Route
import Time


type alias Context =
    { settings : Settings
    , user : User
    , zone : Time.Zone
    , zoneName : String
    , now : Time.Posix
    , today : Date
    , calendars : List CalendarEntry
    , people : List User
    , permissions : List String
    , eventMinutes : Int
    , address : String
    , page : Route.Page
    }


{-| What a page of a visitor is given (E2): nobody is signed in. `address` is the page's own address
without the fragment, for the links that are sent.
-}
type alias Visitor =
    { settings : Settings, now : Time.Posix, address : String }


{-| A write the person may take back from its toast: `undoOf` is the Idempotency-Key of the
write (PATCH with `undoOf`); an empty key means a new event that Undo cancels (quick create
writes through the Google-shaped route, which has no undo of its own).
-}
type alias Undoable =
    { calendarId : String, eventId : String, title : String, undoOf : String }


type Out
    = Notify Theme.Tone String
    | OfferUndo String Undoable
    | Reload
    | SignedInAs User
    | EntryChanged CalendarEntry
    | AskDeleteCalendar CalendarEntry String
    | AskUnsubscribe CalendarEntry String
    | CalendarGone String
    | NewCalendar String
    | SettingsChanged
    | Display Settings
    | OpenEditor Editor String
    | ShowDetails Occurrence String
    | AskDeleteEvent Occurrence
    | Answer Event ResponseStatus
    | ModalClosed
    | Deleted
    | EventGone Occurrence
    | ShowShare String
    | Go String
    | SessionLost
    | OpenDaysAway String
    | PrintPage


{-| The language a page writes in.
-}
locale : Context -> Locale
locale ctx =
    Settings.locale ctx.settings


{-| Does the person's role write in calendars at all? A calendar's own access list says which ones;
an auditor owns a calendar and writes in none, and the server refuses it too.
-}
mayWrite : { a | permissions : List String } -> Bool
mayWrite { permissions } =
    List.member "calendar.write" permissions
