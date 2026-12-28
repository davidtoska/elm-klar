# Klar.Format

Formatting numbers, sizes, dates and times for people, in the conventions of a `Locale`.

Import: `import Klar.Format as Format` | Group: Data and utilities

## Signatures

```elm
-- Numbers
int : Locale.Locale -> Int -> String
decimal : Locale.Locale -> Int -> Float -> String
decimalUpTo : Locale.Locale -> Int -> Float -> String
percent : Locale.Locale -> Int -> Float -> String
abbreviated : Locale.Locale -> Float -> String
signed : (Float -> String) -> Float -> String
currency : Locale.Locale -> String -> Int -> Float -> String
plural : Locale.Locale -> Int -> { one : String, other : String } -> String

-- Sizes and durations
bytes : Locale.Locale -> Int -> String
duration : Locale.Locale -> Int -> String

-- Dates and times
date : Locale.Locale -> Date.Date -> String
dateShort : Locale.Locale -> Date.Date -> String
dateLong : Locale.Locale -> Date.Date -> String
monthYear : Locale.Locale -> Date.Date -> String
time : Time.Zone -> Time.Posix -> String
dateTime : Locale.Locale -> Time.Zone -> Time.Posix -> String
relative : Locale.Locale -> Time.Posix -> Time.Posix -> String
```

## Documentation

Formatting numbers, sizes, dates and times for people, in the conventions of
a `Locale`.

Use when: the application shows numbers, sizes, dates or times to people.
Do not use when: the text is a machine format (use `Date.posixToIso` for a moment in data, `Date.toIso` for a day, or the plain value).

    import Klar.Format as Format
    import Klar.Locale as Locale

    Format.int Locale.en 1234567 -- "1,234,567"

    Format.decimal Locale.en 2 1234.5 -- "1,234.50"

    Format.percent Locale.en 1 0.127 -- "12.7%"

    Format.abbreviated Locale.en 2500000 -- "2.5M"

    Format.signed (Format.percent Locale.en 1) 0.042 -- "+4.2%"

    Format.currency Locale.en "$" 2 1234.5 -- "$1,234.50"

    Format.bytes Locale.en 1536000 -- "1.5 MB"

    Format.duration Locale.en 125000 -- "2 min 5 s"

    Format.date Locale.en october20 -- "2026-10-20" (the date 20 October 2026)

    Format.int Locale.nb 1234567 -- "1 234 567" (with non-breaking spaces)

    Format.decimal Locale.nb 2 1234.5 -- "1 234,50"

Numbers are formatted from their shortest decimal text, not by multiplying and
rounding floating point numbers, so what you see is what a person would round
by hand: `Format.decimal Locale.en 2 1.005` is `"1.01"` and `Format.percent Locale.en 0 0.145`
is `"15%"`. Rounding is half away from zero. Negative numbers get a real minus
sign (U+2212), and a number that rounds to zero is never shown as negative.

Numbers and units are separated by non-breaking spaces, so a value never breaks
over two lines.

Text a person reads that depends on the language ("minutes ago", "Jan") comes
in English and Norwegian Bokmål; the rest of the world gets the English text
until more languages are added.

## Numbers

### `int`

```elm
int : Locale.Locale -> Int -> String
```

A whole number with thousands separators: a comma in English, a
non-breaking space in Norwegian.

    Format.int Locale.en 1234567 -- "1,234,567"

    Format.int Locale.en -1000 -- "−1,000"

### `decimal`

```elm
decimal : Locale.Locale -> Int -> Float -> String
```

A number with a fixed count of decimals (0 to 20), rounded half away from
zero.

    Format.decimal Locale.en 2 1234.5 -- "1,234.50"

    Format.decimal Locale.en 0 2.5 -- "3"

    Format.decimal Locale.en 1 -0.04 -- "0.0"

    Format.decimal Locale.nb 2 1234.5 -- "1 234,50"

`NaN` is written `NaN` and the infinities `∞` and `−∞`.

### `decimalUpTo`

```elm
decimalUpTo : Locale.Locale -> Int -> Float -> String
```

