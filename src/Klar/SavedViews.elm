module Klar.SavedViews exposing
    ( view
    , State, init, Msg, update
    , SavedView, savedView, withNote, asDefault, asShared, asLocked, withQuery, withLayout, withParams, withKey
    , Change(..), changes
    , encode, decoder
    , views, active, defaultView, revision, isOpen, setViews, setActive, apply, startSave
    , Attribute, currentRule, currentQuery, currentLayout, currentParams, remote, onRetry, shareable, label, settings, size, alignEnd
    )

{-| Named, saved filters ("views"): a dropdown button that lists the saved
views and lets the user apply one, save the current filter under a new name,
rename and delete views (after an inline confirmation), mark one as the default
view and reset to it.

Use when: users want to save, name and reapply their filters.
Do not use when: the filter is fixed and has no names to remember (use `Klar.FilterBar` alone).
Quick path: `init`, `setViews`, `update`, `view`, `revision`, `active`

Use it next to a [Klar.FilterBar](Klar-FilterBar) or a
[Klar.RuleBuilder](Klar-RuleBuilder). a view is a name and a
[Klar.Rule](Klar-Rule) `Rule`, and optionally a table query (see below).

    import Klar.Rule as Rule
    import Klar.SavedViews as SavedViews

    -- model
    { views : SavedViews.State }
    -- SavedViews.init "order-views" |> SavedViews.setViews storedViews

    -- update
    ViewsMsg m ->
        let
            ( views, cmd ) =
                SavedViews.update m model.views

            next =
                { model | views = views }
        in
        if SavedViews.revision views /= SavedViews.revision model.views then
            -- the user applied a view (or "Reset"): load its rule
            ( applyRule (SavedViews.active views |> Maybe.map .rule |> Maybe.withDefault Rule.emptyGroup) next
            , Cmd.map ViewsMsg cmd
            )

        else
            ( next, Cmd.map ViewsMsg cmd )

    -- view
    SavedViews.view ViewsMsg [ SavedViews.currentRule model.rule ] model.views

Here `applyRule` stands for whatever puts a rule into your filters, for example
`FilterBar.setRule`, and `model.rule` is the rule they show now.

**Applying goes through the application**: picking a view only marks it active
and bumps `revision`. The application compares `revision` before and after
`update` and loads the rule of `active` into its filters. Picking the same view
again (to throw away changes) also bumps `revision`.

**Storage**: the state holds the list, nothing is stored. The application saves
`views` (and the name of `active`) where it keeps user settings, typically through
its backend, with `encode` (see "Keeping the views" below), and restores them with
`setViews` and `setActive`. Compare `views` before and after `update` to know when to
save: the list changes when the user saves, renames, deletes or updates a view or
changes the default (or, with `shareable`, shares a view).

**Views from a backend** come later than the page: give `view` the `Remote` of that
request with `remote` (and `onRetry`), so the list says it is loading instead of "No
saved views yet", and shows a failure with a retry.

`currentRule` is the rule the application shows now. It is what "Save current
view ..." saves, and the active view is marked "modified" when its rule differs
from it. The button shows the name of the active view, or "Views" when there is
none.

**The whole query**: a view holds a rule, and it can also hold what the table next
to the filters shows: the search text, the sort, the column filters and the page size
(a [Table.Query](Klar-Table#Query)). Give `currentQuery (Table.query model.table)` to
`view`: "Save current view ..." then saves it with the rule, "modified" compares it too,
and `active` carries it in `.query`. Applying goes through the application like the
rule: `Table.setQuery` (the page is always 1). Without `currentQuery` a view holds
only the rule, and a view that holds no query leaves the table as it is.

    -- after the user applied a view
    case SavedViews.active views |> Maybe.andThen .query of
        Just q ->
            { next | table = Table.setQuery q next.table }

        Nothing ->
            next

**The columns too**: give `currentLayout (Table.layout model.table)` as well, and a
saved view also holds which columns are shown, their widths and the density (a
[Table.Layout](Klar-Table#Layout)), in `.layout`; apply it with `Table.setLayout`.
A layout never marks a view "modified" (dragging a column a little wider is not a
change of what the view shows), and a view that holds no layout leaves the columns
as they are.

**The page's own parameters too**: a quick filter or a status that the page keeps outside
the rule (with [Klar.ServerList](Klar-ServerList): `setParams`) is saved with the view when
you give `currentParams`, marks the active view "modified" when it differs, and comes back
in `.params` of `active`. `ServerList.viewSavedViews` gives it and applies it for you; with
a `SavedViews` of your own, apply it beside the rule when `revision` changed, as in the
example above (a view that holds no parameters, `Nothing`, leaves them as they are). A
pair with an empty value is no parameter: it is dropped, so `[ ( "quick", "" ) ]` holds
none and compares equal to `[]`.

    -- after the user applied a view; `next` is the model with the new views
    case SavedViews.active views |> Maybe.andThen .params of
        Just pairs ->
            { next | quick = quickOf pairs }

        Nothing ->
            next

    quickOf : List ( String, String ) -> String
    quickOf pairs =
        pairs
            |> List.filter (\( name, _ ) -> name == "quick")
            |> List.head
            |> Maybe.map Tuple.second
            |> Maybe.withDefault ""

**Open the save form from a command or a shortcut**: `startSave` opens the list
with the "Save current view" form open and focus in its name field, so that a
command palette entry or a shortcut needs no dialog of your own. The form saves
what `currentRule` is, so give `currentRule` to `view` (without it there is no form and
the list just opens).


    ( views, cmd ) =
        SavedViews.startSave model.views

    -- ( { model | views = views }, Cmd.map ViewsMsg cmd )

**Shared views**: a view is shared when the application says so (`asShared`, or
`isShared = True` in stored data); the list shows a "Shared" badge. With `shareable`
the user can also share and unshare their own views with a toggle in the list; the
change comes back as an `Updated` view from `changes`. A view that someone
else owns is also `asLocked`: it can be applied and made the default, not renamed,
updated, shared or deleted: mark the views of other users `asLocked`, as the toggle
is shown on every view that is not locked. Klar stores nothing, so who may see
a view is the backend's business, and the backend still decides whether this user may
share or unshare a view when it stores the `Updated` view. A link to a view is a
route of your own that names it, and `apply` is what that route does:

    -- when the route says view=name: marks it active and bumps `revision`
    { model | views = SavedViews.apply name model.views }

Compare `revision` after `apply` as after `update` and load the rule (and query)
of `active`. With [Klar.ServerList](Klar-ServerList), `ServerList.toQueryString` writes
the link (the view, the filters and the page, every text safely encoded: a name is user
text, and `Url.percentEncode` throws on half of an emoji) and
`ServerList.fromQueryString` reads it. There is no clipboard in pure Elm, so a "Copy link" is the link in a read-only
[Klar.TextInput](Klar-TextInput) that the user selects (`TextInput.readOnly True`), shown
in a dialog or a toast of your own.

**Pinned views**: there is no pin in the list. To keep a few views one click away,
keep the pinned names in your own data and draw a button per pinned view beside the
`SavedViews` button that calls `apply` with its name, then load the rule of `active`
as after a link. The order of the list is yours too: it is the order given to
`setViews`.

**A dialog, not a menu**: the list holds forms (the name of a new view, a rename, the
confirmation of a deletion), and a menu may not hold text fields. It is a non-modal
dialog, `role="dialog"` named "Saved views", opened by a button with
`aria-haspopup="dialog"` and `aria-expanded`; the page behind stays usable, focus
goes to the active view, `Escape` closes it and gives focus back to the button, and
leaving it with `Tab` closes it. Checked with axe (wcag2a to wcag22aa and best
practice) with the list open, with a deletion to confirm, a rename and the save form.

**Keyboard**: `ArrowDown` on the button opens the list. `ArrowUp`, `ArrowDown`,
`Home` and `End` move between the views, `Enter` applies the view that has focus,
and `Escape` cancels a rename, a deletion or a save and otherwise closes the
list. Names must not be empty and must be unique, ignoring case. The built-in
text follows `settings`, which is English by default.


# View

@docs view


# State

@docs State, init, Msg, update


# Defining views

@docs SavedView, savedView, withNote, asDefault, asShared, asLocked, withQuery, withLayout, withParams, withKey


## A backend that keeps each view

@docs Change, changes


## Keeping the views

The library keeps nothing. `encode` and `decoder` write and read one view as JSON, so
the application can keep its list wherever it keeps user settings: its backend, the
address, a cookie that it sets through a port of its own.

On a klar-go server, [Klar.Api](Klar-Api) does all of this (`Api.views` and
`Api.saveViews`). With another backend, store only the user's own views: a locked view
(`asLocked`) comes from your server or your code and is left out of what the user stores
(the `save` of [Klar.ServerList](Klar-ServerList) holds it, so filter there too). `encode` writes the lock (`"locked"`) and `decoder` reads it back, so
a list your server sends keeps it.

    -- the user's own views, as text
    SavedViews.views model.views
        |> List.filter (not << .isLocked)
        |> Encode.list SavedViews.encode
        |> Encode.encode 0

    -- and back (a text that does not read gives no views)
    Decode.decodeString (Decode.list SavedViews.decoder) text
        |> Result.withDefault []
        |> (\stored -> SavedViews.setViews stored model.views)

A locked view can be the user's default, and it is not in what you store above. Store
the default's name apart (`SavedViews.defaultView model.views |> Maybe.map .name`) and
make that view the default again after the load, or the choice is lost on reload.

@docs encode, decoder


# Reading and replacing the list

@docs views, active, defaultView, revision, isOpen, setViews, setActive, apply, startSave


# Attributes

@docs Attribute, currentRule, currentQuery, currentLayout, currentParams, remote, onRetry, shareable, label, settings, size, alignEnd

-}

import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Icon as Icon exposing (Icon)
import Klar.Internal as Internal
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule exposing (Rule)
import Klar.RuleBuilder.Support as Support
import Klar.SavedViews.Helpers exposing (..)
import Klar.SavedViews.Ids exposing (..)
import Klar.SavedViews.Text exposing (texts)
import Klar.SavedViews.Types exposing (..)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme exposing (Size(..), Tone(..))



-- SAVED VIEWS


{-| A named rule. The `name` identifies the view and must be unique, ignoring
case. The `note` is a short description shown under the name. `isDefault` marks
the view that "Reset" returns to; at most one view is the default. `isShared`
is set by the application, and the list shows a badge for it. `query` is the search,
sort, filters and page size of the table, when the view holds them, and `layout` its
columns and density. `params` are the page's own parameters (a quick filter kept outside
the rule, `currentParams`), `Nothing` for a view that holds none. `key` is the id your
backend gave the view (`withKey`), `Nothing` until it is stored; a rename keeps it, so
`changes` can tell a rename from a new view.

Make views with `savedView`, or build the record yourself, for example from
stored data.

-}
type alias SavedView =
    { name : String
    , rule : Rule
    , note : Maybe String
    , isDefault : Bool
    , isShared : Bool
    , query : Maybe Table.Query
    , key : Maybe String
    , isLocked : Bool
    , layout : Maybe Table.Layout
    , params : Maybe (List ( String, String ))
    }


{-| One view as JSON: the name, the rule (`Rule.encode`), the note, the flags (default,
shared and locked, read back by `decoder`), the
table query (`Table.encodeQuery`) and layout (`Table.encodeLayout`) when it has them, the
page's parameters (`"params": [["quick", "late"]]`) when it has them, and the key when it
has one. It carries
a version, `"v": 1`.
-}
encode : SavedView -> Encode.Value
encode saved =
    Encode.object
        [ ( "v", Encode.int 1 )
        , ( "name", Encode.string saved.name )
        , ( "rule", Rule.encode saved.rule )
        , ( "note", Maybe.map Encode.string saved.note |> Maybe.withDefault Encode.null )
        , ( "default", Encode.bool saved.isDefault )
        , ( "shared", Encode.bool saved.isShared )
        , ( "query", Maybe.map Table.encodeQuery saved.query |> Maybe.withDefault Encode.null )
        , ( "key", Maybe.map Encode.string saved.key |> Maybe.withDefault Encode.null )
        , ( "locked", Encode.bool saved.isLocked )
        , ( "layout", Maybe.map Table.encodeLayout saved.layout |> Maybe.withDefault Encode.null )
        , ( "params", Maybe.map encodeParams saved.params |> Maybe.withDefault Encode.null )
        ]


encodeParams : List ( String, String ) -> Encode.Value
encodeParams pairs =
    Encode.list (\( name, value ) -> Encode.list Encode.string [ name, value ]) pairs


paramsDecoder : Decoder (List ( String, String ))
paramsDecoder =
    Decode.list
        (Decode.list Decode.string
            |> Decode.andThen
                (\pair ->
                    case pair of
                        [ name, value ] ->
                            Decode.succeed ( name, value )

                        _ ->
                            Decode.fail "A parameter is a name and a value"
                )
        )
        |> Decode.map normalParams


{-| Parameters as a view holds and compares them: no empty value, sorted, each pair once.
-}
normalParams : List ( String, String ) -> List ( String, String )
normalParams pairs =
    pairs
        |> List.filter (\( _, value ) -> value /= "")
        |> List.sort
        |> List.foldr
            (\pair kept ->
                case kept of
                    first :: _ ->
                        if first == pair then
                            kept

                        else
                            pair :: kept

                    [] ->
                        [ pair ]
            )
            []


{-| Reads what `encode` wrote. The name (not empty) and the rule are required; the note,
the flags and the query may be missing, a field it does not know is ignored, and a version
newer than 1 is refused. A query that is there but cannot be read (see
`Table.queryDecoder`) fails the view: silently dropping it would apply the rule alone
and show another table than the one that was saved. A layout that cannot be read is
left out (`Nothing`): the view still shows the same rows. Parameters that are missing (a
view stored before views held them) give `Nothing`, so applying it leaves the page's
parameters alone; parameters that are there but cannot be read (each pair is a list of exactly two strings) fail the view, as a query
does. The rule is read as
`Rule.decoder` reads it.

    Decode.decodeString SavedViews.decoder text

-}
decoder : Decoder SavedView
decoder =
    Decode.oneOf [ Decode.field "v" Decode.int, Decode.succeed 1 ]
        |> Decode.andThen
            (\version ->
                if version > 1 then
                    Decode.fail ("This view was written by a newer version (v" ++ String.fromInt version ++ ")")

                else
                    Decode.map3 (\make layout params -> make layout params)
                        (Decode.map8 SavedView
                            (Decode.field "name" Decode.string
                                |> Decode.andThen
                                    (\name ->
                                        if String.isEmpty (String.trim name) then
                                            Decode.fail "A view needs a name"

                                        else
                                            Decode.succeed name
                                    )
                            )
                            (Decode.field "rule" Rule.decoder)
                            (Decode.oneOf [ Decode.field "note" (Decode.nullable Decode.string), Decode.succeed Nothing ])
                            (Decode.oneOf [ Decode.field "default" Decode.bool, Decode.succeed False ])
                            (Decode.oneOf [ Decode.field "shared" Decode.bool, Decode.succeed False ])
                            (Decode.maybe (Decode.field "query" Decode.value)
                                |> Decode.andThen
                                    (\present ->
                                        case present of
                                            Nothing ->
                                                Decode.succeed Nothing

                                            Just _ ->
                                                Decode.field "query" (Decode.nullable Table.queryDecoder)
                                    )
                            )
                            (Decode.oneOf [ Decode.field "key" (Decode.nullable Decode.string), Decode.succeed Nothing ])
                            (Decode.oneOf [ Decode.field "locked" Decode.bool, Decode.succeed False ])
                        )
                        (Decode.oneOf [ Decode.field "layout" (Decode.nullable Table.layoutDecoder), Decode.succeed Nothing ])
                        -- like the query: parameters that are there but cannot be read fail the view
                        (Decode.maybe (Decode.field "params" Decode.value)
                            |> Decode.andThen
                                (\present ->
                                    case present of
                                        Nothing ->
                                            Decode.succeed Nothing

                                        Just _ ->
                                            Decode.field "params" (Decode.nullable paramsDecoder)
                                )
                        )
            )


{-| A view with a name and a rule, no note, not the default.

    SavedViews.savedView "Unpaid orders" unpaid

-}
savedView : String -> Rule -> SavedView
savedView name rule =
    { name = name, rule = rule, note = Nothing, isDefault = False, isShared = False, query = Nothing, key = Nothing, isLocked = False, layout = Nothing, params = Nothing }


{-| Adds a short description, shown under the name in the list.

    SavedViews.savedView "Unpaid orders" unpaid
        |> SavedViews.withNote "Open orders older than a week"

-}
withNote : String -> SavedView -> SavedView
withNote note saved =
    { saved | note = Just note }


{-| Makes this the default view: the one that "Reset" returns to. The user can
change the default in the list.
-}
asDefault : SavedView -> SavedView
asDefault saved =
    { saved | isDefault = True }


{-| Marks the view as shared (with colleagues, the team ...). The list shows a
"Shared" badge. The application decides what that means and who may see the view.
-}
asShared : SavedView -> SavedView
asShared saved =
    { saved | isShared = True }


{-| Locks the view: the user can apply it and make it their default, but not rename,
update or delete it, for a team view that someone else owns. The list shows a lock in
place of those actions. `isLocked = True` in stored data does the same.
-}
asLocked : SavedView -> SavedView
asLocked saved =
    { saved | isLocked = True }


{-| Gives the view a table query: search text, sort, column filters and page size
(the page is not kept). Use it for views you make yourself; the ones the user saves
get it from `currentQuery`.
-}
withQuery : Table.Query -> SavedView -> SavedView
withQuery q saved =
    { saved | query = Just (firstPage q) }


{-| Gives the view a table layout: which columns are shown, their widths and the
density. Use it for views you make yourself; the ones the user saves get it from
`currentLayout`.
-}
withLayout : Table.Layout -> SavedView -> SavedView
withLayout saved view_ =
    { view_ | layout = Just saved }


{-| Gives the view the page's own parameters: name and value pairs such as a quick filter
or a status kept outside the rule (with [Klar.ServerList](Klar-ServerList), what
`ServerList.setParams` takes). Use it for views you make yourself; the ones the user saves
get them from `currentParams` (`ServerList.viewSavedViews` gives it). `[]` is a view that
holds "no parameters" and clears them when applied; a view without `withParams` leaves
them as they are. The pairs are kept sorted, each once, and a pair with an empty value is
dropped (it is no parameter).

    SavedViews.savedView "Late orders" Rule.emptyGroup
        |> SavedViews.withParams [ ( "quick", "late" ) ]

-}
withParams : List ( String, String ) -> SavedView -> SavedView
withParams pairs saved =
    { saved | params = Just (normalParams pairs) }


firstPage : Table.Query -> Table.Query
firstPage q =
    { q | page = 1 }


{-| Gives the view the id your backend keeps it under. Give it to every stored view
(in the list for `setViews`), and `changes` says what to send per view.

    SavedViews.savedView stored.name rule |> SavedViews.withKey stored.id

-}
withKey : String -> SavedView -> SavedView
withKey key saved =
    { saved | key = Just key }


{-| What to send to a backend that keeps each view by its key:

  - `Created view`: a view the user saved. It has no key yet: store it, and give the
    list back to `setViews` with the key the backend gave it (`withKey`).
  - `Updated view`: a view whose name, note, rule, query, layout, parameters, default or sharing changed (a rename
    keeps the key, so it is an update, not a new view). A view that has no key yet is
    followed by its name, so a new view made the default before the backend answered
    is an update of that name, not a second view.
  - `Deleted key`: the key of a view that the user deleted. A locked view is never
    `Deleted`: the user cannot delete one, so a locked view missing from the list after
    (left out of what is stored) gives nothing.

The default is the user's own choice: a locked view (`asLocked`) whose only change is
that it became, or stopped being, the default gives nothing, so nothing is written
to a view the user does not own. Store the name of `defaultView` per user when your views
are shared. Give a new view its key before it is renamed: a view without a key that is
renamed reads as a new view.

-}
type Change
    = Created SavedView
    | Updated SavedView
    | Deleted String


{-| The changes from one list of views to the next, for a backend that keeps each view
by its key: compare `views` before and after `update` (with
[Klar.ServerList](Klar-ServerList): the views before, and the `save` of the step).
A view without a key and with no view of its name before is `Created`. Unchanged views
give nothing.

    SavedViews.changes (SavedViews.views model.views) (SavedViews.views views)
        |> List.map storeChange

-}
changes : List SavedView -> List SavedView -> List Change
changes before after =
    let
        keyed list =
            List.filterMap (\saved -> Maybe.map (\key -> ( key, saved )) saved.key) list

        earlier key =
            keyed before |> List.filter (\( k, _ ) -> k == key) |> List.head |> Maybe.map Tuple.second

        later =
            keyed after |> List.map Tuple.first

        -- a view without a key is followed by its name: it has nothing else yet
        earlierByName name =
            before |> List.filter (\saved -> saved.key == Nothing && sameName saved.name name) |> List.head

        -- the default of a locked view is the user's own, not a change to the view
        updated old saved =
            if old == saved || (saved.isLocked && { old | isDefault = saved.isDefault } == saved) then
                Nothing

            else
                Just (Updated saved)

        createdOrUpdated =
            List.filterMap
                (\saved ->
                    let
                        previous =
                            case saved.key of
                                Just key ->
                                    earlier key

                                Nothing ->
                                    earlierByName saved.name
                    in
                    case previous of
                        Just old ->
                            updated old saved

                        Nothing ->
                            Just (Created saved)
                )
                after

        -- a locked view cannot be deleted by the user: one missing from `after` was left
        -- out of what is stored, not deleted
        deleted =
            keyed before
                |> List.filter (\( key, saved ) -> not saved.isLocked && not (List.member key later))
                |> List.map (\( key, _ ) -> Deleted key)
    in
    createdOrUpdated ++ deleted



-- STATE


{-| The state of the saved views button: the list of views, which one is active,
whether the list is open and the form that is open in it (save, rename or
delete). Make one with `init`, keep it in your model and pass it to `view` and
`update`.
-}
type State
    = State Inner


type alias Inner =
    { id : String
    , views : List SavedView
    , active : Maybe String
    , revision : Int
    , open : Bool
    , mode : Mode
    }


{-| No views, nothing active. The `String` is the DOM id of the wrapper around
the button and its list, and must be unique on the page; the ids of the controls
inside start with it.

    SavedViews.init "order-views"

-}
init : String -> State
init id =
    State
        { id = id
        , views = []
        , active = Nothing
        , revision = 0
        , open = False
        , mode = Browsing
        }


{-| Every saved view, in the order of the list. Compare it before and after
`update` to know when to store the views: it changes when the user saves,
renames, deletes or updates a view, changes the default, or shares or unshares
a view (`shareable`).
-}
views : State -> List SavedView
views (State s) =
    s.views


{-| The view the user applied last, if it still exists. Saving the current
filter under a new name makes the new view active too, without applying
anything.
-}
active : State -> Maybe SavedView
active (State s) =
    s.active |> Maybe.andThen (\name -> find name s.views)


{-| The view marked as the default, if any. "Reset" returns to it.
-}
defaultView : State -> Maybe SavedView
defaultView (State s) =
    s.views |> List.filter .isDefault |> List.head


{-| Goes up by one every time the user applies a view or resets. Compare it
before and after `update`: when it changed, load the rule of `active` (or an
empty rule when nothing is active) into your filters.
-}
revision : State -> Int
revision (State s) =
    s.revision


{-| Is the list open?
-}
isOpen : State -> Bool
isOpen (State s) =
    s.open


{-| Replaces the list, for example with the views loaded from the backend. Names
must be unique, ignoring case and surrounding spaces: later duplicates are
dropped. Only the first view marked as default stays the default. The active
view stays active if it is still in the list. A form that is open in the list stays
open while the view it is about is still there, so a refresh from the backend never
throws away a name the user is typing; the name is checked again when it is saved.
-}
setViews : List SavedView -> State -> State
setViews list (State s) =
    let
        unique =
            List.foldl
                (\saved kept ->
                    if List.any (\other -> sameName other.name saved.name) kept then
                        kept

                    else
                        kept ++ [ saved ]
                )
                []
                list

        firstDefault =
            unique |> List.filter .isDefault |> List.head |> Maybe.map .name

        cleaned =
            List.map (\saved -> { saved | isDefault = Just saved.name == firstDefault }) unique

        stillThere name =
            List.any (\saved -> saved.name == name) cleaned
    in
    State
        { s
            | views = cleaned
            , active = s.active |> Maybe.andThen (\name -> find name cleaned |> Maybe.map .name)
            , mode =
                case s.mode of
                    Renaming original _ ->
                        if stillThere original then
                            s.mode

                        else
                            Browsing

                    Deleting name ->
                        if stillThere name then
                            s.mode

                        else
                            Browsing

                    Saving _ ->
                        s.mode

                    Browsing ->
                        Browsing
        }


{-| Marks the view with this name as active, without applying anything: use it
when the application has already loaded the rule, for example at start-up. The name
is matched like names are compared, ignoring case and surrounding spaces. A name that
is not in the list, or `Nothing`, means that no view is active.
-}
setActive : Maybe String -> State -> State
setActive name (State s) =
    State { s | active = name |> Maybe.andThen (\wanted -> find wanted s.views |> Maybe.map .name) }


{-| Applies the view with this name, as if the user had picked it: it becomes
active and `revision` goes up, so the application loads its rule and query the
way it does after `update`. Use it for a link that names a view; the name is matched
ignoring case and surrounding spaces (`?view=open%20orders` finds "Open orders"). A
name that is not in the list changes nothing.
-}
apply : String -> State -> State
apply name (State s) =
    case find name s.views of
        Just saved ->
            State { s | active = Just saved.name, revision = s.revision + 1, open = False, mode = Browsing }

        Nothing ->
            State s


{-| Opens the list with the form for saving the current view open, and moves focus
to its name field. Use it for a command or a shortcut ("New saved view"); map the
`Cmd` with your wrapper of the component's `Msg`. The form needs `currentRule` in the
attributes of `view`; without it, and until the views have come (`remote`), the list opens
with focus on "Reset".
-}
startSave : State -> ( State, Cmd Msg )
startSave (State s) =
    ( State { s | open = True, mode = Saving { name = "", note = "", problem = Nothing } }
    , Internal.focusFirst [ nameDomId s.id, resetDomId s.id ] NoOp
    )



-- UPDATE


{-| A message from the saved views component. Wrap it in one of your own
messages and pass it to `update`.
-}
type Msg
    = Toggled
    | Opened
    | Closed
    | Left
    | Picked String
    | ResetPicked
    | SaveStarted
    | NameTyped String
    | NoteTyped String
    | SaveConfirmed Rule (Maybe Table.Query) (Maybe Table.Layout) (Maybe (List ( String, String )))
    | RenameStarted String
    | RenameConfirmed
    | DeleteAsked String
    | DeleteConfirmed String
    | DefaultToggled String
    | SharedToggled String
    | ActiveUpdated Rule (Maybe Table.Query) (Maybe Table.Layout) (Maybe (List ( String, String )))
    | ModeCancelled
    | FocusItem Int
    | RetryClicked
    | NoOp


{-| Applies a message from the component. The command moves keyboard focus (into
the list, back to the button ...), so map it with `Cmd.map`. Compare `revision`
before and after to know when the user applied a view, and `views` to know when
to store the list.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State s) =
    case msg of
        Toggled ->
            if s.open then
                close s

            else
                open s

        Opened ->
            if s.open then
                ( State s, Cmd.none )

            else
                open s

        Closed ->
            close s

        Left ->
            ( State { s | open = False, mode = Browsing }, Cmd.none )

        Picked name ->
            ( State { s | active = Just name, revision = s.revision + 1, open = False, mode = Browsing }
            , Internal.focus (triggerDomId s.id) NoOp
            )

        ResetPicked ->
            ( State
                { s
                    | active = s.views |> List.filter .isDefault |> List.head |> Maybe.map .name
                    , revision = s.revision + 1
                    , open = False
                    , mode = Browsing
                }
            , Internal.focus (triggerDomId s.id) NoOp
            )

        SaveStarted ->
            ( State { s | mode = Saving { name = "", note = "", problem = Nothing } }
            , Internal.focus (nameDomId s.id) NoOp
            )

        NameTyped text ->
            ( State { s | mode = mapForm (\form -> { form | name = text, problem = Nothing }) s.mode }, Cmd.none )

        NoteTyped text ->
            ( State { s | mode = mapForm (\form -> { form | note = text }) s.mode }, Cmd.none )

        SaveConfirmed rule query layout params ->
            case s.mode of
                Saving form ->
                    case checkName s.views Nothing form.name of
                        Just problem ->
                            ( State { s | mode = Saving { form | problem = Just problem } }
                            , Internal.focus (nameDomId s.id) NoOp
                            )

                        Nothing ->
                            let
                                name =
                                    String.trim form.name

                                note =
                                    if String.trim form.note == "" then
                                        Nothing

                                    else
                                        Just (String.trim form.note)
                            in
                            ( State
                                { s
                                    | views = s.views ++ [ { name = name, rule = rule, note = note, isDefault = False, isShared = False, query = query, key = Nothing, isLocked = False, layout = layout, params = params } ]
                                    , active = Just name
                                    , open = False
                                    , mode = Browsing
                                }
                            , Internal.focus (triggerDomId s.id) NoOp
                            )

                _ ->
                    ( State s, Cmd.none )

        RenameStarted name ->
            if isLockedView name s.views then
                ( State s, Cmd.none )

            else
                ( State
                    { s
                        | mode =
                            Renaming name
                                { name = name
                                , note = find name s.views |> Maybe.andThen .note |> Maybe.withDefault ""
                                , problem = Nothing
                                }
                    }
                , Internal.focus (renameDomId s.id) NoOp
                )

        RenameConfirmed ->
            case s.mode of
                Renaming original form ->
                    case checkName s.views (Just original) form.name of
                        Just problem ->
                            ( State { s | mode = Renaming original { form | problem = Just problem } }
                            , Internal.focus (renameDomId s.id) NoOp
                            )

                        Nothing ->
                            let
                                name =
                                    String.trim form.name

                                note =
                                    if String.trim form.note == "" then
                                        Nothing

                                    else
                                        Just (String.trim form.note)
                            in
                            ( State
                                { s
                                    | views =
                                        List.map
                                            (\saved ->
                                                if saved.name == original then
                                                    { saved | name = name, note = note }

                                                else
                                                    saved
                                            )
                                            s.views
                                    , active =
                                        if s.active == Just original then
                                            Just name

                                        else
                                            s.active
                                    , mode = Browsing
                                }
                            , Internal.focus (itemDomId s.id (indexOf original s.views)) NoOp
                            )

                _ ->
                    ( State s, Cmd.none )

        DeleteAsked name ->
            if isLockedView name s.views then
                ( State s, Cmd.none )

            else
                ( State { s | mode = Deleting name }, Internal.focus (confirmDomId s.id) NoOp )

        DeleteConfirmed name ->
            if isLockedView name s.views then
                ( State s, Cmd.none )

            else
                let
                    index =
                        indexOf name s.views

                    remaining =
                        List.filter (\saved -> saved.name /= name) s.views
                in
                ( State
                    { s
                        | views = remaining
                        , active =
                            if s.active == Just name then
                                Nothing

                            else
                                s.active
                        , mode = Browsing
                    }
                , if List.isEmpty remaining then
                    -- "Save current view" is there only with `currentRule`; "Reset" always is
                    Internal.focusFirst [ saveDomId s.id, resetDomId s.id ] NoOp

                  else
                    Internal.focus (itemDomId s.id (min index (List.length remaining - 1))) NoOp
                )

        DefaultToggled name ->
            ( State
                { s
                    | views =
                        List.map
                            (\saved ->
                                if saved.name == name then
                                    { saved | isDefault = not saved.isDefault }

                                else
                                    { saved | isDefault = False }
                            )
                            s.views
                }
            , Cmd.none
            )

        SharedToggled name ->
            if isLockedView name s.views then
                ( State s, Cmd.none )

            else
                ( State
                    { s
                        | views =
                            List.map
                                (\saved ->
                                    if saved.name == name then
                                        { saved | isShared = not saved.isShared }

                                    else
                                        saved
                                )
                                s.views
                    }
                , Cmd.none
                )

        ActiveUpdated rule query layout params ->
            ( State
                { s
                    | views =
                        List.map
                            (\saved ->
                                if Just saved.name == s.active then
                                    { saved | rule = rule, query = orElse saved.query query, layout = orElse saved.layout layout, params = orElse saved.params params }

                                else
                                    saved
                            )
                            s.views
                }
            , s.active
                |> Maybe.map (\name -> Internal.focus (itemDomId s.id (indexOf name s.views)) NoOp)
                |> Maybe.withDefault Cmd.none
            )

        ModeCancelled ->
            ( State { s | mode = Browsing }
            , case s.mode of
                Renaming original _ ->
                    Internal.focus (itemDomId s.id (indexOf original s.views)) NoOp

                Deleting name ->
                    Internal.focus (itemDomId s.id (indexOf name s.views)) NoOp

                Saving _ ->
                    Internal.focus (saveDomId s.id) NoOp

                Browsing ->
                    Cmd.none
            )

        FocusItem index ->
            ( State s, Internal.focus (itemDomId s.id index) NoOp )

        RetryClicked ->
            -- the retry button goes away while the views load: the status stays
            ( State s, Internal.focus (statusDomId s.id) NoOp )

        NoOp ->
            ( State s, Cmd.none )


open : Inner -> ( State, Cmd Msg )
open s =
    ( State { s | open = True, mode = Browsing }
    , if List.isEmpty s.views then
        Internal.focusFirst [ saveDomId s.id, resetDomId s.id ] NoOp

      else
        Internal.focus
            (itemDomId s.id
                (case s.active of
                    Just name ->
                        indexOf name s.views

                    Nothing ->
                        0
                )
            )
            NoOp
    )


close : Inner -> ( State, Cmd Msg )
close s =
    ( State { s | open = False, mode = Browsing }
    , if s.open then
        Internal.focus (triggerDomId s.id) NoOp

      else
        Cmd.none
    )



-- ATTRIBUTES


{-| A setting of the saved views button. Make them with the functions below and
pass a list to `view`; later attributes win over earlier ones.
-}
type Attribute msg
    = Attribute (Config msg -> Config msg)


configure : List (Attribute msg) -> Config msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { current = Nothing
        , currentQuery = Nothing
        , currentLayout = Nothing
        , currentParams = Nothing
        , settings = Settings.default
        , label = Nothing
        , alignEnd = False
        , size = Medium
        , source = Ready Freshness.Fresh
        , onRetry = Nothing
        , shareable = False
        }
        attributes


{-| The rule the application shows now. It is what "Save current view ..."
saves, and what the active view is compared with: the view is marked "modified"
when the two differ (ignoring node ids). Without it the list can only apply
views, not save them.
-}
currentRule : Rule -> Attribute msg
currentRule rule =
    Attribute (\config -> { config | current = Just rule })


{-| Takes loading, failure, refreshing and old data from the `Remote` of the request
that brings the views; the views themselves are the ones of `setViews`, as always.
While nothing has come the list says that it is loading (not "No saved views yet"),
a failure with no views to show says what went wrong with a retry (`onRetry`), and
views that are `Kept` stay: dimmed and busy while they are refreshed, marked "Old data"
with a retry when the refresh failed. Without it the views count as loaded.

Until the views have come (and after a load that failed) the list offers no change: no save,
rename, delete, share or default, since storing the list then would replace views that
nobody has seen. Picking a view that is there and "Reset" work all the time. While the views
are refreshed (`Remote.refresh`) the changes stay open; give `Remote.Loading` when the answer
could come after a change and undo it.

    SavedViews.view ViewsMsg
        [ SavedViews.currentRule model.rule
        , SavedViews.remote model.storedViews
        , SavedViews.onRetry LoadViews
        ]
        model.views

-}
remote : Remote a -> Attribute msg
remote data =
    Attribute
        (\config ->
            let
                ( settled, freshness ) =
                    Freshness.settle data
            in
            { config
                | source =
                    case settled of
                        Remote.NotAsked ->
                            Waiting

                        Remote.Loading ->
                            Waiting

                        Remote.Failed problem ->
                            if Remote.isRefreshing settled then
                                -- tried again: loading, as the first time
                                Waiting

                            else
                                FailedWith problem

                        _ ->
                            Ready freshness
            }
        )


{-| The message of the "Try again" button, shown when loading the views failed (and the
problem is worth retrying, see `Remote.isRetryable`). While the views load (the first
time, or again after "Try again") the list says it is loading, with no button; focus
moves from the button to that status, so it stays in the popup.
-}
onRetry : msg -> Attribute msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The query of the table next to the filters, `Table.query model.table`. A view
that is saved holds it with the rule (the page is left out), and the active view is
"modified" when its query differs from it. Without it views hold only the rule.
-}
currentQuery : Table.Query -> Attribute msg
currentQuery q =
    Attribute (\config -> { config | currentQuery = Just (firstPage q) })


{-| The layout of the table next to the filters, `Table.layout model.table`. A view
that is saved holds it, and "Update view" replaces it; it never marks the active view
"modified". Without it views leave the columns alone.
-}
currentLayout : Table.Layout -> Attribute msg
currentLayout layout =
    Attribute (\config -> { config | currentLayout = Just layout })


{-| The page's own parameters now: name and value pairs that filter the list outside
the rule (a quick filter, a status tab). A view that is saved holds them with the rule,
"Update view" replaces them, and the active view is "modified" when the parameters it
holds differ from these. Without it views hold no parameters. `ServerList.viewSavedViews`
gives it for you when the list has parameters (`ServerList.setParamNames`); with a
`SavedViews` of your own, apply `.params` of `active` yourself, as the rule.

    SavedViews.view ViewsMsg
        [ SavedViews.currentRule model.rule
        , SavedViews.currentParams [ ( "quick", model.quick ) ]
        ]
        model.views

-}
currentParams : List ( String, String ) -> Attribute msg
currentParams pairs =
    Attribute (\config -> { config | currentParams = Just (normalParams pairs) })


{-| Lets the user share and unshare their own views from the list: every view that
is not locked gets a "Shared" toggle (a button with `aria-pressed`, named "Shared:
" and the name of the view, "Delt: ..." in Norwegian) next to the default star. It
flips `isShared` of the view, so `views` changes and `changes` gives an
`Updated` view: store it as after any other change. A locked view has no toggle (it is
someone else's to share), so mark the views of other users `asLocked`; the backend
still decides whether this user may share or unshare a view, and who sees a shared
view. Without `shareable` the list only shows the "Shared" badge that the
application set. Leave it out for users who may not share at all.

    SavedViews.view ViewsMsg
        [ SavedViews.currentRule model.rule, SavedViews.shareable ]
        model.views

-}
shareable : Attribute msg
shareable =
    Attribute (\config -> { config | shareable = True })


{-| The settings of the application (`Klar.Settings`), which give the language of the component's own text: the button, the list and its
messages. English by default. The names and notes of
the views come from the application.
-}
settings : Settings -> Attribute msg
settings given =
    Attribute (\config -> { config | settings = given })


{-| The button text when no view is active. The default is "Views". While a view
is active the button shows its name instead.
-}
label : String -> Attribute msg
label value =
    Attribute (\config -> { config | label = Just value })


{-| Opens the list towards the left: its right edge lines up with the right edge
of the button. Use it when the button sits at the right edge of the page.
-}
alignEnd : Attribute msg
alignEnd =
    Attribute (\config -> { config | alignEnd = True })


{-| The size of the button, a [Klar.Theme](Klar-Theme) `Size`. The default is
`Medium`; `Small` matches the controls of a filter bar.
-}
size : Size -> Attribute msg
size value =
    Attribute (\config -> { config | size = value })



-- VIEW


type alias Ctx msg =
    { toMsg : Msg -> msg
    , config : Config msg
    , state : Inner
    , texts : Texts
    , modified : Bool
    }


{-| The button and, when open, the list of views with its actions: apply, mark as
default, rename and delete a view, save the current filter, update the active
view with the changes, and reset. The first argument turns the component's
messages into yours.

    SavedViews.view ViewsMsg [ SavedViews.currentRule model.rule ] model.views

-}
view : (Msg -> msg) -> List (Attribute msg) -> State -> Html msg
view toMsg attributes (State s) =
    let
        config =
            configure attributes

        t =
            texts (Settings.locale config.settings)

        activeView =
            s.active |> Maybe.andThen (\name -> find name s.views)

        modified =
            case ( activeView, config.current ) of
                ( Just saved, Just rule ) ->
                    not (Support.same saved.rule rule)
                        || (case ( saved.query, config.currentQuery ) of
                                ( Just held, Just now ) ->
                                    held /= now

                                _ ->
                                    False
                           )
                        || (case ( saved.params, config.currentParams ) of
                                ( Just held, Just now ) ->
                                    held /= now

                                _ ->
                                    False
                           )

                _ ->
                    False

        ctx =
            { toMsg = toMsg, config = config, state = s, texts = t, modified = modified }

        text =
            case activeView of
                Just saved ->
                    if modified then
                        saved.name ++ " (" ++ t.modified ++ ")"

                    else
                        saved.name

                Nothing ->
                    Maybe.withDefault t.views config.label
    in
    Html.div [ Internal.cls [ "klar-anchor", "klar-savedviews" ], Attr.id s.id ]
        [ Button.view
            [ Button.icon Icon.bookmark
            , Button.iconRight Icon.chevronDown
            , Button.size config.size
            , Button.id (triggerDomId s.id)
            , Button.expanded s.open
            , Button.title
                (case activeView of
                    Just _ ->
                        t.activeView ++ ": " ++ text

                    Nothing ->
                        t.title
                )
            , Button.htmlAttrs
                [ Attr.attribute "aria-haspopup" "dialog"
                , Internal.onKeys [ ( "ArrowDown", toMsg Opened ) ]
                ]
            , Button.onClick (toMsg Toggled)
            ]
            text
        , if s.open then
            viewPopup ctx activeView

          else
            Html.text ""
        ]


viewPopup : Ctx msg -> Maybe SavedView -> Html msg
viewPopup ctx activeView =
    let
        t =
            ctx.texts

        s =
            ctx.state

        escape =
            case shownMode ctx of
                Browsing ->
                    ctx.toMsg Closed

                _ ->
                    ctx.toMsg ModeCancelled

        defaultName =
            s.views |> List.filter .isDefault |> List.head |> Maybe.map .name
    in
    Html.div
        [ Internal.cls [ "klar-layer" ]
        , Events.onClick (ctx.toMsg Closed)
        , Internal.onLayerKeys escape []
        ]
        [ Html.div
            [ Internal.cls
                [ "klar-popup"
                , "klar-savedviews__popup"
                , if ctx.config.alignEnd then
                    "klar-popup--end"

                  else
                    ""
                ]
            , Attr.id (popupDomId s.id)
            , Attr.attribute "role" "dialog"
            , Attr.attribute "aria-label" t.title
            , Attr.tabindex -1
            , Internal.onClickStop (ctx.toMsg NoOp)
            , Support.onFocusLeave (popupDomId s.id) (ctx.toMsg Left)
            ]
            [ Html.div [ Internal.cls [ "klar-savedviews__heading" ] ] [ Html.text t.title ]
            , viewViews ctx
            , Html.div [ Internal.cls [ "klar-savedviews__separator" ] ] []
            , if canChange ctx then
                viewSaveArea ctx activeView

              else
                Html.text ""
            , if canChange ctx then
                Html.div [ Internal.cls [ "klar-savedviews__separator" ] ] []

              else
                Html.text ""
            , viewAction
                { id = resetDomId s.id
                , icon = Icon.undo
                , label = t.reset
                , hint =
                    case defaultName of
                        Just name ->
                            Just name

                        Nothing ->
                            Just t.noFilters
                , msg = ctx.toMsg ResetPicked
                }
            ]
        ]


{-| Whether the views can be changed. Not before they have come: a save stores the whole list,
so it would write over views that are not on the screen.
-}
canChange : Ctx msg -> Bool
canChange ctx =
    case ctx.config.source of
        Ready _ ->
            True

        Waiting ->
            False

        FailedWith _ ->
            False


{-| The form that is drawn: none while the views cannot be changed. One that was opened
earlier (`startSave`) is drawn when they come.
-}
shownMode : Ctx msg -> Mode
shownMode ctx =
    if canChange ctx then
        ctx.state.mode

    else
        Browsing


{-| The views, or what stands in for them: loading, a failure with a retry, or the
empty text. One element tree in every state: the status (a live region that is always
there, with the retry of a failure) comes first, then the notice of old data, then the
list, keyed by name, so the view that has focus keeps it through a refresh. "Try again"
moves focus to the status before the button goes away, so focus stays in the popup.
-}
viewViews : Ctx msg -> Html msg
viewViews ctx =
    let
        t =
            ctx.texts

        s =
            ctx.state

        -- the text of the status, and the retry of a failure with no views to show
        ( statusText, retry ) =
            case ( ctx.config.source, s.views ) of
                ( Waiting, [] ) ->
                    ( t.loading, Nothing )

                ( FailedWith problem, [] ) ->
                    ( Remote.title (Settings.locale ctx.config.settings) problem
                    , if Remote.isRetryable problem then
                        ctx.config.onRetry

                      else
                        Nothing
                    )

                _ ->
                    ( "", Nothing )

        status =
            Html.div
                [ Internal.cls
                    [ "klar-savedviews__status"
                    , if statusText == "" then
                        ""

                      else
                        "klar-savedviews__empty"
                    ]
                , Attr.id (statusDomId s.id)
                , Attr.tabindex -1
                , Internal.attrMaybe (\_ -> Events.onClick (ctx.toMsg RetryClicked)) retry
                ]
                [ Html.span [ Attr.attribute "role" "status" ] [ Html.text statusText ]
                , case retry of
                    Just msg ->
                        Button.view [ Button.small, Button.icon Icon.refresh, Button.onClick msg ] t.retry

                    Nothing ->
                        Html.text ""
                ]

        freshness =
            case ctx.config.source of
                -- views on the screen, and the request failed or is on its way
                Ready value ->
                    value

                Waiting ->
                    Freshness.Refreshing

                FailedWith problem ->
                    Freshness.Stale { problem = problem, at = Nothing, refreshing = False }
    in
    Html.div [ Internal.cls [ "klar-savedviews__views" ] ]
        (case ( ctx.config.source, s.views ) of
            ( Ready _, [] ) ->
                [ status
                , Html.text ""
                , Html.p [ Internal.cls [ "klar-savedviews__empty" ] ] [ Html.text t.noViews ]
                ]

            ( _, [] ) ->
                [ status, Html.text "", Html.text "" ]

            ( _, list ) ->
                [ status
                , -- klar-rules: verified the empty states keep placeholders at the same child positions
                  Freshness.notice
                    { locale = Settings.locale ctx.config.settings
                    , settings = ctx.config.settings
                    , onRetry = ctx.config.onRetry
                    , inline = True
                    }
                    (case freshness of
                        -- no clock here: "Old data", without a time in an unknown zone
                        Freshness.Stale value ->
                            Freshness.Stale { value | at = Nothing }

                        other ->
                            other
                    )
                , Keyed.ul
                    [ Internal.cls [ "klar-savedviews__list", Freshness.className freshness ]
                    , Freshness.busyAttr freshness
                    ]
                    (List.indexedMap (\index saved -> ( saved.name, viewItem ctx index saved )) list)
                ]
        )


viewItem : Ctx msg -> Int -> SavedView -> Html msg
viewItem ctx index saved =
    let
        t =
            ctx.texts

        s =
            ctx.state

        isActive =
            s.active == Just saved.name

        count =
            List.length s.views

        navigation =
            Internal.onKeys
                [ ( "ArrowDown", ctx.toMsg (FocusItem (modBy count (index + 1))) )
                , ( "ArrowUp", ctx.toMsg (FocusItem (modBy count (index - 1))) )
                , ( "Home", ctx.toMsg (FocusItem 0) )
                , ( "End", ctx.toMsg (FocusItem (count - 1)) )
                ]
    in
    case shownMode ctx of
        Renaming original form ->
            if original == saved.name then
                Html.li [ Internal.cls [ "klar-savedviews__item", "klar-savedviews__item--form" ] ]
                    [ viewForm ctx
                        { nameId = renameDomId s.id
                        , nameLabel = t.newName
                        , form = form
                        , withNote = True
                        , confirm = ctx.toMsg RenameConfirmed
                        , confirmLabel = t.save
                        }
                    ]

            else
                viewRow ctx index saved isActive navigation

        Deleting name ->
            if name == saved.name then
                -- focus lands on Cancel: the question is its description, so a screen
                -- reader says what is being cancelled
                Html.li [ Internal.cls [ "klar-savedviews__item", "klar-savedviews__item--confirm" ] ]
                    [ Html.span [ Internal.cls [ "klar-savedviews__question" ] ]
                        [ Icon.sized Icon.Small Icon.warning
                        , Html.span [ Internal.cls [ "klar-truncate" ], Attr.id (questionDomId s.id) ] [ Html.text (t.deleteQuestion saved.name) ]
                        ]
                    , Html.span [ Internal.cls [ "klar-savedviews__confirm-actions" ] ]
                        [ Button.view
                            [ Button.small
                            , Button.id (confirmDomId s.id)
                            , Button.htmlAttrs [ Attr.attribute "aria-describedby" (questionDomId s.id) ]
                            , Button.onClick (ctx.toMsg ModeCancelled)
                            ]
                            t.cancel
                        , Button.view
                            [ Button.small
                            , Button.danger
                            , Button.htmlAttrs [ Attr.attribute "aria-describedby" (questionDomId s.id) ]
                            , Button.onClick (ctx.toMsg (DeleteConfirmed saved.name))
                            ]
                            t.delete
                        ]
                    ]

            else
                viewRow ctx index saved isActive navigation

        _ ->
            viewRow ctx index saved isActive navigation


viewRow : Ctx msg -> Int -> SavedView -> Bool -> Html.Attribute msg -> Html msg
viewRow ctx index saved isActive navigation =
    let
        t =
            ctx.texts

        s =
            ctx.state
    in
    Html.li
        [ Internal.cls
            [ "klar-savedviews__item"
            , if isActive then
                "klar-savedviews__item--active"

              else
                ""
            ]
        ]
        [ Html.button
            [ Internal.cls [ "klar-savedviews__apply" ]
            , Attr.type_ "button"
            , Attr.id (itemDomId s.id index)
            , Internal.attrIf isActive (Attr.attribute "aria-current" "true")
            , Events.onClick (ctx.toMsg (Picked saved.name))
            , navigation
            ]
            [ Html.span [ Internal.cls [ "klar-savedviews__check" ] ]
                [ if isActive then
                    Icon.sized Icon.Small Icon.check

                  else
                    Html.text ""
                ]
            , Html.span [ Internal.cls [ "klar-savedviews__text" ] ]
                [ Html.span [ Internal.cls [ "klar-savedviews__name" ] ]
                    [ Html.span [ Internal.cls [ "klar-truncate" ] ] [ Html.text saved.name ]
                    , if saved.isDefault then
                        Badge.view [ Badge.size Small, Badge.tone Info ] t.defaultBadge

                      else
                        Html.text ""
                    , if saved.isShared then
                        Badge.view [ Badge.size Small ] t.sharedBadge

                      else
                        Html.text ""
                    , if isActive && ctx.modified then
                        Html.span [ Internal.cls [ "klar-savedviews__modified" ] ] [ Html.text t.modified ]

                      else
                        Html.text ""
                    ]
                , case saved.note of
                    Just note ->
                        Html.span [ Internal.cls [ "klar-savedviews__note", "klar-truncate" ] ] [ Html.text note ]

                    Nothing ->
                        Html.text ""
                ]
            ]
        , Html.span [ Internal.cls [ "klar-savedviews__row-actions" ] ]
            [ if canChange ctx then
                -- a toggle keeps its name; aria-pressed says whether it is on
                Button.iconOnly
                    [ Button.ghost
                    , Button.small
                    , Button.pressed saved.isDefault
                    , Button.htmlAttrs [ Internal.cls [ "klar-savedviews__star" ] ]
                    , Button.onClick (ctx.toMsg (DefaultToggled saved.name))
                    ]
                    Icon.star
                    (t.defaultView ++ ": " ++ saved.name)

              else
                Html.text ""
            , if canChange ctx && ctx.config.shareable && not saved.isLocked then
                Button.iconOnly
                    [ Button.ghost
                    , Button.small
                    , Button.pressed saved.isShared
                    , Button.onClick (ctx.toMsg (SharedToggled saved.name))
                    ]
                    Icon.users
                    (t.sharedBadge ++ ": " ++ saved.name)

              else
                Html.text ""
            , if saved.isLocked then
                Html.span [ Internal.cls [ "klar-savedviews__lock" ], Attr.title t.locked ]
                    [ Icon.sized Icon.Small Icon.lock
                    , Html.span [ Internal.cls [ "klar-sr-only" ] ] [ Html.text t.locked ]
                    ]

              else if canChange ctx then
                Button.iconOnly
                    [ Button.ghost
                    , Button.small
                    , Button.onClick (ctx.toMsg (RenameStarted saved.name))
                    ]
                    Icon.edit
                    (t.rename ++ ": " ++ saved.name)

              else
                Html.text ""
            , if saved.isLocked || not (canChange ctx) then
                Html.text ""

              else
                Button.iconOnly
                    [ Button.ghost
                    , Button.small
                    , Button.onClick (ctx.toMsg (DeleteAsked saved.name))
                    ]
                    Icon.trash
                    (t.delete ++ ": " ++ saved.name)
            ]
        ]


viewSaveArea : Ctx msg -> Maybe SavedView -> Html msg
viewSaveArea ctx activeView =
    let
        t =
            ctx.texts

        s =
            ctx.state
    in
    case ( s.mode, ctx.config.current ) of
        ( Saving form, Just rule ) ->
            Html.div [ Internal.cls [ "klar-savedviews__save" ] ]
                [ viewForm ctx
                    { nameId = nameDomId s.id
                    , nameLabel = t.name
                    , form = form
                    , withNote = True
                    , confirm = ctx.toMsg (SaveConfirmed rule ctx.config.currentQuery ctx.config.currentLayout ctx.config.currentParams)
                    , confirmLabel = t.save
                    }
                ]

        ( _, Just rule ) ->
            Html.div [ Internal.cls [ "klar-savedviews__actions" ] ]
                [ viewAction
                    { id = saveDomId s.id
                    , icon = Icon.save
                    , label = t.saveCurrent
                    , hint = Nothing
                    , msg = ctx.toMsg SaveStarted
                    }
                , case activeView of
                    Just saved ->
                        if ctx.modified && not saved.isLocked then
                            viewAction
                                { id = s.id ++ "-update"
                                , icon = Icon.refresh
                                , label = t.updateView saved.name
                                , hint = Nothing
                                , msg = ctx.toMsg (ActiveUpdated rule ctx.config.currentQuery ctx.config.currentLayout ctx.config.currentParams)
                                }

                        else
                            Html.text ""

                    Nothing ->
                        Html.text ""
                ]

        ( _, Nothing ) ->
            Html.text ""


viewForm :
    Ctx msg
    ->
        { nameId : String
        , nameLabel : String
        , form : Form
        , withNote : Bool
        , confirm : msg
        , confirmLabel : String
        }
    -> Html msg
viewForm ctx options =
    let
        t =
            ctx.texts

        problem =
            options.form.problem
                |> Maybe.map
                    (\p ->
                        case p of
                            Missing ->
                                t.missing

                            Taken ->
                                t.taken
                    )
    in
    Html.div [ Internal.cls [ "klar-savedviews__form" ] ]
        [ TextInput.view
            [ TextInput.id options.nameId
            , TextInput.label options.nameLabel
            , TextInput.required
            , TextInput.size Small
            , TextInput.value options.form.name
            , TextInput.placeholder t.namePlaceholder
            , TextInput.maxLength 60
            , TextInput.autocomplete "off"
            , TextInput.onInput (\text -> ctx.toMsg (NameTyped text))
            , TextInput.onEnter options.confirm
            , TextInput.errorMaybe problem
            , TextInput.settings ctx.config.settings
            ]
        , if options.withNote then
            TextInput.view
                [ TextInput.id (noteDomId ctx.state.id)
                , TextInput.label t.note
                , TextInput.optionalText t.optional
                , TextInput.size Small
                , TextInput.value options.form.note
                , TextInput.autocomplete "off"
                , TextInput.onInput (\text -> ctx.toMsg (NoteTyped text))
                , TextInput.onEnter options.confirm
                , TextInput.settings ctx.config.settings
                ]

          else
            Html.text ""
        , Html.div [ Internal.cls [ "klar-savedviews__form-actions" ] ]
            [ Button.view [ Button.small, Button.onClick (ctx.toMsg ModeCancelled) ] t.cancel
            , Button.view [ Button.small, Button.primary, Button.onClick options.confirm ] options.confirmLabel
            ]
        ]


viewAction : { id : String, icon : Icon, label : String, hint : Maybe String, msg : msg } -> Html msg
viewAction options =
    Html.button
        [ Internal.cls [ "klar-savedviews__action" ]
        , Attr.type_ "button"
        , Attr.id options.id
        , Events.onClick options.msg
        ]
        [ Html.span [ Internal.cls [ "klar-savedviews__action-icon" ] ] [ Icon.view options.icon ]
        , Html.span [ Internal.cls [ "klar-savedviews__action-label", "klar-truncate" ] ] [ Html.text options.label ]
        , case options.hint of
            Just hint ->
                Html.span [ Internal.cls [ "klar-savedviews__action-hint", "klar-truncate" ] ] [ Html.text hint ]

            Nothing ->
                Html.text ""
        ]
