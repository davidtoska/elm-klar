# Klar.AuditLog

An immutable activity history with actors, exact times and expandable diffs.

Import: `import Klar.AuditLog as AuditLog` | Group: Text and change

Types: `Entry`, `Attribute`

## Signatures

```elm
view :
    List (Attribute msg)
    -> { label : String, ids : Ids.Ids id, entries : Remote.Remote (List (Entry id)) }
    -> Html msg

-- Entries
type Entry id  -- opaque: no constructors are exposed
entry : { id : id, actor : String, action : String, at : Time.Posix } -> Entry id
withDetail : String -> Entry id -> Entry id
withDiff : Diff.Diff -> Entry id -> Entry id
withActingAs : String -> Entry id -> Entry id

-- Attributes
type Attribute msg  -- opaque: no constructors are exposed
id : String -> Attribute msg
search : String -> (String -> msg) -> Attribute msg
onLoadMore : msg -> Attribute msg
onRetry : msg -> Attribute msg
settings : Settings.Settings -> Attribute msg
```

## Documentation

An immutable activity history with actors, exact times and expandable diffs.

Use when: people need to trace who changed a record and inspect the change.
Do not use when: the events describe a schedule or milestones; use `Klar.Timeline`.

    import Klar.AuditLog as AuditLog
    import Klar.Diff as Diff
    import Klar.Ids as Ids
    import Klar.Remote as Remote
    import Time

    AuditLog.view []
        { label = "Order history"
        , ids = Ids.int
        , entries = Remote.Loaded
            [ AuditLog.entry
                { id = 1, actor = "Ada", action = "Changed delivery address"
                , at = Time.millisToPosix 0
                }
                |> AuditLog.withDiff (Diff.lines [] "Bergen" "Oslo")
            , AuditLog.entry
                { id = 2, actor = "Bo Berg", action = "Cancelled the order"
                , at = Time.millisToPosix 60000
                }
                -- support staff signed in as the customer: "Bo Berg as Ada Lund"
                |> AuditLog.withActingAs "Ada Lund"
            ]
        }

The supplied order is preserved: the application decides chronology and paging.
Search filters only loaded entries and says how many remain. Diffs are built when
data arrives, then revealed with native keyboard-accessible `details`; opening a
diff does not request or mutate data. Unique ids keep an expanded entry attached to
the same event when more entries are added. Exact timestamps use the application's
zone, or explicitly UTC until one is supplied. All `Remote` states are handled.

Paging is yours: `onLoadMore` sends one message and the application appends the next page,
asked for with the server's cursor, to the rows it holds (the log keeps an open diff by
entry id). The button goes away with the last page, and the keyboard focus with it: see
`onLoadMore`. Recipe 25 in `website/RECIPES.md` shows the model, the update and the traps.

### `view`

```elm
view :
    List (Attribute msg)
    -> { label : String, ids : Ids.Ids id, entries : Remote.Remote (List (Entry id)) }
    -> Html msg
```

A named history of uniquely identified entries. Neither events nor their
order are changed by the component.

## Entries

### `Entry`

```elm
type Entry id  -- opaque: no constructors are exposed
```

An event with an application id, actor, action and exact instant.

### `entry`

```elm
entry : { id : id, actor : String, action : String, at : Time.Posix } -> Entry id
```

Creates an event without a description or diff. Actor and action are your text.

### `withDetail`

```elm
withDetail : String -> Entry id -> Entry id
```

Adds a plain-text description, also included in search. Replaces an earlier detail.

### `withDiff`

```elm
withDiff : Diff.Diff -> Entry id -> Entry id
```

Attaches a precomputed diff, collapsed initially. Replaces an earlier diff.

### `withActingAs`

```elm
withActingAs : String -> Entry id -> Entry id
```

The person the actor acted as: impersonation ("Bo Berg" signed in as the customer "Ada
Lund") or delegation (an assistant acting with a manager's rights; the word is always "as",
there is no "for"). The `actor` stays the one who
really did it; the entry reads "Bo Berg as Ada Lund · Cancelled the order" ("som" in
Norwegian), in the text and in what screen readers read, and search finds both names.
A blank name, or the actor's own name, is ignored; a later call replaces an earlier one.
Nobody by default.

    AuditLog.entry { id = 2, actor = "Bo Berg", action = "Cancelled the order", at = at }
        |> AuditLog.withActingAs "Ada Lund"

## Attributes

### `Attribute`

```elm
type Attribute msg  -- opaque: no constructors are exposed
```

Optional history behaviour. Later attributes win.

### `id`

```elm
id : String -> Attribute msg
```

A DOM id unique on the page. It is on the log in every state (loading, failed, empty,
the events), and the log can always take focus, so `Klar.focus` with it is the way back
when a button that had the focus goes away: "Try again", and "Load more" with the last page
(see `onLoadMore`). It also
names the search input, so use it when two histories appear on the same page.
Absent by default; then the search field derives its id from its label.

### `search`

```elm
search : String -> (String -> msg) -> Attribute msg
```

Adds a controlled search of actor (and the person acted as), action and detail in loaded entries.
Search ignores case and accents. No search field by default.

### `onLoadMore`

```elm
onLoadMore : msg -> Attribute msg
```

Adds a load-more button; it also appears when search has no matches. Leave it out once
the last page has come. The button is then gone, and the focus with it, so give the log an
`id` and move the focus there in the same `update`:

    GotPage (Ok page) ->
        ( { model
            | events = Remote.settle model.events (Ok (Remote.withDefault [] model.events ++ page.rows))
            , next = page.next
          }
        , if model.onButton && page.next == Nothing then
            Klar.focus "order-history" NoOp

          else
            Cmd.none
        )

`onButton` is yours: true while a button of the log has the focus. `Klar.focus` does not ask
where the focus is, so without it somebody who has gone on to type in a field while the page
loads would lose their place. Recipe 25 in `website/RECIPES.md` keeps it with `focusin` and
`focusout` around the log, and shows the request, "Try again" and late answers.

### `onRetry`

```elm
onRetry : msg -> Attribute msg
```

Retry for initial failures and failed refreshes. Absent by default.

### `settings`

```elm
settings : Settings.Settings -> Attribute msg
```

The language of the built-in text (`Settings.withLocale`; English without it), the
time zone and the timestamp formatting. Defaults to `Settings.default`, explicitly UTC.
