module Klar.PermissionMatrix exposing
    ( view, viewRemote
    , Matrix, matrix, Role, role, locked, Permission, permission, inGroup
    , Access, granted, denied, fromBool, isGranted, Cell, cell, direct, refused
    , Change, changedRole, changedPermission, newAccess, unsavedChanges
    , State, init, Msg, update, query, setQuery, collapsedGroups, setCollapsedGroups
    , Attribute, onChange, saved, toolbarActions, density, ariaLabel, maxHeight, virtual, onRetry, settings
    )

{-| A grid of roles and permissions that says what each role may do, and lets an
administrator change it: the classic screen of an application with users.

Touch and pen: the small "inherit again" mark of a cell with its own access shows
only on hover with a mouse; on a device without hover it is always shown, and with
a coarse pointer it is 24px, so a finger can reach it. The keyboard reaches it
with the focus on the cell.

Use when: an administrator sets which roles may do what, in a grid of roles and permissions.
Do not use when: only a list of options is chosen for one user, use `Klar.CheckboxGroup`.
Quick path: `init`, `update`, `matrix`, `onChange`, `saved`, `unsavedChanges`, `viewRemote`

    import Klar
    import Klar.Button as Button
    import Klar.PermissionMatrix as PermissionMatrix
    import Klar.Remote as Remote

    -- model
    { access : PermissionMatrix.State -- PermissionMatrix.init "role-matrix"
    , grants : Remote Grants -- what the grid shows, with the changes not saved yet
    , savedGrants : Grants -- what the server has: set it when the grants load and when a save succeeds
    }

    -- update
    MatrixMsg m ->
        let
            ( access, cmd ) =
                PermissionMatrix.update m model.access
        in
        ( { model | access = access }, Cmd.map MatrixMsg cmd )

    CellsChanged changes ->
        ( { model | grants = Remote.map (applyChanges changes) model.grants }, Cmd.none )

    Save ->
        let
            changes =
                PermissionMatrix.unsavedChanges (cellOf model.savedGrants)
                    (toMatrix (Remote.withDefault model.savedGrants model.grants))
        in
        ( model, Api.saveGrants changes GrantsSaved )

    Reload ->
        -- "Try again" goes away while the grants load: the matrix takes the focus
        ( { model | grants = Remote.refresh model.grants }
        , Cmd.batch [ Api.loadGrants GrantsLoaded, Klar.focus "role-matrix" NoOp ]
        )

    GrantsLoaded (Ok fromServer) ->
        -- the unsaved changes stay on top of what the server has now
        let
            unsaved =
                PermissionMatrix.unsavedChanges (cellOf model.savedGrants)
                    (toMatrix (Remote.withDefault model.savedGrants model.grants))
        in
        ( { model | grants = Remote.Loaded (applyChanges unsaved fromServer), savedGrants = fromServer }, Cmd.none )

    applyChanges changes grants =
        List.foldl store grants changes

    store change =
        case PermissionMatrix.newAccess change of
            Just access ->
                Grants.set (PermissionMatrix.changedRole change) (PermissionMatrix.changedPermission change) access

            Nothing ->
                Grants.remove (PermissionMatrix.changedRole change) (PermissionMatrix.changedPermission change)

    -- view
    PermissionMatrix.viewRemote MatrixMsg
        [ PermissionMatrix.onChange CellsChanged
        , PermissionMatrix.saved (cellOf model.savedGrants)
        , PermissionMatrix.toolbarActions
            [ Button.view [ Button.primary, Button.small, Button.onClick Save ] "Save" ]
        , PermissionMatrix.onRetry Reload
        , PermissionMatrix.settings model.settings
        ]
        model.access
        (Remote.map toMatrix model.grants)

    toMatrix : Grants -> PermissionMatrix.Matrix Role Permission
    toMatrix grants =
        PermissionMatrix.matrix
            { roles =
                [ PermissionMatrix.role Picker "Picker"
                , PermissionMatrix.role Supervisor "Supervisor"
                , PermissionMatrix.role Administrator "Administrator"
                    |> PermissionMatrix.locked "Administrator always has every permission"
                ]
            , roleKey = Role.toString
            , permissions =
                [ PermissionMatrix.permission ViewOrders "View orders" |> PermissionMatrix.inGroup "Orders"
                , PermissionMatrix.permission CancelOrders "Cancel orders" |> PermissionMatrix.inGroup "Orders"
                , PermissionMatrix.permission AdjustStock "Adjust stock" |> PermissionMatrix.inGroup "Stock"
                ]
            , permissionKey = Permission.toString
            , cell = cellOf grants
            }

    cellOf : Grants -> Role -> Permission -> PermissionMatrix.Cell
    cellOf grants role permission =
        PermissionMatrix.direct (PermissionMatrix.fromBool (Grants.has role permission grants))

Use it for the screen where roles get their permissions. Roles are the columns
and permissions the rows, in groups if you give them one (`inGroup`). Each cell is
granted or denied, directly or by inheritance; you decide what a cell says (the `cell`
function of `matrix`), the matrix draws it, and asks you to change it (`onChange`).
Without `onChange` the matrix is read-only: the cells say what they are with an icon and
a word, and nothing can be changed. For a list of the same rights per person, use
[Klar.Table](Klar-Table).

**Roles and permissions are your own types.** A `role` and a `permission` can be
anything that has a key as text (`roleKey` and `permissionKey` of `matrix`). There is no
way back from the key to the value (as in `Ids.make`) because none is needed: the
matrix keeps your values in the `Matrix` it is given on every render and hands them back
in a `Change`, so you never parse an id. Keys name the cells in the page and in the
state, so a key must be different for every role and every permission. One that has been
seen before is left out, and a note above the grid says how many were ignored, so a
screen that decides access never hides that. The `State` only holds text and numbers
(the filter, the folded groups, where the focus is), never your types.

**You hold the values.** `cell` gives the cell of every role and permission on every
render, and `onChange` reports what the user asked for as a list of `Change`: one for a
cell, many for a row or a column. One click or key press makes one message. What you
store is up to you; a change says what a role should have `newAccess` of its own: an
access (store it) or nothing (it inherits again: remove what you stored).

**Inheritance.** A role may get a permission from somewhere else: another role, a group.
Say both what was decided for the role itself (`own`) and what it would inherit
(`inherited`, with where from) in `cell`. A cell that only inherits is drawn with a dashed
box and the source. Clicking it, or Space or Enter, overrides it with the opposite. When the
role has an access of its own over an inherited one, the cell has a small mark in its corner
and offers to go back: an "inherit again" mark under the pointer, and Delete or Backspace on the keyboard (named in
the cell's `aria-keyshortcuts`). Toggling an own value to what would be inherited anyway
also returns to inheriting. In every case you get a `Change` whose `newAccess` is `Nothing`,
so no application has to work out inheritance to undo an override.

**Unsaved changes.** Give `saved` the values as they were last saved, and the cells where
the role's own access differs are marked with a dot (and "unsaved change" for screen
readers) and counted above the grid, next to your own buttons (`toolbarActions`), for
Save and Discard. `unsavedChanges` gives the same cells as a list of `Change`, which is
what a Save request sends. Nothing is kept inside the matrix: load a new baseline by giving
a new `saved`.

**Remote data and focus.** `viewRemote` draws a skeleton while the matrix loads, the
problem with "Try again" (`onRetry`) when it failed, and the matrix when it is there. Data
that is `Kept` stays on the screen and editable: dimmed and busy while it is refreshed, and
with "Old data from 14:05" and a retry above the grid when the last refresh failed (the time
in the zone of `settings`). The grid is the same element while it refreshes, so the focus
stays on the cell it was on. The id given to `init` is on the frame of the matrix in every
state, and the frame can take focus: "Try again" goes away while the data loads, so call
`Klar.focus` with that id in the update branch of the retry message. The matrix keeps no
values of its own: data that loads replaces the grid, and with it the unsaved changes the
toolbar counts, so a reload while there are some should keep them (or ask first) in your
`update`, as the example does.

**Keyboard.** The grid is one tab stop. The arrow keys move between cells, `Home` and
`End` to the first and last cell of the row, `Ctrl+Home` and `Ctrl+End` to the first
and last cell of the matrix, `PageUp` and `PageDown` ten rows. `Space` or `Enter` toggles the
cell, once however long the key is held; `Delete` or `Backspace` inherits again. The header
of a role and the header of a permission hold a checkbox that grants or denies the whole
column or row (partly granted shows a dash; a click grants the rest, and a cell that
already shows the access is left alone). Headers and group rows are stops too: `Enter` or
`Space` on a group row folds it. Typing in the filter box keeps the permissions that contain
every word, with their group, and opens the groups that have a match.

**Locked roles.** `locked` takes the reason ("Administrator always has every permission")
and turns the column to read-only, with a lock and the reason written under the grid.
Header checkboxes skip a locked column.

**Refused changes.** When you (or your server) refuse a change, do not apply it, or put the
cell back as it was when the request fails, and mark the cell with `refused` and the reason
("Owners always have billing access", "You need the Owner role to change billing"). The cell
shows what it shows now, so the toggle reverts, with a warning mark; the reason is its
description and is written under the grid (the first 20, then how many more), and it is said in
the polite region when the person has just changed that cell (after a whole role or permission:
how many changes were not made). Clear it when the person changes the cell again. A role that can never change is `locked` instead.

**Accessibility.** The grid is a `grid` with sticky headers. A cell is read as "Supervisor,
Cancel orders, granted", with ", inherited from Dispatcher", ", overrides inherited denied
from Dispatcher", ", locked" (read-only), ", unsaved change" and ", change refused" (described
by the reason) when that is so. An editable
grid is described by a short instruction ("Space or Enter changes a cell") and every cell that
can change names its keys in `aria-keyshortcuts`. There is one polite region. What a person
does is announced in it ("Cancel orders granted to Supervisor. 2 unsaved changes"), from the
value that `cell` gives afterwards, so a change you refuse is not announced as made. The
number is said only while the matrix is the one the change leads to (not when you refused
the change, have not made it yet or changed other cells with it), and a save does not change
it, so the change is not said again. The announcement is cleared after five seconds, so a
refresh later does not say it either. While the filter is used the region says how many
permissions match, until the next change. Headers and the filter have names;
the state is never colour alone.

**Size.** Only the permissions that are shown are turned into HTML, up to 500 rows (a
note says how many were cut: use the filter or the groups). Events are caught once on
the grid, so no cell has handlers of its own, and each row, each cell and each header of a
role is drawn from plain values with `Html.Lazy`: a render skips the rows and headers in which
nothing changed, and in a row that changed draws only the cells that changed. The matrix is
still walked once per render (your `cell` and `saved` are called once for every cell, for the
counts, the group rows, the header checkboxes and the drawn cells), so a key or a toggle costs
at least one pass over the cells. With more than 48 roles only the role columns in view (and a
few on each side) are drawn; the others keep an empty cell in their place, the column with the
focus is always drawn, the keys reach every column, and every drawn cell says its column
(`aria-colindex`). Measured (`--optimize`, a laptop under load): 500 roles and 25 permissions
(12 500 cells) take 0.6 s to draw first and 35 to 70 ms per key or toggle; 500 roles and 100
permissions (50 000 cells) about 1.7 to 2 s first, 105 to 125 ms per key and 190 to 220 ms per
toggle; scrolling sideways draws again only once per 16 columns (0.1 s at 25 permissions,
0.4 s at 100), and costs nothing in between. Above about 10 000 cells add
`virtual`, which draws only the rows in view too: the same 500 by 100 matrix then takes 0.65 s
to draw first, 50 to 80 ms per key, 75 to 100 ms per toggle and 0.3 s per screenful of scrolling.
Header checkboxes act
on every permission that matches the filter, folded groups and rows beyond the cap included.

The built-in text follows the language of `settings` (English by default). Names come from you.


# Views

@docs view, viewRemote


# Roles and permissions

@docs Matrix, matrix, Role, role, locked, Permission, permission, inGroup


# Cells

@docs Access, granted, denied, fromBool, isGranted, Cell, cell, direct, refused


# Changes

@docs Change, changedRole, changedPermission, newAccess, unsavedChanges


# State

@docs State, init, Msg, update, query, setQuery, collapsedGroups, setCollapsedGroups


# Attributes

@docs Attribute, onChange, saved, toolbarActions, density, ariaLabel, maxHeight, virtual, onRetry, settings

-}

import Array exposing (Array)
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Html.Keyed as Keyed
import Html.Lazy as Lazy
import Json.Decode as Decode exposing (Decoder)
import Klar.Checkbox as Checkbox
import Klar.EmptyState as EmptyState
import Klar.ErrorState as ErrorState
import Klar.ErrorState.Setup as ErrorStateSetup
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Internal as Internal
import Klar.Internal.Event as Event
import Klar.Internal.Freshness as Freshness exposing (Freshness)
import Klar.Internal.Window as Window
import Klar.Locale as Locale exposing (Locale)
import Klar.PermissionMatrix.Codes exposing (..)
import Klar.PermissionMatrix.Columns as Columns
import Klar.PermissionMatrix.Grid as Grid exposing (ColumnKey(..), RowKey(..))
import Klar.PermissionMatrix.Keys exposing (..)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Skeleton as Skeleton
import Klar.TextInput as TextInput
import Klar.Theme exposing (Density, Size(..))
import Process
import Set exposing (Set)
import Task



-- ROLES AND PERMISSIONS


{-| The data of one matrix: the roles, the permissions and what every cell says.
Build it from your own data on every render with `matrix`; it holds no state.
-}
type Matrix role permission
    = Matrix
        { roles : List (Role role)
        , roleKey : role -> String
        , permissions : List (Permission permission)
        , permissionKey : permission -> String
        , cell : role -> permission -> Cell
        }


{-| One role, a column. Make it with `role`.
-}
type Role role
    = Role
        { value : role
        , label : String
        , locked : Maybe String
        }


{-| One permission, a row. Make it with `permission`.
-}
type Permission permission
    = Permission
        { value : permission
        , label : String
        , group : Maybe String
        }


{-| The matrix. Everything in the record is needed, so nothing can be forgotten:
the roles (the columns) and how a role is written as a key, the permissions (the
rows) and how a permission is written as a key, and what each cell says.

The keys are text that is different for every role, and for every permission: they
name the cells in the page and in the state. Use the same text that your own type
has for its URLs or its database. A role or a permission whose key has been seen
before is left out, and a note above the grid says so. `cell` is called for every pair
on every render, so keep it cheap (a `Dict` or a `Set` lookup).

    PermissionMatrix.matrix
        { roles = [ PermissionMatrix.role Picker "Picker" ]
        , roleKey = Role.toString
        , permissions = [ PermissionMatrix.permission ViewOrders "View orders" ]
        , permissionKey = Permission.toString
        , cell = \r p -> PermissionMatrix.direct (PermissionMatrix.fromBool (Grants.has r p grants))
        }

-}
matrix :
    { roles : List (Role role)
    , roleKey : role -> String
    , permissions : List (Permission permission)
    , permissionKey : permission -> String
    , cell : role -> permission -> Cell
    }
    -> Matrix role permission
matrix =
    Matrix


{-| A role with the name shown at the top of its column.

    PermissionMatrix.role Supervisor "Supervisor"

-}
role : role -> String -> Role role
role value text =
    Role { value = value, label = text, locked = Nothing }


{-| Says that nobody may change this role, and why: the column cannot be edited, its
header checkbox is not there, and the reason is written under the grid. Say why, as
the user would ask: "Administrator always has every permission". A blank reason
still locks the role and says "This role cannot be changed".
-}
locked : String -> Role role -> Role role
locked reason (Role data) =
    Role { data | locked = Just (Maybe.withDefault "" (Internal.nonEmpty reason |> Maybe.map String.trim)) }


{-| A permission with the name shown at the start of its row.

    PermissionMatrix.permission CancelOrders "Cancel orders"

-}
permission : permission -> String -> Permission permission
permission value text =
    Permission { value = value, label = text, group = Nothing }


{-| Puts the permission in a group, which has a row of its own that folds. Give the
permissions of a group in a row or not: the matrix gathers them, the groups in the
order in which they first appear. Permissions without a group stay together where
the first of them appeared, with no group row. A blank name means no group. A group has
no id of its own: its name is what the user reads and what the state remembers as folded,
so the names of two groups must differ, and a group that is renamed (for example by a change
of language) opens again.
-}
inGroup : String -> Permission permission -> Permission permission
inGroup name (Permission data) =
    Permission { data | group = Maybe.map String.trim (Internal.nonEmpty name) }



-- CELLS


