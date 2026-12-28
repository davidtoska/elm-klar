# Klar.Locale

The language and the regional conventions of the text the library writes itself: placeholders such as "Search ...", the labels of icon buttons, month names, validation messages, number separators.

Import: `import Klar.Locale as Locale` | Group: Foundations

Types: `Locale`

## Signatures

```elm
-- Choosing a language
type Locale  -- opaque: no constructors are exposed
en : Locale
nb : Locale
default : Locale
all : List Locale
pick : Locale -> { nb : a, en : a } -> a

-- Names and codes
name : Locale -> String
toCode : Locale -> String
fromCode : String -> Maybe Locale
fromLanguageTag : String -> Locale

-- Numbers
thousandSeparator : Locale -> String
decimalSeparator : Locale -> String

-- Calendar
firstDayOfWeek : Locale -> Int
monthLong : Locale -> Int -> String
monthShort : Locale -> Int -> String
weekdayLong : Locale -> Int -> String
weekdayShort : Locale -> Int -> String
```

## Documentation

The language and the regional conventions of the text the library writes
itself: placeholders such as "Search ...", the labels of icon buttons, month
names, validation messages, number separators.

Use when: the text the library writes itself must come in another language than English, or you pick between two of your own texts.
Do not use when: you need to translate your own labels and messages, which stay in your application.
Quick path: `Settings.withLocale`, `Settings.locale`, `fromCode`, `pick`

    import Klar.Locale as Locale exposing (Locale)

    Locale.pick (Settings.locale model.settings) { nb = "Neste", en = "Next" }

Every component that has built-in text of its own takes the language from its
`settings` attribute; the default is
`Locale.default`, which is English:

    Select.view CountryMsg [ Select.settings model.settings ] model.country

Two languages are built in: English (`Locale.en`) and Norwegian Bokmål
(`Locale.nb`). The type is opaque, so that more languages can be added in a later
version without breaking your code. Text of your application never goes through
the library: your own labels, column titles and messages come from your
application, and `pick` is just a convenient way to choose between two of them.

Switch the language of a whole page by keeping it in the [Klar.Settings](Klar.Settings.md)
of your model (`Settings.withLocale`). `AppShell.settings` gives it to the shell (its own
text and the `lang` attribute of the page content, which screen readers use to choose
the voice) and `Settings.scope` sets that `lang` too. Every other component with built-in
text reads it from its `settings` attribute: pass `model.settings` to the
`settings` attribute of each.

## Choosing a language

### `Locale`

```elm
type Locale  -- opaque: no constructors are exposed
```

The language of the built-in text. Make one with `en` or `nb`, or read it
from a language code with `fromCode`.

### `en`

```elm
en : Locale
```

English, international: the week starts on Monday and a date is written the
ISO way (`2026-10-20`), so it reads the same in every country. This is the default.

### `nb`

```elm
nb : Locale
```

Norwegian Bokmål.

### `default`

```elm
default : Locale
```

The language used when nothing else is said: English.

### `all`

```elm
all : List Locale
```

Every language, for a language switcher.

### `pick`

```elm
pick : Locale -> { nb : a, en : a } -> a
```

Chooses between a Norwegian and an English text. A language that is added in
a later version and has no text here gets the English one.

    Locale.pick Locale.en { nb = "Lagre", en = "Save" } -- "Save"

## Names and codes

### `name`

```elm
name : Locale -> String
```

The name of a language, in that language: for a language switcher.

    Locale.name Locale.nb -- "Norsk (bokmål)"

    Locale.name Locale.en -- "English"

### `toCode`

```elm
toCode : Locale -> String
```

The language code for the `lang` attribute: `"en"` or `"nb"`.

### `fromCode`

```elm
fromCode : String -> Maybe Locale
```

Reads a language code as a browser gives it (`navigator.language`, which your
application gets in its flags) or as you stored it. Only the language counts, not
the region or the case: `"en-US"`, `"en_GB"` and `"EN"` are English, `"nb-NO"` and
`"no"` are Bokmål. Nynorsk (`"nn"`, `"nn-NO"`) is read as Bokmål too, which its
readers understand better than English.

    Locale.fromCode "nb-NO" -- Just Locale.nb

    Locale.fromCode "en-US" -- Just Locale.en

    Locale.fromCode "sv-SE" -- Nothing

Fall back to `Locale.default` on `Nothing`.

### `fromLanguageTag`

```elm
fromLanguageTag : String -> Locale
```

Parses a BCP-47 language tag or an HTTP `Accept-Language` header (including `q=`
weights and `q=0` exclusions) and returns the best supported `Locale`, falling back to
`default` when none match.

    Locale.fromLanguageTag "nb-NO,nb;q=0.9,en;q=0.8" -- Locale.nb

    Locale.fromLanguageTag "nb;q=0,en;q=0.5" -- Locale.en

    Locale.fromLanguageTag "sv-SE" -- Locale.en

## Numbers

### `thousandSeparator`

```elm
thousandSeparator : Locale -> String
```

What separates groups of three digits: a comma in English and a
non-breaking space in Norwegian.

### `decimalSeparator`

```elm
decimalSeparator : Locale -> String
```

What separates the decimals: a point in English and a comma in Norwegian.

## Calendar

### `firstDayOfWeek`

```elm
firstDayOfWeek : Locale -> Int
```

The first day of the week in calendars, from 1 (Monday) to 7 (Sunday).
Both languages start the week on Monday, like ISO 8601.

### `monthLong`

```elm
monthLong : Locale -> Int -> String
```

The name of a month, from 1 (January) to 12 (December); an empty text for
any other number.

    Locale.monthLong Locale.en 3 -- "March"

    Locale.monthLong Locale.nb 3 -- "mars"

### `monthShort`

```elm
monthShort : Locale -> Int -> String
```

The short name of a month, from 1 (January) to 12 (December): `Mar` or `mar`.

### `weekdayLong`

```elm
weekdayLong : Locale -> Int -> String
```

The name of a day of the week, from 1 (Monday) to 7 (Sunday).

    Locale.weekdayLong Locale.en 2 -- "Tuesday"

### `weekdayShort`

```elm
weekdayShort : Locale -> Int -> String
```

The short name of a day of the week, from 1 (Monday) to 7 (Sunday): `Mo` or
`ma`.
