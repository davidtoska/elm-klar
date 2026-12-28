module Klar.Settings exposing
    ( Settings, default
    , withLocale, withZone, withNow, withPlatform, withDensity, withTheme, withMode
    , locale, zone, now, today, platform, density, theme, mode
    , Platform, pc, mac, platformFromUserAgent
    , encodePreferences, preferencesDecoder
    , Saving, idleSaving, requestSave, saveFinished, isSaving
    , scope
    , time, dateTime, toDate
    )

{-| What the application says once: the language of the built-in text, the time zone of
the times people read, the time now (and so the day today), the keyboard (for the keys
written in hints), how tightly things are packed (the density), and the theme and mode
(light or dark) of the look. Keep one `Settings` in the model and draw the page from it.

Use when: the application has a language, a clock or a density of its own, which is every application: keep one `Settings` in the model and draw the page from it.
Do not use when: you want colors of your own; the application picks one of the ten themes of `Klar.Theme`, and nothing else.
Quick path: `default`, `withLocale`, `withZone`, `withNow`, `withPlatform`, `withDensity`, `withTheme`, `withMode`, `AppShell.settings`, `Klar.stylesheetFor`

    import Klar
    import Klar.AppShell as AppShell
    import Klar.Locale as Locale
    import Klar.Settings as Settings exposing (Settings)
    import Task
    import Time

    type alias Model =
        { settings : Settings }

    -- init: the language from the flags, then ask the browser for the zone and the time, once
    ( { settings = Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.default) Settings.default }
    , Cmd.batch [ Task.perform GotZone Time.here, Task.perform GotNow Time.now ]
    )

    -- update
    GotZone zone ->
        ( { model | settings = Settings.withZone zone model.settings }, Cmd.none )

    GotNow posix ->
        ( { model | settings = Settings.withNow posix model.settings }, Cmd.none )

    -- view: the stylesheet with the theme, the shell with the density and the language
    Html.div []
        [ Klar.stylesheetFor model.settings
        , AppShell.view [ AppShell.settings model.settings ] [ page ]
        ]

**How each value reaches the page.** Elm has no way to hand a value down to everything
inside a view, so each value goes where it is used:

  - The theme and the mode are drawn by `Klar.stylesheetFor model.settings`, in place of
    `Klar.stylesheet` (which draws only the default theme in light mode).
  - The density is carried by the page, not by Elm: the shell (`AppShell.settings`) or
    `scope` marks its element and the stylesheet follows, so a `Table`, a `Card`, a `Stat`,
    a list, a tree, a button and an input are packed as the settings say, with no attribute
    on any of them. A component that is given its own density (`Table.setDensity`,
    `Tree.compact`) keeps it.
  - The language is read from the settings by `AppShell.settings` (the text of the shell
    and its `lang`), by `scope` (its `lang`) and by `dateTime`. Every other component
    with built-in text takes it from its `settings` attribute:
    `Select.view SelectMsg [ Select.settings model.settings, ... ] model.country`.
    Reading it from the settings, and not from a second field of the model, keeps one
    language on the page.
  - The zone goes to the components that write a time, with their `settings` attribute
    (below).
  - The day today and the time now go with the same `settings` attribute to the
    components that mark today or count from it (`DatePicker`, `DateRangePicker`,
    `DateTimePicker`, `RecurrencePicker`, `FilterBar`, `RuleBuilder`) and to those that
    write "2 hours ago" (`Timeline`, `ApprovalFlow`). Until `withNow`, no day is today.
    `Calendar.settings` does the same; its `setToday` is only for an application
    whose settings have no time now.
  - The keyboard (`withPlatform`) goes with the `settings` attribute to the components
    that write keys: `Kbd`, `Tooltip`, `Menu`, `ContextMenu`, `SplitButton`,
    `SearchInput`, `CommandPalette`, `ShortcutHelp` and `Table` (its row menus).

**The time zone** has to reach the components that write a time (`Table`, `Stat`,
`Chart`, `Tree`, `ListItem`, `Select`, `MultiSelect`, `Autocomplete`,
`CommandPalette`, `RemoteView` for "Old data from 14:05", and `Timeline` and
`ApprovalFlow` for the times of their events). A zone written into the data at update
time would be wrong when it arrives late or changes, so each of them takes the same one
value, at view time:

    Table.view TableMsg [ Table.settings model.settings, ... ] model.table

    Stat.view [ Stat.settings model.settings, ... ]

