module Context exposing (Context, Out(..), locale)

{-| What every signed-in page is given, and what a page may ask of the shell.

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
    }


type Out
    = Notify Theme.Tone String
    | OfferUndo String Int
    | Reload
    | SignedInAs User
    | EntryChanged CalendarEntry
    | AskDeleteCalendar CalendarEntry
    | AskUnsubscribe CalendarEntry
    | OpenEditor Editor String
    | ShowDetails Occurrence String
    | AskDeleteEvent Occurrence
    | Answer Event ResponseStatus
    | ModalClosed
    | Deleted
    | Go String
    | SessionLost


{-| The language a page writes in.
-}
locale : Context -> Locale
locale ctx =
    Settings.locale ctx.settings
