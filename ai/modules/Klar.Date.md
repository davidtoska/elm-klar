# Klar.Date

Calendar dates without a time or a time zone: a year, a month and a day.

Import: `import Klar.Date as Date` | Group: Date and time

Types: `Date`

## Signatures

```elm
-- The type
type Date  -- opaque: no constructors are exposed
fromParts : Int -> Int -> Int -> Maybe Date
year : Date -> Int
month : Date -> Int
day : Date -> Int

-- Reading and writing text
fromIso : String -> Maybe Date
toIso : Date -> String
fromPosix : Time.Zone -> Time.Posix -> Date
toPosix : Time.Zone -> Date -> Time.Posix

-- Timestamps
posixFromIso : String -> Maybe Time.Posix
posixToIso : Time.Posix -> String

-- Comparing and counting
compare : Date -> Date -> Order
diffDays : Date -> Date -> Int
weekday : Date -> Int
isLeapYear : Int -> Bool
daysInMonth : Int -> Int -> Int

-- Moving around
addDays : Int -> Date -> Date
addMonths : Int -> Date -> Date
startOfMonth : Date -> Date
endOfMonth : Date -> Date

-- Weeks, quarters and years
addYears : Int -> Date -> Date
startOfWeek : Int -> Date -> Date
endOfWeek : Int -> Date -> Date
isoWeek : Date -> Int
isoWeekYear : Date -> Int
quarter : Date -> Int
startOfQuarter : Date -> Date
endOfQuarter : Date -> Date
startOfYear : Date -> Date
endOfYear : Date -> Date

-- Calendars
monthGrid : Int -> Int -> Int -> List (List Date)

-- Day numbers
toEpochDay : Date -> Int
fromEpochDay : Int -> Date
```

## Documentation

Calendar dates without a time or a time zone: a year, a month and a day.

Use when: the application holds a due date, a delivery date or a birthday, a day that is not a moment in time.
Do not use when: you mean an exact moment (use `Time.Posix` from `elm/time`).

A due date or a delivery date is not a moment in time, and treating it as
`Time.Posix` makes it shift by a day in the wrong time zone. A `Date` is always
a day that exists (there is no way to make 31 February): make one with
`fromParts` or `fromIso`, compare with `Date.compare`, store as text with `toIso`
and read the parts with `year`, `month` and `day`.

    import Klar.Date as Date

    Date.fromIso "2026-10-20" -- Date.fromParts 2026 10 20

    Date.fromParts 2026 10 20 |> Maybe.map (Date.addDays 30 >> Date.toIso) -- Just "2026-11-19"

    Date.fromParts 2026 10 20 |> Maybe.map Date.weekday -- Just 2, a Tuesday

**Literal dates in mock data.** `fromParts` and `fromIso` return a `Maybe`, which
is awkward for a constant. `fromEpochDay` always gives a `Date`: take one fixed
day as the base and count from it with `addDays`. Day 20800 is 13 December 2026
(`toEpochDay` reads a day number back, and `fromEpochDay 0` is 1 January 1970).

    sampleBase : Date.Date
    sampleBase =
        Date.fromEpochDay 20800

    sampleDueDates : List Date.Date
    sampleDueDates =
        List.map (\days -> Date.addDays days sampleBase) [ 0, 3, 14 ]

For a date you know by its parts, `Date.fromParts 2026 12 13 |> Maybe.withDefault
sampleBase` also works; real data should keep the `Maybe` and handle `Nothing`.

All calculations are pure arithmetic on the proleptic Gregorian calendar and
are exact. A `Date` is a day in year 1 or later: arithmetic that would go
before it (`addDays`, `addMonths`, `fromEpochDay`) stops at 1 January of year 1,
and it never stops at the other end, so a later date always counts on and two
dates are as many days apart as their day numbers differ. `toIso` and `fromIso`
cover the four-digit years 1 to 9999; `toIso` writes a later year with all its
digits, which `fromIso` does not read. A `Time.Posix` is
only needed once, to get today's date with `fromPosix`.

