# Klar.Timeline

A vertical history of events: an audit trail, an order log, an activity feed.

Import: `import Klar.Timeline as Timeline` | Group: Data display

Types: `Event`, `Attribute`

## Signatures

```elm
-- Views
view : List (Attribute msg) -> List (Event msg) -> Html msg
viewRemote : List (Attribute msg) -> Remote.Remote (List (Event msg)) -> Html msg

-- Events
type Event msg  -- opaque: no constructors are exposed
event : String -> Time.Posix -> String -> Event msg
dayEvent : String -> Date.Date -> String -> Event msg
withDescription : String -> Event msg -> Event msg
withTone : Theme.Tone -> Event msg -> Event msg
withIcon : Icon.Icon -> Event msg -> Event msg
withAuthor : String -> Event msg -> Event msg
withAuthorImage : String -> Event msg -> Event msg
withDetails : Html msg -> Event msg -> Event msg
withHref : Link.Target -> Event msg -> Event msg
withOnClick : msg -> Event msg -> Event msg

-- Look and time
type Attribute msg  -- opaque: no constructors are exposed
settings : Settings.Settings -> Attribute msg
compact : Attribute msg
ungrouped : Attribute msg
ariaLabel : String -> Attribute msg
maxHeight : Int -> Attribute msg
headingLevel : Int -> Attribute msg
id : String -> Attribute msg
selected : String -> Attribute msg

-- Loading more
loadMore : msg -> Remote.Remote Bool -> Attribute msg
total : Int -> Attribute msg

-- Failure and empty
onRetry : msg -> Attribute msg
skeletonRows : Int -> Attribute msg
emptyTitle : String -> Attribute msg
emptyDescription : String -> Attribute msg
```

## Documentation

A vertical history of events: an audit trail, an order log, an activity feed.

Use when: a history of events is shown newest first, grouped by day, such as an audit trail or an order log.
Do not use when: the events are rules and decisions of an approval process, use `Klar.ApprovalFlow`; or the rows are records to sort and filter, use `Klar.Table`.
Quick path: `viewRemote` with `Remote.map (List.map toEvent) model.history`, `onRetry`, `settings`; add `loadMore` for paging.

    import Klar.Icon as Icon
    import Klar.Settings as Settings
    import Klar.Text as Text
    import Klar.Theme exposing (Tone(..))
    import Klar.Timeline as Timeline

    Timeline.view
        [ Timeline.settings model.settings ]
        [ Timeline.event "e2" delayedAt "Status changed to Delayed"
            |> Timeline.withTone Warning
            |> Timeline.withDetails (Text.paragraph "From In transit to Delayed. Reason: customs inspection.")
        , Timeline.event "e1" shippedAt "Order shipped"
            |> Timeline.withAuthor "Ada Lovelace"
            |> Timeline.withIcon Icon.send
            |> Timeline.withDescription "Parcel handed to the carrier at warehouse B."
        ]

Here `model.settings` is the `Klar.Settings` of the application (with the time now
given by `Settings.withNow`), and `shippedAt` and `delayedAt` are `Time.Posix` values
(a timestamp from the server is read with `Klar.Date.posixFromIso`, see `event`).

From the backend, page by page: `model.history` is a `Remote (List Change)` and
`model.morePages` the `Remote Bool` of the request for the next page (`True`:
there is more after what is shown).

    Timeline.viewRemote
        [ Timeline.settings model.settings
        , Timeline.onRetry ReloadHistory
        , Timeline.loadMore LoadMoreHistory model.morePages
        , Timeline.id "history"
        ]
        (Remote.map (List.map toEvent) model.history)

    -- in update
    LoadMoreHistory ->
        ( { model | morePages = Remote.refresh model.morePages }, fetchPage model.cursor )

    GotPage (Ok page) ->
        ( { model
            | history = Remote.map (\old -> old ++ page.changes) model.history
            , morePages = Remote.Loaded page.hasMore
          }
        , Cmd.none
        )

    GotPage (Err problem) ->
        ( { model | morePages = Remote.Failed problem }, Cmd.none )

The clock times and the day an event belongs to are those of the zone in the
settings (UTC, with "UTC" after the time, until the application has given it).