**The zone is never UTC by accident.** Until the application has given the zone, and
in a component that was not given the settings, every time Klar writes ends in "UTC"
(`14:05 UTC`), so a missing zone is seen at once and not found by a user two hours
off. With the zone given, the times are written as they are on the user's wall
(`16:05`).


# Settings

@docs Settings, default
@docs withLocale, withZone, withNow, withPlatform, withDensity, withTheme, withMode
@docs locale, zone, now, today, platform, density, theme, mode


# The keyboard

@docs Platform, pc, mac, platformFromUserAgent


# Keeping the person's choices

The language, the mode and the density are what a person chooses in a settings page,
and the application keeps them between visits (in `localStorage` or on its server).
`encodePreferences` writes them as JSON and `preferencesDecoder` puts them back onto
the application's own settings. The zone, the time now, the keyboard and the theme are
not kept: the browser says the first three again at every start, and the theme is the
application's (keep it yourself with `Theme.key` if people choose it).

@docs encodePreferences, preferencesDecoder


# Saving preferences

@docs Saving, idleSaving, requestSave, saveFinished, isSaving


# Where the density applies

@docs scope


# Writing a time yourself

@docs time, dateTime, toDate

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Internal as Internal
import Klar.Locale as Locale exposing (Locale)
import Klar.Theme as Theme exposing (Density(..), Mode(..), Theme)
import Time



-- SETTINGS


{-| The settings of the application: a language, a time zone, the time now, a density,
a theme and a mode. The type is opaque, so that more settings can be added without
breaking your code. Keep one in your model.
-}
type Settings
    = Settings
        { locale : Maybe Locale
        , zone : Maybe Time.Zone
        , now : Maybe Time.Posix
        , platform : Platform
        , density : Density
        , theme : Theme
        , mode : Mode
        }


{-| English, a time zone and a time that are not known yet (times are written in UTC
and say so, and there is no day today), a PC keyboard (`pc`), `Normal` density, the
`klar` theme in `Light`.
-}
default : Settings
default =
    Settings
        { locale = Nothing
        , zone = Nothing
        , now = Nothing
        , platform = Pc
        , density = Normal
        , theme = Theme.klar
        , mode = Light
        }


{-| The language of the built-in text of the application: `Locale.en` (the default)
or `Locale.nb`. `AppShell.settings` gives it to the shell (its text and its `lang`
attribute, which screen readers use to choose the voice), `scope` sets the `lang` of
its box once a language is given, and `dateTime` writes in it. Other components do not
read it from the settings: give the settings to each one with built-in text with its
`settings` attribute (`Select.settings model.settings`).

    Settings.withLocale Locale.nb model.settings

This does not change `<html lang>`: Klar sets `lang` only on the shell's own element.
To keep the page's language in step, see recipe 21 in `website/RECIPES.md`.

-}
withLocale : Locale -> Settings -> Settings
withLocale value (Settings data) =
    Settings { data | locale = Just value }


{-| The time zone of the people who read the application, as the browser says it
(`Time.here`). From now on the times Klar writes are in this zone and no longer
end in "UTC".

`Time.here` is the offset of the zone today, with no daylight saving changes in
it: a time from the other half of the year is written one hour off (a December time
read in October in Oslo shows +02:00, not +01:00). Where that matters (audit logs,
histories that span a change), let the page give the offsets in its flags and build
the zone with `Time.customZone`, which `withZone` takes the same way.

`Time.customZone` applies an era from the minute _after_ its `start` (elm/time
compares `start < minute`), so `start` is the minute of the change minus one; an era
that starts at the first minute of the new offset is one minute late at every change
of the clock. The eras go newest first. Oslo in 2026, where the clock goes to UTC+2
at 01:00 UTC on 29 March (minute 29579100 since the epoch) and back to UTC+1 at
01:00 UTC on 25 October (minute 29881500):

    oslo2026 : Time.Zone
    oslo2026 =
        Time.customZone 60
            [ { start = 29881500 - 1, offset = 60 }
            , { start = 29579100 - 1, offset = 120 }
            ]

With the changes from the page's flags, each `{ minute, offset }` (the first minute,
since the epoch, of the new offset) is `{ start = c.minute - 1, offset = c.offset }`.