{-| What a role may do with a permission: granted or denied. Opaque, so that a third
value (such as "own records only") can be added later without breaking anyone. Make
one with `granted`, `denied` or `fromBool`, and ask it with `isGranted`. It is what the
application stores and compares (`==` works).
-}
type Access
    = AccessGranted
    | AccessDenied


{-| The role may.
-}
granted : Access
granted =
    AccessGranted


{-| The role may not.
-}
denied : Access
denied =
    AccessDenied


{-| `True` is `granted` and `False` is `denied`, for the application that keeps a
`Bool` or a `Set` of what is granted.

    PermissionMatrix.direct (PermissionMatrix.fromBool (Set.member ( role, permission ) grants))

-}
fromBool : Bool -> Access
fromBool yes =
    if yes then
        AccessGranted

    else
        AccessDenied


{-| Whether the access lets the role do it.
-}
isGranted : Access -> Bool
isGranted access =
    access == AccessGranted


{-| What one cell says. The application knows two things about a role and a permission:
what was said for this role itself (its own access, if anything) and what it would
get from somewhere else (an inherited access: another role, a group, a policy). The cell
shows the first when there is one and the second otherwise. Make one with `cell`, or with
`direct` when nothing is inherited. Opaque, so that what a cell can say can grow.
-}
type Cell
    = Cell
        { own : Maybe Access
        , inherited : Maybe { access : Access, from : Maybe String }

        -- the reason the application refused the last change of the cell (`refused`)
        , refused : Maybe String
        }


{-| A cell from what is known about the role and the permission.

  - `own`: what was said for this role itself. `Nothing` when nothing was.
  - `inherited`: what the role gets from somewhere else, and where from (a name such
    as "Dispatcher" or "Floor staff group", shown in the cell and read by screen
    readers), or `Nothing` when there is nothing to inherit.

The four cases: `own` and nothing inherited is a plain, direct cell; only `inherited` is a
cell that inherits (a dashed box with the source); both is a cell that overrides what it
would inherit (a plain box that can be returned to inheriting); neither says "denied".

    PermissionMatrix.cell
        { own = Dict.get ( role, permission ) decisions
        , inherited =
            parentOf role
                |> Maybe.map (\above -> { access = accessOf above permission, from = Just (nameOf above) })
        }

Toggling and inheriting again are explained in the module documentation.

-}
cell :
    { own : Maybe Access
    , inherited : Maybe { access : Access, from : Maybe String }
    }
    -> Cell
cell given =
    Cell
        { own = given.own
        , inherited =
            Maybe.map
                (\inheritance -> { inheritance | from = Maybe.andThen Internal.nonEmpty inheritance.from |> Maybe.map String.trim })
                given.inherited
        , refused = Nothing
        }


{-| A cell that has this access of its own and inherits nothing: the usual cell of a
matrix without inheritance.

    PermissionMatrix.direct PermissionMatrix.granted

-}
direct : Access -> Cell
direct access =
    Cell { own = Just access, inherited = Nothing, refused = Nothing }