A number with at most this many decimals: the zeros at the end are left out, and the
decimal separator with them. For figures whose precision varies, such as an average.

    Format.decimalUpTo Locale.en 2 2.5 -- "2.5"

    Format.decimalUpTo Locale.en 2 3 -- "3"

    Format.decimalUpTo Locale.en 2 1.005 -- "1.01"

    Format.decimalUpTo Locale.nb 2 1234.5 -- "1 234,5"

### `percent`

```elm
percent : Locale.Locale -> Int -> Float -> String
```

A ratio as a percentage: `0.127` is 12.7 percent. The decimals are those of
the percentage. The English text has no space before the percent sign, the
Norwegian one a non-breaking space.

    Format.percent Locale.en 0 0.127 -- "13%"

    Format.percent Locale.en 1 0.127 -- "12.7%"

    Format.percent Locale.nb 1 0.127 -- "12,7 %"

### `abbreviated`

```elm
abbreviated : Locale.Locale -> Float -> String
```

A large number made short for a narrow place (a chart axis, a stat): millions,
billions (milliards in Norwegian) and trillions with one decimal at most, in the words of
the language. A number below a million is written in full, with at most one decimal. A
number that rounds up to the next unit is written in it (`999 960 000` is "1B", not
"1,000M").

    Format.abbreviated Locale.en 2500000 -- "2.5M"

    Format.abbreviated Locale.nb 2500000 -- "2,5 mill." (with a non-breaking space)

    Format.abbreviated Locale.en 999960000 -- "1B"

    Format.abbreviated Locale.en 12345 -- "12,345"

### `signed`

```elm
signed : (Float -> String) -> Float -> String
```

The text of a change, with a plus sign when it is above zero: a delta next to a
figure. Give it the format of the number (`percent`, `decimal`, `abbreviated` ...). A change
that is written as zero gets no sign, and a fall keeps the minus sign of the format.

    Format.signed (Format.percent Locale.en 1) 0.042 -- "+4.2%"

    Format.signed (Format.percent Locale.en 1) -0.042 -- "−4.2%"

    Format.signed (Format.percent Locale.en 1) 0.0004 -- "0.0%"

    Format.signed (Format.decimalUpTo Locale.nb 1) 12 -- "+12"

### `currency`

```elm
currency : Locale.Locale -> String -> Int -> Float -> String
```

A number shown as an amount of money. The first argument after the locale is what
to show for the currency, a symbol or a code, as you want it written. English puts it
in front of the number, Norwegian after it.

Money the application keeps, adds or compares is a [Klar.Money](Klar.Money.md), and it is
written with `Money.toString` (`"NOK 1,234.50"`) or `Money.toSymbolString`
(`"$1,234.50"`), which take the decimals from the currency. Use `currency` only for a
`Float` that is already only for show, such as a value on a chart axis.

An ISO 4217 code that has a well-known symbol is written with the symbol (`"USD"`
becomes `$`, `"EUR"` `€`, `"NOK"` `kr`; the table is the one `Klar.Money` uses). Any other
text is written as given, and a text that ends in a letter (a code, `"kr"`) is
separated from the number by a non-breaking space, so that it never reads
`USD645.15`.

    Format.currency Locale.en "$" 2 1234.5 -- "$1,234.50"

    Format.currency Locale.en "USD" 2 645.15 -- "$645.15"

    Format.currency Locale.en "CHF" 2 645.15 -- "CHF 645.15" (non-breaking space)

    Format.currency Locale.en "$" 2 -3 -- "−$3.00"

    Format.currency Locale.nb "kr" 2 1234.5 -- "1 234,50 kr"

    Format.currency Locale.nb "NOK" 2 1234.5 -- "1 234,50 kr"

    Format.currency Locale.en "JPY " 0 1500 -- "JPY 1,500"

### `plural`

```elm
plural : Locale.Locale -> Int -> { one : String, other : String } -> String
```

Chooses the singular or plural form for a count.

    Format.int Locale.en 3 ++ " " ++ Format.plural Locale.en 3 { one = "order", other = "orders" } -- "3 orders"

## Sizes and durations

### `bytes`

```elm
bytes : Locale.Locale -> Int -> String
```

A size in bytes, with the decimal prefixes (1 kB is 1000 bytes), one decimal
above a kilobyte.

    Format.bytes Locale.en 512 -- "512 B"

    Format.bytes Locale.en 1536000 -- "1.5 MB"

    Format.bytes Locale.nb 2400 -- "2,4 kB"