Events are shown in the order you give them (newest first is usual), and grouped under a
heading per calendar day: events that follow each other on the same day share a heading,
so give them sorted by time. The headings are `h3` elements: under a page title with no
heading in between, say `headingLevel 2`. Something that happened on a day, with no time
of day (a delivery date, a deadline), is a `dayEvent`: it sits under its day and draws
no clock time. Once the settings have the time now (`Settings.withNow`) the headings say
"Today", "Yesterday" and "Tomorrow". A thin gray line connects the markers of a day; a
marker is an icon in the tone of the event, or a dot. The marker is decoration only
(hidden from screen readers), so the title of an event must say what its color means.

An event that opens something (`withOnClick`) can be marked as the chosen one with
`selected`, which gives it a tint and `aria-current="true"`.

Details are folded away in a native `details` element, so they work with the
keyboard and need no state. The footer loads more: a button and a status text
next to it, shown when you set `loadMore`. The button is the same element in every
state, so the keyboard focus is never thrown away: it shows a spinner while the next
page loads, turns into "Try again" when that failed, and stays, dimmed and
unavailable (`aria-disabled`), when there is nothing more ("No more events").

`viewRemote` draws a loading skeleton, a failure with retry, an empty state, the
events, a refresh (dimmed) and old data ("Old data from 14:05"). The "Try again"
button of a failure is replaced when the request starts again: give the timeline an
`id` and move focus there with `Klar.focus` in that update branch. The built-in
text is English unless the language of `settings` says otherwise.

## Views

### `view`

```elm
view : List (Attribute msg) -> List (Event msg) -> Html msg
```

The timeline. Events are shown in the order given; events that follow each
other on the same day (in the zone of the settings) share a day heading, so
sort them by time first.

    Timeline.view [ Timeline.settings model.settings ] (List.map toEvent model.history)

For events from the backend, use `viewRemote`.

### `viewRemote`

```elm
viewRemote : List (Attribute msg) -> Remote.Remote (List (Event msg)) -> Html msg
```

The timeline from a `Remote`: a skeleton while it loads (see `skeletonRows`),
the problem with "Try again" (`onRetry`) when it failed, the empty state, the
events, the events dimmed and busy while they are refreshed, and "Old data from
14:05" with a retry when the last refresh failed (the time is in the zone of the
`settings`). Shape the data with `Remote.map`.

    Timeline.viewRemote [ Timeline.settings model.settings, Timeline.onRetry ReloadHistory ]
        (Remote.map (List.map toEvent) model.history)

The timeline is the same element around the same events whether they are fresh,
refreshing or old, so focus on a link in the details or on "Load more" survives a
refresh.

## Events

### `Event`

```elm
type Event msg  -- opaque: no constructors are exposed
```

One entry in the history. Make it with `event`, add the rest with the
`with...` functions and pass a list of them to `view`.

### `event`

```elm
event : String -> Time.Posix -> String -> Event msg
```

An event with a unique id, the time it happened and a short title.

    Timeline.event "ev-1042" shippedAt "Order shipped"

The id is that of this one event, such as the id of its row in the audit log. It is
never the kind of event ("order.shipped"), which two events can share, and never the
position in the list, since it must stay the same for the same event between renders.
It is not shown. It keeps the DOM stable when the list changes, for example when a page of older
events is added. The title is the headline of the event: a few words, in
sentence case.

A server sends the time as an RFC 3339 / ISO 8601 timestamp with its offset
(`"2026-10-20T14:05:00Z"`): read it with `Klar.Date.posixFromIso` in your decoder, and
a field that holds only a day (`"2026-10-20"`) with `Klar.Date.fromIso` for a `dayEvent`.

    Date.posixFromIso "2026-10-20T14:05:00Z"
        |> Maybe.map (\at -> Timeline.event "ev-1042" at "Order shipped")

### `dayEvent`

```elm
dayEvent : String -> Date.Date -> String -> Event msg
```

An event that happened on a day, with no time of day: a delivery date, a
deadline, an invoice date. It sits under the heading of its day and no time is
written next to it (there is no "00:00"). Give the events sorted, and put the
day events of a day together with the timed events of that day.

    Timeline.dayEvent "ev-77" invoiceDate "Invoice dated"

### `withDescription`

```elm
withDescription : String -> Event msg -> Event msg
```

A sentence or two under the title, shown in full. In a `compact` timeline it is on
the same line, after the title and the author, and is cut with an ellipsis where the
line ends (the full text is the tooltip).