{-| Says that you refused the last change of this cell, and why: a rule of your own
("Owners always have billing access") or an answer from the server ("You need the Owner role
to change billing"). Give the cell the access it has (the one before the change), so the
toggle reverts; the matrix marks the cell, makes the reason its description, and writes it
under the grid ("Owner, Billing: ...", the first 20 refused cells, then how many more): that
line is where people read it. The native tooltip of the cell is only a convenience for the
mouse (it cannot be hovered and does not show on touch). The polite region says the reason when
the person has just changed that cell (". 3 changes not made" after a whole role or permission);
an answer that comes later than five seconds, or after the person moved on, is only written
under the grid. The cell can still be changed: clear the reason when the person tries again, or
a change that goes through would still be announced as refused. A blank reason says "This
change was not allowed". Not refused by default.

    -- update: a new change clears the refusals of its cells; a refused save sets them
    CellsChanged changes ->
        ( { model
            | grants = Remote.map (applyChanges changes) model.grants
            , refusals =
                List.foldl
                    (\c ->
                        Dict.remove
                            ( Role.toString (PermissionMatrix.changedRole c)
                            , Permission.toString (PermissionMatrix.changedPermission c)
                            )
                    )
                    model.refusals
                    changes
          }
        , Cmd.none
        )

    -- the cell
    PermissionMatrix.direct (PermissionMatrix.fromBool (Grants.has role permission grants))
        |> (case Dict.get ( Role.toString role, Permission.toString permission ) model.refusals of
                Just reason ->
                    PermissionMatrix.refused reason

                Nothing ->
                    identity
           )

-}
refused : String -> Cell -> Cell
refused reason (Cell data) =
    Cell { data | refused = Just (String.trim reason) }


{-| The facts of a cell, as the matrix uses them.
-}
type alias Facts =
    { access : Access
    , own : Maybe Access

    -- the access shown comes from somewhere else (the role has none of its own)
    , inheriting : Bool

    -- the role has an access of its own that replaces an inherited one
    , overriding : Bool
    , source : Maybe String
    , inheritedAccess : Maybe Access
    }


{-| The facts of a cell, with `case` rather than `==`: it runs for every cell on every
render.
-}
factsOf : Cell -> Facts
factsOf (Cell data) =
    case ( data.own, data.inherited ) of
        ( Just own, Just inheritance ) ->
            { access = own, own = data.own, inheriting = False, overriding = True, source = inheritance.from, inheritedAccess = Just inheritance.access }

        ( Just own, Nothing ) ->
            { access = own, own = data.own, inheriting = False, overriding = False, source = Nothing, inheritedAccess = Nothing }

        ( Nothing, Just inheritance ) ->
            { access = inheritance.access, own = Nothing, inheriting = True, overriding = False, source = inheritance.from, inheritedAccess = Just inheritance.access }

        ( Nothing, Nothing ) ->
            { access = AccessDenied, own = Nothing, inheriting = False, overriding = False, source = Nothing, inheritedAccess = Nothing }


cellAccess : Cell -> Access
cellAccess theCell =
    (factsOf theCell).access


cellGranted : Cell -> Bool
cellGranted theCell =
    accessGranted (cellAccess theCell)


accessGranted : Access -> Bool
accessGranted access =
    case access of
        AccessGranted ->
            True

        AccessDenied ->
            False


{-| Two cells are the same when the role has the same access of its own in both. What is
inherited does not count: if a parent changes, the cell of the parent is the one that has
an unsaved change, not every cell below it.
-}
sameCell : Cell -> Cell -> Bool
sameCell (Cell a) (Cell b) =
    sameOwn a.own b.own


{-| The same as `==` on two own accesses, with `case`: it runs for every cell on every render.
-}
sameOwn : Maybe Access -> Maybe Access -> Bool
sameOwn a b =
    case ( a, b ) of
        ( Just AccessGranted, Just AccessGranted ) ->
            True

        ( Just AccessDenied, Just AccessDenied ) ->
            True

        ( Nothing, Nothing ) ->
            True

        _ ->
            False


{-| Whether a cell shows granted, without making its `Facts`: it runs for every cell on
every render.
-}
dataGranted : { c | own : Maybe Access, inherited : Maybe { access : Access, from : Maybe String } } -> Bool
dataGranted c =
    case c.own of
        Just own ->
            accessGranted own

        Nothing ->
            case c.inherited of
                Just inheritance ->
                    accessGranted inheritance.access

                Nothing ->
                    False


opposite : Access -> Access
opposite access =
    case access of
        AccessGranted ->
            AccessDenied

        AccessDenied ->
            AccessGranted


{-| What the role's own access has to become for the cell to show this access: nothing of
its own when the inherited access is the one wanted (so the cell inherits again), the access
itself otherwise.
-}
ownFor : Access -> Cell -> Maybe Access
ownFor target theCell =
    case (factsOf theCell).inheritedAccess of
        Just inheritedAccess ->
            if inheritedAccess == target then
                Nothing

            else
                Just target

        Nothing ->
            Just target


{-| What a click or a key on a cell asks for: the opposite of what it shows.
-}
toggled : Cell -> Maybe Access
toggled theCell =
    ownFor (opposite (cellAccess theCell)) theCell


{-| One change that the user asked for, in your own types: this role gets this access of
its own for this permission, or none of its own (it inherits again). A click on a cell makes a
list of one; the checkbox of a role or of a permission makes a list of every cell that has to
change (cells that already show the access are left out, and so are the cells of locked
roles). Read it with `changedRole`, `changedPermission` and `newAccess`.
-}
type Change role permission
    = Change
        { role : role
        , permission : permission
        , access : Maybe Access
        }


{-| The role of a change, as you gave it to `role`.
-}
changedRole : Change role permission -> role
changedRole (Change data) =
    data.role


{-| The permission of a change, as you gave it to `permission`.
-}
changedPermission : Change role permission -> permission
changedPermission (Change data) =
    data.permission


{-| The access the role should have of its own after the change: `Just` an access to store
for the role and the permission, or `Nothing` when the role should have none of its own and
inherit again, which means that what you stored for the pair is removed.

    case PermissionMatrix.newAccess change of
        Just access ->
            Dict.insert key access decisions

        Nothing ->
            Dict.remove key decisions

-}
newAccess : Change role permission -> Maybe Access
newAccess (Change data) =
    data.access


{-| The unsaved changes of a matrix, for the request that saves them: one `Change` for every
role and permission whose own access in the matrix differs from the saved one, with the own
access the role has now as `newAccess` (`Nothing`: it inherits now, remove what was stored).
Give it the same function as `saved`. These are the cells that the matrix marks with a dot
and counts above the grid, by the same rule (what is inherited does not count), in the order
of the permissions and then of the roles; a role or a permission whose key was seen before
is left out, as in the grid.

    PermissionMatrix.unsavedChanges (cellOf model.savedGrants) (toMatrix grants)

-}
unsavedChanges : (role -> permission -> Cell) -> Matrix role permission -> List (Change role permission)
unsavedChanges before (Matrix data) =
    let
        ( roles, _ ) =
            firstOfEachKey (\(Role r) -> data.roleKey r.value) data.roles

        ( permissions, _ ) =
            firstOfEachKey (\(Permission p) -> data.permissionKey p.value) data.permissions
    in
    permissions
        |> List.concatMap
            (\(Permission p) ->
                List.filterMap
                    (\(Role r) ->
                        let
                            (Cell now) =
                                data.cell r.value p.value
                        in
                        if sameCell (Cell now) (before r.value p.value) then
                            Nothing

                        else
                            Just (Change { role = r.value, permission = p.value, access = now.own })
                    )
                    roles
            )



-- ATTRIBUTES


{-| A setting of the matrix. Make them with the functions below and pass a list to
`view`; later attributes win over earlier ones. `role` and `permission` are your own
types, `msg` is your message type.
-}
type Attribute role permission msg
    = Attribute (Config role permission msg -> Config role permission msg)


type alias Config role permission msg =
    { locale : Locale
    , settings : Settings
    , onChange : Maybe (List (Change role permission) -> msg)
    , saved : Maybe (role -> permission -> Cell)
    , actions : List (Html msg)

    -- Nothing: the density of the application
    , density : Maybe Density
    , label : Maybe String
    , maxHeight : Maybe Int

    -- only the rows in view are drawn (see `virtual`)
    , virtual : Maybe Virtual
    , onRetry : Maybe msg
    }


type alias Virtual =
    { rowHeight : Int, height : Int }


configure : List (Attribute role permission msg) -> Config role permission msg
configure attributes =
    List.foldl (\(Attribute change) config -> change config)
        { locale = Locale.default
        , settings = Settings.default
        , onChange = Nothing
        , saved = Nothing
        , actions = []
        , density = Nothing
        , label = Nothing
        , maxHeight = Nothing
        , virtual = Nothing
        , onRetry = Nothing
        }
        attributes


{-| Makes the matrix editable and says where changes go. A click or a key press on a cell
sends one message with a list of one `Change`; a header checkbox sends one message with all the
cells it changes. Delete or Backspace, and the "inherit again" mark, send a change that says
the role has no access of its own any more. Locked roles never change. Without `onChange` the matrix is read-only: the
cells are not clickable, there are no header checkboxes, and each cell shows its state as
an icon and a word.

    PermissionMatrix.onChange CellsChanged

-}
onChange : (List (Change role permission) -> msg) -> Attribute role permission msg
onChange toMsg =
    Attribute (\config -> { config | onChange = Just toMsg })


{-| The values as they were last saved, in the same form as `cell`. A cell where the role's
own access differs from the saved one (what is inherited does not count) is marked with a dot and
"unsaved change" for screen readers, and the number of such cells is counted above the grid.
Give a new function when the data has been saved or loaded again, and the marks are gone.
-}
saved : (role -> permission -> Cell) -> Attribute role permission msg
saved lookup =
    Attribute (\config -> { config | saved = Just lookup })


{-| Your own buttons, such as Save and Discard, shown at the end of the line above the grid,
next to the number of unsaved changes. The default is none.
-}
toolbarActions : List (Html msg) -> Attribute role permission msg
toolbarActions html =
    Attribute (\config -> { config | actions = html })


{-| The height of the rows: `Compact`, `Normal` or `Comfortable`, the same as
[Klar.Table](Klar-Table) (see [Klar.Theme](Klar-Theme)). Without it the rows follow the
density of the application (`Klar.Settings`), which is `Normal` unless it says otherwise;
with it the matrix has this density whatever the application's is.
-}
density : Density -> Attribute role permission msg
density value =
    Attribute (\config -> { config | density = Just value })


{-| The accessible name of the grid, for example "Permissions of the roles". The default is
"Permissions", in the language of `settings`.
-}
ariaLabel : String -> Attribute role permission msg
ariaLabel text =
    Attribute (\config -> { config | label = Just text })


{-| The height in pixels at which the grid starts to scroll inside itself, with the headers
and the names of the permissions staying in view. The default is 70% of the height of the
window, so a long list scrolls instead of making the page long.
-}
maxHeight : Int -> Attribute role permission msg
maxHeight pixels =
    Attribute (\config -> { config | maxHeight = Just pixels })


{-| Draws only the rows that are in view, so a matrix with many permissions and many
roles stays quick: a key press or a toggle works on the rows drawn, not on every cell.
Give it the height of one row and of the whole grid (its header row included), both
in pixels: the grid then scrolls inside a box of that height (`maxHeight` is not
used), with empty room above and below for the rows that are not drawn.

    PermissionMatrix.virtual { rowHeight = 40, height = 480 }

Use it when the matrix holds more than about 10 000 cells (500 roles and 25
permissions); for fewer, the matrix without it is simpler.

What changes: every row, the header row included, is drawn `rowHeight` pixels high, so
give at least the row height of the density in use (a taller cell makes its row grow and
the window drift); the grid keeps saying how many rows it has
in all (`aria-rowcount`) and where each drawn row is in it (`aria-rowindex`); the row
with the focus stays drawn when it is scrolled away, so the focus stays on it; a key
that moves the focus to a row that is not drawn (the arrows, `PageUp`, `PageDown`,
`Ctrl+Home`, `Ctrl+End`) scrolls it into view first. The counts above the grid, the
header checkboxes and the announcements still cover every cell: your `cell` (and
`saved`) are still called for every cell on each render, once, but only the drawn rows
are turned into HTML. The scroll position is kept in the `State`.

-}
virtual : { rowHeight : Int, height : Int } -> Attribute role permission msg
virtual { rowHeight, height } =
    Attribute (\config -> { config | virtual = Just { rowHeight = max 1 rowHeight, height = max 1 height } })


{-| The message sent by the "Try again" button when `viewRemote` shows a failure that is
worth retrying, or old data whose refresh failed. Without it there is no such button. The
button goes away while the data loads: in the update branch of this message, call
`Klar.focus` with the id given to `init`.

    PermissionMatrix.onRetry Reload

-}
onRetry : msg -> Attribute role permission msg
onRetry msg =
    Attribute (\config -> { config | onRetry = Just msg })


{-| The settings of the application (`Klar.Settings`): the language of the built-in text
(the words of the cells, the names for screen readers, the filter and the notes; English by
default, see [Klar.Locale](Klar-Locale)), and the time zone of "Old data from 14:05" when
`viewRemote` shows data whose refresh failed. Without it the time is written in UTC and says so.

    PermissionMatrix.settings model.settings

-}
settings : Settings -> Attribute role permission msg
settings given =
    Attribute (\config -> { config | settings = given, locale = Settings.locale given })



-- STATE


{-| What the matrix remembers: the text in the filter, the groups that are folded, the
cell the keyboard is at, and the last thing a person did (for the announcement). It holds
no roles, no permissions and no values: those are yours. Make one with `init`.
-}
type State
    = State StateData


type alias StateData =
    { id : String
    , query : String
    , collapsed : Set String
    , focus : Maybe ( RowKey, ColumnKey )
    , acted : Maybe Acted

    -- counts the announcements, so that the timer of an old one does not clear a new one
    , announced : Int

    -- the person acted since the filter changed: the region does not say the matches again
    , quiet : Bool

    -- how far the rows of a `virtual` matrix are scrolled, in pixels
    , scroll : Float

    -- how far the role columns are scrolled sideways, and the widths last measured (for
    -- the window of columns of a wide matrix)
    , across : Across
    }


{-| The sideways scroll of a wide matrix as the last scroll event saw it, in pixels: the
offset, the width of the box, of the column of the labels and of a role's column. A width
of 0 is not measured yet (see `acrossGeometry`).
-}
type alias Across =
    { left : Float
    , width : Int
    , label : Int
    , column : Int
    }


notMeasured : Across
notMeasured =
    { left = 0, width = 0, label = 0, column = 0 }


{-| What the person did last, for the announcement: the subject, and what the change leads
to (`Nothing` without `saved`).
-}
type alias Acted =
    { subject : Subject
    , unsaved : Maybe Unsaved
    }


{-| What a change leads to, worked out when the person acts: how many changes are unsaved
once it is made, and a fingerprint of the own access of every cell once it is made. The
number is said only while the matrix is that matrix (the application made exactly this
change, nothing more and nothing less), and it is kept when only the saved values change,
so that a save afterwards does not change the text and say the change again.
-}
type alias Unsaved =
    { count : Int
    , matrix : Int
    }


{-| What the person did last, as keys: a cell, a whole role or a whole permission.
-}
type Subject
    = CellOf String String
    | RoleOf String
    | PermissionOf String


{-| A matrix with an empty filter, no group folded and the focus at the first cell. The
`String` is a DOM id that must be unique on the page: it is the id of the frame of the
matrix, which can take focus with `Klar.focus` in every state (loading, failed, loaded), and
the prefix of the ids of its cells.
-}
init : String -> State
init id =
    State { id = id, query = "", collapsed = Set.empty, focus = Nothing, acted = Nothing, announced = 0, quiet = False, scroll = 0, across = notMeasured }


{-| The text in the filter box. Only the permissions that contain every word are shown.
-}
query : State -> String
query (State data) =
    data.query


{-| Sets the text of the filter, for example to clear it or to restore a saved view.
-}
setQuery : String -> State -> State
setQuery text (State data) =
    State { data | query = text, acted = Nothing, quiet = False }


{-| The names of the groups that are folded, in alphabetical order.
-}
collapsedGroups : State -> List String
collapsedGroups (State data) =
    Set.toList data.collapsed


{-| Folds exactly these groups (the others open), for example the groups the user folded
last time. While the filter has text, every group that has a match is open.
-}
setCollapsedGroups : List String -> State -> State
setCollapsedGroups names (State data) =
    State { data | collapsed = Set.fromList names }


{-| What happens inside the matrix: text typed in the filter, a group folded, the focus
moving. Wrap it in a constructor of your own message type, pass that constructor to `view`,
and hand the messages you get back to `update`.
-}
type Msg
    = QueryChanged String
    | GroupToggled String
    | Focused RowKey ColumnKey
    | Moved RowKey ColumnKey (Maybe Follow) (Maybe FollowColumn)
    | Scrolled Float Across
    | Did Acted
    | Cleared Int
    | Noop


{-| Where the row a key moved to is in a `virtual` matrix, so `update` can scroll it
into view: its place among the rows of the body (from 0), how many rows there are, and the
heights of `virtual`.
-}
type alias Follow =
    { index : Int
    , count : Int
    , rowHeight : Int
    , height : Int
    }


{-| Where the column a key moved to is in a wide matrix whose role columns are windowed, so
`update` can move the window to it: the role's place (from 0) and how many roles there are.
-}
type alias FollowColumn =
    { index : Int
    , count : Int
    }


{-| How long an announcement stays in the live region: long enough to be read, short
enough that a later refresh of the data is not announced as what the person did.
-}
announcementMs : Float
announcementMs =
    5000


{-| Applies a message. The `Cmd` moves the browser's focus to the cell that an arrow key
reached, and clears an announcement after a while, so map it with your message constructor.
-}
update : Msg -> State -> ( State, Cmd Msg )
update msg (State data) =
    case msg of
        QueryChanged text ->
            ( State { data | query = text, acted = Nothing, quiet = False }, Cmd.none )

        GroupToggled name ->
            ( State
                { data
                    | collapsed =
                        if Set.member name data.collapsed then
                            Set.remove name data.collapsed

                        else
                            Set.insert name data.collapsed
                }
            , Cmd.none
            )

        Focused row column ->
            ( State { data | focus = Just ( row, column ) }, Cmd.none )

        Moved row column followRow followColumn ->
            -- The window moves to the row (and the window of columns to the column) in the same
            -- update, so the cell is drawn when it gets the focus one frame later; the browser
            -- then scrolls it into view as for any focus (the scroll padding keeps it clear of
            -- the sticky header and the sticky labels), and the scroll event that follows sets
            -- the offsets to what the box really shows. One frame, not a chain of tasks: while
            -- the focus is on its way a held key would land outside the grid.
            ( State
                { data
                    | focus = Just ( row, column )
                    , scroll =
                        case followRow of
                            Just follow ->
                                Window.scrollToRow (followGeometry follow follow.height) data.scroll follow.index

                            Nothing ->
                                data.scroll
                    , across =
                        case followColumn of
                            Just follow ->
                                let
                                    across =
                                        data.across
                                in
                                { across | left = Window.scrollToRow (acrossGeometry across follow.count) across.left follow.index }

                            Nothing ->
                                data.across
                }
            , Internal.focus (Grid.domId data.id row column) Noop
            )

        Scrolled offset across ->
            if offset == data.scroll && across == data.across then
                ( State data, Cmd.none )

            else
                ( State { data | scroll = offset, across = across }, Cmd.none )

        Did acted ->
            let
                number =
                    data.announced + 1
            in
            ( State { data | acted = Just acted, announced = number, quiet = True }
            , Process.sleep announcementMs |> Task.perform (\_ -> Cleared number)
            )

        Cleared number ->
            if number == data.announced then
                ( State { data | acted = Nothing }, Cmd.none )

            else
                ( State data, Cmd.none )

        Noop ->
            ( State data, Cmd.none )


{-| The rows of a `virtual` matrix as `Klar.Internal.Window` sees them, in a box `height`
pixels high: the header row is sticky at its top, so the rows are seen below it.
-}
followGeometry : Follow -> Int -> Window.Geometry
followGeometry follow height =
    { rowHeight = follow.rowHeight, viewport = max follow.rowHeight (height - follow.rowHeight), count = follow.count }


{-| A matrix with more roles than this draws only the role columns in view and a few on
each side (the window of columns); the other columns keep an empty cell in their place.
-}
windowColumnsAbove : Int
windowColumnsAbove =
    48


{-| The role columns as `Klar.Internal.Window` sees them: a column is a "row" as wide as a
role's column, seen in the box less the sticky column of the labels. Before the first scroll
event has measured the box, a wide screen and the narrowest columns of the stylesheet
(compact) are assumed, so that more columns are drawn rather than fewer.
-}
acrossGeometry : Across -> Int -> Window.Geometry
acrossGeometry across count =
    let
        column =
            if across.column > 0 then
                across.column

            else
                108

        label =
            if across.width > 0 then
                across.label

            else
                0

        width =
            if across.width > 0 then
                across.width

            else
                2560
    in
    { rowHeight = column, viewport = max column (width - label), count = count }


{-| The role columns drawn for this sideways scroll: from `first` up to, not including,
`end` (role places, from 0). They change once per chunk of columns scrolled (see
`Klar.PermissionMatrix.Columns`), so most scroll events send no message.
-}
columnWindow : Across -> Int -> Columns.Span
columnWindow across count =
    Columns.span (acrossGeometry across count) across.left


{-| The DOM id of the box the grid scrolls in.
-}
scrollDomId : String -> String
scrollDomId id =
    id ++ "-scroll"



-- TEXT


type alias Texts =
    { gridLabel : String
    , filterLabel : String
    , filterPlaceholder : String
    , corner : String
    , access : Access -> String
    , accessTitle : Access -> String
    , inheritedWord : String
    , inheritedPlain : String
    , inheritedFrom : String -> String
    , overrides : String -> Maybe String -> String
    , inheritAgain : String
    , lockedWord : String
    , changedWord : String
    , lockedDefault : String
    , refusedWord : String
    , refusedDefault : String
    , refusedSaid : String -> String
    , refusedNote : String -> String
    , refusedCount : Int -> String
    , refusedMore : Int -> String
    , grantAllRole : String -> String
    , grantShownRole : Int -> String -> String
    , grantRowToAll : String -> String
    , groupName : String -> Int -> String
    , groupSummary : String -> String -> Int -> Int -> String
    , changes : Int -> String
    , matchCount : Int -> Int -> String
    , cut : Int -> Int -> String
    , duplicates : Int -> Int -> String
    , noRoles : String
    , noPermissions : String
    , noMatch : String -> String
    , loading : String
    , announceCell : String -> String -> Access -> Maybe String -> String
    , announceRole : String -> Int -> Int -> String
    , announcePermission : String -> Int -> Int -> String
    , lockedNote : String -> String -> String
    , howToChange : String
    , howToInheritAgain : String
    }


{-| The texts in a language. They are made once per language, so that the same record is
given to every render and `Html.Lazy` can tell that a cell has not changed.
-}
texts : Locale -> Texts
texts loc =
    Locale.pick loc { nb = textsNb, en = textsEn }


textsNb : Texts
textsNb =
    textsIn Locale.nb


textsEn : Texts
textsEn =
    textsIn Locale.en


textsIn : Locale -> Texts
textsIn loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }

        number n =
            Format.int loc n
    in
    { gridLabel = pick "Tilganger" "Permissions"
    , filterLabel = pick "Filtrer tilganger" "Filter permissions"
    , filterPlaceholder = pick "Filtrer tilganger ..." "Filter permissions ..."
    , corner = pick "Tilgang" "Permission"
    , access =
        \access ->
            case access of
                AccessGranted ->
                    pick "tillatt" "granted"

                AccessDenied ->
                    pick "nektet" "denied"
    , accessTitle =
        \access ->
            case access of
                AccessGranted ->
                    pick "Tillatt" "Granted"

                AccessDenied ->
                    pick "Nektet" "Denied"
    , inheritedWord = pick "Arvet" "Inherited"
    , inheritedPlain = pick "arvet" "inherited"
    , inheritedFrom = \source -> pick ("arvet fra " ++ source) ("inherited from " ++ source)
    , overrides =
        \inheritedWord source ->
            case source of
                Just from ->
                    pick ("overstyrer arvet verdi (" ++ inheritedWord ++ ") fra " ++ from) ("overrides inherited " ++ inheritedWord ++ " from " ++ from)

                Nothing ->
                    pick ("overstyrer arvet verdi (" ++ inheritedWord ++ ")") ("overrides inherited " ++ inheritedWord)
    , inheritAgain = pick "Bruk arvet verdi igjen" "Inherit again"
    , lockedWord = pick "låst" "locked"
    , changedWord = pick "ulagret endring" "unsaved change"
    , lockedDefault = pick "Denne rollen kan ikke endres" "This role cannot be changed"
    , refusedWord = pick "endring avvist" "change refused"
    , refusedDefault = pick "Denne endringen ble ikke tillatt" "This change was not allowed"
    , refusedSaid = \reason -> pick ("Ikke endret: " ++ reason) ("Not changed: " ++ reason)
    , refusedNote = \names -> names ++ ": "
    , refusedCount = \n -> pick (number n ++ " " ++ Format.plural loc n { one = "endring ikke gjort", other = "endringer ikke gjort" }) (number n ++ " " ++ Format.plural loc n { one = "change not made", other = "changes not made" })
    , refusedMore = \n -> pick ("og " ++ number n ++ " " ++ Format.plural loc n { one = "avvist endring til", other = "avviste endringer til" }) ("and " ++ number n ++ " more refused " ++ Format.plural loc n { one = "change", other = "changes" })
    , grantAllRole = \name -> pick ("Gi " ++ name ++ " alle tilganger") ("Grant all permissions for " ++ name)
    , grantShownRole = \n name -> pick ("Gi " ++ name ++ " de " ++ number n ++ " viste tilgangene") ("Grant the " ++ number n ++ " permissions shown for " ++ name)
    , grantRowToAll = \name -> pick ("Gi " ++ name ++ " til alle roller") ("Grant " ++ name ++ " to all roles")
    , groupName = \name n -> pick (name ++ ", " ++ number n ++ " " ++ Format.plural loc n { one = "tilgang", other = "tilganger" }) (name ++ ", " ++ number n ++ " " ++ Format.plural loc n { one = "permission", other = "permissions" })
    , groupSummary = \name roleName yes total -> pick (name ++ ", " ++ roleName ++ ": " ++ number yes ++ " av " ++ number total ++ " tillatt") (name ++ ", " ++ roleName ++ ": " ++ number yes ++ " of " ++ number total ++ " granted")
    , changes = \n -> pick (number n ++ " " ++ Format.plural loc n { one = "ulagret endring", other = "ulagrede endringer" }) (number n ++ " unsaved " ++ Format.plural loc n { one = "change", other = "changes" })
    , matchCount = \shown total -> pick (number shown ++ " av " ++ number total ++ " tilganger samsvarer") (number shown ++ " of " ++ number total ++ " permissions match")
    , cut = \shown total -> pick ("Viser de første " ++ number shown ++ " av " ++ number total ++ " tilganger. Bruk filteret for å snevre inn.") ("Showing the first " ++ number shown ++ " of " ++ number total ++ " permissions. Use the filter to narrow the list.")
    , duplicates =
        \roles permissions ->
            let
                part n nbOne nbMany enOne enMany =
                    pick (number n ++ " " ++ Format.plural loc n { one = nbOne, other = nbMany }) (number n ++ " " ++ Format.plural loc n { one = enOne, other = enMany })

                parts =
                    List.filterMap identity
                        [ if roles > 0 then
                            Just (part roles "duplisert rolle" "dupliserte roller" "duplicate role" "duplicate roles")

                          else
                            Nothing
                        , if permissions > 0 then
                            Just (part permissions "duplisert tilgang" "dupliserte tilganger" "duplicate permission" "duplicate permissions")

                          else
                            Nothing
                        ]
            in
            String.join (pick " og " " and ") parts
                ++ pick " ble ignorert."
                    (if roles + permissions == 1 then
                        " was ignored."

                     else
                        " were ignored."
                    )
                ++ pick " Hver rolle og hver tilgang må ha en nøkkel som er forskjellig fra de andre." " Every role and every permission needs a key that differs from the others."
    , noRoles = pick "Ingen roller å vise" "No roles to show"
    , noPermissions = pick "Ingen tilganger å vise" "No permissions to show"
    , noMatch = \text -> pick ("Ingen tilganger samsvarer med «" ++ text ++ "»") ("No permission matches \"" ++ text ++ "\"")
    , loading = pick "Laster tilganger" "Loading permissions"
    , announceCell =
        \permissionName roleName access source ->
            let
                inheritance =
                    case source of
                        Just phrase ->
                            pick (" (" ++ phrase ++ ")") (" (" ++ phrase ++ ")")

                        Nothing ->
                            ""
            in
            case access of
                AccessGranted ->
                    pick (permissionName ++ ": tillatt for " ++ roleName ++ inheritance) (permissionName ++ " granted to " ++ roleName ++ inheritance)

                AccessDenied ->
                    pick (permissionName ++ ": nektet for " ++ roleName ++ inheritance) (permissionName ++ " denied to " ++ roleName ++ inheritance)
    , announceRole = \roleName yes total -> pick (roleName ++ ": " ++ number yes ++ " av " ++ number total ++ " tilganger tillatt") (roleName ++ ": " ++ number yes ++ " of " ++ number total ++ " permissions granted")
    , announcePermission = \permissionName yes total -> pick (permissionName ++ ": tillatt for " ++ number yes ++ " av " ++ number total ++ " roller") (permissionName ++ ": granted to " ++ number yes ++ " of " ++ number total ++ " roles")
    , lockedNote = \roleName reason -> roleName ++ ": " ++ reason
    , howToChange = pick "Mellomrom eller Enter endrer en celle." "Space or Enter changes a cell."
    , howToInheritAgain = pick "Delete eller Backspace lar en overstyrt celle arve igjen." "Delete or Backspace makes an overriding cell inherit again."
    }



-- VIEW