-}
withZone : Time.Zone -> Settings -> Settings
withZone value (Settings data) =
    Settings { data | zone = Just value }


{-| The time now, as the application last read it: once at start with `Time.now`, or
every minute with `Time.every` for a page that stays open past midnight. `today` is
the day of it in the zone of the settings, so it changes at midnight on the user's wall.
An application on fixed demo data may give a constant instead of `Time.now`
(`Settings.withNow (Time.millisToPosix 1797000000000)`): every `today` the components and
`Settings.today` returns is then that day. A fake server evaluates a rule with the same
day: `Rule.matches demoToday fields request.rule row`, where `demoToday` is the `Date`
that `Settings.today` gives for that settings.

    GotNow posix ->
        ( { model | settings = Settings.withNow posix model.settings }, Cmd.none )

**A server with its own clock.** `Time.now` is the browser's clock. When the server's
clock is the one that counts (a demo server started at a fixed time, a countdown to an
expiry the server sets, a browser whose clock is wrong), keep the difference between the
two in the model and give `withNow` the browser's time moved by it. Read the server's
time from a response (a `serverNow` field, say) together with the browser's time, and
compute the offset once per response; Klar adds no API for it.

    -- model: { clockOffset : Int } -- server time minus browser time, in milliseconds
    GotSession (Ok session) browserNow ->
        ( { model | clockOffset = session.serverNowMs - Time.posixToMillis browserNow }, Cmd.none )

    Tick browserNow ->
        ( { model
            | settings =
                Settings.withNow
                    (Time.millisToPosix (Time.posixToMillis browserNow + model.clockOffset))
                    model.settings
          }
        , Cmd.none
        )

A countdown the server gives as time left (`leftMs`) is then an end time on the
server's clock, `serverNowMs + leftMs`, and the time left at any tick is that end minus
`Settings.now`, which stays right however far the browser's clock is off.

-}
withNow : Time.Posix -> Settings -> Settings
withNow value (Settings data) =
    Settings { data | now = Just value }


{-| The keyboard the person has, for the components that write keys (`Kbd`,
`Tooltip`, `Menu`, `ContextMenu`, `SplitButton`, `SearchInput`, `CommandPalette`,
`ShortcutHelp`, the row menus of `Table`): `pc` (the default) or `mac`. Plain
Elm cannot tell, so read it once from the user agent in the flags:

    -- index.html:  Elm.Main.init({ flags: { userAgent: navigator.userAgent } })
    Settings.withPlatform (Settings.platformFromUserAgent flags.userAgent) Settings.default

It changes only how keys are written and read out; `Klar.Shortcut` reads the keyboard
from each key press itself, so `Shortcut.mod` is Cmd on a Mac whatever this says.

-}
withPlatform : Platform -> Settings -> Settings
withPlatform value (Settings data) =
    Settings { data | platform = value }


{-| How tightly rows, controls and cards are packed: `Compact`, `Normal` or
`Comfortable`.

    Settings.withDensity Compact model.settings

-}
withDensity : Density -> Settings -> Settings
withDensity value (Settings data) =
    Settings { data | density = value }


{-| The theme of the application (one of the ten in [Klar.Theme](Klar-Theme)). It is
drawn only by `Klar.stylesheetFor`: a page that draws `Klar.stylesheet` keeps the
default theme. The default is `Theme.klar`.

    Settings.withTheme Theme.ocean model.settings

-}
withTheme : Theme -> Settings -> Settings
withTheme value (Settings data) =
    Settings { data | theme = value }


{-| Light, dark, or the choice of the operating system. The default is `Light`. Like
the theme, it is drawn by `Klar.stylesheetFor`. Offer it to the person (a switch in
the menu of the user, with `Theme.modes` and `Theme.modeName`), and keep it between
visits with `encodePreferences`.

    Settings.withMode Dark model.settings

-}
withMode : Mode -> Settings -> Settings
withMode value (Settings data) =
    Settings { data | mode = value }


{-| The language in the settings: `Locale.default` (English) until `withLocale`. This is
the value to give to `Locale.pick` and to `Format`, for the text the application
writes itself: `Format.int (Settings.locale model.settings) 1234`.
-}
locale : Settings -> Locale
locale (Settings data) =
    Maybe.withDefault Locale.default data.locale


