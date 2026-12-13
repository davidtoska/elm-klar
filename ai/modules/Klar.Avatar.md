# Klar.Avatar

Avatars: a person, an organization or a system shown as a small badge with initials, a picture or an icon.

Import: `import Klar.Avatar as Avatar` | Group: Data display

Types: `Status`, `Attribute`, `Entry`

## Signatures

```elm
-- Views
view : List Attribute -> String -> Html msg
group : List Attribute -> List Entry -> Html msg

-- Look
type Attribute  -- opaque: no constructors are exposed
type Status  -- opaque: no constructors are exposed
size : Theme.Size -> Attribute
extraSmall : Attribute
extraLarge : Attribute
square : Attribute
image : String -> Attribute
icon : Icon.Icon -> Attribute
status : Status -> Attribute
online : Status
away : Status
busy : Status
offline : Status

-- Groups
type alias Entry = Avatar.Entry.Entry
entry : String -> Entry
withImage : Maybe String -> Entry -> Entry
maxShown : Int -> Attribute

-- Accessibility and text
decorative : Attribute
settings : Settings.Settings -> Attribute

-- Helpers
initials : String -> String
```

## Documentation

Avatars: a person, an organization or a system shown as a small badge with
initials, a picture or an icon.

Use when: a person, an organization or a system is shown as a small badge with initials, a picture or an icon.
Do not use when: a short text label or status is shown, use `Klar.Badge`.

    import Klar.Avatar as Avatar
    import Klar.Icon as Icon
    import Klar.Theme exposing (Size(..))

    Avatar.view [] "Ada Lovelace"

    Avatar.view [ Avatar.size Large, Avatar.status Avatar.online ] "Grace Hopper"

    Avatar.view [ Avatar.image "/images/grace.jpg" ] "Grace Hopper"

    Avatar.view [ Avatar.icon Icon.server, Avatar.square ] "Order service"

    Avatar.group [ Avatar.maxShown 4 ]
        (List.map (\person -> Avatar.entry person.name |> Avatar.withImage person.picture) people)

Without an image the avatar shows the initials of the name on a muted
background. The color is derived from the name, so the same name has the same
color everywhere. An image is laid over the initials, so a broken image URL
still leaves something readable behind it.

For screen readers an avatar is an image labelled with the name, and with the
status if there is one ("Grace Hopper, online"). When the name is written out
right next to the avatar, add `decorative` so that it is not read twice.

`group` shows several avatars side by side, overlapping, and folds the ones that
do not fit into a "+N" bubble. It takes a list of entries, made with `entry` and
given a picture with `withImage` (a `Maybe String`, so an optional picture
needs no `case`). In a group the `image` and `status`
attributes have no effect: every entry brings its own picture, and an entry has
no status (that is for single avatars).

## Views

### `view`

```elm
view : List Attribute -> String -> Html msg
```

One avatar for the given name: its initials, or the picture or icon you give
it. The name is also the tooltip (except on a `decorative` avatar, whose name is
written next to it) and the accessible name. An avatar with a blank name and no
status has nothing to say, so it is hidden from assistive technology like a
`decorative` one.

    Avatar.view [ Avatar.status Avatar.away ] "Ada Lovelace"

### `group`

```elm
group : List Attribute -> List Entry -> Html msg
```

Overlapping avatars for a list of entries, with a "+N" bubble for those that
do not fit (see `maxShown`). The tooltip and the accessible name of the bubble
list the names that are hidden, up to 12 of them; the keyboard reaches the bubble
(one Tab stop), and its tooltip shows on focus too. The group as a whole has an
accessible name that tells how many avatars it holds, such as "3 avatars". An
empty list shows nothing.

    Avatar.group [ Avatar.maxShown 3 ]
        [ Avatar.entry "Ada Lovelace"
        , Avatar.entry "Grace Hopper"
        , Avatar.entry "Alan Turing" |> Avatar.withImage (Just "/images/alan.jpg")
        , Avatar.entry "Edsger Dijkstra"
        ]

## Look

### `Attribute`

```elm
type Attribute  -- opaque: no constructors are exposed
```

A setting of an avatar. Make them with the functions below and pass a list
to `view` or `group`; later attributes win over earlier ones.