type alias RoleInfo role =
    { value : role
    , key : String
    , label : String
    , locked : Maybe String
    , index : Int

    -- the column as it is written in DOM ids (`Grid.columnToken`), once per render
    , token : String

    -- `flagLocked` when the role is locked, else 0: the part of the flags of its cells that
    -- comes from the role
    , lockedBits : Int

    -- the id of the reason of a locked role, once per render ("" when the role is not locked)
    , reasonId : String
    }


type alias PermissionInfo permission =
    { value : permission
    , key : String
    , label : String
    , group : Maybe String
    , index : Int
    }


type alias Env role permission msg =
    { toMsg : Msg -> msg
    , config : Config role permission msg
    , t : Texts
    , state : StateData
    , roles : Array (RoleInfo role)
    , roleList : List (RoleInfo role)

    -- the roles as the lazy rows take them (see `rolesCodeOf`)
    , rolesCode : String
    , permissions : Array (PermissionInfo permission)
    , roleByKey : Dict String Int
    , permissionByKey : Dict String Int

    -- the `cell` of the application: called for the rows that are drawn and when an event
    -- needs a cell, so no array of every cell is built per render
    , lookup : role -> permission -> Cell
    , layout : Grid.Layout

    -- the rows of the body (`layout.rows`), by their place
    , bodyRows : Array Grid.Row

    -- the rows of the body that are drawn, as ranges ( from, to ), in order: every row, or
    -- in a `virtual` matrix the window and the row of the tab stop
    , drawn : List ( Int, Int )

    -- only in a `virtual` matrix: the heights, and the window that is drawn
    , window : Maybe { rowHeight : Int, height : Int, window : Window.Window }
    , rows : Array RowKey
    , columns : Array ColumnKey
    , rowIndex : Dict String Int
    , columnIndex : Dict String Int
    , stop : ( Int, Int )
    , editable : Bool
    , filtering : Bool
    , duplicateRoles : Int
    , duplicatePermissions : Int
    , freshness : Freshness

    -- the rows and columns as they are written in the DOM ids of the cells, worked out once
    , rowTokens : Array String
    , columnTokens : Array String

    -- some cell inherits, so Delete can make a cell inherit again
    , inherits : Bool

    -- worked out in the one pass over every cell: how many cells are granted and how many
    -- there are in each column (over the rows the filter shows)
    , columnCounts : Array { granted : Int, total : Int }

    -- also from the one pass: for each group row, how many of its members each role is granted
    , groupGranted : Dict String (List Int)

    -- also from the one pass, by the place of the permission: the cells of the row as the lazy
    -- row takes them (only for the rows that are drawn, "" for the others) and how many of the
    -- cells of roles that are not locked are granted, for the checkbox of the row
    , rowCodes : Array RowCode

    -- the role columns that are drawn: the window [first, end) and the column of the tab stop
    -- (`pinned`, a role's place, -1 for none); every column when the matrix is not wide
    , columnSpan : { first : Int, end : Int, pinned : Int }
    , columnsWindowed : Bool

    -- how many cells differ from `saved` (0 without it)
    , changed : Int

    -- the fingerprint of the own access of every cell (0 unless an action is being announced)
    , fingerprinted : Int

    -- also from the one pass, in the order of the permissions and the roles: every refused
    -- cell (`refused`), with the id of its reason under the grid, "Role, Permission" and the reason
    , refusals : List Refusal
    }


type alias RowCode =
    { code : String
    , counts : { granted : Int, total : Int }
    }


{-| A refused cell (`refused`): the id of its reason under the grid, "Role, Permission", the
reason, and the places of its role and permission (for the announcement of a whole role or
permission).
-}
type alias Refusal =
    { id : String
    , names : String
    , reason : String
    , role : Int
    , permission : Int
    }


{-| How many lines of refused changes are written under the grid; the others are counted in a
line of their own and kept, hidden, as what their cells are described by.
-}
refusalLines : Int
refusalLines =
    20


{-| Is the role at this place drawn?
-}
columnDrawn : { first : Int, end : Int, pinned : Int } -> Int -> Bool
columnDrawn span index =
    (index >= span.first && index < span.end) || index == span.pinned


maxRows : Int
maxRows =
    500


pageRows : Int
pageRows =
    10


{-| The first role or permission with each key, in the order given.
-}
firstOfEachKey : (a -> String) -> List a -> ( List a, Int )
firstOfEachKey keyOf items =
    let
        ( _, kept ) =
            List.foldl
                (\item ( seen, found ) ->
                    let
                        key =
                            keyOf item
                    in
                    if Set.member key seen then
                        ( seen, found )

                    else
                        ( Set.insert key seen, item :: found )
                )
                ( Set.empty, [] )
                items
    in
    ( List.reverse kept, List.length items - List.length kept )


prepare : (Msg -> msg) -> Config role permission msg -> StateData -> Freshness -> Matrix role permission -> Env role permission msg
prepare toMsg config state freshness (Matrix data) =
    let
        t =
            texts config.locale

        ( keptRoles, duplicateRoles ) =
            firstOfEachKey (\(Role r) -> data.roleKey r.value) data.roles

        ( keptPermissions, duplicatePermissions ) =
            firstOfEachKey (\(Permission p) -> data.permissionKey p.value) data.permissions

        roles =
            keptRoles
                |> List.indexedMap
                    (\index (Role r) ->
                        let
                            key =
                                data.roleKey r.value

                            -- "r" and the key percent-encoded: encoded once, for the DOM ids
                            -- of the column and for the id of the reason
                            token =
                                Grid.columnToken (RoleKey key)
                        in
                        { value = r.value
                        , key = key
                        , label = r.label
                        , locked = Maybe.map (\reason -> Maybe.withDefault t.lockedDefault (Internal.nonEmpty reason)) r.locked
                        , index = index
                        , token = token
                        , lockedBits =
                            case r.locked of
                                Just _ ->
                                    flagLocked

                                Nothing ->
                                    0
                        , reasonId =
                            case r.locked of
                                Just _ ->
                                    reasonIdOf state.id token

                                Nothing ->
                                    ""
                        }
                    )

        permissions =
            keptPermissions
                |> List.indexedMap
                    (\index (Permission p) ->
                        { value = p.value
                        , key = data.permissionKey p.value
                        , label = p.label
                        , group = p.group
                        , index = index
                        }
                    )

        layout =
            Grid.layout
                { query = state.query, collapsed = state.collapsed, maxRows = maxRows }
                (List.map (\p -> { index = p.index, label = p.label, group = p.group }) permissions)

        permissionKeys =
            permissions |> List.map .key |> Array.fromList

        permissionKeyAt index =
            Array.get index permissionKeys |> Maybe.withDefault ""

        rowKeys =
            HeaderKey
                :: List.map
                    (\row ->
                        case row of
                            Grid.GroupRow name _ ->
                                GroupKey name

                            Grid.PermissionRow index ->
                                PermissionKey (permissionKeyAt index)
                    )
                    layout.rows

        columnKeys =
            LabelKey :: List.map (\r -> RoleKey r.key) roles

        rowTokenList =
            List.map Grid.rowToken rowKeys

        columnTokenList =
            Grid.columnToken LabelKey :: List.map .token roles

        indexOf tokens =
            tokens
                |> List.indexedMap (\i token -> ( token, i ))
                |> Dict.fromList

        rowIndex =
            indexOf rowTokenList

        columnIndex =
            indexOf columnTokenList

        matched =
            Set.fromList layout.matches

        -- the names of the group rows, in order: a group is counted by its place in this list
        groupNames =
            List.filterMap
                (\row ->
                    case row of
                        Grid.GroupRow name _ ->
                            Just name

                        Grid.PermissionRow _ ->
                            Nothing
                )
                layout.rows

        -- the group (its place in `groupNames`) each member of a group row belongs to, for
        -- the counts of the group rows
        memberGroup =
            List.foldl
                (\row ( place, acc ) ->
                    case row of
                        Grid.GroupRow _ members ->
                            ( place + 1, List.foldl (\index -> Dict.insert index place) acc members )

                        Grid.PermissionRow _ ->
                            ( place, acc )
                )
                ( 0, Dict.empty )
                layout.rows
                |> Tuple.second

        roleCount =
            List.length roles

        noCounts =
            List.repeat roleCount 0

        wantsHash =
            state.acted /= Nothing

        editableBits =
            bitOf (config.onChange /= Nothing) * flagEditable

        columnsWindowed =
            roleCount > windowColumnsAbove

        -- the role columns that are drawn: the window of columns and the column of the tab stop
        -- (also in the header row), or every column
        columnSpan =
            if columnsWindowed then
                let
                    w =
                        columnWindow state.across roleCount
                in
                { first = w.first, end = w.end, pinned = Tuple.second stop - 1 }

            else
                { first = 0, end = roleCount, pinned = -1 }

        -- the permissions of the rows that are drawn: their cells are written out in the pass
        drawnPermissions =
            List.foldl
                (\( from, to ) found ->
                    List.foldl
                        (\index set ->
                            case Array.get index bodyRows of
                                Just (Grid.PermissionRow p) ->
                                    Set.insert p set

                                _ ->
                                    set
                        )
                        found
                        (List.range from (to - 1))
                )
                Set.empty
                drawn

        rolesReversed =
            List.reverse roles

        -- One row of the pass: every cell of the permission, from the last role to the first
        -- so that what is put in front comes out in the order of the roles. The cell is asked
        -- for once; its flags are read from it with `case` (the same flags as `factsOf`).
        -- Out come the code of the drawn cells (when the row is drawn), whether each role is
        -- granted (1 or 0, for the counts of the columns and the groups), how many cells of
        -- roles that are not locked are granted and how many there are (for the checkbox of
        -- the row), and the counts over every cell.
        rowPass p wantCode =
            let
                walk rs bits codes grantedSoFar totalSoFar changedSoFar hash inherits refusals =
                    case rs of
                        [] ->
                            { bits = bits, codes = codes, granted = grantedSoFar, total = totalSoFar, changed = changedSoFar, hash = hash, inherits = inherits, refusals = refusals }

                        r :: rest ->
                            let
                                (Cell c) =
                                    data.cell r.value p.value

                                yes =
                                    dataGranted c

                                differs =
                                    case config.saved of
                                        Just savedCell ->
                                            let
                                                (Cell before) =
                                                    savedCell r.value p.value
                                            in
                                            not (sameOwn c.own before.own)

                                        Nothing ->
                                            False

                                -- 0 exactly when the cell does not inherit
                                ( inheritance, source ) =
                                    case ( c.own, c.inherited ) of
                                        ( Just _, Just inherited ) ->
                                            ( flagOverriding + bitOf (accessGranted inherited.access) * flagInheritedGranted, inherited.from )

                                        ( Nothing, Just inherited ) ->
                                            ( flagInheriting + bitOf (accessGranted inherited.access) * flagInheritedGranted, inherited.from )

                                        ( _, Nothing ) ->
                                            ( 0, Nothing )

                                nextCodes =
                                    if wantCode && columnDrawn columnSpan r.index then
                                        String.cons
                                            (Char.fromCode
                                                (codeBase
                                                    + bitOf yes
                                                    * flagGranted
                                                    + inheritance
                                                    + r.lockedBits
                                                    + bitOf differs
                                                    * flagChanged
                                                    + editableBits
                                                    + (case refusal of
                                                        Just _ ->
                                                            flagRefused

                                                        Nothing ->
                                                            0
                                                      )
                                                )
                                            )
                                            ((case source of
                                                Just text ->
                                                    escapeCellText text

                                                Nothing ->
                                                    ""
                                             )
                                                ++ (case refusal of
                                                        Just reason ->
                                                            refusalMark ++ escapeCellText reason

                                                        Nothing ->
                                                            ""
                                                   )
                                            )
                                            :: codes

                                    else
                                        codes

                                unlocked =
                                    r.lockedBits == 0

                                -- the reason the application refused the last change, "" made the default
                                refusal =
                                    Maybe.map
                                        (\reason ->
                                            if reason == "" then
                                                t.refusedDefault

                                            else
                                                reason
                                        )
                                        c.refused
                            in
                            walk rest
                                (bitOf yes :: bits)
                                nextCodes
                                (grantedSoFar + bitOf (unlocked && yes))
                                (totalSoFar + bitOf unlocked)
                                (changedSoFar + bitOf differs)
                                (if wantsHash then
                                    modBy hashPrime (hash + accessCode c.own * hashWeight p.index r.index)

                                 else
                                    hash
                                )
                                (inherits || inheritance /= 0)
                                (case refusal of
                                    Just reason ->
                                        { id = refusalIdOf state.id (Grid.rowToken (PermissionKey p.key)) r.token
                                        , names = r.label ++ ", " ++ p.label
                                        , reason = reason
                                        , role = r.index
                                        , permission = p.index
                                        }
                                            :: refusals

                                    Nothing ->
                                        refusals
                                )
            in
            walk rolesReversed [] [] 0 0

        -- The one pass over every cell, permission by permission: what needs every cell (the
        -- header checkboxes of the roles, the counts of the group rows, the number of changes,
        -- whether a cell inherits and the fingerprint) and the cells of the rows that are drawn,
        -- so that `cell` (and `saved`) is asked once per cell and render. A `virtual` matrix and
        -- a wide matrix write out the cells in view only.
        pass =
            List.foldl
                (\p done ->
                    let
                        shown =
                            Set.member p.index matched

                        group =
                            Dict.get p.index memberGroup

                        wantCode =
                            Set.member p.index drawnPermissions

                        row =
                            rowPass p wantCode done.changed done.hash done.inherits []
                    in
                    { rows =
                        { code =
                            if wantCode then
                                String.join separator row.codes

                            else
                                ""
                        , counts = { granted = row.granted, total = row.total }
                        }
                            :: done.rows
                    , columns =
                        if shown then
                            List.map2 (+) row.bits done.columns

                        else
                            done.columns
                    , shown = done.shown + bitOf shown
                    , groups =
                        case group of
                            Just place ->
                                case Array.get place done.groups of
                                    Just counts ->
                                        Array.set place (List.map2 (+) row.bits counts) done.groups

                                    Nothing ->
                                        done.groups

                            Nothing ->
                                done.groups
                    , changed = row.changed
                    , hash = row.hash
                    , inherits = row.inherits
                    , refusals =
                        if List.isEmpty row.refusals then
                            done.refusals

                        else
                            row.refusals :: done.refusals
                    }
                )
                { rows = []
                , columns = noCounts
                , shown = 0
                , groups = Array.repeat (List.length groupNames) noCounts
                , changed = 0
                , hash = 0
                , inherits = False
                , refusals = []
                }
                permissions

        -- for each group row, how many of its members each role is granted, in the order of
        -- the roles: read from the one pass, so the group rows never call `cell` themselves
        groupGranted =
            groupNames
                |> List.indexedMap (\place name -> ( name, Array.get place pass.groups |> Maybe.withDefault noCounts ))
                |> Dict.fromList

        bodyRows =
            Array.fromList layout.rows

        bodyCount =
            Array.length bodyRows

        firstStop =
            if List.length rowKeys >= 2 then
                ( 1, 1 )

            else
                ( 0, 1 )

        stop =
            case state.focus of
                Just ( row, column ) ->
                    case ( Dict.get (Grid.rowToken row) rowIndex, Dict.get (Grid.columnToken column) columnIndex ) of
                        ( Just r, Just c ) ->
                            if ( r, c ) == ( 0, 0 ) then
                                firstStop

                            else
                                ( r, c )

                        _ ->
                            firstStop

                Nothing ->
                    firstStop

        windowed =
            Maybe.map
                (\v ->
                    { rowHeight = v.rowHeight
                    , height = v.height
                    , window =
                        Window.window { overscan = 4, chunk = 16 }
                            (followGeometry { index = 0, count = bodyCount, rowHeight = v.rowHeight, height = v.height } v.height)
                            state.scroll
                    }
                )
                config.virtual

        -- The row of the tab stop is always drawn, also when it is scrolled out of the
        -- window: it keeps the focus, and Tab comes back to it.
        drawn =
            case windowed of
                Just w ->
                    let
                        pinned =
                            Tuple.first stop - 1

                        range =
                            ( w.window.first, w.window.end )
                    in
                    if pinned < 0 || pinned >= bodyCount || Window.isDrawn w.window pinned then
                        [ range ]

                    else if pinned < w.window.first then
                        [ ( pinned, pinned + 1 ), range ]

                    else
                        [ range, ( pinned, pinned + 1 ) ]

                Nothing ->
                    [ ( 0, bodyCount ) ]
    in
    { toMsg = toMsg
    , config = config
    , t = t
    , state = state
    , roles = Array.fromList roles
    , roleList = roles
    , rolesCode = rolesCodeOf roleCount (List.filter (\r -> columnDrawn columnSpan r.index) roles)
    , permissions = Array.fromList permissions
    , roleByKey = roles |> List.map (\r -> ( r.key, r.index )) |> Dict.fromList
    , permissionByKey = permissions |> List.map (\p -> ( p.key, p.index )) |> Dict.fromList
    , lookup = data.cell
    , layout = layout
    , bodyRows = bodyRows
    , drawn = drawn
    , window = windowed
    , rows = Array.fromList rowKeys
    , columns = Array.fromList columnKeys
    , rowIndex = rowIndex
    , columnIndex = columnIndex
    , stop = stop
    , editable = config.onChange /= Nothing
    , filtering = String.trim state.query /= ""
    , duplicateRoles = duplicateRoles
    , duplicatePermissions = duplicatePermissions
    , freshness = freshness
    , rowTokens = Array.fromList rowTokenList
    , columnTokens = Array.fromList columnTokenList
    , inherits = pass.inherits
    , columnCounts = pass.columns |> List.map (\yes -> { granted = yes, total = pass.shown }) |> Array.fromList
    , groupGranted = groupGranted
    , rowCodes = Array.fromList (List.reverse pass.rows)
    , columnSpan = columnSpan
    , columnsWindowed = columnsWindowed
    , changed = pass.changed
    , fingerprinted = pass.hash
    , refusals = List.concat (List.reverse pass.refusals)
    }


cellAt : Env role permission msg -> Int -> Int -> Maybe Cell
cellAt env permissionIndex roleIndex =
    Maybe.map2 (\p r -> env.lookup r.value p.value)
        (permissionAt env permissionIndex)
        (roleAt env roleIndex)


factsAt : Env role permission msg -> Int -> Int -> Maybe Facts
factsAt env permissionIndex roleIndex =
    cellAt env permissionIndex roleIndex |> Maybe.map factsOf


grantedAt : Env role permission msg -> Int -> Int -> Maybe Bool
grantedAt env permissionIndex roleIndex =
    factsAt env permissionIndex roleIndex |> Maybe.map (\facts -> accessGranted facts.access)


savedAt : Env role permission msg -> Int -> Int -> Maybe Cell
savedAt env permissionIndex roleIndex =
    Maybe.map3 (\savedCell p r -> savedCell r.value p.value)
        env.config.saved
        (permissionAt env permissionIndex)
        (roleAt env roleIndex)


isChanged : Env role permission msg -> Int -> Int -> Bool
isChanged env permissionIndex roleIndex =
    case ( cellAt env permissionIndex roleIndex, savedAt env permissionIndex roleIndex ) of
        ( Just now, Just before ) ->
            not (sameCell now before)

        _ ->
            False


changedCount : Env role permission msg -> Int
changedCount env =
    env.changed


roleAt : Env role permission msg -> Int -> Maybe (RoleInfo role)
roleAt env index =
    Array.get index env.roles


permissionAt : Env role permission msg -> Int -> Maybe (PermissionInfo permission)
permissionAt env index =
    Array.get index env.permissions


{-| Whether each cell that a header checkbox looks at is granted, in the order of the permissions or
of the roles.
-}
columnCells : Env role permission msg -> Int -> List Bool
columnCells env roleIndex =
    env.layout.matches
        |> List.filterMap (\p -> grantedAt env p roleIndex)


rowCells : Env role permission msg -> Int -> List Bool
rowCells env permissionIndex =
    env.roles
        |> Array.toList
        |> List.filter (\r -> r.locked == Nothing)
        |> List.filterMap (\r -> grantedAt env permissionIndex r.index)


{-| One cell that a click, a key or a header checkbox asks to change, by its place in the
matrix: the permission, the role and the own access it should have.
-}
type alias Edit =
    { permission : Int
    , role : Int
    , access : Maybe Access
    }


toChange : Env role permission msg -> Edit -> Maybe (Change role permission)
toChange env edit =
    Maybe.map2 (\info r -> Change { role = r.value, permission = info.value, access = edit.access })
        (permissionAt env edit.permission)
        (roleAt env edit.role)


{-| What an application is asked to change when a role's checkbox says `yes`.
-}
columnEdits : Env role permission msg -> Int -> Bool -> List Edit
columnEdits env roleIndex yes =
    case roleAt env roleIndex of
        Just r ->
            if r.locked /= Nothing then
                []

            else
                env.layout.matches
                    |> List.filterMap
                        (\p ->
                            case cellAt env p roleIndex of
                                Just theCell ->
                                    if cellGranted theCell == yes then
                                        Nothing

                                    else
                                        Just { permission = p, role = roleIndex, access = ownFor (fromBool yes) theCell }

                                Nothing ->
                                    Nothing
                        )

        Nothing ->
            []


rowEdits : Env role permission msg -> Int -> Bool -> List Edit
rowEdits env permissionIndex yes =
    env.roles
        |> Array.toList
        |> List.filter (\r -> r.locked == Nothing)
        |> List.filterMap
            (\r ->
                case cellAt env permissionIndex r.index of
                    Just theCell ->
                        if cellGranted theCell == yes then
                            Nothing

                        else
                            Just { permission = permissionIndex, role = r.index, access = ownFor (fromBool yes) theCell }

                    Nothing ->
                        Nothing
            )


columnChanges : Env role permission msg -> Int -> Bool -> List (Change role permission)
columnChanges env roleIndex yes =
    List.filterMap (toChange env) (columnEdits env roleIndex yes)


rowChanges : Env role permission msg -> Int -> Bool -> List (Change role permission)
rowChanges env permissionIndex yes =
    List.filterMap (toChange env) (rowEdits env permissionIndex yes)


{-| What these edits lead to: how many changes are unsaved once they are made, the way the
count above the grid will say it, and the fingerprint of the matrix they make. `Nothing`
without `saved`.
-}
unsavedAfter : Env role permission msg -> List Edit -> Maybe Unsaved
unsavedAfter env edits =
    case env.config.saved of
        Nothing ->
            Nothing

        Just _ ->
            let
                one yes =
                    if yes then
                        1

                    else
                        0

                asked =
                    List.foldl (\edit -> Dict.insert ( edit.permission, edit.role ) edit.access) Dict.empty edits
            in
            Just
                { -- the fingerprint now, with the part of each asked cell replaced
                  matrix =
                    Dict.foldl
                        (\( p, r ) access hash ->
                            case cellAt env p r of
                                Just (Cell now) ->
                                    modBy hashPrime (hash + (accessCode access - accessCode now.own) * hashWeight p r)

                                Nothing ->
                                    hash
                        )
                        (fingerprintNow env)
                        asked
                , count =
                    List.foldl
                        (\edit total ->
                            let
                                will =
                                    case savedAt env edit.permission edit.role of
                                        Just (Cell before) ->
                                            edit.access /= before.own

                                        Nothing ->
                                            False
                            in
                            total + one will - one (isChanged env edit.permission edit.role)
                        )
                        (changedCount env)
                        edits
                }


{-| The fingerprint of the own access of every cell: a number that is the same for the same
own access in every place, and almost surely different otherwise. It is a sum of a part per
cell (`accessCode` times `hashWeight` of the place), so the order of the pass does not matter
and the fingerprint after a few edits is the one now with their parts replaced. Worked out in
`prepare` while an action is announced, and here otherwise (when an event needs it).
-}
fingerprintNow : Env role permission msg -> Int
fingerprintNow env =
    if env.state.acted /= Nothing then
        env.fingerprinted

    else
        Array.foldl
            (\r hash ->
                Array.foldl
                    (\p h ->
                        let
                            (Cell c) =
                                env.lookup r.value p.value
                        in
                        modBy hashPrime (h + accessCode c.own * hashWeight p.index r.index)
                    )
                    hash
                    env.permissions
            )
            0
            env.roles


accessCode : Maybe Access -> Int
accessCode access =
    case access of
        Nothing ->
            1

        Just AccessGranted ->
            2

        Just AccessDenied ->
            3


{-| The matrix.

    PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange CellsChanged ] model.access (toMatrix grants)

-}
view : (Msg -> msg) -> List (Attribute role permission msg) -> State -> Matrix role permission -> Html msg
view toMsg attributes state theMatrix =
    viewMatrix toMsg (configure attributes) state Freshness.Fresh theMatrix