{-| The time now in the settings, `Nothing` until `withNow` was called.
-}
now : Settings -> Maybe Time.Posix
now (Settings data) =
    data.now


{-| The day today: the day of `now` in the zone of the settings, `Nothing` until
`withNow` was called. The components that mark today or count from it read it from
the settings themselves (`DatePicker.settings model.settings`); use this for a day you
compare or write yourself:

    type alias Model =
        { settings : Settings.Settings }

    isOverdue : Model -> { a | due : Date.Date } -> Bool
    isOverdue model order =
        case Settings.today model.settings of
            Just day ->
                Date.compare order.due day == LT

            Nothing ->
                False

-}
today : Settings -> Maybe Date
today ((Settings data) as settings) =
    Maybe.map (toDate settings) data.now


{-| The keyboard in the settings: `pc` until `withPlatform`.
-}
platform : Settings -> Platform
platform (Settings data) =
    data.platform


{-| The theme in the settings.
-}
theme : Settings -> Theme
theme (Settings data) =
    data.theme


{-| The mode in the settings.
-}
mode : Settings -> Mode
mode (Settings data) =
    data.mode


{-| The density in the settings.
-}
density : Settings -> Density
density (Settings data) =
    data.density


{-| The time zone to format with, for the places where you write a time yourself
(`Format.time (Settings.zone model.settings) posix`). It is UTC until `withZone`
was called; prefer `time` and `dateTime`, which also say when the zone is not known.
-}
zone : Settings -> Time.Zone
zone (Settings data) =
    Maybe.withDefault Time.utc data.zone



-- PLATFORM


{-| Which keyboard to write keys for: `pc` or `mac`. Compare with `==`.
-}
type Platform
    = Pc
    | Mac


{-| Windows, Linux and everything that is not a Mac: Ctrl, Alt and Shift are
written as words. This is the default.
-}
pc : Platform
pc =
    Pc


{-| A Mac (and an iPhone or iPad with a keyboard): the `mod` key is Cmd and is
shown as ⌘, Alt is Option (⌥) and Shift is ⇧. Enter, Tab, Backspace and Delete
are shown as their symbols as well, and the modifiers come before the key in the
order a Mac writes them (⌥ ⇧ ⌘).
-}
mac : Platform
mac =
    Mac


{-| Reads the platform from the text of `navigator.userAgent` or
`navigator.platform`, which the application passes in as a flag: anything that
names a Mac, an iPhone, an iPad or an iPod is `mac`, everything else (also an
empty text) is `pc`. The text is only a guess about the keyboard, and a user can
change it, so use it for hints and nothing else.

    Settings.platformFromUserAgent flags.userAgent

-}
platformFromUserAgent : String -> Platform
platformFromUserAgent text =
    let
        lower =
            String.toLower text
    in
    if List.any (\word -> String.contains word lower) [ "mac", "iphone", "ipad", "ipod" ] then
        Mac

    else
        Pc



-- PREFERENCES


{-| The person's choices in the settings as a JSON object, to keep in `localStorage` or
send to the server: the language (`"en"` or `"nb"`, as `Settings.locale` gives it), the
mode (`"light"`, `"dark"` or `"system"`, as `Theme.modeKey`) and the density
(`"compact"`, `"normal"` or `"comfortable"`). The zone, the time now, the keyboard and the
theme are not written. All three fields are always written, so saving pins the language
shown at that moment: from then on the kept language wins over the browser's.

    {"locale":"nb","mode":"dark","density":"compact"}

The object has no version field (unlike `Table.encodeLayout`): `preferencesDecoder`
never refuses anything and reads each field on its own, so a field added later is
simply ignored by an older reader and missing for a newer one.

Write it again after every change the person makes:

    SetMode value ->
        let
            settings =
                Settings.withMode value model.settings
        in
        ( { model | settings = settings }
        , savePreferences (Encode.encode 0 (Settings.encodePreferences settings))
        )

-}
encodePreferences : Settings -> Encode.Value
encodePreferences (Settings data) =
    Encode.object
        [ ( "locale", Encode.string (Locale.toCode (Maybe.withDefault Locale.default data.locale)) )
        , ( "mode", Encode.string (Theme.modeKey data.mode) )
        , ( "density", Encode.string (densityKey data.density) )
        ]