### `withTone`

```elm
withTone : Theme.Tone -> Event msg -> Event msg
```

Colors the marker by meaning: `Success` (green), `Warning` (amber), `Danger`
(red) or `Primary` and `Info` (blue). `Neutral` (gray) is the default. The color
is not announced to screen readers, so let the title say what happened. The
`Tone` type is in [Klar.Theme](Klar.Theme.md).

### `withIcon`

```elm
withIcon : Icon.Icon -> Event msg -> Event msg
```

An icon in the marker. Without one the marker is a dot, and in a `compact`
timeline the marker is always a dot.

### `withAuthor`

```elm
withAuthor : String -> Event msg -> Event msg
```

Who did it: a small avatar with the initials of the name, followed by the
name next to the title. A blank name is ignored.

### `withAuthorImage`

```elm
withAuthorImage : String -> Event msg -> Event msg
```

The URL of a picture for the author's avatar. Without one the avatar shows
the initials. It only has an effect together with `withAuthor`.

### `withDetails`

```elm
withDetails : Html msg -> Event msg -> Event msg
```

Content that is folded away behind a "Show details" link, for the long part
of an event: a comment, a list of changed fields. The link turns into "Hide
details" while it is open. It is a native `details` element, so it works with
the keyboard and whether it is open is not part of your model.

    Timeline.event "ev-7" changedAt "Address changed"
        |> Timeline.withDetails (Text.paragraph "From 1 Main Street to 5 Park Lane.")

### `withHref`

```elm
withHref : Link.Target -> Event msg -> Event msg
```

