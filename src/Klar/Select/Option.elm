module Klar.Select.Option exposing
    ( Option
    , color
    , description
    , disabledOption
    , group
    , icon
    , isDisabled
    , keywords
    , label
    , mapOption
    , meta
    , option
    , tone
    , value
    , withColor
    , withDescription
    , withGroup
    , withIcon
    , withKeywords
    , withMeta
    , withTone
    )

{-| Internal. The option record of the select family and its builders, shared by
`Klar.Select`, `Klar.MultiSelect`, `Klar.Autocomplete`, `Klar.Transfer` and
`Klar.Rule`. Applications make options with `Klar.Select` (`Select.option`, the
`with*` functions and the type `Select.Option`), which is the same opaque type: one way
to make an option. Of the readers here only `value` and `label` are public, as
`Select.optionValue` and `Select.optionLabel`.
-}

import Klar.Color exposing (Color)
import Klar.Icon exposing (Icon)
import Klar.Theme exposing (Tone)


{-| One choice in a list (the same type as `Klar.Select.Option`). It is opaque:
make it with `option` and the `with*` functions.

  - `value` is what the application stores: its own id type (a `CustomerId`, a code, an `Int`).
    Values are compared with `==`, so use data, not functions, and keep it unique within one list
  - `label` is what the user sees and searches
  - `description` is a short secondary text, shown dimmed after the label and searched too
  - `group` lists the option under a heading, together with the options of the same group
  - `disabled` shows the option dimmed and keeps it from being chosen
  - `icon` is drawn before the label
  - `tone` and `color` mark the option with a small dot before the label, a status color that
    follows the theme or a color from your data (never both; the last one set wins)
  - `keywords` are extra words that also match but are never shown (synonyms, codes, old names)

-}
type Option id
    = Option (Data id)


type alias Data id =
    { value : id
    , label : String
    , description : Maybe String
    , group : Maybe String
    , disabled : Bool
    , icon : Maybe Icon
    , tone : Maybe Tone
    , color : Maybe Color
    , keywords : List String
    , meta : Maybe String
    }


{-| An option with a value (what the application stores) and a label (what the
user sees and searches), and nothing else: no description, group or icon, not
disabled, no keywords. Add those with the `with*` functions.

    Option.option "de" "Germany"
        |> Option.withDescription "DE"
        |> Option.withGroup "Europe"

-}
option : id -> String -> Option id
option storedValue shownLabel =
    Option
        { value = storedValue
        , label = shownLabel
        , description = Nothing
        , group = Nothing
        , disabled = False
        , icon = Nothing
        , tone = Nothing
        , color = Nothing
        , keywords = []
        , meta = Nothing
        }


{-| A short secondary text, shown dimmed after the label and in the tooltip of
the option. It is searched too, but a match in the description ranks below the
same match in the label.
-}
withDescription : String -> Option id -> Option id
withDescription text opt =
    update (\d -> { d | description = Just text }) opt


{-| A short value at the end of the row, in tabular figures: a stock count, a
price. It is not searched.
-}
withMeta : String -> Option id -> Option id
withMeta text opt =
    update (\d -> { d | meta = Just text }) opt


{-| Lists the option under a heading with this name. Options with the same
group are shown together, in the order the groups first appear, and options
without a group come first, under no heading. While the user searches, the
group with the best match comes first.
-}
withGroup : String -> Option id -> Option id
withGroup name opt =
    update (\d -> { d | group = Just name }) opt


{-| An icon drawn before the label of the option in the list. `Klar.Select` also
shows it in the closed field next to the chosen label.
-}
withIcon : Icon -> Option id -> Option id
withIcon symbol opt =
    update (\d -> { d | icon = Just symbol }) opt


{-| A small dot in a status color before the label: `Success` is green, `Warning`
amber, `Danger` red. The color follows the theme and the dark mode. Use it for a
status; for a color that is a value of your data use `withColor`. The label must
say the same ("Delayed"), because a color alone is not read by everyone.

    Option.option "late" "Delayed" |> Option.withTone Danger

-}
withTone : Tone -> Option id -> Option id
withTone status opt =
    update (\d -> { d | tone = Just status, color = Nothing }) opt


{-| A small dot in a color from your data before the label, in the list and in the
closed field. It is how a select over rows of a database shows each row's own color: build the option from the
row and give it the color of the row.

    Option.option status.id status.name
        |> (Color.hex status.color
                |> Maybe.map Option.withColor
                |> Maybe.withDefault identity
           )

The options may come from the server and change with every search; the color is part of the
option, so it arrives with it. A chosen value keeps its color as long as the select has its option.

-}
withColor : Color -> Option id -> Option id
withColor shade opt =
    update (\d -> { d | color = Just shade, tone = Nothing }) opt


{-| Extra words that also match the option, for example a synonym, an old name
or a code. They are searched but never shown. Calling it again adds to the
keywords.
-}
withKeywords : List String -> Option id -> Option id
withKeywords words opt =
    update (\d -> { d | keywords = d.keywords ++ words }) opt


{-| Shows the option dimmed and keeps it from being chosen: it cannot be clicked,
highlighted or reached with the arrow keys. It is still searched and counted.
-}
disabledOption : Option id -> Option id
disabledOption opt =
    update (\d -> { d | disabled = True }) opt


{-| Gives the option another kind of value and keeps everything else (label,
description, group, icon, keywords, disabled). It is how an option over an
application's id type becomes an option over its text key.

    Option.option (CountryId "de") "Germany"
        |> Option.mapOption (\(CountryId code) -> code)
    -- an option over "de", still labelled "Germany"

-}
mapOption : (a -> b) -> Option a -> Option b
mapOption change (Option d) =
    Option
        { value = change d.value
        , label = d.label
        , description = d.description
        , group = d.group
        , disabled = d.disabled
        , icon = d.icon
        , tone = d.tone
        , color = d.color
        , keywords = d.keywords
        , meta = d.meta
        }


update : (Data id -> Data id) -> Option id -> Option id
update change (Option d) =
    Option (change d)


{-| What the application stores.
-}
value : Option id -> id
value (Option d) =
    d.value


{-| What the user sees and searches.
-}
label : Option id -> String
label (Option d) =
    d.label


{-| The secondary text, if any.
-}
description : Option id -> Maybe String
description (Option d) =
    d.description


{-| The group heading, if any.
-}
group : Option id -> Maybe String
group (Option d) =
    d.group


{-| Whether the option cannot be chosen.
-}
isDisabled : Option id -> Bool
isDisabled (Option d) =
    d.disabled


{-| The icon, if any.
-}
icon : Option id -> Maybe Icon
icon (Option d) =
    d.icon


{-| The status tone of the dot, if any.
-}
tone : Option id -> Maybe Tone
tone (Option d) =
    d.tone


{-| The data color of the dot, if any.
-}
color : Option id -> Maybe Color
color (Option d) =
    d.color


{-| The extra search words.
-}
keywords : Option id -> List String
keywords (Option d) =
    d.keywords


{-| The short value at the end of the row, if any.
-}
meta : Option id -> Maybe String
meta (Option d) =
    d.meta