### `duration`

```elm
duration : Locale.Locale -> Int -> String
```

A length of time in milliseconds, written with the two largest units that
matter. The `Int` is milliseconds, not seconds: the time between two moments is
`Time.posixToMillis later - Time.posixToMillis earlier`.

    Format.duration Locale.en 340 -- "340 ms"

    Format.duration Locale.en 1200 -- "1.2 s"

    Format.duration Locale.en 125000 -- "2 min 5 s"

    Format.duration Locale.en 3720000 -- "1 h 2 min"

    Format.duration Locale.en 200000000 -- "2 d 7 h"

Negative durations are written with a minus sign.

## Dates and times

### `date`

```elm
date : Locale.Locale -> Date.Date -> String
```

A date in the short numeric form of the language: `20.10.2026` in
Norwegian, and the unambiguous ISO form `2026-10-20` in English.

    Format.date Locale.en october20 -- "2026-10-20"

    Format.date Locale.nb october20 -- "20.10.2026"

### `dateShort`

```elm
dateShort : Locale.Locale -> Date.Date -> String
```

The day and the month as short as a label can be, for the axis of a chart or
a narrow column: `21 Sep` in English and `21. sep.` in Norwegian. There is no year,
so use it where the year is obvious from the context.

    Format.dateShort Locale.en september21 -- "21 Sep"

    Format.dateShort Locale.nb september21 -- "21. sep."

    Format.dateShort Locale.nb may1 -- "1. mai" (a whole word gets no point)

### `dateLong`

```elm
dateLong : Locale.Locale -> Date.Date -> String
```

The date with the month spelled out: `20 October 2026` in English and
`20. oktober 2026` in Norwegian.

With the day of the week in front, join it with `Locale.weekdayLong`. This gives
`Tuesday 20 October 2026` and `tirsdag 20. oktober 2026`:

    import Klar.Date as Date exposing (Date)
    import Klar.Format as Format
    import Klar.Locale as Locale exposing (Locale)

    longDay : Locale -> Date -> String
    longDay locale day =
        Locale.weekdayLong locale (Date.weekday day) ++ " " ++ Format.dateLong locale day

### `monthYear`

```elm
monthYear : Locale.Locale -> Date.Date -> String
```

The month of a date with its year, for a heading over a calendar, a statement or a
group of rows. It starts with a capital letter in every language, also in Norwegian,
where the name of a month has a small one inside a sentence.

    Format.monthYear Locale.en october20 -- "October 2026"

    Format.monthYear Locale.nb october20 -- "Oktober 2026"

For a month you have as two numbers, make its first day:
`Date.fromParts year month 1 |> Maybe.map (Format.monthYear locale)`.

### `time`

```elm
time : Time.Zone -> Time.Posix -> String
```

The time of day on a 24-hour clock, in a time zone: `14:05`. An application that keeps
a [Klar.Settings](Klar.Settings.md) writes `Settings.time model.settings posix` instead: it uses
the zone of the settings and says "UTC" while that zone is not known yet.

    Time.here |> Task.andThen (\zone -> Task.map (Format.time zone) Time.now)

### `dateTime`

```elm
dateTime : Locale.Locale -> Time.Zone -> Time.Posix -> String
```

The date and the time: `2026-10-20 14:05` in English, `20.10.2026 14:05` in
Norwegian. With a [Klar.Settings](Klar.Settings.md), use `Settings.dateTime` (see `time`).

### `relative`

```elm
relative : Locale.Locale -> Time.Posix -> Time.Posix -> String
```

How long ago something happened, or how long until it does, relative to
the current time. Pass the current time first, then the time of the event.

    Format.relative Locale.en now fiveMinutesAgo -- "5 minutes ago"

    Format.relative Locale.en now threeDaysAgo -- "3 days ago"

    Format.relative Locale.en now inTwoHours -- "in 2 hours"

    Format.relative Locale.nb now fiveMinutesAgo -- "for 5 minutter siden"

Within the same 45 seconds the answer is "just now" (or "in a moment"); beyond
that the largest fitting unit is used, rounded down: minutes, hours, days,
months of 30 days, years of 365 days.