### `Status`

```elm
type Status  -- opaque: no constructors are exposed
```

Whether a person or a system is available, shown as a small colored dot in
the corner of the avatar and added to its accessible name: `online` (green),
`away` (amber), `busy` (red) or `offline` (gray). Pass one to `status`. The type
is opaque, so that statuses can be added in a later version.

### `size`

```elm
size : Theme.Size -> Attribute
```

The size of the avatar: `Small` is 22px, `Medium` 30px (the default) and
`Large` 40px. For 18px and 64px see `extraSmall` and `extraLarge`.

### `extraSmall`

```elm
extraSmall : Attribute
```

An 18px avatar, for a byline or a dense table cell.

### `extraLarge`

```elm
extraLarge : Attribute
```

A 64px avatar, for profile headers and the top of a page.

### `square`

```elm
square : Attribute
```

A rounded square instead of a circle. Use it for things that are not people,
such as organizations, systems and warehouses.

### `image`

```elm
image : String -> Attribute
```

The URL of a picture, which covers the avatar. The initials stay behind it,
so something readable remains if the picture cannot be loaded. It has no effect
in a `group`, where every entry has its own picture.

### `icon`

```elm
icon : Icon.Icon -> Attribute
```

An icon instead of the initials, for systems, rooms and organizations. Often
combined with `square`. In a `group` it applies to every avatar.

### `status`

```elm
status : Status -> Attribute
```

A small dot in the corner that shows the status. The status is also added to
the accessible name ("Grace Hopper, online"). It has no effect in a `group`.

### `online`

```elm
online : Status
```

Available: a green dot, "online" for screen readers.

### `away`

```elm
away : Status
```

Away for a while: an amber dot, "away" for screen readers.

### `busy`

```elm
busy : Status
```

Present but not to be disturbed: a red dot, "busy" for screen readers.

### `offline`

```elm
offline : Status
```

Not available: a gray dot, "offline" for screen readers.

## Groups

### `Entry`

```elm
type alias Entry = Avatar.Entry.Entry
```

One entry of an avatar group: a name and, if you give one with `withImage`,
a picture. The type is opaque, so that an entry can learn more in a later
version without breaking your code. Make one with `entry`.

### `entry`

```elm
entry : String -> Entry
```

An entry for `group` with this name and no picture.

    Avatar.entry "Ada Lovelace"

### `withImage`

```elm
withImage : Maybe String -> Entry -> Entry
```

The URL of the picture of an entry, which covers its initials (they stay
behind it, so something readable remains if the picture cannot be loaded). It
takes a `Maybe`, because a picture is usually optional data: `Nothing` leaves the
initials.

    Avatar.entry person.name |> Avatar.withImage person.picture

    Avatar.entry "Grace Hopper" |> Avatar.withImage (Just "/images/grace.jpg")

### `maxShown`

```elm
maxShown : Int -> Attribute
```

How many avatars `group` shows before it folds the rest into a "+N" bubble.
The default is 4, and the smallest value is 1.

## Accessibility and text

### `decorative`

```elm
decorative : Attribute
```

Hides the avatar from screen readers. Use it when the name is written out
right next to the avatar. On a `group` it hides the whole group: the avatars,
the group itself and the "+N" bubble.

### `settings`

```elm
settings : Settings.Settings -> Attribute
```

The settings of the application (`Klar.Settings`): the language of the built-in
text, the status in the accessible name of an avatar ("online", "away" ...) and the
accessible names of a `group` and its "+N" bubble. English by default, see
[Klar.Locale](Klar.Locale.md).

## Helpers

### `initials`

```elm
initials : String -> String
```

The initials an avatar shows for a name: the first letter of the first and of
the last word, in capital letters. Words in brackets ("(Finance)"), the suffixes
Jr, Sr, II, III and IV, and symbols and emoji do not count. A single word gives
one letter, and a name without letters gives "?".

    Avatar.initials "Ada Lovelace" --> "AL"

    Avatar.initials "Ada Lovelace (Finance)" --> "AL"

    Avatar.initials "Martin Luther King Jr." --> "MK"

    Avatar.initials "Warehouse" --> "W"

    Avatar.initials "" --> "?"