{-| The same for a matrix that comes from the backend. `Loaded` shows the matrix, `Failed`
shows the problem with a "Try again" button (`onRetry`), and `NotAsked` and `Loading` show a
skeleton of a grid. `Kept` shows the matrix it keeps, editable as `Loaded`: dimmed and
`aria-busy` while it is refreshed, and with "Old data from 14:05" and a retry above the grid
when the last refresh failed. The frame of the matrix has the id of `init` in every state.

    PermissionMatrix.viewRemote MatrixMsg [ PermissionMatrix.onRetry Reload ] model.access (Remote.map toMatrix model.grants)

-}
viewRemote : (Msg -> msg) -> List (Attribute role permission msg) -> State -> Remote (Matrix role permission) -> Html msg
viewRemote toMsg attributes state data =
    let
        config =
            configure attributes

        t =
            texts config.locale

        ( settled, freshness ) =
            Freshness.settle data
    in
    case settled of
        Remote.Loaded theMatrix ->
            viewMatrix toMsg config state freshness theMatrix

        Remote.Failed problem ->
            frame config
                state
                { modifiers = [ "klar-permissions--failed" ]
                , freshness = freshness
                , spoken =
                    if Remote.isRefreshing settled then
                        t.loading

                    else
                        Remote.title config.locale problem
                }
                [ ErrorState.view
                    (List.filterMap identity
                        [ Just ErrorState.compact
                        , Just ErrorStateSetup.silent
                        , Just (ErrorState.settings config.settings)
                        , Maybe.map ErrorState.onRetry config.onRetry
                        ]
                    )
                    problem
                ]

        _ ->
            frame config
                state
                { modifiers = [ "klar-permissions--skeleton" ], freshness = freshness, spoken = t.loading }
                (Html.div [ Internal.cls [ "klar-permissions__skeleton-row", "klar-permissions__skeleton-row--head" ], Attr.attribute "aria-hidden" "true" ]
                    (Skeleton.line 40 :: List.map (\_ -> Skeleton.line 60) (List.range 1 4))
                    :: List.map
                        (\width ->
                            Html.div [ Internal.cls [ "klar-permissions__skeleton-row" ], Attr.attribute "aria-hidden" "true" ]
                                (Skeleton.line width :: List.map (\_ -> Skeleton.circle 18) (List.range 1 4))
                        )
                        [ 55, 70, 45, 60, 50, 65 ]
                )


{-| The frame of the matrix, the same element in every state: it carries the id of `init`
and can take focus (`tabindex` -1), so `Klar.focus` finds the matrix while it loads, after
a failure and once it is there, and the focus stays where it is when the state changes. It is
a group named like the grid, so a screen reader says where the focus landed.
-}
frame :
    Config role permission msg
    -> State
    -> { modifiers : List String, freshness : Freshness, spoken : String }
    -> List (Html msg)
    -> Html msg
frame config (State state) options children =
    let
        waiting =
            List.member "klar-permissions--skeleton" options.modifiers
    in
    Html.div
        [ Internal.cls
            ("klar-permissions"
                :: (case config.density of
                        Just chosen ->
                            "klar-permissions--" ++ Internal.densitySuffix chosen

                        Nothing ->
                            ""
                   )
                :: Freshness.className options.freshness
                :: options.modifiers
            )
        , Attr.id state.id
        , Attr.tabindex -1

        -- a place the focus can be sent to has a name, in every state
        , Attr.attribute "role" "group"
        , Attr.attribute "aria-label" (Maybe.withDefault (texts config.locale).gridLabel config.label)
        , if waiting then
            Attr.attribute "aria-busy" "true"

          else
            Freshness.busyAttr options.freshness
        ]
        -- The one live region, first in every state: it says "Loading", the failure, and what
        -- changed in the grid, so what it says is announced as a change of its text.
        (Html.div
            [ Internal.cls [ "klar-sr-only" ]
            , Attr.attribute "role" "status"
            , Attr.attribute "aria-live" "polite"
            ]
            [ Html.text options.spoken ]
            :: children
        )


viewMatrix : (Msg -> msg) -> Config role permission msg -> State -> Freshness -> Matrix role permission -> Html msg
viewMatrix toMsg config ((State state) as wrapped) freshness theMatrix =
    let
        env =
            prepare toMsg config state freshness theMatrix

        t =
            env.t

        notice =
            -- klar-rules: verified placed at the same position in every state
            Freshness.notice { locale = config.locale, settings = config.settings, onRetry = config.onRetry, inline = False } freshness

        readonly =
            if env.editable then
                ""

            else
                "klar-permissions--readonly"
    in
    if Array.isEmpty env.roles then
        frame config
            wrapped
            { modifiers = [ "klar-permissions--empty", readonly ], freshness = freshness, spoken = "" }
            [ notice, EmptyState.view [ EmptyState.compact, EmptyState.icon Icon.users, EmptyState.title t.noRoles ] ]

    else if Array.isEmpty env.permissions then
        frame config
            wrapped
            { modifiers = [ "klar-permissions--empty", readonly ], freshness = freshness, spoken = "" }
            [ notice, EmptyState.view [ EmptyState.compact, EmptyState.icon Icon.shieldCheck, EmptyState.title t.noPermissions ] ]

    else
        frame config
            wrapped
            { modifiers = [ readonly ], freshness = freshness, spoken = liveText env }
            [ viewToolbar env
            , viewBody env
            , viewNotes env

            -- what the keys do, the description of an editable grid
            , Internal.viewIf env.editable
                (Html.span [ Internal.cls [ "klar-sr-only" ], Attr.id (howId env) ]
                    [ Html.text
                        (if env.inherits then
                            t.howToChange ++ " " ++ t.howToInheritAgain

                         else
                            t.howToChange
                        )
                    ]
                )
            ]


howId : Env role permission msg -> String
howId env =
    env.state.id ++ "/how"



-- TOOLBAR AND NOTES


viewToolbar : Env role permission msg -> Html msg
viewToolbar env =
    let
        t =
            env.t

        count =
            changedCount env

        hasSaved =
            env.config.saved /= Nothing
    in
    Html.div [ Internal.cls [ "klar-permissions__toolbar" ] ]
        [ Html.div [ Internal.cls [ "klar-permissions__filter" ] ]
            [ TextInput.view
                [ TextInput.id (env.state.id ++ "-filter")
                , TextInput.label t.filterLabel
                , TextInput.labelHidden
                , TextInput.search
                , TextInput.clearable
                , TextInput.size Small
                , TextInput.placeholder t.filterPlaceholder
                , TextInput.value env.state.query
                , TextInput.onInput (\text -> env.toMsg (QueryChanged text))
                , TextInput.settings env.config.settings
                ]
            ]
        , if hasSaved then
            Html.span
                [ Internal.cls
                    [ "klar-permissions__changes"
                    , if count > 0 then
                        "klar-permissions__changes--some"

                      else
                        ""
                    ]
                ]
                (if count > 0 then
                    [ Html.span [ Internal.cls [ "klar-permissions__dot" ], Attr.attribute "aria-hidden" "true" ] []
                    , Html.text (t.changes count)
                    ]

                 else
                    []
                )

          else
            Html.text ""

        -- always in this place, so that the buttons after it keep their focus when it comes and goes
        , -- klar-rules: verified always in this place in the toolbar
          Freshness.notice
            { locale = env.config.locale, settings = env.config.settings, onRetry = env.config.onRetry, inline = True }
            env.freshness
        , Internal.viewIf (not (List.isEmpty env.config.actions))
            (Html.div [ Internal.cls [ "klar-permissions__actions" ] ] env.config.actions)
        ]