Store and send a date as the text of `toIso`, never as the moment of its
midnight: a moment shifts the day when it is read in another time zone.

The date components of the library (`Klar.DatePicker`, `Klar.Calendar` ...)
use this type, and so does `Klar.Format` when it writes dates.

## The type

### `Date`

```elm
type Date  -- opaque: no constructors are exposed
```

A calendar date: a day that exists, in year 1 or later. The type is opaque,
so a date can never be 31 February or
month 13. Make one with
`fromParts` or `fromIso`, and read it with `year`, `month` and `day`.

### `fromParts`

```elm
fromParts : Int -> Int -> Int -> Maybe Date
```

Builds a date from a year (1 or later), a month (1 to 12) and a day, or
`Nothing` if that day does not exist (like 31 February, or a year before 1). A
year after 9999 is accepted, for code that counts day numbers past the end of
the range, but `toIso` writes it with five digits, which `fromIso` does not read.

    Date.fromParts 2026 2 30 -- Nothing

    Date.fromParts 2024 2 29 -- Just a date

### `year`

```elm
year : Date -> Int
```

The year of a date, 1 or later.

    Date.fromIso "2026-10-20" |> Maybe.map Date.year -- Just 2026

### `month`

```elm
month : Date -> Int
```

The month of a date, 1 (January) to 12 (December).

### `day`

```elm
day : Date -> Int
```

The day of the month of a date, from 1.

## Reading and writing text

### `fromIso`

```elm
fromIso : String -> Maybe Date
```

Reads `YYYY-MM-DD`: exactly four digits, a dash, two digits, a dash, two
digits. Surrounding spaces are ignored. A date that does not exist is
`Nothing`, and so is anything with a sign, a space or other characters inside.

    Date.fromIso "2026-02-28" -- Date.fromParts 2026 2 28

    Date.fromIso "2026-02-30" -- Nothing

    Date.fromIso "2026-2-3" -- Nothing

### `toIso`

```elm
toIso : Date -> String
```

Writes `YYYY-MM-DD`, with the year padded to four digits, so that `fromIso`
reads back every date up to 31 December 9999. A later year is written with all
its digits (`10000-01-01`), which `fromIso` does not read.

    Date.fromParts 2026 3 5 |> Maybe.map Date.toIso -- Just "2026-03-05"

### `fromPosix`

```elm
fromPosix : Time.Zone -> Time.Posix -> Date
```

The calendar date of a `Time.Posix` in a time zone. Use it once to get
"today" from the clock of the browser:

    Task.map2 Date.fromPosix Time.here Time.now

A moment before year 1 gives 1 January of year 1.

### `toPosix`

```elm
toPosix : Time.Zone -> Date -> Time.Posix
```

The first moment of a date in a time zone: the inverse of `fromPosix`, for the
timestamps of events that happen on a day (the history of an order, the events of
a `Timeline`).

    Date.fromParts 2026 10 20 |> Maybe.map (Date.toPosix Time.utc) -- Just 2026-10-20T00:00:00Z

    Date.toPosix zone date |> Date.fromPosix zone -- date

In a time zone that skips midnight (a clock that jumps forward at 00:00) it is the
first moment of the date that exists.

The moment is only as right as the zone. `Time.here` from `elm/time` gives the
offset of the browser now, one fixed offset without the rules of summer time, so
for a date on the other side of a change of the clock the moment is an hour off
(in Oslo in October, 1 December comes out as 22:00 on 30 November UTC instead of
23:00). Store and send dates as the text of `toIso`, and use `toPosix` only with
a zone that has the rules, or for dates with the same offset as today.

For a date with a time of day, use `DateTimePicker.toPosix zone { date = date, time = time }`
of [Klar.DateTimePicker](Klar.DateTimePicker.md), whatever fields the two came from. Do not add
the minutes to this moment: on a day the clock changes the sum is an hour off.