Makes the title a link to this target: the record the event is about ("Order
1042 shipped" opens the order). It is a real `<a href>`, so it can be opened in a
new tab, and in a `Browser.application` a click is a `UrlRequest`. `withHref` and
`withOnClick` replace each other.

    Timeline.event "ev-1042" shippedAt "Order 1042 shipped"
        |> Timeline.withHref (Link.internal "/orders/1042")

### `withOnClick`

```elm
withOnClick : msg -> Event msg -> Event msg
```

Makes the title a button that sends this message, for an action that is not
a page: opening the record in a drawer. Use `withHref` when it is a page.
`withHref` and `withOnClick` replace each other.

    Timeline.event "ev-1042" shippedAt "Order 1042 shipped"
        |> Timeline.withOnClick (OpenOrder orderId)

## Look and time

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

A setting of a timeline. Make them with the functions below and pass a list
to `view`; later attributes win over earlier ones.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The settings of the application (`Klar.Settings`): the language of the built-in text
("Show details", "Load more", "Today", "Yesterday", the footer and so on) and of the dates
(English by default, see [Klar.Locale](Klar.Locale.md)), the time zone of the clock times
and of the day an event belongs to, and of "Old data from 14:05", and the time now
(`Settings.now`, set with `Settings.withNow`): with it the day headings say "Today",
"Yesterday" and "Tomorrow" and the tooltip of each time adds how long ago it was ("3
hours ago"). Until the application has given the zone the times are written in UTC and
end in "UTC"; until it has given the time the headings always show the full date. The
timeline does not read the clock itself: keep the settings in your model and update
them, for example with `Time.every`.

    Timeline.settings model.settings

### `compact`

```elm
compact : Attribute msg
```

Less space, for a side panel: a dot as the marker and one line per event, with the
time at the right. The line never wraps. The description after the title gets the room
that is left and is cut with an ellipsis, in a narrow panel after a word or two; a long
title is cut at about half of the line. The full texts are only in tooltips, which a
finger cannot open, so put text that must be read in `withDetails`, which still folds
out below the line, or leave `compact` out.

### `ungrouped`

```elm
ungrouped : Attribute msg
```

One list, with no day headings. When the events are not all on one day (in the zone
of the `settings`), each shows its date before its time: "20 Oct 14:05", or
"2026-10-20 14:05" when the events, or the time now of the `settings`, are not all in
one year. A `dayEvent` then shows its date alone. When all events are on one day they
show only the time, and the date is in the tooltip.

### `ariaLabel`

```elm
ariaLabel : String -> Attribute msg
```

The accessible name of the timeline, for example "Order history". It makes
the timeline a labelled region, so give each timeline on a page its own name.

### `maxHeight`

```elm
maxHeight : Int -> Attribute msg
```

Makes the timeline, footer included, scroll inside itself when it is taller
than this many pixels: for a log in a side panel. Default: no limit.

A scroll area must be reachable with the keyboard. With `loadMore` the button in
the footer is a tab stop inside it, in every state: after the last page it stays,
unavailable (`aria-disabled`) but still focusable, so the scroll area can still be
reached. Without `loadMore`, the timeline itself takes the keyboard focus
(`tabindex="0"`) and is a region named by `ariaLabel` ("Events" if you gave none),
so that the arrow keys scroll it.

### `headingLevel`

```elm
headingLevel : Int -> Attribute msg
```

The level, 1 to 6, of the heading of each day (`h3` by default; other numbers
are moved into that range). The headings must follow the ones of the page: a
timeline directly under the `h1` of a page takes 2, one in a card with an `h2`
title keeps 3.

### `id`

```elm
id : String -> Attribute msg
```

The DOM id of the timeline, which then takes focus from a command in every state
(loading, failed, loaded). The "Try again" button of a failure is replaced when the
request starts again, and focus would fall back to the page; call
[`Klar.focus`](Klar.md#focus) with this id in the same `update`
branch. The id must be unique on the page.

### `selected`

```elm
selected : String -> Attribute msg
```

Marks the event with this id (the first argument of `event` or `dayEvent`) as the
chosen one: the row is drawn with a tinted background and an accent bar, and its
list item has `aria-current="true"`, so a screen reader says "current". The
timeline keeps no selection of its own: the id comes from your model, and the
chosen event is the one your `withOnClick` message put there (or the one the URL
names). An id that matches no event marks nothing, and `selected` never moves
focus or scrolls. The default is no event.

    -- model.chosen : Maybe String, set by the update branch of Pick
    Timeline.view
        [ Timeline.settings model.settings
        , Timeline.selected (Maybe.withDefault "" model.chosen)
        ]
        [ Timeline.event "ev-1042" shippedAt "Order shipped"
            |> Timeline.withOnClick (Pick "ev-1042")
        ]

## Loading more

### `loadMore`

```elm
loadMore : msg -> Remote.Remote Bool -> Attribute msg
```

Adds the footer under the events: a "Load more" button that sends the message,
and a status text next to it. The `Remote Bool` is the request for the next page,
and its `Bool` says whether there is more after the events shown:

  - `Loaded True` or `NotAsked`: "Load more" and "Showing 20 events".

  - `Loading`, data that is being refreshed, or a failure that is tried again
    (`Remote.refresh`): the button shows a spinner and does nothing, and the status says "Loading more events ...".

  - `Failed`, or data whose refresh failed: the title of the problem, and the
    button turns into "Try again" and sends the message again, when the problem
    is worth retrying (`Klar.Remote.isRetryable`). For any other problem (no
    access, a refused request) the button stays, unavailable, so the keyboard
    focus is kept. The events already loaded stay.

  - `Loaded False`: that was all. The button stays, dimmed and unavailable, so
    that the keyboard focus on it is not thrown away, and the status says "No more
    events".

    Timeline.loadMore LoadMoreHistory model.morePages

The button is one element in every state. Without `loadMore` there is no footer.

### `total`

```elm
total : Int -> Attribute msg
```

How many events there are in all, when the backend says so: the footer then
says "Showing 20 of 340 events". Without it the footer counts only the events
shown.

## Failure and empty

### `onRetry`

```elm
onRetry : msg -> Attribute msg
```

The message sent by the "Try again" button of a timeline from a `Remote`
(`viewRemote`) that failed, and by the marker of old data. The button is only shown
when the problem is worth retrying (see `Klar.Remote.isRetryable` in
[Klar.Remote](Klar.Remote.md)). A failed next page has its own retry button, which sends
the message of `loadMore`.

### `skeletonRows`

```elm
skeletonRows : Int -> Attribute msg
```

How many placeholder events to show while loading. The default is 4; the
value is kept between 1 and 20.

### `emptyTitle`

```elm
emptyTitle : String -> Attribute msg
```

The title of the empty state, shown when there are no events. The default is
"No events".

### `emptyDescription`

```elm
emptyDescription : String -> Attribute msg
```

A line of explanation under the title of the empty state, such as what
creates the first event. Default: none.