viewNotes : Env role permission msg -> Html msg
viewNotes env =
    let
        t =
            env.t

        lockedRoles =
            env.roles |> Array.toList |> List.filterMap (\r -> Maybe.map (\reason -> ( r, reason )) r.locked)

        shown =
            List.length (List.filter isPermissionRow env.layout.rows)

        countNote =
            if env.layout.truncated then
                Just (t.cut shown (shown + env.layout.cutRows))

            else if env.filtering then
                Just (t.matchCount (List.length env.layout.matches) env.layout.total)

            else
                Nothing

        hasDuplicates =
            env.duplicateRoles > 0 || env.duplicatePermissions > 0
    in
    if countNote == Nothing && List.isEmpty lockedRoles && not hasDuplicates && List.isEmpty env.refusals then
        Html.text ""

    else
        Html.div [ Internal.cls [ "klar-permissions__notes" ] ]
            [ Internal.viewIf hasDuplicates
                (Html.p [ Internal.cls [ "klar-permissions__note", "klar-permissions__note--warning" ] ]
                    [ Icon.sized Icon.Small Icon.warning
                    , Html.span [] [ Html.text (t.duplicates env.duplicateRoles env.duplicatePermissions) ]
                    ]
                )
            , case countNote of
                Just text ->
                    Html.p [ Internal.cls [ "klar-permissions__note" ] ] [ Html.text text ]

                Nothing ->
                    Html.text ""
            , Internal.viewIf (not (List.isEmpty lockedRoles))
                (Html.ul [ Internal.cls [ "klar-permissions__locked-list" ], Attr.attribute "role" "list" ]
                    (List.map
                        (\( r, reason ) ->
                            Html.li [ Attr.id r.reasonId ]
                                [ Icon.sized Icon.ExtraSmall Icon.lock
                                , Html.text (t.lockedNote r.label reason)
                                ]
                        )
                        lockedRoles
                    )
                )

            -- every refused cell, also one that is filtered out, folded or scrolled away
            , if List.isEmpty env.refusals then
                Html.text ""

              else
                Lazy.lazy2 drawRefusals
                    t
                    (env.refusals
                        |> List.map (\refusal -> escapeCode refusal.id ++ separator ++ escapeCode refusal.names ++ separator ++ escapeCode refusal.reason)
                        |> String.join separator
                    )
            ]


{-| The refused changes under the grid, from plain values so that `Html.Lazy` skips them when
none changed (an arrow key does not draw them again): each refusal as its id, its names and its
reason. The first `refusalLines` are written out; the others are counted in one line and kept,
hidden, because their cells are described by them (a description may name a hidden element).
-}
drawRefusals : Texts -> String -> Html msg
drawRefusals t code =
    let
        go parts acc =
            case parts of
                refusalId :: names :: reason :: rest ->
                    go rest (( refusalId, names, reason ) :: acc)

                _ ->
                    List.reverse acc

        all =
            go (String.split separator code) []

        hiddenCount =
            List.length all - refusalLines

        line visible ( refusalId, names, reason ) =
            -- the id is on the reason alone: it describes a cell that already says its names
            Html.li [ Internal.attrIf (not visible) (Attr.hidden True) ]
                [ Icon.sized Icon.ExtraSmall Icon.warning
                , Html.span []
                    [ Html.text (t.refusedNote names)
                    , Html.span [ Attr.id refusalId ] [ Html.text reason ]
                    ]
                ]
    in
    Html.ul [ Internal.cls [ "klar-permissions__refused-list" ], Attr.attribute "role" "list" ]
        (List.indexedMap (\index refusal -> line (index < refusalLines) refusal) all
            ++ (if hiddenCount > 0 then
                    [ Html.li [ Internal.cls [ "klar-permissions__refused-more" ] ] [ Html.text (t.refusedMore hiddenCount) ] ]

                else
                    []
               )
        )


isPermissionRow : Grid.Row -> Bool
isPermissionRow row =
    case row of
        Grid.PermissionRow _ ->
            True

        Grid.GroupRow _ _ ->
            False


{-| The id of the reason a role is locked, from the id of the matrix and the token of the role's
column ("r" and the key percent-encoded): the id of the matrix, "/reason/" and the key
percent-encoded.
-}
reasonIdOf : String -> String -> String
reasonIdOf id roleToken =
    id ++ "/reason/" ++ String.dropLeft 1 roleToken


{-| The id of the reason a cell's change was refused, from the id of the matrix, the token of
the permission's row and the token of the role's column: the DOM id of the cell followed by
"/refused", so a drawn cell finds it from its own id.
-}
refusalIdOf : String -> String -> String -> String
refusalIdOf id rowToken roleToken =
    id ++ "/" ++ rowToken ++ "/" ++ roleToken ++ refusalIdSuffix


refusalIdSuffix : String
refusalIdSuffix =
    "/refused"



-- THE GRID


viewBody : Env role permission msg -> Html msg
viewBody env =
    if List.isEmpty env.layout.rows then
        EmptyState.view
            [ EmptyState.compact
            , EmptyState.icon Icon.search
            , EmptyState.title (env.t.noMatch (String.trim env.state.query))
            ]

    else
        Html.div
            [ Internal.cls
                [ "klar-permissions__scroll"
                , if env.window == Nothing then
                    ""

                  else
                    "klar-permissions__scroll--virtual"
                ]
            , Attr.id (scrollDomId env.state.id)
            , Internal.styleVars
                (( "--klar-pm-cols", String.fromInt (Array.length env.roles) )
                    :: (case ( env.window, env.config.maxHeight ) of
                            ( Just w, _ ) ->
                                [ ( "height", Internal.px w.height ), ( "--_row-h", Internal.px w.rowHeight ) ]

                            ( Nothing, Just pixels ) ->
                                [ ( "max-height", Internal.px pixels ) ]

                            ( Nothing, Nothing ) ->
                                []
                       )
                )
            , Internal.attrIf (env.window /= Nothing || env.columnsWindowed)
                (Event.on "scroll" (Decode.map env.toMsg (scrollDecoder env)))
            , Event.on "focusin" (Decode.map env.toMsg (focusinDecoder env))
            , Event.on "click" (Decode.map env.toMsg (clickDecoder env))
            , Event.on "change" (Decode.map env.toMsg (changeDecoder env))
            , Event.preventDefaultOn "keydown" (Decode.map (Tuple.mapFirst env.toMsg) (keyDecoder env))
            ]
            [ viewTable env ]


viewTable : Env role permission msg -> Html msg
viewTable env =
    Html.table
        ([ Internal.cls [ "klar-permissions__grid" ]
         , Attr.attribute "role" "grid"
         , Attr.attribute "aria-label" (Maybe.withDefault env.t.gridLabel env.config.label)
         , Attr.attribute "aria-rowcount" (String.fromInt (Array.length env.rows))
         , Attr.attribute "aria-colcount" (String.fromInt (Array.length env.columns))
         , Internal.attrIf (not env.editable) (Attr.attribute "aria-readonly" "true")
         , Internal.attrIf env.editable (Attr.attribute "aria-describedby" (howId env))
         ]
            ++ (case env.config.onChange of
                    Just toMsg ->
                        [ Event.on "click" (cellClickDecoder env toMsg)
                        , Event.preventDefaultOn "keydown" (cellKeyDecoder env toMsg)
                        ]

                    Nothing ->
                        []
               )
        )
        (Lazy.lazy viewColumns (Array.length env.roles)
            :: Html.thead [ Attr.attribute "role" "rowgroup" ] [ viewHeaderRow env ]
            :: (case env.window of
                    Nothing ->
                        [ Keyed.node "tbody"
                            [ Attr.attribute "role" "rowgroup" ]
                            (List.indexedMap (\index row -> viewRow env (index + 1) row) env.layout.rows)
                        ]

                    Just _ ->
                        [ Keyed.node "tbody" [ Attr.attribute "role" "rowgroup" ] (viewWindow env) ]
               )
        )


{-| The rows of a `virtual` matrix: every row of the body has its element, with the same key,
in the same place, whether or not it is drawn; a row that is not drawn is an empty row of
the same height (`klar-permissions__spacer`, hidden from screen readers). So a scroll never
moves an element: a keyed list moves the rows that stay when many rows come and go at once,
and moving an element takes the focus out of it. Scrolling fills the rows that come into the
window and empties the ones that leave it; the row of the tab stop is always filled, so the
focus stays in it, and a click or a focus in another row changes no element but the cells.
There are at most as many rows as the cap of the layout (500 permissions and their groups),
and an empty row is drawn with `Html.Lazy`, so the rows that are not drawn cost little.
-}
viewWindow : Env role permission msg -> List ( String, Html msg )
viewWindow env =
    let
        columns =
            Array.length env.columns

        -- One walk over the rows with the ranges that are drawn (in order, at most two):
        -- a row costs a comparison with the head of the ranges, not a scan of all of them.
        walk index ranges rows acc =
            case rows of
                [] ->
                    List.reverse acc

                row :: rest ->
                    case ranges of
                        ( from, to ) :: later ->
                            if index >= to then
                                walk index later rows acc

                            else if index >= from then
                                walk (index + 1) ranges rest (viewRow env (index + 1) row :: acc)

                            else
                                walk (index + 1) ranges rest (( rowKeyOf env (index + 1) row, Lazy.lazy emptyRow columns ) :: acc)

                        [] ->
                            walk (index + 1) ranges rest (( rowKeyOf env (index + 1) row, Lazy.lazy emptyRow columns ) :: acc)
    in
    walk 0 env.drawn env.layout.rows []


{-| A row that is not drawn: as high as a row, with one cell that spans it (a row with no
cell may have no height).
-}
emptyRow : Int -> Html msg
emptyRow columns =
    Html.tr [ Internal.cls [ "klar-permissions__row", "klar-permissions__spacer" ], Attr.attribute "aria-hidden" "true" ]
        [ Html.td [ Attr.colspan columns ] [] ]


viewColumns : Int -> Html msg
viewColumns count =
    Html.colgroup []
        (Html.col [ Internal.cls [ "klar-permissions__col-label" ] ] []
            :: List.repeat count (Html.col [ Internal.cls [ "klar-permissions__col-role" ] ] [])
        )


viewHeaderRow : Env role permission msg -> Html msg
viewHeaderRow env =
    Html.tr [ Attr.attribute "role" "row", Attr.attribute "aria-rowindex" "1", Internal.cls [ "klar-permissions__row", "klar-permissions__row--head" ] ]
        (Html.th
            [ Internal.cls [ "klar-permissions__th", "klar-permissions__th--corner" ]
            , Attr.attribute "role" "columnheader"
            , Attr.scope "col"
            , Attr.attribute "aria-colindex" "1"
            ]
            [ Html.text env.t.corner ]
            :: (let
                    shown =
                        headerShown env

                    prefix =
                        rowPrefix env 0
                in
                List.map
                    (\r ->
                        if columnDrawn env.columnSpan r.index then
                            viewRoleHeader env shown prefix r

                        else
                            blankHeader
                    )
                    env.roleList
               )
        )


{-| The header of a role column outside the window of columns: an empty sticky header cell
in its place, hidden from screen readers (the drawn cells carry `aria-colindex`). The same
element each time, so the diff skips it.
-}
blankHeader : Html msg
blankHeader =
    Html.th [ Internal.cls [ "klar-permissions__th", "klar-permissions__th--role" ], Attr.attribute "aria-hidden" "true" ] []


{-| A cell outside the window of columns, in a permission row.
-}
blankCell : Html msg
blankCell =
    Html.td [ Internal.cls [ "klar-permissions__cell" ], Attr.attribute "aria-hidden" "true" ] []


{-| A cell outside the window of columns, in a group row.
-}
blankSummary : Html msg
blankSummary =
    Html.td [ Internal.cls [ "klar-permissions__cell", "klar-permissions__cell--summary" ], Attr.attribute "aria-hidden" "true" ] []


{-| How many permissions the checkbox of a role's header grants when it is checked: -1 for
all of them, else the number the filter shows.
-}
headerShown : Env role permission msg -> Int
headerShown env =
    let
        shownCount =
            List.length env.layout.matches
    in
    if env.filtering && shownCount < env.layout.total then
        shownCount

    else
        -1


viewRoleHeader : Env role permission msg -> Int -> String -> RoleInfo role -> Html msg
viewRoleHeader env shown prefix r =
    let
        column =
            r.index + 1

        counts =
            Array.get r.index env.columnCounts |> Maybe.withDefault { granted = 0, total = 0 }

        hasCheckbox =
            case ( env.config.onChange, r.locked, Grid.shouldGrantCounts counts ) of
                ( Just _, Nothing, Just _ ) ->
                    True

                _ ->
                    False

        flags =
            bitOf hasCheckbox
                * headHasCheckbox
                + bitOf (hasCheckbox && Grid.summarizeCounts counts == Grid.AllGranted)
                * headAllGranted
                + bitOf (hasCheckbox && Grid.summarizeCounts counts == Grid.SomeGranted)
                * headSomeGranted
                + bitOf (env.stop == ( 0, column ))
                * headStop

        -- the checkbox says only whether it was checked: the changes are worked out here,
        -- outside the lazy header, so the header itself depends on plain values alone
        checked yes =
            case env.config.onChange of
                Just toMsg ->
                    toMsg (columnChanges env r.index yes)

                Nothing ->
                    env.toMsg Noop
    in
    Html.map checked (Lazy.lazy8 drawRoleHeader env.t prefix r.token r.label r.reasonId column flags shown)


{-| The header of a role, from plain values, so that `Html.Lazy` skips it when nothing in it
changed (a key that moves the focus in the body draws no header again): the texts, the start
of the DOM ids of the header row, the token of the role's column, its name, the id of the
reason it is locked ("" when it is not), its column, its flags as bits and how many
permissions its checkbox grants (-1 for all, see `headerShown`).
-}
drawRoleHeader : Texts -> String -> String -> String -> String -> Int -> Int -> Int -> Html Bool
drawRoleHeader t prefix token label reasonId column flags shown =
    let
        hasCheckbox =
            hasFlag headHasCheckbox flags

        isLocked =
            reasonId /= ""

        domId =
            prefix ++ "/" ++ token

        tabIndex =
            if hasFlag headStop flags then
                0

            else
                -1

        checkbox =
            if hasCheckbox then
                Just
                    (Checkbox.view
                        [ Checkbox.ariaLabel
                            (if shown >= 0 then
                                t.grantShownRole shown label

                             else
                                t.grantAllRole label
                            )
                        , Checkbox.size Small
                        , Checkbox.checked (hasFlag headAllGranted flags)
                        , Checkbox.indeterminate (hasFlag headSomeGranted flags)
                        , Checkbox.id domId
                        , Checkbox.tabIndex tabIndex
                        , Checkbox.onCheck identity
                        ]
                    )

            else
                Nothing
    in
    Html.th
        ([ Internal.cls
            [ "klar-permissions__th"
            , "klar-permissions__th--role"
            , if isLocked then
                "klar-permissions__th--locked"

              else
                ""
            ]
         , Attr.attribute "role" "columnheader"
         , Attr.scope "col"

         -- the name of the column is the role: the checkbox in it has a name of its own
         , Internal.attrIf hasCheckbox (Attr.attribute "aria-label" label)
         , Internal.attrIf isLocked (Attr.attribute "aria-describedby" reasonId)
         ]
            ++ (if hasCheckbox then
                    placeOf 0 column

                else
                    placeOf 0 column ++ [ Attr.id domId, Attr.tabindex tabIndex ]
               )
        )
        [ Internal.viewMaybe identity checkbox
        , Html.span [ Internal.cls [ "klar-permissions__name" ], Attr.title label ] [ Html.text label ]
        , Internal.viewIf isLocked (Html.span [ Internal.cls [ "klar-permissions__lock" ] ] [ Icon.sized Icon.ExtraSmall Icon.lock ])
        ]


viewRow : Env role permission msg -> Int -> Grid.Row -> ( String, Html msg )
viewRow env rowNumber row =
    ( rowKeyOf env rowNumber row
    , case row of
        Grid.GroupRow name members ->
            viewGroupRow env rowNumber name members

        Grid.PermissionRow index ->
            case permissionAt env index of
                Just info ->
                    viewPermissionRow env rowNumber info

                Nothing ->
                    Html.text ""
    )


{-| The key of a row of the body in the keyed list of rows.
-}
rowKeyOf : Env role permission msg -> Int -> Grid.Row -> String
rowKeyOf env rowNumber row =
    case row of
        Grid.GroupRow name _ ->
            "g" ++ name

        Grid.PermissionRow index ->
            case permissionAt env index of
                Just info ->
                    "p" ++ info.key

                Nothing ->
                    "x" ++ String.fromInt rowNumber


viewGroupRow : Env role permission msg -> Int -> String -> List Int -> Html msg
viewGroupRow env rowNumber name members =
    let
        open =
            env.filtering || not (Set.member name env.state.collapsed)

        total =
            List.length members

        -- how many of the members each drawn role is granted, in the order of the roles
        -- (counted in `prepare`, in the one pass over the cells)
        grantedCounts =
            case Dict.get name env.groupGranted of
                Just counts ->
                    if env.columnsWindowed then
                        List.map2 Tuple.pair env.roleList counts
                            |> List.filterMap
                                (\( r, count ) ->
                                    if columnDrawn env.columnSpan r.index then
                                        Just count

                                    else
                                        Nothing
                                )

                    else
                        counts

                Nothing ->
                    []
    in
    Lazy.lazy8 drawGroupRow
        env.t
        env.rolesCode
        (rowPrefix env rowNumber)
        name
        rowNumber
        (total * 2 + bitOf open)
        (stopColumnIn env rowNumber)
        (grantedCounts |> List.map String.fromInt |> String.join ",")