## Timestamps

A server timestamp (when an order was placed, an entry in an audit log) is a
moment, not a date: read it with `posixFromIso` into a `Time.Posix`, and write
one back with `posixToIso`. Show it with `Klar.Format` in the zone of the user.
`posixFromIso` reads the RFC 3339 timestamps a server sends (Go's
`time.RFC3339` and `time.RFC3339Nano` among them), so an application needs no
timestamp parser of its own. It returns `Nothing` for what it refuses on purpose: a time with no offset,
`24:00`, a leap second (`:60`), an offset outside -12:00 to +14:00 and a
malformed or impossible date; see `posixFromIso` for the list.

### `posixFromIso`

```elm
posixFromIso : String -> Maybe Time.Posix
```

Reads an RFC 3339 timestamp (the ISO 8601 profile with an offset from UTC
that servers and APIs send for a moment) into a `Time.Posix`:

  - `YYYY-MM-DD`, then `T` (or a lower-case `t` or a space, as RFC 3339 allows
    and backends often send, the same as `DateTimePicker.fromIso`), then
    `HH:MM`, then optionally `:SS`, and after the seconds optionally `.` and
    one or more digits of a fraction of a second (Go's `RFC3339Nano` writes 1
    to 9 and drops trailing zeros);
  - then `Z` (or `z`) for UTC, or an offset `+HH:MM`, `-HH:MM`, `+HH` or `-HH`
    from `-12:00` to `+14:00`. `-00:00` reads as UTC.

The date follows `fromIso` (only days that exist: `2024-02-29` is read,
`2026-02-29` and `2026-02-30` are `Nothing`), the hours go from 00 to 23 and
the minutes and seconds from 00 to 59, and the moment itself must fall in the
years 1 to 9999 in UTC, the moments `posixToIso` writes. Digits of the
fraction after the third are dropped (the moment is cut to the millisecond,
never rounded up: `.999999999` is 999 milliseconds). Surrounding spaces are
ignored.

Everything else is `Nothing`, on purpose:

  - a time without an offset (`2026-10-20T14:05:00`): a local time is not a
    moment, and guessing the zone would put it hours off without a sign;
  - `24:00`, and the leap second `:60` that RFC 3339 allows (`Time.Posix` has
    no leap seconds, and no common server writes one);
  - an offset beyond `-12:00` to `+14:00` (RFC 3339 allows up to `±23:59`, but
    no zone in use has one), and an offset without its colon (`+0200`);
  - a comma before the fraction (`14:05:00,5Z`), a fraction after the minutes,
    a date alone (read it with `fromIso`), and any other character.

It reads more than RFC 3339 in two places, for PostgreSQL and ISO 8601: the
seconds may be left out (`14:05Z`) and the offset may be hours alone (`+02`).
So it reads the timestamps of JavaScript (`toISOString`), Go (`time.RFC3339`,
`time.RFC3339Nano`), Java (`Instant`), .NET (`"o"`), Python (`isoformat` and
`str` of an aware `datetime`) and PostgreSQL (`2026-10-20 14:05:00.123456+02`).

    Date.posixFromIso "2026-10-20T14:05:00Z" -- Just (Time.millisToPosix 1792505100000)

    Date.posixFromIso "2026-10-20T16:05:00.250+02:00" -- Just (Time.millisToPosix 1792505100250)

    Date.posixFromIso "2026-10-20T09:05:00.250123456-05:00" -- Just (Time.millisToPosix 1792505100250)

    Date.posixFromIso "2026-10-20 14:05:00z" -- Just (Time.millisToPosix 1792505100000)

    Date.posixFromIso "2026-10-20T14:05:00" -- Nothing, no offset

    Date.posixFromIso "2026-02-29T14:05:00Z" -- Nothing, not a day of 2026

