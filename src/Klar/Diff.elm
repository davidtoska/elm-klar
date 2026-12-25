module Klar.Diff exposing
    ( view, viewStatic
    , Diff, lines, json, fields
    , TextOption, ignoreWhitespace, ignoreCase
    , JsonOption, matchBy
    , isEmpty, tooLarge, stats
    , Hunk, hunks, hunkKey, hunkBefore, hunkAfter
    , State, init, Msg, update, setSplit, isSplit, currentHunk, goToHunk
    , Attribute, ariaLabel, context, maxChanges, maxHeight, wrapLines, showUnchangedFields, settings
    )

{-| What changed between two versions of a text, of a JSON document or of a
record, shown so that a person can see it and decide.

Use when: a person must see what changed between two versions of a text, a JSON value or a record, such as in a review or an audit log.
Do not use when: several records are shown side by side, use `Klar.Compare`, or when there is only one JSON value, use `Klar.JsonViewer`.
Quick path: `lines`, `init`, `update`, `view`

    import Klar.Diff as Diff

    -- in your model
    { policyDiff : Diff.Diff
    , policyView : Diff.State -- Diff.init "policy-diff"
    }

    -- when the two versions are known (in `update`, not in `view`)
    { model | policyDiff = Diff.lines [ Diff.ignoreWhitespace ] oldText newText }

    -- in update
    PolicyDiffMsg diffMsg ->
        let
            ( state, cmd ) =
                Diff.update diffMsg model.policyView
        in
        ( { model | policyView = state }, Cmd.map PolicyDiffMsg cmd )

    -- in view
    Diff.view PolicyDiffMsg
        [ Diff.ariaLabel "Changes to the shipping policy" ]
        model.policyView
        model.policyDiff

There are three ways to make a [`Diff`](#Diff), and one way to show all of them.
`lines` compares two texts line by line (unified or side by side, with the
changed words marked inside a changed line), `json` compares two JSON values by
path (`items[2].price` changed from 12.5 to 14), and `fields` lists the fields of
a record that changed, with the text of each side, which is what an audit log needs.
Build the diff when the versions change and keep it in your model: comparing two
long texts is work, and showing a diff is not.

Use [Klar.Compare](Klar-Compare) when several records are shown side by side
and you want to see where they differ, and [Klar.JsonViewer](Klar-JsonViewer)
when there is only one JSON value.


# Showing a diff

@docs view, viewStatic


# Making a diff

@docs Diff, lines, json, fields


## Options of a text diff

@docs TextOption, ignoreWhitespace, ignoreCase


## Options of a JSON diff

@docs JsonOption, matchBy


# Reading a diff

@docs isEmpty, tooLarge, stats


## Changes one by one

@docs Hunk, hunks, hunkKey, hunkBefore, hunkAfter


# State

@docs State, init, Msg, update, setSplit, isSplit, currentHunk, goToHunk


# Attributes

@docs Attribute, ariaLabel, context, maxChanges, maxHeight, wrapLines, showUnchangedFields, settings

-}

import Array
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode exposing (Value)
import Klar.Diff.Chrome as Chrome
import Klar.Diff.Env as Env exposing (Action(..), Config, Memory, Notes, Source(..), linesScroll)
import Klar.Diff.Inline as Inline
import Klar.Diff.Json as DiffJson
import Klar.Diff.Keys as Keys
import Klar.Diff.Lines as Lines
import Klar.Diff.Texts as Texts
import Klar.Diff.Types exposing (Entry, Kind(..), Part, Shown(..))
import Klar.Diff.ViewEntries as ViewEntries
import Klar.Diff.ViewLines as ViewLines
import Klar.Internal as Internal
import Klar.Locale as Locale
import Klar.Settings as Settings exposing (Settings)



-- THE DIFF


{-| The difference between two versions of something: a text, a JSON value or a
record. The type is opaque; make one with `lines`, `json` or `fields`, show it with
`view`, and ask it questions with `isEmpty`, `stats` and `hunks`. It holds the
result of the comparison and nothing else, so it can be kept in your model and
compared with `==`.
-}
type Diff
    = Diff
        { content : Content
        , notes : Notes
        }


type Content
    = LinesContent Lines.Compared
    | SummaryContent Lines.Summary
    | EntriesContent Source (List Entry)


{-| A setting of a text diff. Make one with `ignoreWhitespace` or `ignoreCase`
and pass a list to `lines`.
-}
type TextOption
    = TextOption (TextSettings -> TextSettings)


type alias TextSettings =
    { ignoreWhitespace : Bool
    , ignoreCase : Bool
    }


{-| Ignores differences in white space: indentation, trailing spaces, and a
space that became a tab or two spaces. Two lines that differ only in that are the
same line. Words that run together (`"a b"` and `"ab"`) are still different.
The viewer says that white space is ignored, so nobody mistakes the result for a
full comparison.
-}
ignoreWhitespace : TextOption
ignoreWhitespace =
    TextOption (\current -> { current | ignoreWhitespace = True })


{-| Ignores the difference between upper and lower case: `"Paid"` and `"PAID"`
are the same line. The viewer says that case is ignored.
-}
ignoreCase : TextOption
ignoreCase =
    TextOption (\current -> { current | ignoreCase = True })


{-| Compares two texts line by line, with the shortest set of changes.

    Diff.lines [] "Free shipping over $50\n" "Free shipping over $75\n"

`\r\n`, `\n` and `\r` all end a line, so a file with Windows line endings
compared with the same file with Unix line endings has no changes (the viewer
mentions that the line endings differ). A last line without a line end is told
apart from one with: adding the final newline of a file is a change, as `git`
sees it. A changed last line without one says "No newline at end of file". For texts that
are not files (a comment, a rule from a form), give both a last line end:
`Diff.lines [] (old ++ "\n") (new ++ "\n")`. An empty text has no lines.

Inside a changed line, the changed words are marked (a changed number is marked
digit by digit, and a letter is never cut from its accent).

**The work is limited**, so that a diff never freezes the page. The beginning and the
end that are the same in both texts are cut off first (two equal texts cost no more
than reading them). Finding the shortest set of changes in what is left may take
about a third of a second; when the two texts are so different that it would take
more (roughly more than two thousand changed lines, unless they are one block that
only one of the texts has), the diff becomes a summary (`tooLarge` is `True`): the
number of lines of each text, how many lines are the same at the start and at the
end, and how many lines of each text do not occur in the other. It says so. Marking
the changed words inside the changed lines has a budget of its own, about a third of
a second for the whole diff, and is left out for a block of more than a thousand
changed lines: the lines that come after the budget is spent are marked as whole
lines. All in all, beyond the time it takes to read the two texts, `lines` takes no
more than about two thirds of a second, whatever the texts are.

-}
lines : List TextOption -> String -> String -> Diff
lines options old new =
    let
        chosen =
            List.foldl (\(TextOption change) current -> change current)
                { ignoreWhitespace = False, ignoreCase = False }
                options

        result =
            Lines.diff
                { ignoreWhitespace = chosen.ignoreWhitespace
                , ignoreCase = chosen.ignoreCase
                , maxWork = Lines.defaultMaxWork
                }
                old
                new
    in
    Diff
        { content =
            case result.outcome of
                Lines.Done compared ->
                    LinesContent compared

                Lines.TooLarge summary ->
                    SummaryContent summary
        , notes =
            { ignoreWhitespace = chosen.ignoreWhitespace
            , ignoreCase = chosen.ignoreCase
            , lineEndsDiffer = result.lineEndsDiffer
            }
        }


{-| A setting of a JSON diff. Make one with `matchBy` and pass a list to `json`.
-}
type JsonOption
    = JsonOption (JsonSettings -> JsonSettings)


type alias JsonSettings =
    { matchBy : Maybe String
    }


{-| Compares arrays of objects record by record instead of position by position:
the records of the two arrays that have the same value in this field (an `"id"`, a
`"sku"`) are compared with each other, wherever they stand, and the path says which
one (`lines[sku=A-100].qty`). Records that moved are not a change.

The field must hold a text or a number in every record of both arrays and be
different in every record of one array. For an array where that is not so, the
records are compared by position, as without this option.

-}
matchBy : String -> JsonOption
matchBy field =
    JsonOption (\current -> { current | matchBy = Just field })


{-| Compares two JSON values by path. Objects are compared key by key, arrays
position by position, and the answer lists every value that was added, removed
or changed, with a readable path such as `items[2].price`. The list is in a fixed
order (the keys of an object in alphabetical order), numbers are compared exactly
and strings character by character, and a string that changed shows what changed
inside it.

    Diff.json [ Diff.matchBy "sku" ] oldOrder newOrder

An added or removed object or array is one change, with its content in a line of
JSON (cut after about 400 characters, and it says so). Arrays are compared by
position unless `matchBy` says how to find the same record in both: an item that is
added at the start of an array shifts all the others. A value that is not JSON or is
nested more than 64 levels deep is always reported as changed, with a note that it
could not be compared.

-}
json : List JsonOption -> Value -> Value -> Diff
json options old new =
    let
        chosen =
            List.foldl (\(JsonOption change) current -> change current) { matchBy = Nothing } options
    in
    Diff
        { content = EntriesContent FromJson (DiffJson.diff { matchBy = chosen.matchBy } old new)
        , notes = { ignoreWhitespace = False, ignoreCase = False, lineEndsDiffer = False }
        }


{-| The fields of a record, with the text of each side, as they were and as they
are. A side that has no value is `Nothing` (a field that was added has no `before`,
one that was removed has no `after`); an empty text is a value.

    Diff.fields
        [ { label = "Status", before = Just "Open", after = Just "Shipped" }
        , { label = "Carrier", before = Nothing, after = Just "Nordic Freight" }
        , { label = "Customer", before = Just "Northwind", after = Just "Northwind" }
        ]

You choose the text of each side, so dates, amounts and names are written the way
your users read them. Fields that did not change stay in the diff and are hidden
by the viewer unless it is given `showUnchangedFields`. Fields that have no value
on either side are left out. The text is compared exactly, and a text that changed
shows what changed inside it.

-}
fields : List { label : String, before : Maybe String, after : Maybe String } -> Diff
fields records =
    let
        present =
            List.filter (\record -> record.before /= Nothing || record.after /= Nothing) records

        -- the same label twice is a mistake that can happen: both are shown, with different keys
        keys =
            Keys.unique (\key number -> key ++ " (" ++ String.fromInt number ++ ")") (List.map .label present)

        step ( key, record ) ( entries, budget ) =
            let
                ( entry, spent ) =
                    fieldEntry budget key record
            in
            ( entry :: entries, budget - spent )

        ( found, _ ) =
            List.foldl step ( [], Inline.sharedBudget ) (List.map2 Tuple.pair keys present)
    in
    Diff
        { content = EntriesContent FromFields (List.reverse found)
        , notes = { ignoreWhitespace = False, ignoreCase = False, lineEndsDiffer = False }
        }


{-| An entry of a field and the work that marking what changed inside the text took,
out of the budget that is left for all the fields of the diff.
-}
fieldEntry : Int -> String -> { label : String, before : Maybe String, after : Maybe String } -> ( Entry, Int )
fieldEntry budget key record =
    let
        plain text =
            Text { parts = [ { text = text, changed = False } ], truncated = False }
    in
    case ( record.before, record.after ) of
        ( Just before, Just after ) ->
            if before == after then
                ( { key = key, label = record.label, kind = Unchanged, before = Just (plain before), after = Just (plain after) }, 0 )

            else if String.length before > 2000 || String.length after > 2000 then
                ( { key = key, label = record.label, kind = Changed, before = Just (plain before), after = Just (plain after) }, 0 )

            else
                let
                    ( segments, spent ) =
                        Inline.diffWithin budget before after
                in
                ( { key = key
                  , label = record.label
                  , kind = Changed
                  , before = Just (Text { parts = sideParts (\removed _ -> removed) segments, truncated = False })
                  , after = Just (Text { parts = sideParts (\_ added -> added) segments, truncated = False })
                  }
                , spent
                )

        ( Just before, Nothing ) ->
            ( { key = key, label = record.label, kind = Removed, before = Just (plain before), after = Nothing }, 0 )

        ( Nothing, Just after ) ->
            ( { key = key, label = record.label, kind = Added, before = Nothing, after = Just (plain after) }, 0 )

        ( Nothing, Nothing ) ->
            ( { key = key, label = record.label, kind = Unchanged, before = Nothing, after = Nothing }, 0 )


{-| The parts of one side of an inline comparison. Text with nothing in common is
one unchanged part: the entry says that it changed.
-}
sideParts : (String -> String -> String) -> List Inline.Segment -> List Part
sideParts pick segments =
    case segments of
        [ Inline.Replace removed added ] ->
            [ { text = pick removed added, changed = False } ]

        _ ->
            segments
                |> List.map
                    (\segment ->
                        case segment of
                            Inline.Keep text ->
                                { text = text, changed = False }

                            Inline.Replace removed added ->
                                { text = pick removed added, changed = True }
                    )
                |> List.filter (\part -> part.text /= "")



-- READING A DIFF


{-| Are the two versions the same? A diff of two equal texts, of two equal JSON
values or of fields that all kept their value is empty, and the viewer says "No
changes". A diff that became a summary because it is too large is not empty.
-}
isEmpty : Diff -> Bool
isEmpty (Diff diff) =
    case diff.content of
        LinesContent compared ->
            not (List.any isChange compared.segments)

        SummaryContent _ ->
            False

        EntriesContent _ entries ->
            not (List.any (\entry -> entry.kind /= Unchanged) entries)


isChange : Lines.Segment -> Bool
isChange segment =
    case segment of
        Lines.Changed _ ->
            True

        Lines.Equal _ ->
            False


{-| Did the comparison give up? A text diff that would take too long becomes a
summary of the two texts (see `lines`); it has no changes to show, `hunks` is
empty, and the viewer says that it is too large. Offer the two texts for download,
or compare smaller parts.
-}
tooLarge : Diff -> Bool
tooLarge (Diff diff) =
    case diff.content of
        SummaryContent _ ->
            True

        _ ->
            False


{-| How much changed, for a summary such as "+12 -4 ~3". `added` counts lines (or
values, or fields) that only the new version has, `removed` those that only the old
one has, and `changed` those that exist in both and differ: in a text, a removed
line that was replaced by an added line is one changed line. Taken together they
count every change once.

For a diff that became a summary (see `tooLarge`) the counts are those of the
summary: lines that occur in only one of the texts, wherever they stand, and no
changed lines.

-}
stats : Diff -> { added : Int, removed : Int, changed : Int }
stats (Diff diff) =
    case diff.content of
        LinesContent compared ->
            List.foldl
                (\segment total ->
                    case segment of
                        Lines.Changed hunk ->
                            let
                                removed =
                                    List.length hunk.removed

                                added =
                                    List.length hunk.added

                                paired =
                                    min removed added
                            in
                            { added = total.added + added - paired
                            , removed = total.removed + removed - paired
                            , changed = total.changed + paired
                            }

                        Lines.Equal _ ->
                            total
                )
                { added = 0, removed = 0, changed = 0 }
                compared.segments

        SummaryContent summary ->
            { added = summary.onlyInNew, removed = summary.onlyInOld, changed = 0 }

        EntriesContent _ entries ->
            List.foldl
                (\entry total ->
                    case entry.kind of
                        Added ->
                            { total | added = total.added + 1 }

                        Removed ->
                            { total | removed = total.removed + 1 }

                        Changed ->
                            { total | changed = total.changed + 1 }

                        Unchanged ->
                            total
                )
                { added = 0, removed = 0, changed = 0 }
                entries


{-| One change of a diff: a group of lines that were removed and added together,
a JSON value that was added, removed or changed, or a field that changed. Get them
with `hunks`. The type is opaque, so that more can be asked of a hunk in a later
version, and a hunk can be compared with `==`.
-}
type Hunk
    = LineHunk Lines.Hunk
    | EntryHunk Entry


{-| The changes of a diff, in the order they are shown. A diff that is empty or
became a summary has none. Fields that did not change are not changes.
-}
hunks : Diff -> List Hunk
hunks (Diff diff) =
    case diff.content of
        LinesContent compared ->
            List.filterMap
                (\segment ->
                    case segment of
                        Lines.Changed hunk ->
                            Just (LineHunk hunk)

                        Lines.Equal _ ->
                            Nothing
                )
                compared.segments

        SummaryContent _ ->
            []

        EntriesContent _ entries ->
            entries
                |> List.filter (\entry -> entry.kind /= Unchanged)
                |> List.map EntryHunk


{-| A key for the hunk that is the same every time the same two versions are
compared with the same options, and different for every hunk of a diff: use it to
remember a decision about the hunk (accepted, rejected) in a `Dict` or a `Set`. For
a text it says where the hunk is (`"12:3/14:2"`: three lines from line 12 of the old
text became two lines from line 14 of the new text), for JSON it is the path, for
fields the label. A path or a label that comes twice gets `~2` or `(2)` after it, so
that the keys of a diff are always different. It is meant for programs, not for people, and it changes when
the texts change, so a decision about a hunk stays valid only for the diff it was
made for.
-}
hunkKey : Hunk -> String
hunkKey hunk =
    case hunk of
        LineHunk lineHunk ->
            Lines.hunkKey lineHunk

        EntryHunk entry ->
            entry.key


{-| The text of the hunk in the old version, or `Nothing` when the old version has
nothing there (lines or a value that were added). The lines of a text are joined
with `\n`, a JSON value is written as one line of JSON, and a field has the text you
gave. A text that was cut for the viewer (a long JSON value) is cut here too.
-}
hunkBefore : Hunk -> Maybe String
hunkBefore hunk =
    case hunk of
        LineHunk lineHunk ->
            linesText lineHunk.removed

        EntryHunk entry ->
            entry.before |> Maybe.andThen Klar.Diff.Types.shownText


{-| The text of the hunk in the new version, or `Nothing` when the new version has
nothing there (lines or a value that were removed). Written like `hunkBefore`.
-}
hunkAfter : Hunk -> Maybe String
hunkAfter hunk =
    case hunk of
        LineHunk lineHunk ->
            linesText lineHunk.added

        EntryHunk entry ->
            entry.after |> Maybe.andThen Klar.Diff.Types.shownText


linesText : List Lines.ChangedLine -> Maybe String
linesText changed =
    if List.isEmpty changed then
        Nothing

    else
        Just (String.join "\n" (List.map .text changed))



-- STATE


{-| What the viewer remembers: whether the side-by-side layout is chosen, which
runs of unchanged lines the user opened, how many changes are shown and which
change the user went to last. Make one with `init`, keep it in your model and give
it to `view` and `update`. It holds no functions and no diff, so a new diff can be
shown with the same state (the opened runs are remembered by where they start, and
the change the user went to by its `hunkKey`).
-}
type State
    = State Memory


{-| A state with the unified layout, no run of unchanged lines opened and the first
changes shown. The `String` is the DOM id of the viewer and the prefix of the ids
of the elements inside it, so it must be unique on the page.

    Diff.init "policy-diff"

-}
init : String -> State
init id =
    State { id = id, split = False, current = Nothing, folds = Dict.empty, shown = 0 }


{-| Chooses the layout of a text diff: `True` shows the old and the new text side
by side (split), `False` one below the other (unified, the default). The user can
also choose it with the buttons in the toolbar. Other diffs have one layout.
-}
setSplit : Bool -> State -> State
setSplit value (State state) =
    State { state | split = value }


{-| Is the side-by-side layout chosen? Read it to remember the choice of the user.
-}
isSplit : State -> Bool
isSplit (State state) =
    state.split


{-| The change the user went to last (with `n` and `p`, or the buttons "Next" and
"Previous"), or `Nothing` before the first step. The state remembers the change by its
`hunkKey`, so when the diff is made again (other options, an edited text) this is the
same change, or `Nothing` when the new diff does not have it; never another change. Use it to show a panel
for the change the user is on, such as "Accept" and "Reject" for that hunk, with
`hunkKey` to remember the decision.

    Diff.currentHunk model.policyDiff model.policyView
        |> Maybe.map Diff.hunkKey

-}
currentHunk : Diff -> State -> Maybe Hunk
currentHunk diff (State state) =
    state.current
        |> Maybe.andThen (\key -> List.head (List.filter (\hunk -> hunkKey hunk == key) (hunks diff)))


{-| Goes to the change with this `hunkKey`, as if the user had stepped to it: it
becomes the current change, it is drawn even when it is after the first changes that
are shown, and the command moves the keyboard focus to it (map it with `Cmd.map`).
A key that is not in this diff changes nothing. Use it for a list of the changes next
to the viewer, or to go back to the change the user decided on last.

    ( state, cmd ) =
        Diff.goToHunk model.policyDiff key model.policyView

-}
goToHunk : Diff -> String -> State -> ( State, Cmd Msg )
goToHunk diff key state =
    case
        hunks diff
            |> List.indexedMap Tuple.pair
            |> List.filter (\( _, hunk ) -> hunkKey hunk == key)
            |> List.head
    of
        Just ( index, _ ) ->
            update (Msg (Go index key)) state

        Nothing ->
            ( state, Cmd.none )


{-| The messages of the viewer. Wrap them in a message of your own, give them to
`update` and use the same wrapper in `view`.
-}
type Msg
    = Msg Action


{-| Handles the buttons of the viewer: next and previous change, opening and
closing a run of unchanged lines, showing more changes and the layout. The
commands move the keyboard focus to the change the user went to, to the button of a
run of lines that was opened, or to the first change that appeared, so map them
with `Cmd.map`.
-}
update : Msg -> State -> ( State, Cmd Msg )
update (Msg action) state =
    stepState action state
        |> Tuple.mapSecond (Cmd.map Msg)


stepState : Action -> State -> ( State, Cmd Action )
stepState msg ((State state) as current) =
    case msg of
        Go index key ->
            ( State { state | current = Just key, shown = max state.shown (index + 1) }
            , Internal.focus (Env.changeDomId state.id index) Noop
            )

        Reveal key count ->
            let
                before =
                    Env.revealedBefore key state.folds
            in
            ( State { state | folds = Dict.insert key count state.folds }
              -- the focus goes to the first row that appeared: the button that was
              -- pressed is gone, and the button above (the fold that opened, far
              -- up in a long run) would scroll the page back. Only every `rowStep`th
              -- row has an id; a count kept from an earlier diff can stop in between,
              -- and then the next row with an id, or the fold itself, takes the focus,
              -- so that it never falls to the page
            , if before == 0 then
                Internal.focus (Env.foldDomId state.id key) Noop

              else
                Internal.focusFirst
                    [ Env.rowDomId state.id key before
                    , Env.rowDomId state.id key ((before // Env.rowStep + 1) * Env.rowStep)
                    , Env.foldDomId state.id key
                    ]
                    Noop
            )

        Hide key ->
            ( State { state | folds = Dict.remove key state.folds }
            , Internal.focus (Env.foldDomId state.id key) Noop
            )

        ShowMore count first key ->
            -- The button that was pressed goes away when everything is shown:
            -- the focus goes to the first change that appeared.
            ( State { state | shown = count, current = Just key }
            , Internal.focus (Env.changeDomId state.id first) Noop
            )

        SetSplit value ->
            ( State { state | split = value }, Cmd.none )

        Noop ->
            ( current, Cmd.none )



-- ATTRIBUTES


{-| A setting of the viewer. Make them with the functions below and pass a list to
`view` or `viewStatic`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config -> Config)


configure : List (Attribute msg) -> Config
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { ariaLabel = Nothing
        , context = 3
        , maxChanges = 200
        , maxHeight = Nothing
        , wrap = False
        , unchangedFields = False
        , locale = Locale.default
        }
        attributes


{-| The accessible name of the diff, such as "Changes to the shipping policy". It
names the box of the changes, which screen readers announce as a region in `view` and
as a group in `viewStatic`; when that box is no tab stop (see `wrapLines` and
`maxHeight`), it names the whole diff, as a group.
The default is "Changes".
-}
ariaLabel : String -> Attribute msg
ariaLabel text =
    Attribute (\config -> { config | ariaLabel = Just text })


{-| How many unchanged lines are shown around each change in a text diff; the rest
are folded into a row that says how many they are and opens when it is pressed.
The default is 3, and the value is kept between 0 and 20.
-}
context : Int -> Attribute msg
context count =
    Attribute (\config -> { config | context = clamp 0 20 count })


{-| How many changes are drawn before a row says "Showing 200 of 1,340 changes" and
offers to show more. The default is 200, and the value is kept between 10 and 5000.
It keeps a diff with thousands of changes fast. A block of more than 500 changed
lines is cut as well, after 500 lines, with a button that shows 500 more. `viewStatic`
has no buttons, so it draws at most 1,000 changes and 500 lines of a block, and says
how many it left out.
-}
maxChanges : Int -> Attribute msg
maxChanges count =
    Attribute (\config -> { config | maxChanges = clamp 10 5000 count })


{-| Scrolls inside the viewer when the diff is taller than this many pixels. By
default the viewer grows with its content. A diff of lines scrolls sideways inside
its own box in any case, never the page.
-}
maxHeight : Int -> Attribute msg
maxHeight pixels =
    Attribute (\config -> { config | maxHeight = Just pixels })


{-| Wraps long lines of a text diff instead of scrolling sideways. Good for
prose, such as a policy; code is easier to read when it keeps its lines. In `view`
the box of the lines stays a tab stop, for `n` and `p`; in `viewStatic`, with nothing
to scroll sideways, it is a tab stop only when it has a `maxHeight`.
-}
wrapLines : Attribute msg
wrapLines =
    Attribute (\config -> { config | wrap = True })


{-| Shows the fields that did not change as well, muted, in a diff made with
`fields`. By default only the fields that changed are shown. It has no effect on
other diffs.
-}
showUnchangedFields : Attribute msg
showUnchangedFields =
    Attribute (\config -> { config | unchangedFields = True })


{-| The settings of the application (`Klar.Settings`): the language of the built-in
text, the toolbar, the rows that fold unchanged lines, the counts and the notes.
English by default, see [Klar.Locale](Klar-Locale).
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | locale = Settings.locale given })



-- VIEW


{-| The viewer: a toolbar (the counts, the layout of a text diff, buttons to the
previous and the next change), and under it the diff in a box that scrolls
sideways when the lines are long. The first argument wraps the viewer's messages in
one of yours.

A text diff shows the unchanged lines around each change, folds the rest into a
row ("12 unchanged lines") that opens when it is pressed, and marks the changed
words inside a changed line. The diff of two equal versions says "No changes"; a
diff that became a summary says that it is too large and gives the numbers. A diff
with many changes draws the first ones and says "Showing 200 of 1,340 changes" with
buttons to show more (see `maxChanges`). One block of more than 500 changed lines is
cut as well: "Showing 500 of 20,000 changed lines", with a button for 500 more.

**Keyboard.** The box of a text diff is a tab stop with a name (`ariaLabel`), also
with `wrapLines`, so the arrow keys, Page Down and Home scroll it and `n` and `p` can be
reached with Tab (a list of JSON or field changes is a tab stop only with `maxHeight`;
without it the whole viewer has the name). The buttons "Previous change" and "Next
change" move the focus to a change, and the box scrolls to it; while the focus is in the
box, `n` and `p` do the same without leaving it. The rows that fold
unchanged lines are buttons; when one opens more lines the focus goes to the first line
that appeared, so that the page does not jump.

**Right to left.** The columns of a diff are the line numbers, the signs and the text, from
the left, whatever the direction of the page, as in every diff tool; each line of text is
shown in its own direction. The toolbar follows the direction of the page.

**Screen readers.** A text diff is a table with the columns line number, new line
number, kind of change and text; added and removed lines say "Added" and "Removed" in
text, not only with a color and a `+` or `-`, and the first row of each change says
"Change 3 of 12". Changed words inside a line are `ins` and `del` elements, which
screen readers announce as insertions and deletions. JSON and field changes are a list
whose items read like sentences ("price: changed from 12.5 to 14").

The viewer needs an id from `init` for the focus. For a list of many diffs, where
a state for each would be a nuisance, use `viewStatic`.

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Diff -> Html msg
view toMsg attributes state diff =
    render (Just (\action -> toMsg (Msg action))) (configure attributes) state diff


{-| The viewer without state, for a diff in a list of many (an audit log, the history
of a record): the changes only, in the unified layout, with no toolbar, no buttons, no
id. It draws at most 1,000 changes and at most 500 lines of one block of changed lines,
and says how many it left out. The unchanged lines around the changes of a text diff are
folded, into rows that say how many they are but do not open.

    Diff.viewStatic [ Diff.settings model.settings ] entry.diff

A diff of lines scrolls sideways inside a box that is a tab stop and a group named by
`ariaLabel`, not a landmark, so that an audit log of fifty entries does not add fifty
regions to the page (give each entry its own `ariaLabel`). With `wrapLines` nothing
scrolls sideways and the box is no tab stop. The others do not need one and are plain
lists.

-}
viewStatic : List (Attribute msg) -> Diff -> Html msg
viewStatic attributes diff =
    render Nothing (configure attributes) (init "") diff


render : Maybe (Action -> msg) -> Config -> State -> Diff -> Html msg
render toMsg config state ((Diff diff) as whole) =
    let
        t =
            Texts.texts config.locale

        changeKeys =
            Array.fromList (List.map hunkKey (hunks whole))

        (State s) =
            state

        ctx =
            { toMsg = toMsg
            , state = s
            , config = config
            , t = t
            , changeCount = Array.length changeKeys
            , changeKeys = changeKeys

            -- the change the user went to, found again by its key in this diff
            , current =
                s.current
                    |> Maybe.andThen
                        (\key ->
                            Array.toIndexedList changeKeys
                                |> List.filter (\( _, k ) -> k == key)
                                |> List.head
                                |> Maybe.map Tuple.first
                        )
            , interactive = interactive
            }

        label =
            Maybe.withDefault t.defaultLabel config.ariaLabel

        interactive =
            case toMsg of
                Just _ ->
                    True

                Nothing ->
                    False

        toolbar =
            case toMsg of
                Just _ ->
                    Chrome.viewToolbar ctx
                        { totals = stats whole
                        , hasLayout = isLines diff.content && not (tooLarge whole)
                        }

                Nothing ->
                    Html.text ""

        frame body =
            Html.div
                ([ Internal.cls
                    [ "klar-diff"
                    , if interactive && s.split && isLines diff.content then
                        "klar-diff--split"

                      else
                        ""
                    , if config.wrap then
                        "klar-diff--wrap"

                      else
                        ""
                    ]
                 ]
                    ++ (if interactive then
                            [ Internal.idAttr s.id ]

                        else
                            []
                       )
                    ++ (if hasRegion then
                            []

                        else
                            [ Attr.attribute "role" "group", Attr.attribute "aria-label" label ]
                       )
                )
                (status :: body)

        -- The one live region of the viewer: the first child in every state, with no text
        -- while there are changes to show. The visible notices below it are silent.
        status =
            Html.div [ Internal.cls [ "klar-sr-only" ], Attr.attribute "role" "status" ]
                [ Html.text
                    (case diff.content of
                        SummaryContent _ ->
                            t.tooLarge

                        _ ->
                            if isEmpty whole then
                                t.noChanges

                            else
                                ""
                    )
                ]

        -- the name is on the box that scrolls when there is one that is a tab stop; a
        -- viewer without one gets the name on the whole, and never on both
        hasRegion =
            case diff.content of
                SummaryContent _ ->
                    False

                LinesContent _ ->
                    not (isEmpty whole) && linesScroll interactive config

                EntriesContent _ _ ->
                    interactive
                        && config.maxHeight
                        /= Nothing
                        && not (isEmpty whole && not config.unchangedFields)
    in
    case diff.content of
        SummaryContent summary ->
            frame [ toolbar, Chrome.viewSummary ctx summary ]

        LinesContent compared ->
            if isEmpty whole then
                frame [ toolbar, Chrome.viewEmpty ctx diff.notes ]

            else
                frame
                    [ toolbar
                    , Chrome.viewNotes ctx diff.notes
                    , ViewLines.viewLines ctx label compared
                    , Chrome.viewFooter ctx
                    ]

        EntriesContent source entries ->
            let
                nothingChanged =
                    isEmpty whole
            in
            frame
                [ toolbar
                , if nothingChanged then
                    Chrome.viewEmpty ctx diff.notes

                  else
                    Html.text ""
                , if nothingChanged && not config.unchangedFields then
                    Html.text ""

                  else
                    ViewEntries.viewEntries ctx label source entries
                , Chrome.viewFooter ctx
                ]


isLines : Content -> Bool
isLines content =
    case content of
        LinesContent _ ->
            True

        _ ->
            False