{-| A group row, from plain values, so that `Html.Lazy` skips it when nothing in it changed:
the texts, the roles as `rolesCode` writes them, the start of the DOM ids of the row, the name
of the group, the row number, the number of members times two plus one when the group is open,
the column of the tab stop in this row (-1 when it is in another row) and how many members each
role is granted, joined with commas.
-}
drawGroupRow : Texts -> String -> String -> String -> Int -> Int -> Int -> String -> Html msg
drawGroupRow t codedRoles prefix name rowNumber packed stopColumn grantedCode =
    let
        total =
            packed // 2

        open =
            modBy 2 packed == 1

        expanded =
            if open then
                "true"

            else
                "false"

        summary r yes =
            Html.td
                (Internal.cls [ "klar-permissions__cell", "klar-permissions__cell--summary" ]
                    :: Attr.attribute "role" "gridcell"
                    :: Attr.attribute "aria-label" (t.groupSummary name (roleLabel r) yes total)
                    :: Attr.attribute "aria-expanded" expanded
                    :: stopAttrsAt prefix r.idSuffix rowNumber r.column stopColumn
                )
                [ Html.span [ Internal.cls [ "klar-permissions__content", "klar-tabular" ] ]
                    [ Html.text (String.fromInt yes ++ "/" ++ String.fromInt total) ]
                ]

        counts =
            grantedCode
                |> String.split ","
                |> List.map (\text -> String.toInt text |> Maybe.withDefault 0)

        coded =
            decodeRoles codedRoles
    in
    Html.tr
        [ Attr.attribute "role" "row"
        , Attr.attribute "aria-rowindex" (String.fromInt (rowNumber + 1))
        , Internal.cls [ "klar-permissions__row", "klar-permissions__row--group" ]
        ]
        (Lazy.lazy6 drawGroupLabel t prefix name rowNumber packed (labelStop stopColumn)
            :: placeColumns coded.count blankSummary summary coded.roles counts
        )


{-| The label cell of a group row (its name, its chevron and how many members it has), with
`Html.Lazy` of its own, as `drawPermissionHeader`. `stopColumn` is `labelStop` of the row's stop.
-}
drawGroupLabel : Texts -> String -> String -> Int -> Int -> Int -> Html msg
drawGroupLabel t prefix name rowNumber packed stopColumn =
    let
        total =
            packed // 2

        open =
            modBy 2 packed == 1

        expanded =
            if open then
                "true"

            else
                "false"
    in
    Html.th
        (Internal.cls [ "klar-permissions__th", "klar-permissions__th--group" ]
            :: Attr.attribute "role" "rowheader"
            :: Attr.scope "row"
            :: Attr.attribute "aria-expanded" expanded
            :: Attr.attribute "aria-label" (t.groupName name total)
            :: stopAttrsAt prefix labelIdSuffix rowNumber 0 stopColumn
        )
        [ Html.span [ Internal.cls [ "klar-permissions__chevron" ], Attr.attribute "aria-hidden" "true" ]
            [ Icon.sized Icon.Small
                (if open then
                    Icon.chevronDown

                 else
                    Icon.chevronRight
                )
            ]
        , Html.span [ Internal.cls [ "klar-permissions__content", "klar-permissions__group-name" ] ] [ Html.text name ]
        , Html.span [ Internal.cls [ "klar-permissions__content", "klar-permissions__count", "klar-tabular" ] ] [ Html.text (String.fromInt total) ]
        ]


viewPermissionRow : Env role permission msg -> Int -> PermissionInfo permission -> Html msg
viewPermissionRow env rowNumber info =
    let
        -- written out in `prepare`, in the one pass over the cells
        coded =
            Array.get info.index env.rowCodes |> Maybe.withDefault { code = "", counts = { granted = 0, total = 0 } }

        counts =
            coded.counts

        rowFlags =
            bitOf (info.group /= Nothing)
                * rowIndented
                + (case ( env.config.onChange, Grid.shouldGrantCounts counts ) of
                    ( Just _, Just _ ) ->
                        rowHasCheckbox
                            + bitOf (Grid.summarizeCounts counts == Grid.AllGranted)
                            * rowAllGranted
                            + bitOf (Grid.summarizeCounts counts == Grid.SomeGranted)
                            * rowSomeGranted

                    _ ->
                        0
                  )

        -- the checkbox of the row says only whether it was checked: the changes are worked out
        -- here, outside the lazy row, so the row itself depends on plain values alone
        checked yes =
            case env.config.onChange of
                Just toMsg ->
                    toMsg (rowChanges env info.index yes)

                Nothing ->
                    env.toMsg Noop
    in
    Html.map checked
        (Lazy.lazy8 drawPermissionRow
            env.t
            env.rolesCode
            (rowPrefix env rowNumber)
            info.label
            rowNumber
            rowFlags
            (stopColumnIn env rowNumber)
            coded.code
        )


{-| A permission row, from plain values, so that `Html.Lazy` skips it when nothing in it
changed (a key that moves the focus draws the one or two rows it touches, not every row): the
texts, the roles as `rolesCode` writes them, the start of the DOM ids of the row, the name of
the permission, the row number, the facts of the row as bits, the column of the tab stop in
this row (-1 when it is in another row) and the cells as the pass of `prepare` writes them: for
each drawn role a character for its flags (all but the tab stop), then where it inherits from.
Each cell is drawn with `Html.Lazy` again, so a row that is drawn again draws only the cells
that changed; a role column outside the window of columns is an empty cell (`blankCell`).
-}
drawPermissionRow : Texts -> String -> String -> String -> Int -> Int -> Int -> String -> Html Bool
drawPermissionRow t codedRoles prefix label rowNumber rowFlags stopColumn codedCells =
    let
        drawOne r segment =
            let
                column =
                    r.column

                ( flags, source ) =
                    case String.uncons segment of
                        Just ( first, rest ) ->
                            ( Char.toCode first - codeBase, rest )

                        Nothing ->
                            ( 0, "" )
            in
            Lazy.lazy8 drawCell
                t
                (prefix ++ r.idSuffix)
                rowNumber
                column
                (r.labelPrefix ++ label)
                (flags + bitOf (column == stopColumn) * flagStop)
                source
                r.reasonId

        coded =
            decodeRoles codedRoles
    in
    Html.tr [ Attr.attribute "role" "row", Attr.attribute "aria-rowindex" (String.fromInt (rowNumber + 1)), Internal.cls [ "klar-permissions__row" ] ]
        (Lazy.lazy6 drawPermissionHeader t prefix label rowNumber rowFlags (labelStop stopColumn)
            :: placeColumns coded.count blankCell drawOne coded.roles (String.split separator codedCells)
        )


{-| The column of the tab stop as the label cell of a row sees it: 0 when the stop is the
label, -1 when it is elsewhere (in this row or another), so that the lazy label cell is
not drawn again when the stop moves among the cells of its row.
-}
labelStop : Int -> Int
labelStop stopColumn =
    if stopColumn == 0 then
        0

    else
        -1


{-| The label cell of a permission row (its name and the checkbox that grants it to every
role), with `Html.Lazy` of its own: when the row is drawn again because other cells changed
or the window of columns moved, the label (and its checkbox) is skipped. `stopColumn` is
`labelStop` of the row's stop.
-}
drawPermissionHeader : Texts -> String -> String -> Int -> Int -> Int -> Html Bool
drawPermissionHeader t prefix label rowNumber rowFlags stopColumn =
    let
        hasCheckbox =
            hasFlag rowHasCheckbox rowFlags

        checkbox =
            if hasCheckbox then
                Just
                    (Checkbox.view
                        [ Checkbox.ariaLabel (t.grantRowToAll label)
                        , Checkbox.size Small
                        , Checkbox.checked (hasFlag rowAllGranted rowFlags)
                        , Checkbox.indeterminate (hasFlag rowSomeGranted rowFlags)
                        , Checkbox.id (prefix ++ labelIdSuffix)
                        , Checkbox.tabIndex
                            (if stopColumn == 0 then
                                0

                             else
                                -1
                            )
                        , Checkbox.onCheck identity
                        ]
                    )

            else
                Nothing
    in
    Html.th
        (Internal.cls
            [ "klar-permissions__th"
            , "klar-permissions__th--permission"
            , if hasFlag rowIndented rowFlags then
                "klar-permissions__th--indented"

              else
                ""
            ]
            :: Attr.attribute "role" "rowheader"
            :: Attr.scope "row"
            :: Internal.attrIf hasCheckbox (Attr.attribute "aria-label" label)
            :: (if hasCheckbox then
                    placeOf rowNumber 0

                else
                    stopAttrsAt prefix labelIdSuffix rowNumber 0 stopColumn
               )
        )
        [ Internal.viewMaybe identity checkbox
        , Html.span [ Internal.cls [ "klar-permissions__name" ], Attr.title label ] [ Html.text label ]
        ]


{-| The roles as one string, which the lazy rows take and compare by value: how many role
columns there are, then for each role that is drawn its name followed by ", ", "/" followed by
its column token, the id of the reason it is locked ("" when it is not) and its column. The
parts of the name and the DOM id of a cell that come from its role are so joined once per
render, not once for every cell of every row that is drawn (see `CodedRole`). When the window
of columns moves, the code changes and the rows are drawn again.
-}
rolesCodeOf : Int -> List (RoleInfo role) -> String
rolesCodeOf count roles =
    String.fromInt count
        :: List.map (\r -> escapeCode r.label ++ ", " ++ separator ++ "/" ++ r.token ++ separator ++ escapeCode r.reasonId ++ separator ++ String.fromInt (r.index + 1)) roles
        |> String.join separator


{-| "/" and the token of the column of the labels: the end of the DOM id of a row's label.
-}
labelIdSuffix : String
labelIdSuffix =
    "/" ++ Grid.columnToken LabelKey


{-| The start of the DOM ids of the stops in a row: the id of the matrix and the row.
-}
rowPrefix : Env role permission msg -> Int -> String
rowPrefix env rowNumber =
    env.state.id ++ "/" ++ (Array.get rowNumber env.rowTokens |> Maybe.withDefault "")


{-| The column of the tab stop when it is in this row, -1 when it is not.
-}
stopColumnIn : Env role permission msg -> Int -> Int
stopColumnIn env rowNumber =
    let
        ( stopRow, stopColumn ) =
            env.stop
    in
    if stopRow == rowNumber then
        stopColumn

    else
        -1


placeOf : Int -> Int -> List (Html.Attribute msg)
placeOf row column =
    [ Attr.attribute "data-r" (String.fromInt row)
    , Attr.attribute "data-c" (String.fromInt column)
    , Attr.attribute "aria-colindex" (String.fromInt (column + 1))
    ]


{-| The attributes of a stop of a lazy row, from the start of the row's DOM ids, "/" and the
token of its column, and the column of the tab stop in the row.
-}
stopAttrsAt : String -> String -> Int -> Int -> Int -> List (Html.Attribute msg)
stopAttrsAt prefix idSuffix row column stopColumn =
    placeOf row column
        ++ [ Attr.id (prefix ++ idSuffix)
           , Attr.tabindex
                (if column == stopColumn then
                    0

                 else
                    -1
                )
           ]


{-| One cell, from its plain values: the texts, its DOM id, its place, "Role, Permission",
the facts as bits, where it inherits from ("" for nowhere) and the id of the reason of a
locked role ("" when the role is not locked).
-}
drawCell : Texts -> String -> Int -> Int -> String -> Int -> String -> String -> Html msg
drawCell t domId rowNumber column names flags segment lockReasonId =
    let
        is flag =
            hasFlag flag flags

        -- where it inherits from, then the reason a change was refused when it was
        ( sourceText, refusal ) =
            if is flagRefused then
                case String.split refusalMark segment of
                    source :: reason :: _ ->
                        ( source, Just reason )

                    _ ->
                        ( segment, Just t.refusedDefault )

            else
                ( segment, Nothing )

        describedBy =
            [ lockReasonId
            , if refusal == Nothing then
                ""

              else
                domId ++ refusalIdSuffix
            ]
                |> List.filter (\part -> part /= "")
                |> String.join " "

        accessOf yes =
            if yes then
                AccessGranted

            else
                AccessDenied

        overriding =
            is flagOverriding

        facts =
            { access = accessOf (is flagGranted)
            , own = Nothing
            , inheriting = is flagInheriting
            , overriding = overriding
            , source = Internal.nonEmpty sourceText
            , inheritedAccess =
                if overriding then
                    Just (accessOf (is flagInheritedGranted))

                else
                    Nothing
            }

        isLocked =
            is flagLocked

        changed =
            is flagChanged

        editableCell =
            is flagEditable

        -- the role has an access of its own over an inherited one, and may go back to inheriting
        canInheritAgain =
            editableCell && not isLocked && facts.overriding

        name =
            cellName t names facts isLocked changed
                ++ (if refusal == Nothing then
                        ""

                    else
                        ", " ++ t.refusedWord
                   )

        word =
            if facts.inheriting then
                Just (Maybe.withDefault t.inheritedWord facts.source)

            else if editableCell then
                Nothing

            else
                Just (t.accessTitle facts.access)

        glyph =
            case facts.access of
                AccessGranted ->
                    Icon.sized Icon.ExtraSmall Icon.check

                AccessDenied ->
                    if editableCell then
                        Html.text ""

                    else
                        Icon.sized Icon.ExtraSmall Icon.minus

        -- a cell that can change names its keys: Space and Enter, and Delete where it can inherit again
        keys =
            if editableCell && not isLocked then
                Just
                    (if canInheritAgain then
                        "Space Enter Delete Backspace"

                     else
                        "Space Enter"
                    )

            else
                Nothing
    in
    Html.td
        [ Internal.cls
            [ "klar-permissions__cell"
            , "klar-permissions__cell--" ++ accessSuffix facts.access
            , if facts.inheriting then
                "klar-permissions__cell--inherited"

              else
                ""
            , if facts.overriding then
                "klar-permissions__cell--override"

              else
                ""
            , if isLocked then
                "klar-permissions__cell--locked"

              else
                ""
            , if changed then
                "klar-permissions__cell--changed"

              else
                ""
            , if editableCell && not isLocked then
                "klar-permissions__cell--editable"

              else
                ""
            , if refusal == Nothing then
                ""

              else
                "klar-permissions__cell--refused"
            ]
        , Attr.attribute "role" "gridcell"
        , Attr.attribute "aria-label" name

        -- the cell can be focused and read, but not changed: that is "read-only", not "disabled"
        , Internal.attrIf isLocked (Attr.attribute "aria-readonly" "true")
        , Internal.attrMaybe (Attr.attribute "aria-keyshortcuts") keys
        , Internal.attrMaybe (Attr.attribute "aria-describedby") (Internal.nonEmpty describedBy)

        -- the reason under the pointer; the keyboard has it as the description, and under the grid
        , Internal.attrMaybe Attr.title refusal
        , Attr.attribute "data-r" (String.fromInt rowNumber)
        , Attr.attribute "data-c" (String.fromInt column)
        , Attr.attribute "aria-colindex" (String.fromInt (column + 1))
        , Attr.id domId
        , Attr.tabindex
            (if is flagStop then
                0

             else
                -1
            )
        ]
        [ Html.span [ Internal.cls [ "klar-permissions__content" ], Attr.attribute "aria-hidden" "true" ]
            [ Html.span [ Internal.cls [ "klar-permissions__mark" ] ] [ glyph ]
            , case word of
                Just text ->
                    Html.span [ Internal.cls [ "klar-permissions__word" ], Attr.title text ] [ Html.text text ]

                Nothing ->
                    Html.text ""
            ]
        , Internal.viewIf changed (Html.span [ Internal.cls [ "klar-permissions__dot", "klar-permissions__dot--cell" ], Attr.attribute "aria-hidden" "true" ] [])
        , Internal.viewIf (refusal /= Nothing) (Html.span [ Internal.cls [ "klar-permissions__refused-mark" ], Attr.attribute "aria-hidden" "true" ] [ Icon.sized Icon.ExtraSmall Icon.warning ])

        -- for the pointer; the keyboard has Delete and Backspace, named in aria-keyshortcuts
        , Internal.viewIf canInheritAgain
            (Html.span
                [ Internal.cls [ "klar-permissions__reset" ]
                , Attr.attribute "data-r" (String.fromInt rowNumber)
                , Attr.attribute "data-c" (String.fromInt column)
                , Attr.attribute "data-reset" "1"
                , Attr.title t.inheritAgain
                , Attr.attribute "aria-hidden" "true"
                ]
                [ Icon.sized Icon.ExtraSmall Icon.undo ]
            )
        ]