A JSON field with a timestamp:

    import Json.Decode as Decode

    timestamp : Decode.Decoder Time.Posix
    timestamp =
        Decode.string
            |> Decode.andThen
                (\text ->
                    case Date.posixFromIso text of
                        Just posix ->
                            Decode.succeed posix

                        Nothing ->
                            Decode.fail ("Not an ISO 8601 timestamp: " ++ text)
                )

A field that holds only a day (`2026-10-20`) is a `Date`: read it with `fromIso`.

### `posixToIso`

```elm
posixToIso : Time.Posix -> String
```

Writes a moment as an RFC 3339 timestamp in UTC, always to the millisecond:
`YYYY-MM-DDTHH:MM:SS.sssZ`, the same text as `toISOString` in JavaScript, with
an upper-case `T` and `Z` and always three digits of fraction. Go reads it with
`time.Parse(time.RFC3339, s)` (which takes a fraction although it writes none).
`posixFromIso` reads it back to the same moment. The fixed width means that
timestamps of the years 1 to 9999 sort as text in the order of time.

    Date.posixToIso (Time.millisToPosix 0) -- "1970-01-01T00:00:00.000Z"

    Date.posixToIso (Time.millisToPosix -1) -- "1969-12-31T23:59:59.999Z"

Use it to store and send a moment. `posixFromIso` reads the moments of the years
1 to 9999; a moment before year 1 is written as the first moment of year 1, and
a year after 9999 with all its digits. For a person, write the moment in their zone with
`Format.dateTime` from [Klar.Format](Klar.Format.md).

## Comparing and counting

### `compare`

```elm
compare : Date -> Date -> Order
```

Which of two dates is earlier. Use it with `List.sortWith`.

    List.sortWith Date.compare dates

### `diffDays`

```elm
diffDays : Date -> Date -> Int
```

Whole days from `a` to `b`: positive when `b` is later, negative when it is
earlier.

    Maybe.map2 Date.diffDays (Date.fromIso "2026-01-01") (Date.fromIso "2027-01-01") -- Just 365

### `weekday`

```elm
weekday : Date -> Int
```

The day of the week, from 1 (Monday) to 7 (Sunday).

    Date.fromIso "2026-10-20" |> Maybe.map Date.weekday -- Just 2, a Tuesday

### `isLeapYear`

```elm
isLeapYear : Int -> Bool
```

Whether a year is a leap year in the Gregorian calendar: divisible by 4,
except centuries, except centuries divisible by 400.

    Date.isLeapYear 2024 -- True

    Date.isLeapYear 1900 -- False

    Date.isLeapYear 2000 -- True

### `daysInMonth`

```elm
daysInMonth : Int -> Int -> Int
```

The number of days in a month of a year (28 to 31). A month outside 1 to 12
counts as 31.

    Date.daysInMonth 2024 2 -- 29

    Date.daysInMonth 2026 4 -- 30

## Moving around

### `addDays`

```elm
addDays : Int -> Date -> Date
```

Moves a date by a number of days, forwards or backwards, across months and
years. It stops at 1 January of year 1.

    Date.fromIso "2026-01-01" |> Maybe.map (Date.addDays -1 >> Date.toIso) -- Just "2025-12-31"

### `addMonths`

```elm
addMonths : Int -> Date -> Date
```

Adds months, clamping the day to the end of the target month: 31 January
plus one month is 28 February (29 in a leap year). It stops at January of year 1.

    Date.fromIso "2026-01-31" |> Maybe.map (Date.addMonths 1 >> Date.toIso) -- Just "2026-02-28"

    Date.fromIso "2026-10-15" |> Maybe.map (Date.addMonths -10 >> Date.toIso) -- Just "2025-12-15"

### `startOfMonth`

```elm
startOfMonth : Date -> Date
```

The first day of the date's month.

### `endOfMonth`

```elm
endOfMonth : Date -> Date
```

The last day of the date's month.

    Date.fromIso "2024-02-10" |> Maybe.map (Date.endOfMonth >> Date.toIso) -- Just "2024-02-29"

## Weeks, quarters and years