{-| Puts what `encodePreferences` wrote back onto the settings you give it, which keep
everything else (zone, time now, keyboard, theme). It never fails, whatever JSON it is
given, so a broken or old preference never stops the application from starting: a
missing field, a field of the wrong type, an unknown token (`"mode":"sepia"`), `null`
or something that is not an object keeps the value of the settings you gave, and a field
it does not know is ignored. The language is read with `Locale.fromCode`, so `"nb-NO"`
and `"no"` are Bokmål too; the mode and the density must be written as
`encodePreferences` writes them.

From `localStorage`, through a flag at start (`null` when nothing is kept yet). Text
that is not JSON at all fails in `Decode.decodeString` before the decoder runs, so keep
`Result.withDefault`:

    // index.html (a Browser.document or Browser.application, so no `node`)
    var app = Elm.Main.init({ flags: { language: navigator.language, preferences: localStorage.getItem("preferences") } });
    app.ports.savePreferences.subscribe(function (text) { localStorage.setItem("preferences", text); });

    -- Main.elm
    port module Main exposing (main)

    port savePreferences : String -> Cmd msg

    type Msg
        = GotZone Time.Zone
        | GotNow Time.Posix
        | SetMode Mode

    type alias Model =
        { settings : Settings.Settings }

    init : { language : String, preferences : Maybe String } -> ( Model, Cmd Msg )
    init flags =
        let
            base =
                Settings.default
                    |> Settings.withTheme Theme.ocean
                    |> Settings.withLocale (Locale.fromCode flags.language |> Maybe.withDefault Locale.default)
        in
        ( { settings =
                Decode.decodeString (Settings.preferencesDecoder base) (Maybe.withDefault "" flags.preferences)
                    |> Result.withDefault base
          }
        , Cmd.batch [ Task.perform GotZone Time.here, Task.perform GotNow Time.now ]
        )

When the page parses the JSON itself and passes the object (a `Decode.Value` flag,
with `JSON.parse` in a `try` in JavaScript), use `decodeValue`, which then never fails:

    Decode.decodeValue (Settings.preferencesDecoder base) flags.preferences
        |> Result.withDefault base

From a field of the server's answer (`{"name":"Kari","preferences":{"locale":"nb","mode":"dark"}}`),
read as a `Decode.Value` and put onto the settings the model has when it arrives:

    -- the request decodes  Decode.field "preferences" Decode.value
    GotPreferences (Ok value) ->
        ( { model
            | settings =
                Decode.decodeValue (Settings.preferencesDecoder model.settings) value
                    |> Result.withDefault model.settings
          }
        , Cmd.none
        )

    -- and saves them with  Http.jsonBody (Settings.encodePreferences model.settings)

A server that keeps these choices under other names or tokens must map them to this
shape, or not use it: the decoder reads only `locale`, `mode` and `density`.

-}
preferencesDecoder : Settings -> Decoder Settings
preferencesDecoder base =
    Decode.map3
        (\maybeLocale maybeMode maybeDensity ->
            base
                |> applyMaybe withLocale maybeLocale
                |> applyMaybe withMode maybeMode
                |> applyMaybe withDensity maybeDensity
        )
        (optionalToken "locale" Locale.fromCode)
        (optionalToken "mode" Theme.modeFromKey)
        (optionalToken "density" densityFromKey)


{-| A string field read with `read`; `Nothing` when it is missing, not a string, not
known, or when the value is not an object at all. Never fails.
-}
optionalToken : String -> (String -> Maybe a) -> Decoder (Maybe a)
optionalToken name read =
    Decode.oneOf
        [ Decode.field name (Decode.map read Decode.string)
        , Decode.succeed Nothing
        ]


applyMaybe : (a -> Settings -> Settings) -> Maybe a -> Settings -> Settings
applyMaybe set maybeValue settings =
    case maybeValue of
        Just value ->
            set value settings

        Nothing ->
            settings


{-| The stored token of a density. Kept apart from the CSS class modifier on purpose:
these tokens are kept by applications and never change.
-}
densityKey : Density -> String
densityKey value =
    case value of
        Compact ->
            "compact"

        Normal ->
            "normal"

        Comfortable ->
            "comfortable"