accessSuffix : Access -> String
accessSuffix access =
    case access of
        AccessGranted ->
            "granted"

        AccessDenied ->
            "denied"


{-| "Supervisor, Cancel orders, granted", with what else is true of the cell.
-}
cellName : Texts -> String -> Facts -> Bool -> Bool -> String
cellName t names facts isLocked changed =
    [ Just names
    , Just (t.access facts.access)
    , if facts.inheriting then
        Just (Maybe.withDefault t.inheritedPlain (Maybe.map t.inheritedFrom facts.source))

      else
        Nothing
    , case ( facts.overriding, facts.inheritedAccess ) of
        ( True, Just fallback ) ->
            Just (t.overrides (t.access fallback) facts.source)

        _ ->
            Nothing
    , if isLocked then
        Just t.lockedWord

      else
        Nothing
    , if changed then
        Just t.changedWord

      else
        Nothing
    ]
        |> List.filterMap identity
        |> String.join ", "



-- ANNOUNCEMENTS


{-| The one polite region of the matrix. What a person did last is said from the value the
application gives now (so a change it refused is not announced as made), followed by how many
changes are unsaved once it is made. That number is worked out when the person acts, and it is
said only while the matrix is the one the change leads to: not when the application refused
the change or has not made it yet, and not when it changed other cells too (the count above
the grid is then the one to read). A save afterwards changes only the saved values, so the
text stays and the change is not said again. The announcement is cleared after
`announcementMs`, to an empty region. Typing in the filter forgets what was done, and the
region says how many permissions match instead.
-}
liveText : Env role permission msg -> String
liveText env =
    let
        t =
            env.t
    in
    case env.state.acted of
        Just acted ->
            let
                said =
                    announcement env acted.subject

                count =
                    case acted.unsaved of
                        Just unsaved ->
                            if env.fingerprinted == unsaved.matrix then
                                Just unsaved.count

                            else
                                Nothing

                        Nothing ->
                            Nothing
            in
            case count of
                Just unsaved ->
                    if said /= "" && unsaved > 0 then
                        said ++ ". " ++ t.changes unsaved

                    else
                        said

                Nothing ->
                    said

        Nothing ->
            if not env.filtering || env.state.quiet then
                -- after an announcement the region goes quiet: the matches are said again when the filter changes
                ""

            else if List.isEmpty env.layout.matches then
                t.noMatch (String.trim env.state.query)

            else
                t.matchCount (List.length env.layout.matches) env.layout.total


{-| What a person did last, said from the value the application gives now.
-}
announcement : Env role permission msg -> Subject -> String
announcement env subject =
    let
        t =
            env.t
    in
    case subject of
        CellOf roleKey permissionKey ->
            case ( Dict.get roleKey env.roleByKey, Dict.get permissionKey env.permissionByKey ) of
                ( Just r, Just p ) ->
                    case ( roleAt env r, permissionAt env p, cellAt env p r ) of
                        ( Just roleInfo, Just permissionInfo, Just found ) ->
                            let
                                facts =
                                    factsOf found
                            in
                            t.announceCell permissionInfo.label
                                roleInfo.label
                                facts.access
                                (if facts.inheriting then
                                    Just (Maybe.withDefault t.inheritedPlain (Maybe.map t.inheritedFrom facts.source))

                                 else
                                    Nothing
                                )
                                ++ (case found of
                                        Cell foundData ->
                                            case foundData.refused of
                                                Just reason ->
                                                    -- the application refused it: say why, after what the cell still shows
                                                    ". "
                                                        ++ t.refusedSaid
                                                            (if reason == "" then
                                                                t.refusedDefault

                                                             else
                                                                reason
                                                            )

                                                Nothing ->
                                                    ""
                                   )

                        _ ->
                            ""

                _ ->
                    ""

        RoleOf roleKey ->
            case Dict.get roleKey env.roleByKey |> Maybe.andThen (roleAt env) of
                Just roleInfo ->
                    let
                        cells =
                            columnCells env roleInfo.index
                    in
                    t.announceRole roleInfo.label (List.length (List.filter identity cells)) (List.length cells)
                        ++ refusedIn env (\refusal -> refusal.role == roleInfo.index)

                Nothing ->
                    ""

        PermissionOf permissionKey ->
            case Dict.get permissionKey env.permissionByKey |> Maybe.andThen (permissionAt env) of
                Just permissionInfo ->
                    let
                        -- every role, the locked ones too: the total is the one the person sees in the row
                        cells =
                            Array.toList env.roles
                                |> List.filterMap (\r -> cellAt env permissionInfo.index r.index)
                                |> List.map cellGranted
                    in
                    t.announcePermission permissionInfo.label (List.length (List.filter identity cells)) (List.length cells)
                        ++ refusedIn env (\refusal -> refusal.permission == permissionInfo.index)

                Nothing ->
                    ""


{-| After a change of a whole role or permission: ". 3 changes not made" when the application
refused cells of it ("" when it refused none). The reasons are under the grid.
-}
refusedIn : Env role permission msg -> (Refusal -> Bool) -> String
refusedIn env inSubject =
    case List.length (List.filter inSubject env.refusals) of
        0 ->
            ""

        n ->
            ". " ++ env.t.refusedCount n



-- EVENTS: CAUGHT ONCE ON THE GRID
-- The place an event started on and the key decoders are in Klar.PermissionMatrix.Keys.


rowKeyAt : Env role permission msg -> Int -> Maybe RowKey
rowKeyAt env row =
    Array.get row env.rows


columnKeyAt : Env role permission msg -> Int -> Maybe ColumnKey
columnKeyAt env column =
    Array.get column env.columns


{-| The cell of the matrix that a target is, if it is one: the permission, the role and
what the cell says.
-}
bodyCell : Env role permission msg -> Target -> Maybe { role : RoleInfo role, permission : PermissionInfo permission, cell : Cell }
bodyCell env target =
    case ( rowKeyAt env target.row, columnKeyAt env target.column ) of
        ( Just (PermissionKey permissionKey), Just (RoleKey roleKey) ) ->
            case ( Dict.get permissionKey env.permissionByKey, Dict.get roleKey env.roleByKey ) of
                ( Just p, Just r ) ->
                    case ( permissionAt env p, roleAt env r, cellAt env p r ) of
                        ( Just permissionInfo, Just roleInfo, Just found ) ->
                            Just { role = roleInfo, permission = permissionInfo, cell = found }

                        _ ->
                            Nothing

                _ ->
                    Nothing

        _ ->
            Nothing


{-| The change a click or a key on this cell asks for: toggling what the user sees, or going
back to inheriting. Only for a cell of a role that is not locked, and only to inherit again
where the role has an access of its own over an inherited one.
-}
cellChange : Env role permission msg -> Target -> Intent -> Maybe (Change role permission)
cellChange env target intent =
    cellEdit env target intent |> Maybe.andThen (toChange env)


cellEdit : Env role permission msg -> Target -> Intent -> Maybe Edit
cellEdit env target intent =
    if not target.own || not env.editable then
        Nothing

    else
        case bodyCell env target of
            Just found ->
                if found.role.locked /= Nothing then
                    Nothing

                else
                    case intent of
                        Toggle ->
                            Just { permission = found.permission.index, role = found.role.index, access = toggled found.cell }

                        InheritAgain ->
                            if (factsOf found.cell).overriding then
                                Just { permission = found.permission.index, role = found.role.index, access = Nothing }

                            else
                                Nothing

            Nothing ->
                Nothing


{-| What the matrix remembers of a click or a key on a cell that changes it: the cell, and
what the change leads to.
-}
didOnCell : Env role permission msg -> Target -> Intent -> Maybe Msg
didOnCell env target intent =
    case ( cellEdit env target intent, subjectOf env target ) of
        ( Just edit, Just ((CellOf _ _) as subject) ) ->
            Just (Did { subject = subject, unsaved = unsavedAfter env [ edit ] })

        _ ->
            Nothing


{-| A click: on the "inherit again" mark of a cell, or on the cell.
-}
clickIntent : Target -> Intent
clickIntent target =
    if target.reset then
        InheritAgain

    else
        Toggle


cellClickDecoder : Env role permission msg -> (List (Change role permission) -> msg) -> Decoder msg
cellClickDecoder env toMsg =
    targetDecoder
        |> Decode.andThen
            (\target ->
                case cellChange env target (clickIntent target) of
                    Just change ->
                        Decode.succeed (toMsg [ change ])

                    Nothing ->
                        Decode.fail "not a cell that can change"
            )


{-| The keys that change a cell, for the application. A key that is held down and repeats
changes nothing after the first press.
-}
cellKeyDecoder : Env role permission msg -> (List (Change role permission) -> msg) -> Decoder ( msg, Bool )
cellKeyDecoder env toMsg =
    Decode.map2 Tuple.pair keyPress targetDecoder
        |> Decode.andThen
            (\( press, target ) ->
                case ( press.repeat, cellIntent press ) of
                    ( False, Just intent ) ->
                        case cellChange env target intent of
                            Just change ->
                                Decode.succeed ( toMsg [ change ], True )

                            Nothing ->
                                Decode.fail "not a cell that can change"

                    _ ->
                        Decode.fail "not a key for a cell"
            )


{-| What was done to a target, as the subject of the announcement: a cell the person can
change, or a header checkbox.
-}
subjectOf : Env role permission msg -> Target -> Maybe Subject
subjectOf env target =
    case ( rowKeyAt env target.row, columnKeyAt env target.column ) of
        ( Just HeaderKey, Just (RoleKey roleKey) ) ->
            Just (RoleOf roleKey)

        ( Just (PermissionKey permissionKey), Just LabelKey ) ->
            Just (PermissionOf permissionKey)

        ( Just (PermissionKey permissionKey), Just (RoleKey roleKey) ) ->
            Just (CellOf roleKey permissionKey)

        _ ->
            Nothing


focusinDecoder : Env role permission msg -> Decoder Msg
focusinDecoder env =
    targetDecoder
        |> Decode.andThen
            (\target ->
                case ( rowKeyAt env target.row, columnKeyAt env target.column ) of
                    ( Just row, Just column ) ->
                        if ( target.row, target.column ) == env.stop then
                            Decode.fail "the focus is where it was"

                        else
                            Decode.succeed (Focused row column)

                    _ ->
                        Decode.fail "not a stop"
            )


clickDecoder : Env role permission msg -> Decoder Msg
clickDecoder env =
    targetDecoder
        |> Decode.andThen
            (\target ->
                if not target.own then
                    Decode.fail "a click on a control inside the cell"

                else
                    case rowKeyAt env target.row of
                        Just (GroupKey name) ->
                            if env.filtering then
                                Decode.fail "groups stay open while filtering"

                            else
                                Decode.succeed (GroupToggled name)

                        _ ->
                            case didOnCell env target (clickIntent target) of
                                Just did ->
                                    Decode.succeed did

                                Nothing ->
                                    Decode.fail "nothing to remember"
            )


{-| A header checkbox: remembered as the whole role or the whole permission, with what the
change of its cells leads to (the same cells as the checkbox asks for).
-}
changeDecoder : Env role permission msg -> Decoder Msg
changeDecoder env =
    let
        did subject edits =
            Decode.succeed (Did { subject = subject, unsaved = unsavedAfter env edits })
    in
    targetDecoder
        |> Decode.andThen
            (\target ->
                if target.own then
                    Decode.fail "not a header checkbox"

                else
                    case subjectOf env target of
                        Just (RoleOf roleKey) ->
                            case Dict.get roleKey env.roleByKey of
                                Just index ->
                                    did (RoleOf roleKey)
                                        (Grid.shouldGrant (columnCells env index)
                                            |> Maybe.map (columnEdits env index)
                                            |> Maybe.withDefault []
                                        )

                                Nothing ->
                                    Decode.fail "not a role"

                        Just (PermissionOf permissionKey) ->
                            case Dict.get permissionKey env.permissionByKey of
                                Just index ->
                                    did (PermissionOf permissionKey)
                                        (Grid.shouldGrant (rowCells env index)
                                            |> Maybe.map (rowEdits env index)
                                            |> Maybe.withDefault []
                                        )

                                Nothing ->
                                    Decode.fail "not a permission"

                        _ ->
                            Decode.fail "not a header checkbox"
            )


{-| A scroll of the box: the offsets, and the widths the window of columns needs (the box,
the column of the labels and a role's column, read from the header row of the grid). In a
`virtual` matrix every scroll is sent (the rows follow the offset); otherwise only a scroll
that changes the role columns that are drawn, or the first one, which measures the box, so
that scrolling a wide matrix up and down costs no message at all.
-}
scrollDecoder : Env role permission msg -> Decoder Msg
scrollDecoder env =
    let
        was =
            env.state.across

        orElse fallback decoder =
            Decode.oneOf [ decoder, Decode.succeed fallback ]

        headerCell index =
            Decode.at [ "target", "firstElementChild", "tHead", "rows", "0", "cells", index, "offsetWidth" ] Decode.int

        roleCount =
            Array.length env.roles
    in
    Decode.map5
        (\top left width label column -> ( top, { left = left, width = width, label = label, column = column } ))
        (Decode.at [ "target", "scrollTop" ] Decode.float |> orElse env.state.scroll)
        (Decode.at [ "target", "scrollLeft" ] Decode.float |> orElse was.left)
        (Decode.at [ "target", "clientWidth" ] Decode.int |> orElse was.width)
        (headerCell "0" |> orElse was.label)
        (headerCell "1" |> orElse was.column)
        |> Decode.andThen
            (\( top, across ) ->
                if env.window /= Nothing || was.width == 0 || columnWindow across roleCount /= columnWindow was roleCount then
                    Decode.succeed (Scrolled top across)

                else
                    Decode.fail "the same columns are drawn"
            )


{-| Where the column a key moves to is, in a wide matrix whose role columns are windowed, so
that `update` moves the window of columns to it. Not for the column of the labels.
-}
followColumnOf : Env role permission msg -> Int -> Maybe FollowColumn
followColumnOf env column =
    if env.columnsWindowed && column >= 1 then
        Just { index = column - 1, count = Array.length env.roles }

    else
        Nothing


{-| Where the row a key moves to is, in a `virtual` matrix, so that `update` scrolls it
into view. Not for the header row, which is always in view, nor in a matrix that is not virtual.
-}
followOf : Env role permission msg -> Int -> Maybe Follow
followOf env row =
    case env.window of
        Just w ->
            if row >= 1 then
                Just { index = row - 1, count = Array.length env.bodyRows, rowHeight = w.rowHeight, height = w.height }

            else
                Nothing

        Nothing ->
            Nothing


{-| The keys of the grid, for the matrix itself. The arrow keys repeat when held (the
focus keeps moving). Space, Enter, Delete and Backspace on a cell are the application's
business (see `cellKeyDecoder`); here they are only remembered, once, and a held key
changes nothing more. Space on a stop that does not change anything does not scroll the
page.
-}
keyDecoder : Env role permission msg -> Decoder ( Msg, Bool )
keyDecoder env =
    Decode.map2 Tuple.pair keyPress targetDecoder
        |> Decode.andThen
            (\( press, target ) ->
                case navigationKey press of
                    Just key ->
                        let
                            ( row, column ) =
                                Grid.move
                                    { rows = Array.length env.rows, columns = Array.length env.columns, page = pageRows }
                                    key
                                    ( target.row, target.column )
                        in
                        case ( rowKeyAt env row, columnKeyAt env column ) of
                            ( Just rowKey, Just columnKey ) ->
                                if ( row, column ) == ( target.row, target.column ) then
                                    Decode.succeed ( Noop, True )

                                else
                                    Decode.succeed ( Moved rowKey columnKey (followOf env row) (followColumnOf env column), True )

                            _ ->
                                Decode.fail "no such cell"

                    Nothing ->
                        case ( target.own, cellIntent press ) of
                            ( True, Just intent ) ->
                                if press.repeat then
                                    Decode.succeed ( Noop, True )

                                else
                                    case rowKeyAt env target.row of
                                        Just (GroupKey name) ->
                                            if intent /= Toggle then
                                                Decode.fail "not a key of a group row"

                                            else if env.filtering then
                                                Decode.succeed ( Noop, True )

                                            else
                                                Decode.succeed ( GroupToggled name, True )

                                        _ ->
                                            case didOnCell env target intent of
                                                Just did ->
                                                    Decode.succeed ( did, True )

                                                Nothing ->
                                                    if press.key == " " then
                                                        Decode.succeed ( Noop, True )

                                                    else
                                                        Decode.fail "nothing to do"

                            _ ->
                                Decode.fail "not a key of the grid"
            )