For reports and quick choices such as "This week" or "Last quarter".

    Date.fromIso "2026-11-04" |> Maybe.map (Date.startOfQuarter >> Date.toIso) -- Just "2026-10-01"

    Date.fromIso "2027-01-01" |> Maybe.map Date.isoWeek -- Just 53, a week of 2026

### `addYears`

```elm
addYears : Int -> Date -> Date
```

Adds years, keeping the month and the day; 29 February becomes 28 February
in a year that is not a leap year. It stops at year 1.

    Date.fromIso "2024-02-29" |> Maybe.map (Date.addYears 1 >> Date.toIso) -- Just "2025-02-28"

### `startOfWeek`

```elm
startOfWeek : Int -> Date -> Date
```

The first day of the week that holds the date, for weeks that start on
`firstDay` (1 = Monday ... 7 = Sunday; `Locale.firstDayOfWeek` gives the one of
a locale).

    Date.fromIso "2026-11-04" |> Maybe.map (Date.startOfWeek 1 >> Date.toIso) -- Just "2026-11-02", a Monday

### `endOfWeek`

```elm
endOfWeek : Int -> Date -> Date
```

The last day of the week that holds the date, for weeks that start on
`firstDay` (1 = Monday ... 7 = Sunday): six days after `startOfWeek`.

### `isoWeek`

```elm
isoWeek : Date -> Int
```

The week number of ISO 8601, 1 to 53: weeks start on Monday, and week 1 is
the week that holds the first Thursday of the year. The first days of January
can belong to the last week of the year before, and the last days of December to
week 1 of the next; `isoWeekYear` gives the year a week belongs to.

    Date.fromIso "2026-12-31" |> Maybe.map Date.isoWeek -- Just 53

### `isoWeekYear`

```elm
isoWeekYear : Date -> Int
```

The year that the ISO 8601 week of the date belongs to, for labels such as
"2026-W53": the year of its Thursday.

    Date.fromIso "2027-01-01" |> Maybe.map Date.isoWeekYear -- Just 2026

### `quarter`

```elm
quarter : Date -> Int
```

The quarter of the year that holds the date: 1 (January to March) to 4
(October to December).

### `startOfQuarter`

```elm
startOfQuarter : Date -> Date
```

The first day of the date's quarter: 1 January, 1 April, 1 July or
1 October.

### `endOfQuarter`

```elm
endOfQuarter : Date -> Date
```

The last day of the date's quarter: 31 March, 30 June, 30 September or
31 December.

### `startOfYear`

```elm
startOfYear : Date -> Date
```

1 January of the date's year.

### `endOfYear`

```elm
endOfYear : Date -> Date
```

31 December of the date's year.

## Calendars

### `monthGrid`

```elm
monthGrid : Int -> Int -> Int -> List (List Date)
```

The dates for a month calendar: six weeks of seven days, starting on
`firstDay` (1 = Monday ... 7 = Sunday), padded with days from the neighboring
months. Six rows are always returned, so a calendar keeps its height from
month to month. The arguments are the first day of the week, the year and the
month, in that order; a year before 1 is moved to year 1 and a month outside 1
to 12 to the nearest one. Every cell is a different day (only January of year 1,
in weeks that do not start on Monday, repeats its first day as the padding
before it).

    -- weeks starting on Monday, for October 2026
    Date.monthGrid 1 2026 10

## Day numbers

### `toEpochDay`

```elm
toEpochDay : Date -> Int
```

The number of days since 1970-01-01, which is day 0. Earlier dates give
negative numbers. Two dates are the same number of days apart as their day
numbers differ, which is how `addDays` and `diffDays` work.

    Date.fromParts 1970 1 2 |> Maybe.map Date.toEpochDay -- Just 1

### `fromEpochDay`

```elm
fromEpochDay : Int -> Date
```

The date of a day number: the inverse of `toEpochDay`. A number before
1 January of year 1 (-719162) gives that day.

    Date.fromEpochDay 0 -- 1 January 1970