{-| The density with the token `densityKey` writes for it.
-}
densityFromKey : String -> Maybe Density
densityFromKey wanted =
    case wanted of
        "compact" ->
            Just Compact

        "normal" ->
            Just Normal

        "comfortable" ->
            Just Comfortable

        _ ->
            Nothing



-- SAVING


{-| Tracks in-flight preference saves so rapid toggles never race or drop the latest
choice. Keep one in your model alongside `Settings`, starting from `idleSaving`.
-}
type Saving
    = Saving
        { inFlight : Maybe Int
        , queued : Bool
        , nextTicket : Int
        }


{-| No save is running and nothing is queued.
-}
idleSaving : Saving
idleSaving =
    Saving { inFlight = Nothing, queued = False, nextTicket = 1 }


{-| Records that preferences changed. Returns `Just ticket` when the caller should send
a save request now, or `Nothing` when a save is already running (the latest choice is
queued and will be returned by `saveFinished`).
-}
requestSave : Saving -> ( Saving, Maybe Int )
requestSave (Saving state) =
    case state.inFlight of
        Nothing ->
            let
                ticket =
                    state.nextTicket
            in
            ( Saving { state | inFlight = Just ticket, queued = False, nextTicket = ticket + 1 }
            , Just ticket
            )

        Just _ ->
            ( Saving { state | queued = True }, Nothing )


{-| Records the completion of a save request identified by `ticket`. Stale tickets are
ignored. When another change arrived while the request was running, returns a fresh
ticket so the caller immediately persists the latest state.
-}
saveFinished : Int -> Saving -> ( Saving, Maybe Int )
saveFinished ticket (Saving state) =
    if state.inFlight /= Just ticket then
        ( Saving state, Nothing )

    else if state.queued then
        let
            next =
                state.nextTicket
        in
        ( Saving { state | inFlight = Just next, queued = False, nextTicket = next + 1 }
        , Just next
        )

    else
        ( Saving { state | inFlight = Nothing, queued = False }, Nothing )


{-| Reports whether a preference save request is currently in flight.
-}
isSaving : Saving -> Bool
isSaving (Saving state) =
    state.inFlight /= Nothing



-- SCOPE


{-| A box that carries the density of the settings to everything inside it, for
a page that is not inside `AppShell` (the shell does the same when it is given
`AppShell.settings`). When the settings have a language (`withLocale`), the box also
has its `lang` attribute, as the shell does. The components inside still take the
settings with their own `settings` attribute.

    Settings.scope model.settings
        [ Overlay.host { attributes = [], page = [ Card.view [] [ Table.view TableMsg [ ... ] model.table ] ], overlays = overlays } ]

Put the scope around `Overlay.host`, not inside its page: the dialogs and drawers of
the host are drawn beside the page, and only what is inside the box follows its
density. The box takes no space of its own and has no look.

-}
scope : Settings -> List (Html msg) -> Html msg
scope (Settings data) children =
    Html.div
        [ Internal.cls [ "klar-settings" ]
        , Internal.densityAttr data.density
        , Internal.attrMaybe (\value -> Attr.attribute "lang" (Locale.toCode value)) data.locale
        ]
        children



-- TIMES


{-| The time of day on a 24-hour clock in the zone of the settings: `14:05`, or
`14:05 UTC` while the zone is not known.

    Settings.time model.settings model.loadedAt

-}
time : Settings -> Time.Posix -> String
time (Settings data) posix =
    case data.zone of
        Just value ->
            Format.time value posix

        Nothing ->
            Format.time Time.utc posix ++ " UTC"


{-| The date and the time in the language and the zone of the settings:
`2026-10-20 14:05` in English, `20.10.2026 14:05` in Norwegian, with " UTC" added
while the zone is not known.

    Settings.dateTime model.settings order.createdAt

-}
dateTime : Settings -> Time.Posix -> String
dateTime ((Settings data) as settings) posix =
    case data.zone of
        Just value ->
            Format.dateTime (locale settings) value posix

        Nothing ->
            Format.dateTime (locale settings) Time.utc posix ++ " UTC"


{-| The calendar day of a time, in the zone of the settings.
-}
toDate : Settings -> Time.Posix -> Date
toDate settings posix =
    Date.fromPosix (zone settings) posix
