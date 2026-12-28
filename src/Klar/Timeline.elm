module Klar.Timeline exposing
    ( view, viewRemote
    , Event, event, dayEvent, withDescription, withTone, withIcon, withAuthor, withAuthorImage, withDetails, withHref, withOnClick
    , Attribute, settings, compact, ungrouped, ariaLabel, maxHeight, headingLevel, id, selected
    , loadMore, total
    , onRetry, skeletonRows, emptyTitle, emptyDescription
    )

{-| A vertical history of events: an audit trail, an order log, an activity feed.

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


# Views

@docs view, viewRemote


# Events

@docs Event, event, dayEvent, withDescription, withTone, withIcon, withAuthor, withAuthorImage, withDetails, withHref, withOnClick


# Look and time

@docs Attribute, settings, compact, ungrouped, ariaLabel, maxHeight, headingLevel, id, selected


# Loading more

@docs loadMore, total


# Failure and empty

@docs onRetry, skeletonRows, emptyTitle, emptyDescription

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.ErrorState.Setup as ErrorStateSetup
import Klar.Format as Format
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Link as Link
import Klar.Link.Destination as Destination
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Klar.Spinner as Spinner
import Klar.Theme as Theme exposing (Size(..), Tone(..))
import Klar.Timeline.Days exposing (dayKeys)
import Time



-- EVENT


{-| One entry in the history. Make it with `event`, add the rest with the
`with...` functions and pass a list of them to `view`.
-}
type Event msg
    = Event (EventData msg)


type When
    = At Time.Posix
    | OnDay Date


type alias EventData msg =
    { id : String
    , when : When
    , title : String
    , description : Maybe String
    , tone : Tone
    , icon : Maybe Icon
    , author : Maybe String
    , authorImage : Maybe String
    , details : Maybe (Html msg)
    , action : Maybe (Action msg)
    }


{-| Where the title of an event leads: a page, or a message.
-}
type Action msg
    = GoTo Link.Target
    | Send msg


{-| An event with a unique id, the time it happened and a short title.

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

-}
event : String -> Time.Posix -> String -> Event msg
event key time title =
    eventWhen key (At time) title


{-| An event that happened on a day, with no time of day: a delivery date, a
deadline, an invoice date. It sits under the heading of its day and no time is
written next to it (there is no "00:00"). Give the events sorted, and put the
day events of a day together with the timed events of that day.

    Timeline.dayEvent "ev-77" invoiceDate "Invoice dated"

-}
dayEvent : String -> Date -> String -> Event msg
dayEvent key day title =
    eventWhen key (OnDay day) title


eventWhen : String -> When -> String -> Event msg
eventWhen key when title =
    Event
        { id = key
        , when = when
        , title = title
        , description = Nothing
        , tone = Neutral
        , icon = Nothing
        , author = Nothing
        , authorImage = Nothing
        , details = Nothing
        , action = Nothing
        }


{-| A sentence or two under the title, shown in full. In a `compact` timeline it is on
the same line, after the title and the author, and is cut with an ellipsis where the
line ends (the full text is the tooltip).
-}
withDescription : String -> Event msg -> Event msg
withDescription text (Event data) =
    Event { data | description = Just text }


{-| Colors the marker by meaning: `Success` (green), `Warning` (amber), `Danger`
(red) or `Primary` and `Info` (blue). `Neutral` (gray) is the default. The color
is not announced to screen readers, so let the title say what happened. The
`Tone` type is in [Klar.Theme](Klar-Theme).
-}
withTone : Tone -> Event msg -> Event msg
withTone tone (Event data) =
    Event { data | tone = tone }


{-| An icon in the marker. Without one the marker is a dot, and in a `compact`
timeline the marker is always a dot.
-}
withIcon : Icon -> Event msg -> Event msg
withIcon glyph (Event data) =
    Event { data | icon = Just glyph }


{-| Who did it: a small avatar with the initials of the name, followed by the
name next to the title. A blank name is ignored.
-}
withAuthor : String -> Event msg -> Event msg
withAuthor name (Event data) =
    Event { data | author = Just name }


{-| The URL of a picture for the author's avatar. Without one the avatar shows
the initials. It only has an effect together with `withAuthor`.
-}
withAuthorImage : String -> Event msg -> Event msg
withAuthorImage url (Event data) =
    Event { data | authorImage = Just url }


{-| Content that is folded away behind a "Show details" link, for the long part
of an event: a comment, a list of changed fields. The link turns into "Hide
details" while it is open. It is a native `details` element, so it works with
the keyboard and whether it is open is not part of your model.

    Timeline.event "ev-7" changedAt "Address changed"
        |> Timeline.withDetails (Text.paragraph "From 1 Main Street to 5 Park Lane.")

-}
withDetails : Html msg -> Event msg -> Event msg
withDetails html (Event data) =
    Event { data | details = Just html }


{-| Makes the title a link to this target: the record the event is about ("Order
1042 shipped" opens the order). It is a real `<a href>`, so it can be opened in a
new tab, and in a `Browser.application` a click is a `UrlRequest`. `withHref` and
`withOnClick` replace each other.

    Timeline.event "ev-1042" shippedAt "Order 1042 shipped"
        |> Timeline.withHref (Link.internal "/orders/1042")

-}
withHref : Link.Target -> Event msg -> Event msg
withHref target (Event data) =
    Event { data | action = Just (GoTo target) }


{-| Makes the title a button that sends this message, for an action that is not
a page: opening the record in a drawer. Use `withHref` when it is a page.
`withHref` and `withOnClick` replace each other.

    Timeline.event "ev-1042" shippedAt "Order 1042 shipped"
        |> Timeline.withOnClick (OpenOrder orderId)

-}
withOnClick : msg -> Event msg -> Event msg
withOnClick msg (Event data) =
    Event { data | action = Just (Send msg) }


{-| The title of an event: plain text, a link or a button.
-}
viewTitle : EventData msg -> List (Html.Attribute msg) -> Html msg
viewTitle data extra =
    case data.action of
        Just (GoTo target) ->
            Html.a
                (Internal.cls [ "klar-timeline__title", "klar-timeline__title--link" ]
                    :: Destination.hrefAttribute target
                    :: (if Destination.opensInNewTab target then
                            [ Attr.target "_blank", Attr.rel "noopener noreferrer" ]

                        else
                            []
                       )
                    ++ extra
                )
                [ Html.text data.title ]

        Just (Send msg) ->
            Html.button
                (Internal.cls [ "klar-timeline__title", "klar-timeline__title--link" ]
                    :: Attr.type_ "button"
                    :: Events.onClick msg
                    :: extra
                )
                [ Html.text data.title ]

        Nothing ->
            Html.span (Internal.cls [ "klar-timeline__title" ] :: extra) [ Html.text data.title ]



-- ATTRIBUTES


{-| A setting of a timeline. Make them with the functions below and pass a list
to `view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


type State
    = Ready
    | Busy
    | Failed Problem


type alias Config msg =
    { locale : Locale
    , settings : Settings
    , compact : Bool
    , grouped : Bool
    , label : Maybe String
    , busy : Bool
    , failure : Maybe Problem
    , freshness : Freshness
    , onRetry : Maybe msg
    , loadMore : Maybe { onLoadMore : msg, next : Remote Bool }
    , total : Maybe Int
    , emptyTitle : Maybe String
    , emptyDescription : Maybe String
    , skeletonRows : Int
    , maxHeight : Maybe Int
    , headingLevel : Int
    , id : Maybe String
    , selected : Maybe String
    }


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { locale = Locale.default
        , settings = Settings.default
        , compact = False
        , grouped = True
        , label = Nothing
        , busy = False
        , failure = Nothing
        , freshness = Freshness.Fresh
        , onRetry = Nothing
        , loadMore = Nothing
        , total = Nothing
        , emptyTitle = Nothing
        , emptyDescription = Nothing
        , skeletonRows = 4
        , maxHeight = Nothing
        , headingLevel = 3
        , id = Nothing
        , selected = Nothing
        }
        attributes


{-| The settings of the application (`Klar.Settings`): the language of the built-in text
("Show details", "Load more", "Today", "Yesterday", the footer and so on) and of the dates
(English by default, see [Klar.Locale](Klar-Locale)), the time zone of the clock times
and of the day an event belongs to, and of "Old data from 14:05", and the time now
(`Settings.now`, set with `Settings.withNow`): with it the day headings say "Today",
"Yesterday" and "Tomorrow" and the tooltip of each time adds how long ago it was ("3
hours ago"). Until the application has given the zone the times are written in UTC and
end in "UTC"; until it has given the time the headings always show the full date. The
timeline does not read the clock itself: keep the settings in your model and update
them, for example with `Time.every`.

    Timeline.settings model.settings

-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })


{-| Less space, for a side panel: a dot as the marker and one line per event, with the
time at the right. The line never wraps. The description after the title gets the room
that is left and is cut with an ellipsis, in a narrow panel after a word or two; a long
title is cut at about half of the line. The full texts are only in tooltips, which a
finger cannot open, so put text that must be read in `withDetails`, which still folds
out below the line, or leave `compact` out.
-}
compact : Attribute msg
compact =
    Attribute (\config -> { config | compact = True })


{-| One list, with no day headings. When the events are not all on one day (in the zone
of the `settings`), each shows its date before its time: "20 Oct 14:05", or
"2026-10-20 14:05" when the events, or the time now of the `settings`, are not all in
one year. A `dayEvent` then shows its date alone. When all events are on one day they
show only the time, and the date is in the tooltip.
-}
ungrouped : Attribute msg
ungrouped =
    Attribute (\config -> { config | grouped = False })


{-| The accessible name of the timeline, for example "Order history". It makes
the timeline a labelled region, so give each timeline on a page its own name.
-}
ariaLabel : String -> Attribute msg
ariaLabel text =
    Attribute (\config -> { config | label = Just text })


{-| Marks the event with this id (the first argument of `event` or `dayEvent`) as the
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

-}
selected : String -> Attribute msg
selected key =
    Attribute (\config -> { config | selected = Just key })


{-| The level, 1 to 6, of the heading of each day (`h3` by default; other numbers
are moved into that range). The headings must follow the ones of the page: a
timeline directly under the `h1` of a page takes 2, one in a card with an `h2`
title keeps 3.
-}
headingLevel : Int -> Attribute msg
headingLevel level =
    Attribute (\config -> { config | headingLevel = clamp 1 6 level })


{-| The DOM id of the timeline, which then takes focus from a command in every state
(loading, failed, loaded). The "Try again" button of a failure is replaced when the
request starts again, and focus would fall back to the page; call
[`Klar.focus`](Klar#focus) with this id in the same `update`
branch. The id must be unique on the page.
-}
id : String -> Attribute msg
id value =
    Attribute (\config -> { config | id = Just value })


{-| The message sent by the "Try again" button of a timeline from a `Remote`
(`viewRemote`) that failed, and by the marker of old data. The button is only shown
when the problem is worth retrying (see `Klar.Remote.isRetryable` in
[Klar.Remote](Klar-Remote)). A failed next page has its own retry button, which sends
the message of `loadMore`.
-}
onRetry : msg -> Attribute msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| Adds the footer under the events: a "Load more" button that sends the message,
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

-}
loadMore : msg -> Remote Bool -> Attribute msg
loadMore msg next =
    Attribute (\config -> { config | loadMore = Just { onLoadMore = msg, next = next } })


{-| How many events there are in all, when the backend says so: the footer then
says "Showing 20 of 340 events". Without it the footer counts only the events
shown.
-}
total : Int -> Attribute msg
total count =
    Attribute (\config -> { config | total = Just (max 0 count) })


{-| The title of the empty state, shown when there are no events. The default is
"No events".
-}
emptyTitle : String -> Attribute msg
emptyTitle text =
    Attribute (\config -> { config | emptyTitle = Just text })


{-| A line of explanation under the title of the empty state, such as what
creates the first event. Default: none.
-}
emptyDescription : String -> Attribute msg
emptyDescription text =
    Attribute (\config -> { config | emptyDescription = Just text })


{-| Makes the timeline, footer included, scroll inside itself when it is taller
than this many pixels: for a log in a side panel. Default: no limit.

A scroll area must be reachable with the keyboard. With `loadMore` the button in
the footer is a tab stop inside it, in every state: after the last page it stays,
unavailable (`aria-disabled`) but still focusable, so the scroll area can still be
reached. Without `loadMore`, the timeline itself takes the keyboard focus
(`tabindex="0"`) and is a region named by `ariaLabel` ("Events" if you gave none),
so that the arrow keys scroll it.

-}
maxHeight : Int -> Attribute msg
maxHeight pixels =
    Attribute (\config -> { config | maxHeight = Just pixels })


{-| How many placeholder events to show while loading. The default is 4; the
value is kept between 1 and 20.
-}
skeletonRows : Int -> Attribute msg
skeletonRows n =
    Attribute (\config -> { config | skeletonRows = clamp 1 20 n })



-- TEXT


type alias Texts =
    { showDetails : String
    , hideDetails : String
    , loadMore : String
    , loadingMore : String
    , noMore : String
    , empty : String
    , events : String
    , today : String
    , yesterday : String
    , tomorrow : String
    , retry : String
    , shown : Int -> String
    , shownOf : Int -> Int -> String
    , loadingEvents : String
    }


texts : Locale -> Texts
texts loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }
    in
    { showDetails = pick "Vis detaljer" "Show details"
    , hideDetails = pick "Skjul detaljer" "Hide details"
    , loadMore = pick "Last flere" "Load more"
    , loadingMore = pick "Henter flere hendelser ..." "Loading more events ..."
    , noMore = pick "Ingen flere hendelser" "No more events"
    , empty = pick "Ingen hendelser" "No events"
    , events = pick "Hendelser" "Events"
    , today = pick "I dag" "Today"
    , yesterday = pick "I går" "Yesterday"
    , tomorrow = pick "I morgen" "Tomorrow"
    , retry = pick "Prøv igjen" "Try again"
    , shown =
        \n ->
            pick
                ("Viser " ++ Format.int loc n ++ " " ++ Format.plural loc n { one = "hendelse", other = "hendelser" })
                ("Showing " ++ Format.int loc n ++ " " ++ Format.plural loc n { one = "event", other = "events" })
    , shownOf =
        \n all ->
            pick
                ("Viser " ++ Format.int loc n ++ " av " ++ Format.int loc all ++ " " ++ Format.plural loc all { one = "hendelse", other = "hendelser" })
                ("Showing " ++ Format.int loc n ++ " of " ++ Format.int loc all ++ " " ++ Format.plural loc all { one = "event", other = "events" })
    , loadingEvents = pick "Laster hendelser" "Loading events"
    }



-- VIEW


{-| The timeline from a `Remote`: a skeleton while it loads (see `skeletonRows`),
the problem with "Try again" (`onRetry`) when it failed, the empty state, the
events, the events dimmed and busy while they are refreshed, and "Old data from
14:05" with a retry when the last refresh failed (the time is in the zone of the
`settings`). Shape the data with `Remote.map`.

    Timeline.viewRemote [ Timeline.settings model.settings, Timeline.onRetry ReloadHistory ]
        (Remote.map (List.map toEvent) model.history)

The timeline is the same element around the same events whether they are fresh,
refreshing or old, so focus on a link in the details or on "Load more" survives a
refresh.

-}
viewRemote : List (Attribute msg) -> Remote (List (Event msg)) -> Html msg
viewRemote attributes data =
    let
        ( settled, freshness ) =
            Freshness.settle data

        state =
            Attribute
                (\config ->
                    { config
                        | busy = Freshness.waiting settled
                        , failure =
                            case settled of
                                Remote.Failed problem ->
                                    Just problem

                                _ ->
                                    Nothing
                        , freshness = freshness
                    }
                )
    in
    view (attributes ++ [ state ])
        (case settled of
            Remote.Loaded events ->
                events

            _ ->
                []
        )


{-| The timeline. Events are shown in the order given; events that follow each
other on the same day (in the zone of the settings) share a day heading, so
sort them by time first.

    Timeline.view [ Timeline.settings model.settings ] (List.map toEvent model.history)

For events from the backend, use `viewRemote`.

-}
view : List (Attribute msg) -> List (Event msg) -> Html msg
view attributes events =
    let
        config =
            configure attributes

        t =
            texts config.locale

        -- A scroll area with nothing focusable in it cannot be scrolled from the keyboard.
        scrollsWithoutButton =
            config.maxHeight /= Nothing && config.loadMore == Nothing

        dates =
            if config.grouped then
                NoDate

            else
                datesFor config.settings events

        wrap children =
            Html.section
                [ Internal.cls
                    [ "klar-timeline"
                    , Freshness.className config.freshness
                    , if config.compact then
                        "klar-timeline--compact"

                      else
                        ""
                    , if config.maxHeight /= Nothing then
                        "klar-timeline--scroll"

                      else
                        ""

                    -- Until the zone is known every time ends in UTC: a wider column.
                    , if String.endsWith "UTC" (Settings.time config.settings (Time.millisToPosix 0)) then
                        "klar-timeline--utc"

                      else
                        ""
                    , if dates == NoDate then
                        ""

                      else
                        "klar-timeline--dated"
                    ]
                , Internal.attrMaybe (\pixels -> Internal.styleVars [ ( "max-height", Internal.px pixels ) ]) config.maxHeight
                , if scrollsWithoutButton then
                    Attr.attribute "aria-label" (Maybe.withDefault t.events config.label)

                  else
                    Internal.attrMaybe (Attr.attribute "aria-label") config.label
                , Internal.idMaybe config.id
                , if scrollsWithoutButton then
                    Attr.tabindex 0

                  else
                    Internal.attrIf (config.id /= Nothing) (Attr.tabindex -1)
                , Internal.attrIf scrollsWithoutButton (Attr.attribute "role" "region")
                , Internal.attrIf (state == Busy) (Attr.attribute "aria-busy" "true")
                , Freshness.busyAttr config.freshness
                ]
                children

        state =
            case config.failure of
                Just problem ->
                    Failed problem

                Nothing ->
                    if config.busy then
                        Busy

                    else
                        Ready

        notice =
            -- klar-rules: verified the first child of wrap in every state
            Freshness.notice
                { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False }
                config.freshness

        -- One status node in every state, first in the timeline: a live region
        -- that is already there announces the change of its text.
        status text =
            Html.span [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ] [ Html.text text ]
    in
    case state of
        Busy ->
            wrap
                [ status t.loadingEvents
                , viewSkeleton config
                ]

        Failed problem ->
            -- The status says the failure; the error state itself is silent.
            wrap [ status (Remote.title config.locale problem), failureView config problem ]

        Ready ->
            if List.isEmpty events then
                -- the notice of old data carries the live region here (Freshness)
                wrap
                    [ notice
                    , EmptyState.view
                        (List.filterMap identity
                            [ Just EmptyState.compact
                            , Just (EmptyState.icon Icon.history)
                            , Just (EmptyState.title (Maybe.withDefault t.empty config.emptyTitle))
                            , Maybe.map EmptyState.description config.emptyDescription
                            ]
                        )
                    ]

            else
                -- The days sit in one element of their own, so the footer is
                -- always the next child: it keeps its place (and the focus of
                -- the button in it) when a page of events is added above it.
                -- the notice of old data carries the live region here (Freshness)
                wrap
                    [ notice
                    , if config.grouped then
                        -- Keyed by day: a new day at the top does not reuse the
                        -- elements of the days below it, so open details and the
                        -- focus inside them survive.
                        Keyed.node "div"
                            [ Internal.cls [ "klar-timeline__days" ] ]
                            (dayKeys (groupByDay config.settings events)
                                |> List.map (\( key, group ) -> ( key, viewDay config group ))
                            )

                      else
                        viewList config dates events
                    , viewFooter config (List.length events)
                    ]


failureView : Config msg -> Problem -> Html msg
failureView config problem =
    ErrorState.view
        (List.filterMap identity
            [ Just ErrorState.compact
            , Just ErrorStateSetup.silent
            , Just (ErrorState.settings config.settings)
            , Maybe.map ErrorState.onRetry config.onRetry
            ]
        )
        problem



-- DAYS


{-| The day of an event, in the zone of the settings.
-}
dayOf : Settings -> EventData msg -> Date
dayOf given data =
    case data.when of
        At moment ->
            Settings.toDate given moment

        OnDay value ->
            value


groupByDay : Settings -> List (Event msg) -> List ( Date, List (Event msg) )
groupByDay given events =
    List.foldr
        (\((Event data) as current) groups ->
            let
                day =
                    dayOf given data
            in
            case groups of
                ( groupDay, items ) :: rest ->
                    if groupDay == day then
                        ( groupDay, current :: items ) :: rest

                    else
                        ( day, [ current ] ) :: groups

                [] ->
                    [ ( day, [ current ] ) ]
        )
        []
        events


viewDay : Config msg -> ( Date, List (Event msg) ) -> Html msg
viewDay config ( day, events ) =
    let
        t =
            texts config.locale

        longDate =
            Locale.weekdayLong config.locale (Date.weekday day) ++ " " ++ Format.dateLong config.locale day

        relativeName =
            case Settings.now config.settings of
                Just current ->
                    let
                        daysAgo =
                            Date.diffDays day (Settings.toDate config.settings current)
                    in
                    if daysAgo == 0 then
                        Just t.today

                    else if daysAgo == 1 then
                        Just t.yesterday

                    else if daysAgo == -1 then
                        Just t.tomorrow

                    else
                        Nothing

                Nothing ->
                    Nothing
    in
    Html.div [ Internal.cls [ "klar-timeline__day" ] ]
        [ Internal.heading config.headingLevel
            [ Internal.cls [ "klar-timeline__day-title" ] ]
            (case relativeName of
                Just name ->
                    [ Html.span [ Internal.cls [ "klar-timeline__day-name" ] ] [ Html.text name ]
                    , Html.span [ Internal.cls [ "klar-timeline__day-date" ] ] [ Html.text longDate ]
                    ]

                Nothing ->
                    [ Html.span [ Internal.cls [ "klar-timeline__day-name" ] ] [ Html.text longDate ] ]
            )
        , viewList config NoDate events
        ]


{-| What an event of an ungrouped timeline writes of its date, beside its time.
-}
type DateShown
    = NoDate
    | DayAndMonth
    | FullDate


{-| No date when the events share one day; the year too when they, or the time now, are
not all in one year.
-}
datesFor : Settings -> List (Event msg) -> DateShown
datesFor given events =
    let
        days =
            List.map (\(Event data) -> dayOf given data) events

        years =
            List.map Date.year (days ++ (Settings.now given |> Maybe.map (Settings.toDate given >> List.singleton) |> Maybe.withDefault []))

        allEqual list =
            List.all (\value -> Just value == List.head list) list
    in
    if allEqual days then
        NoDate

    else if allEqual years then
        DayAndMonth

    else
        FullDate


viewDate : Locale -> DateShown -> Date -> String
viewDate locale dates day =
    case dates of
        NoDate ->
            ""

        DayAndMonth ->
            Format.dateShort locale day

        FullDate ->
            Format.date locale day


viewList : Config msg -> DateShown -> List (Event msg) -> Html msg
viewList config dates events =
    Keyed.ol [ Internal.cls [ "klar-timeline__list" ], Attr.attribute "role" "list" ]
        (List.map (\((Event data) as current) -> ( data.id, viewEvent config dates current )) events)



-- EVENT ROW


viewEvent : Config msg -> DateShown -> Event msg -> Html msg
viewEvent config dates (Event data) =
    let
        t =
            texts config.locale

        timeElement className =
            case data.when of
                At moment ->
                    Html.time
                        [ Internal.cls [ className, "klar-tabular" ]
                        , Attr.attribute "datetime" (Date.posixToIso moment)
                        , Attr.title
                            (Settings.dateTime (Settings.withLocale config.locale config.settings) moment
                                ++ (case Settings.now config.settings of
                                        Just current ->
                                            "  ·  " ++ Format.relative config.locale current moment

                                        Nothing ->
                                            ""
                                   )
                            )
                        ]
                        [ Html.text (String.trimLeft (viewDate config.locale dates (Settings.toDate config.settings moment) ++ " " ++ Settings.time config.settings moment)) ]

                OnDay day ->
                    if dates /= NoDate then
                        Html.time [ Internal.cls [ className, "klar-tabular" ], Attr.attribute "datetime" (Date.toIso day) ]
                            [ Html.text (viewDate config.locale dates day) ]

                    else
                        -- A day has no clock: the cell stays, so the columns line up.
                        Html.span
                            [ Internal.cls [ className ]
                            , Attr.attribute "aria-hidden" "true"
                            , Attr.title (Format.date config.locale day)
                            ]
                            []

        marker =
            Html.span
                [ Internal.cls
                    [ "klar-timeline__marker"
                    , if data.icon == Nothing || config.compact then
                        "klar-timeline__marker--dot"

                      else
                        ""
                    ]
                ]
                [ case ( data.icon, config.compact ) of
                    ( Just glyph, False ) ->
                        Icon.sized Icon.Small glyph

                    _ ->
                        Html.text ""
                ]

        byline =
            case data.author of
                Just name ->
                    if String.isEmpty (String.trim name) then
                        Html.text ""

                    else
                        Html.span [ Internal.cls [ "klar-timeline__author" ] ]
                            [ Avatar.view (Avatar.extraSmall :: Avatar.decorative :: List.filterMap identity [ Maybe.map Avatar.image data.authorImage ]) name
                            , Html.span [ Internal.cls [ "klar-timeline__author-name" ], Attr.title name ] [ Html.text name ]
                            ]

                Nothing ->
                    Html.text ""

        isSelected =
            config.selected == Just data.id

        details =
            case data.details of
                Just html ->
                    Html.details [ Internal.cls [ "klar-timeline__details" ] ]
                        [ Html.summary [ Internal.cls [ "klar-timeline__summary" ] ]
                            [ Icon.sized Icon.ExtraSmall Icon.chevronRight
                            , Html.span [ Internal.cls [ "klar-timeline__summary-show" ] ] [ Html.text t.showDetails ]
                            , Html.span [ Internal.cls [ "klar-timeline__summary-hide" ] ] [ Html.text t.hideDetails ]
                            ]
                        , Html.div [ Internal.cls [ "klar-timeline__details-body" ] ] [ html ]
                        ]

                Nothing ->
                    Html.text ""
    in
    Html.li
        (Internal.cls
            ([ "klar-timeline__item", "klar-timeline__item--" ++ Internal.toneSuffix data.tone ]
                ++ (if isSelected then
                        [ "klar-timeline__item--selected" ]

                    else
                        []
                   )
            )
            :: (if isSelected then
                    [ Attr.attribute "aria-current" "true" ]

                else
                    []
               )
        )
        (if config.compact then
            [ Html.span [ Internal.cls [ "klar-timeline__rail" ], Attr.attribute "aria-hidden" "true" ] [ marker ]
            , Html.div [ Internal.cls [ "klar-timeline__content" ] ]
                [ Html.div [ Internal.cls [ "klar-timeline__line" ] ]
                    [ viewTitle data [ Attr.title data.title ]
                    , byline
                    , Internal.viewMaybe
                        (\text -> Html.span [ Internal.cls [ "klar-timeline__description", "klar-truncate" ], Attr.title text ] [ Html.text text ])
                        data.description
                    , timeElement "klar-timeline__time"
                    ]
                , details
                ]
            ]

         else
            [ timeElement "klar-timeline__time"
            , Html.span [ Internal.cls [ "klar-timeline__rail" ], Attr.attribute "aria-hidden" "true" ] [ marker ]
            , Html.div [ Internal.cls [ "klar-timeline__content" ] ]
                [ Html.div [ Internal.cls [ "klar-timeline__headline" ] ]
                    [ viewTitle data []
                    , byline
                    ]
                , Internal.viewMaybe (\text -> Html.p [ Internal.cls [ "klar-timeline__description" ] ] [ Html.text text ]) data.description
                , details
                ]
            ]
        )



-- SKELETON AND FOOTER


viewSkeleton : Config msg -> Html msg
viewSkeleton config =
    Html.ol [ Internal.cls [ "klar-timeline__list", "klar-timeline__list--skeleton" ], Attr.attribute "aria-hidden" "true" ]
        (List.range 1 config.skeletonRows
            |> List.map
                (\i ->
                    Html.li [ Internal.cls [ "klar-timeline__item" ] ]
                        ((if config.compact then
                            []

                          else
                            [ Html.span [ Internal.cls [ "klar-timeline__time" ] ] [ Skeleton.line 80 ] ]
                         )
                            ++ [ Html.span [ Internal.cls [ "klar-timeline__rail" ] ]
                                    [ Skeleton.circle
                                        (if config.compact then
                                            9

                                         else
                                            20
                                        )
                                    ]
                               , Html.div [ Internal.cls [ "klar-timeline__content" ] ]
                                    [ Skeleton.line (38 + modBy 30 (i * 19))
                                    , Skeleton.line (60 + modBy 30 (i * 13))
                                    ]
                               ]
                        )
                )
        )


viewFooter : Config msg -> Int -> Html msg
viewFooter config count =
    let
        t =
            texts config.locale
    in
    case config.loadMore of
        Nothing ->
            Html.text ""

        Just paging ->
            -- klar-live: verified paging is set by the application; the region is drawn in every phase of it
            -- Always a button followed by a status text, in every state: the
            -- button that was pressed stays in the page (it only changes), so
            -- the keyboard focus is not thrown away while the next page loads,
            -- after it failed, or after the last one has arrived.
            let
                ( settled, freshness ) =
                    Freshness.settle paging.next

                phase =
                    case ( settled, freshness ) of
                        ( Remote.Loading, _ ) ->
                            MoreLoading

                        ( Remote.Failed problem, _ ) ->
                            if Remote.isRefreshing settled then
                                MoreLoading

                            else
                                MoreFailed problem

                        ( _, Freshness.Refreshing ) ->
                            MoreLoading

                        ( _, Freshness.Stale old ) ->
                            if old.refreshing then
                                MoreLoading

                            else
                                MoreFailed old.problem

                        ( Remote.Loaded False, _ ) ->
                            NoMore

                        _ ->
                            MoreAvailable

                shownText =
                    case config.total of
                        Just all ->
                            t.shownOf count (max all count)

                        Nothing ->
                            t.shown count

                button =
                    case phase of
                        MoreLoading ->
                            Button.view [ Button.small, Button.loading True ] t.loadMore

                        MoreFailed problem ->
                            if Remote.isRetryable problem then
                                Button.view [ Button.small, Button.icon Icon.refresh, Button.onClick paging.onLoadMore ] t.retry

                            else
                                -- Trying the same request again would fail the
                                -- same way (no access, a refused cursor): the
                                -- button stays, unavailable, so focus is kept.
                                Button.view [ Button.small, Button.ariaDisabled True ] t.loadMore

                        MoreAvailable ->
                            Button.view [ Button.small, Button.onClick paging.onLoadMore ] t.loadMore

                        NoMore ->
                            Button.view [ Button.small, Button.ariaDisabled True ] t.loadMore

                note =
                    case phase of
                        MoreLoading ->
                            Html.span [ Internal.cls [ "klar-timeline__footer-text" ], Attr.attribute "role" "status" ]
                                [ Html.text t.loadingMore ]

                        MoreFailed problem ->
                            Html.span
                                [ Internal.cls [ "klar-timeline__footer-text", "klar-timeline__footer-text--error" ]
                                , Attr.attribute "role" "status"
                                ]
                                [ Icon.view Icon.errorCircle
                                , Html.span [ Attr.title (Maybe.withDefault (Remote.title config.locale problem) (Remote.detail config.locale problem)) ] [ Html.text (Remote.title config.locale problem) ]
                                ]

                        MoreAvailable ->
                            Html.span [ Internal.cls [ "klar-timeline__footer-text" ], Attr.attribute "role" "status" ]
                                [ Html.text shownText ]

                        NoMore ->
                            Html.span [ Internal.cls [ "klar-timeline__footer-text" ], Attr.attribute "role" "status" ]
                                [ Html.text t.noMore ]
            in
            Html.div [ Internal.cls [ "klar-timeline__footer" ] ] [ button, note ]


{-| Where the next page stands, read from the `Remote` of `loadMore`.
-}
type MorePhase
    = MoreAvailable
    | MoreLoading
    | MoreFailed Problem
    | NoMore
