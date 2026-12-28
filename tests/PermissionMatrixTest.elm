module PermissionMatrixTest exposing (suite)

{-| Klar.PermissionMatrix: the grid and its names, the one tab stop, what a click or a
key on a cell asks for, the header checkboxes, the filter and the folded groups, the
unsaved marks, the announcements, the remote states, the texts in two languages and a
matrix of 200 by 25.
-}

import Expect
import Fuzz
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar
import Klar.Locale as Locale
import Klar.PermissionMatrix as PermissionMatrix exposing (Change, Matrix)
import Klar.PermissionMatrix.View as View
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Theme as Theme
import Set exposing (Set)
import Support.Css as Css
import Support.FlowHtml as H
import Test exposing (Test, describe, fuzz, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)
import Time


type Role
    = Picker
    | Dispatcher
    | Supervisor
    | Administrator


type Permission
    = ViewOrders
    | EditOrders
    | CancelOrders
    | ViewStock
    | AdjustStock
    | ExportReports


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | Changed (List (Change Role Permission))
    | Reload


suite : Test
suite =
    describe "Klar.PermissionMatrix"
        [ structureTests
        , nameTests
        , stopTests
        , clickTests
        , keyTests
        , headerTests
        , filterTests
        , groupTests
        , savedTests
        , announcementTests
        , readOnlyTests
        , lockedTests
        , remoteTests
        , localeTests
        , listTests
        , sizeTests
        , inheritanceTests
        , reviewTests
        ]



-- THE DATA OF THE TESTS


roleKey : Role -> String
roleKey role =
    case role of
        Picker ->
            "picker"

        Dispatcher ->
            "dispatcher"

        Supervisor ->
            "supervisor"

        Administrator ->
            "administrator"


permissionKey : Permission -> String
permissionKey permission =
    case permission of
        ViewOrders ->
            "view-orders"

        EditOrders ->
            "edit-orders"

        CancelOrders ->
            "cancel-orders"

        ViewStock ->
            "view-stock"

        AdjustStock ->
            "adjust-stock"

        ExportReports ->
            "export-reports"


type alias Grants =
    Set ( String, String )


grants : Grants
grants =
    [ ( Picker, ViewOrders )
    , ( Dispatcher, ViewStock )
    , ( Supervisor, ViewOrders )
    , ( Supervisor, EditOrders )
    , ( Supervisor, ViewStock )
    ]
        ++ List.map (\p -> ( Administrator, p )) [ ViewOrders, EditOrders, CancelOrders, ViewStock, AdjustStock, ExportReports ]
        |> List.map (\( r, p ) -> ( roleKey r, permissionKey p ))
        |> Set.fromList


{-| The dispatcher may view orders because the picker may.
-}
cellOf : Grants -> Role -> Permission -> PermissionMatrix.Cell
cellOf given role permission =
    if role == Dispatcher && permission == ViewOrders then
        PermissionMatrix.cell { own = Nothing, inherited = Just { access = PermissionMatrix.granted, from = Just "Picker" } }

    else
        PermissionMatrix.direct (PermissionMatrix.fromBool (Set.member ( roleKey role, permissionKey permission ) given))


theMatrix : (Role -> Permission -> PermissionMatrix.Cell) -> Matrix Role Permission
theMatrix cell =
    PermissionMatrix.matrix
        { roles =
            [ PermissionMatrix.role Picker "Picker"
            , PermissionMatrix.role Dispatcher "Dispatcher"
            , PermissionMatrix.role Supervisor "Supervisor"
            , PermissionMatrix.role Administrator "Administrator"
                |> PermissionMatrix.locked "Administrator always has every permission"
            ]
        , roleKey = roleKey
        , permissions =
            [ PermissionMatrix.permission ViewOrders "View orders" |> PermissionMatrix.inGroup "Orders"
            , PermissionMatrix.permission EditOrders "Edit orders" |> PermissionMatrix.inGroup "Orders"
            , PermissionMatrix.permission CancelOrders "Cancel orders" |> PermissionMatrix.inGroup "Orders"
            , PermissionMatrix.permission ViewStock "View stock" |> PermissionMatrix.inGroup "Stock"
            , PermissionMatrix.permission AdjustStock "Adjust stock" |> PermissionMatrix.inGroup "Stock"
            , PermissionMatrix.permission ExportReports "Export reports"
            ]
        , permissionKey = permissionKey
        , cell = cell
        }


{-| The rows of the grid, counting the header as 0: 1 is the group "Orders", 2 to 4 its
permissions, 5 the group "Stock", 6 and 7 its permissions, 8 "Export reports". The columns:
0 is the labels, 1 to 4 the roles in the order given.
-}
rowOf : Permission -> Int
rowOf permission =
    case permission of
        ViewOrders ->
            2

        EditOrders ->
            3

        CancelOrders ->
            4

        ViewStock ->
            6

        AdjustStock ->
            7

        ExportReports ->
            8


columnOf : Role -> Int
columnOf role =
    case role of
        Picker ->
            1

        Dispatcher ->
            2

        Supervisor ->
            3

        Administrator ->
            4


state : PermissionMatrix.State
state =
    PermissionMatrix.init "roles"


editable : List (PermissionMatrix.Attribute Role Permission Msg)
editable =
    [ PermissionMatrix.onChange Changed ]


viewWith : List (PermissionMatrix.Attribute Role Permission Msg) -> PermissionMatrix.State -> Html Msg
viewWith attributes current =
    PermissionMatrix.view MatrixMsg attributes current (theMatrix (cellOf grants))


viewIt : List (PermissionMatrix.Attribute Role Permission Msg) -> Html Msg
viewIt attributes =
    viewWith attributes state



-- EVENTS AS THE BROWSER WOULD SEND THEM


type alias Place =
    { row : Int
    , column : Int
    }


place : Permission -> Role -> Place
place permission role =
    { row = rowOf permission, column = columnOf role }


target : Place -> ( String, Encode.Value )
target at =
    ( "target"
    , Encode.object
        [ ( "dataset"
          , Encode.object
                [ ( "r", Encode.string (String.fromInt at.row) )
                , ( "c", Encode.string (String.fromInt at.column) )
                ]
          )
        ]
    )


{-| An event that started on something inside the cell at this place, the way a click on a
checkbox in a header does: the place is on the parent.
-}
insideTarget : Place -> ( String, Encode.Value )
insideTarget at =
    ( "target"
    , Encode.object
        [ ( "parentElement"
          , Encode.object
                [ ( "dataset"
                  , Encode.object
                        [ ( "r", Encode.string (String.fromInt at.row) )
                        , ( "c", Encode.string (String.fromInt at.column) )
                        ]
                  )
                ]
          )
        ]
    )


click : Place -> ( String, Encode.Value )
click at =
    ( "click", Encode.object [ target at ] )


keyDown : String -> Place -> ( String, Encode.Value )
keyDown key at =
    keyWith key { ctrl = False } at


keyWith : String -> { ctrl : Bool } -> Place -> ( String, Encode.Value )
keyWith key modifiers at =
    ( "keydown"
    , Encode.object
        [ ( "key", Encode.string key )
        , ( "ctrlKey", Encode.bool modifiers.ctrl )
        , ( "metaKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        , target at
        ]
    )


theTable : List Selector
theTable =
    [ Selector.tag "table" ]


theScroll : List Selector
theScroll =
    [ Selector.class "klar-permissions__scroll" ]


{-| What the grid sends to the application when this happens in the table.
-}
changesFor : ( String, Encode.Value ) -> Html Msg -> Maybe (List Summary)
changesFor event html =
    case H.sends theTable event html of
        Ok (Changed changes) ->
            Just (summaryOf changes)

        _ ->
            Nothing


{-| The message of the matrix itself for an event on the scroll area.
-}
internalFor : PermissionMatrix.State -> ( String, Encode.Value ) -> Maybe PermissionMatrix.Msg
internalFor current event =
    case H.sends theScroll event (viewWith editable current) of
        Ok (MatrixMsg inner) ->
            Just inner

        _ ->
            Nothing


through : ( String, Encode.Value ) -> PermissionMatrix.State -> PermissionMatrix.State
through event current =
    throughWith editable event current


{-| The same through a matrix with these attributes, such as `saved`.
-}
throughWith : List (PermissionMatrix.Attribute Role Permission Msg) -> ( String, Encode.Value ) -> PermissionMatrix.State -> PermissionMatrix.State
throughWith attributes event current =
    case H.sends theScroll event (viewWith attributes current) of
        Ok (MatrixMsg inner) ->
            Tuple.first (PermissionMatrix.update inner current)

        _ ->
            current


{-| A change as the tests write it: the role, the permission and whether the role gets an access
of its own, granted (True) or denied (False), or none (inherits again).
-}
type alias Summary =
    ( Role, Permission, Maybe Bool )


summaryOf : List (Change Role Permission) -> List Summary
summaryOf changes =
    List.map
        (\change ->
            ( PermissionMatrix.changedRole change
            , PermissionMatrix.changedPermission change
            , Maybe.map PermissionMatrix.isGranted (PermissionMatrix.newAccess change)
            )
        )
        changes


fromMsg : Msg -> List Summary
fromMsg msg =
    case msg of
        Changed changes ->
            summaryOf changes

        _ ->
            []


the : Permission -> Role -> Summary
the permission role =
    ( role, permission, Just True )


denying : Permission -> Role -> Summary
denying permission role =
    ( role, permission, Just False )


inheritingAgain : Permission -> Role -> Summary
inheritingAgain permission role =
    ( role, permission, Nothing )


stopsIn : Html Msg -> Query.Multiple Msg
stopsIn html =
    html
        |> Query.fromHtml
        |> Query.find theTable
        |> Query.findAll [ Selector.attribute (Attr.tabindex 0) ]


cellNamed : String -> List Selector
cellNamed name =
    [ H.attr "role" "gridcell", H.attr "aria-label" name ]


checkboxNamed : String -> List Selector
checkboxNamed name =
    [ Selector.tag "input", H.attr "aria-label" name ]



-- STRUCTURE


structureTests : Test
structureTests =
    describe "the grid"
        [ test "a grid with a name, the number of rows and columns, and the id of the matrix" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.id "roles" ]
                        , Query.find theTable
                            >> Query.has [ H.attr "role" "grid", H.attr "aria-label" "Permissions", H.attr "aria-rowcount" "9", H.attr "aria-colcount" "5" ]
                        ]
        , test "the name of the grid can be set" <|
            \_ ->
                viewIt (PermissionMatrix.ariaLabel "Permissions of the roles" :: editable)
                    |> H.inside theTable [ H.attr "aria-label" "Permissions of the roles" ]
        , test "headers: a column header for each role and the corner, a row header for each row" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ H.attr "role" "columnheader" ] >> Query.count (Expect.equal 5)
                        , Query.findAll [ H.attr "role" "rowheader" ] >> Query.count (Expect.equal 8)
                        , Query.findAll [ H.attr "role" "gridcell" ] >> Query.count (Expect.equal 32)
                        ]
        , test "the roles are the columns, in the order given" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.findAll [ H.attr "role" "columnheader" ]
                    |> Expect.all
                        [ Query.index 1 >> Query.has [ Selector.text "Picker" ]
                        , Query.index 2 >> Query.has [ Selector.text "Dispatcher" ]
                        , Query.index 3 >> Query.has [ Selector.text "Supervisor" ]
                        , Query.index 4 >> Query.has [ Selector.text "Administrator" ]
                        ]
        , test "groups have a row that says how many permissions they hold" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-permissions__th--group" ]
                    |> Expect.all
                        [ Query.count (Expect.equal 2)
                        , Query.index 0 >> Query.has [ Selector.text "Orders", H.attr "aria-label" "Orders, 3 permissions", H.attr "aria-expanded" "true" ]
                        , Query.index 1 >> Query.has [ Selector.text "Stock", H.attr "aria-label" "Stock, 2 permissions" ]
                        ]
        , test "the density is a class, the same names as the table, and none without it, so the density of the application applies" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt editable |> H.hasNot [ Selector.class "klar-permissions--normal" ]
                    , \_ -> viewIt (PermissionMatrix.density Theme.Normal :: editable) |> H.has [ Selector.class "klar-permissions--normal" ]
                    , \_ -> viewIt (PermissionMatrix.density Theme.Compact :: editable) |> H.has [ Selector.class "klar-permissions--compact" ]
                    ]
                    ()
        , test "the height can be set, and is otherwise the stylesheet's" <|
            \_ ->
                viewIt (PermissionMatrix.maxHeight 300 :: editable)
                    |> H.inside theScroll [ Selector.attribute (Attr.attribute "style" "--klar-pm-cols:4;max-height:300px") ]
        , test "a duplicate key is left out: the first role and the first permission with a key stay" <|
            \_ ->
                PermissionMatrix.view MatrixMsg
                    editable
                    state
                    (PermissionMatrix.matrix
                        { roles = [ PermissionMatrix.role Picker "Picker", PermissionMatrix.role Picker "Picker again" ]
                        , roleKey = roleKey
                        , permissions = [ PermissionMatrix.permission ViewOrders "View orders", PermissionMatrix.permission ViewOrders "View orders again" ]
                        , permissionKey = permissionKey
                        , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
                        }
                    )
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ H.attr "role" "columnheader" ] >> Query.count (Expect.equal 2)
                        , Query.findAll [ H.attr "role" "gridcell" ] >> Query.count (Expect.equal 1)
                        , Query.hasNot [ Selector.text "again" ]
                        ]
        , test "toolbar actions of the application are shown above the grid" <|
            \_ ->
                viewIt (PermissionMatrix.toolbarActions [ Html.button [] [ Html.text "Save" ] ] :: editable)
                    |> H.has [ Selector.class "klar-permissions__actions", Selector.containing [ Selector.text "Save" ] ]
        ]



-- NAMES


nameTests : Test
nameTests =
    describe "what a screen reader reads for a cell"
        [ test "role, permission and access" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ H.has (cellNamed "Supervisor, Cancel orders, denied")
                        , H.has (cellNamed "Supervisor, Edit orders, granted")
                        , H.has (cellNamed "Picker, View orders, granted")
                        ]
        , test "an inherited cell says where from" <|
            \_ ->
                viewIt editable
                    |> H.has (cellNamed "Dispatcher, View orders, granted, inherited from Picker")
        , test "an inherited cell without a source just says so" <|
            \_ ->
                PermissionMatrix.view MatrixMsg
                    editable
                    state
                    (theMatrix (\_ _ -> PermissionMatrix.cell { own = Nothing, inherited = Just { access = PermissionMatrix.denied, from = Nothing } }))
                    |> H.has (cellNamed "Picker, View orders, denied, inherited")
        , test "a cell of a locked role says so, and points at the reason" <|
            \_ ->
                viewIt editable
                    |> H.has (cellNamed "Administrator, View orders, granted, locked" ++ [ H.attr "aria-readonly" "true" ])
        , test "an inherited cell is drawn with the word, so it differs in more than colour" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.find (cellNamed "Dispatcher, View orders, granted, inherited from Picker")
                    |> Query.has [ Selector.class "klar-permissions__cell--inherited", Selector.text "Picker" ]
        , test "each cell of a row starts with its role and permission, in the order of the roles, with its id" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.findAll [ H.attr "role" "gridcell", H.attr "data-r" (String.fromInt (rowOf CancelOrders)) ]
                    |> Expect.all
                        [ Query.count (Expect.equal 4)
                        , Query.index 0 >> Query.has [ H.attr "aria-label" "Picker, Cancel orders, denied", Selector.id "roles/pcancel-orders/rpicker" ]
                        , Query.index 1 >> Query.has [ H.attr "aria-label" "Dispatcher, Cancel orders, denied", H.attr "data-c" "2" ]
                        , Query.index 2 >> Query.has [ H.attr "aria-label" "Supervisor, Cancel orders, denied", H.attr "data-c" "3" ]
                        , Query.index 3 >> Query.has [ H.attr "aria-label" "Administrator, Cancel orders, granted, locked", H.attr "data-c" "4" ]
                        ]
        , test "a group row says how much of the group a role has" <|
            \_ ->
                viewIt editable
                    |> H.has [ H.attr "role" "gridcell", H.attr "aria-label" "Orders, Supervisor: 2 of 3 granted" ]
        ]



-- THE ONE TAB STOP


stopTests : Test
stopTests =
    describe "one tab stop"
        [ test "the grid has exactly one element in the tab order, the first cell" <|
            \_ ->
                viewIt editable
                    |> stopsIn
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.index 0 >> Query.has [ Selector.id "roles/gOrders/rpicker" ]
                        ]
        , test "the stop follows the focus" <|
            \_ ->
                let
                    moved =
                        state |> through ( "focusin", Encode.object [ target (place CancelOrders Supervisor) ] )
                in
                viewWith editable moved
                    |> stopsIn
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.index 0 >> Query.has [ Selector.id "roles/pcancel-orders/rsupervisor" ]
                        ]
        , test "a focus event that starts on a control inside a header moves the stop to that header" <|
            \_ ->
                let
                    moved =
                        state |> through ( "focusin", Encode.object [ insideTarget { row = 0, column = 3 } ] )
                in
                viewWith editable moved
                    |> stopsIn
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.index 0 >> Query.has [ Selector.id "roles/h/rsupervisor" ]
                        ]
        , test "focus that is already at the stop sends nothing" <|
            \_ ->
                internalFor state ( "focusin", Encode.object [ target { row = 1, column = 1 } ] )
                    |> Expect.equal Nothing
        , test "focus that is outside the grid (the filter) sends nothing" <|
            \_ ->
                internalFor state ( "focusin", Encode.object [ ( "target", Encode.object [] ) ] )
                    |> Expect.equal Nothing
        , test "a stop that is no longer on the page is replaced by the first cell" <|
            \_ ->
                let
                    moved =
                        state |> through ( "focusin", Encode.object [ target (place AdjustStock Picker) ] )
                in
                viewWith editable (PermissionMatrix.setQuery "orders" moved)
                    |> stopsIn
                    |> Expect.all
                        [ Query.count (Expect.equal 1)
                        , Query.index 0 >> Query.has [ Selector.id "roles/gOrders/rpicker" ]
                        ]
        , test "every stop knows its place, and has an id" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.findAll [ H.attr "data-r" "2", H.attr "data-c" "3" ]
                    |> Query.count (Expect.equal 1)
        ]



-- CLICKS


clickTests : Test
clickTests =
    describe "a click or a key on a cell"
        [ test "a click on a cell asks for the opposite of what it says, in one change" <|
            \_ ->
                viewIt editable
                    |> changesFor (click (place CancelOrders Supervisor))
                    |> Expect.equal (Just [ the CancelOrders Supervisor ])
        , test "a granted cell is denied" <|
            \_ ->
                viewIt editable
                    |> changesFor (click (place EditOrders Supervisor))
                    |> Expect.equal (Just [ denying EditOrders Supervisor ])
        , test "an inherited cell flips what the user sees: inherited granted becomes a direct denied" <|
            \_ ->
                viewIt editable
                    |> changesFor (click (place ViewOrders Dispatcher))
                    |> Expect.equal (Just [ denying ViewOrders Dispatcher ])
        , test "a cell of a locked role asks for nothing" <|
            \_ ->
                viewIt editable
                    |> changesFor (click (place ViewOrders Administrator))
                    |> Expect.equal Nothing
        , test "Space and Enter do the same as a click" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ \html -> changesFor (keyDown " " (place CancelOrders Supervisor)) html |> Expect.equal (Just [ the CancelOrders Supervisor ])
                        , \html -> changesFor (keyDown "Enter" (place CancelOrders Supervisor)) html |> Expect.equal (Just [ the CancelOrders Supervisor ])
                        ]
        , test "other keys, and Space with a modifier, ask for nothing" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ \html -> changesFor (keyDown "a" (place CancelOrders Supervisor)) html |> Expect.equal Nothing
                        , \html -> changesFor (keyWith " " { ctrl = True } (place CancelOrders Supervisor)) html |> Expect.equal Nothing
                        ]
        , test "a click that did not start on the cell itself (on a control inside it) asks for nothing" <|
            \_ ->
                viewIt editable
                    |> changesFor ( "click", Encode.object [ insideTarget (place CancelOrders Supervisor) ] )
                    |> Expect.equal Nothing
        , test "a click on the labels, the header or a group row asks for nothing" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ \html -> changesFor (click { row = 2, column = 0 }) html |> Expect.equal Nothing
                        , \html -> changesFor (click { row = 0, column = 3 }) html |> Expect.equal Nothing
                        , \html -> changesFor (click { row = 1, column = 3 }) html |> Expect.equal Nothing
                        ]
        , test "a place that is not on the grid asks for nothing" <|
            \_ ->
                viewIt editable
                    |> changesFor (click { row = 40, column = 40 })
                    |> Expect.equal Nothing
        , test "the matrix remembers what the person did, from the same click" <|
            \_ ->
                internalFor state (click (place CancelOrders Supervisor))
                    |> Expect.notEqual Nothing
        , test "but not a click on a locked cell" <|
            \_ ->
                internalFor state (click (place ViewOrders Administrator))
                    |> Expect.equal Nothing
        ]



-- KEYS


keyTests : Test
keyTests =
    let
        from start key ctrl =
            -- one key from a cell, then which element is the tab stop
            let
                moved =
                    state
                        |> through ( "focusin", Encode.object [ target start ] )
                        |> through (keyWith key { ctrl = ctrl } start)
            in
            viewWith editable moved |> stopsIn |> Query.index 0

        at start key ctrl expected =
            from start key ctrl |> Query.has [ Selector.id expected ]
    in
    describe "arrow keys"
        [ test "ArrowDown, ArrowUp, ArrowRight and ArrowLeft move one cell" <|
            \_ ->
                let
                    start =
                        place CancelOrders Supervisor
                in
                Expect.all
                    [ \_ -> at start "ArrowDown" False "roles/gStock/rsupervisor"
                    , \_ -> at start "ArrowUp" False "roles/pedit-orders/rsupervisor"
                    , \_ -> at start "ArrowRight" False "roles/pcancel-orders/radministrator"
                    , \_ -> at start "ArrowLeft" False "roles/pcancel-orders/rdispatcher"
                    ]
                    ()
        , test "Home and End go to the first and last cell of the row, which is the label and the last role" <|
            \_ ->
                let
                    start =
                        place CancelOrders Supervisor
                in
                Expect.all
                    [ \_ -> at start "Home" False "roles/pcancel-orders/l"
                    , \_ -> at start "End" False "roles/pcancel-orders/radministrator"
                    ]
                    ()
        , test "Ctrl+Home and Ctrl+End go to the first and last cell of the matrix" <|
            \_ ->
                let
                    start =
                        place CancelOrders Supervisor
                in
                Expect.all
                    [ \_ -> at start "Home" True "roles/h/rpicker"
                    , \_ -> at start "End" True "roles/pexport-reports/radministrator"
                    ]
                    ()
        , test "PageDown and PageUp move ten rows, as far as there are rows" <|
            \_ ->
                Expect.all
                    [ \_ -> at (place ViewOrders Picker) "PageDown" False "roles/pexport-reports/rpicker"
                    , \_ -> at (place ExportReports Picker) "PageUp" False "roles/h/rpicker"
                    ]
                    ()
        , test "the header row is the row above the first row, and the labels the column before the first role" <|
            \_ ->
                Expect.all
                    [ \_ -> at { row = 1, column = 3 } "ArrowUp" False "roles/h/rsupervisor"
                    , \_ -> at (place ViewOrders Picker) "ArrowLeft" False "roles/pview-orders/l"
                    ]
                    ()
        , test "a key that cannot move still belongs to the grid: it sends a message that does nothing" <|
            \_ ->
                internalFor state (keyWith "ArrowUp" { ctrl = False } { row = 0, column = 1 })
                    |> Expect.notEqual Nothing
        , test "keys typed somewhere else (the filter) are left alone" <|
            \_ ->
                internalFor state ( "keydown", Encode.object [ ( "key", Encode.string "ArrowLeft" ), ( "ctrlKey", Encode.bool False ), ( "metaKey", Encode.bool False ), ( "shiftKey", Encode.bool False ), ( "altKey", Encode.bool False ), ( "target", Encode.object [] ) ] )
                    |> Expect.equal Nothing
        , test "shift and alt keep the keys of the browser" <|
            \_ ->
                internalFor state
                    ( "keydown"
                    , Encode.object
                        [ ( "key", Encode.string "ArrowDown" )
                        , ( "ctrlKey", Encode.bool False )
                        , ( "metaKey", Encode.bool False )
                        , ( "shiftKey", Encode.bool True )
                        , ( "altKey", Encode.bool False )
                        , target { row = 2, column = 1 }
                        ]
                    )
                    |> Expect.equal Nothing
        , test "Space on a group row folds the group, and the cells of the group go" <|
            \_ ->
                let
                    folded =
                        state |> through (keyDown " " { row = 1, column = 0 })
                in
                viewWith editable folded
                    |> Expect.all
                        [ H.none (cellNamed "Supervisor, Edit orders, granted")
                        , H.has [ H.attr "aria-expanded" "false", Selector.class "klar-permissions__th--group" ]
                        ]
        , test "a click on a group row folds it, and another opens it again" <|
            \_ ->
                let
                    folded =
                        state |> through (click { row = 1, column = 0 })
                in
                Expect.all
                    [ \_ -> PermissionMatrix.collapsedGroups folded |> Expect.equal [ "Orders" ]
                    , \_ -> PermissionMatrix.collapsedGroups (folded |> through (click { row = 1, column = 0 })) |> Expect.equal []
                    ]
                    ()
        ]



-- THE CHECKBOXES OF THE HEADERS


headerTests : Test
headerTests =
    let
        fire name yes html =
            html
                |> Query.fromHtml
                |> Query.find (checkboxNamed name)
                |> Event.simulate (Event.check yes)
                |> Event.toResult
                |> Result.map fromMsg
    in
    describe "the checkboxes of a column and of a row"
        [ test "a role that has some of the permissions shows a dash, and its name says what it does" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-check--indeterminate", Selector.containing (checkboxNamed "Grant all permissions for Supervisor") ]
                    |> Query.has (checkboxNamed "Grant all permissions for Supervisor")
        , test "a click on it grants the rest: one message with the cells that change" <|
            \_ ->
                viewIt editable
                    |> fire "Grant all permissions for Supervisor" True
                    |> Expect.equal (Ok [ the CancelOrders Supervisor, the AdjustStock Supervisor, the ExportReports Supervisor ])
        , test "a role that has nothing is unchecked, and one that has everything is checked and denies all" <|
            \_ ->
                let
                    all =
                        theMatrix (\_ _ -> PermissionMatrix.direct PermissionMatrix.granted)
                in
                PermissionMatrix.view MatrixMsg editable state all
                    |> fire "Grant all permissions for Picker" False
                    |> Expect.equal
                        (Ok
                            [ denying ViewOrders Picker
                            , denying EditOrders Picker
                            , denying CancelOrders Picker
                            , denying ViewStock Picker
                            , denying AdjustStock Picker
                            , denying ExportReports Picker
                            ]
                        )
        , test "the checkbox of a permission acts on the roles that can change, and leaves the locked one" <|
            \_ ->
                viewIt editable
                    |> fire "Grant Cancel orders to all roles" True
                    |> Expect.equal (Ok [ the CancelOrders Picker, the CancelOrders Dispatcher, the CancelOrders Supervisor ])
        , test "a permission that all the editable roles have is checked, and a click denies them all, inherited ones too" <|
            \_ ->
                viewIt editable
                    |> fire "Grant View orders to all roles" False
                    |> Expect.equal (Ok [ denying ViewOrders Picker, denying ViewOrders Dispatcher, denying ViewOrders Supervisor ])
        , test "an inherited granted cell counts as granted: it is not asked to be granted again" <|
            \_ ->
                viewIt editable
                    |> fire "Grant View orders to all roles" True
                    |> Expect.equal (Ok [])
        , test "a locked role has no checkbox, and says why in the header" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ H.none (checkboxNamed "Grant all permissions for Administrator")
                        , H.has [ H.attr "role" "columnheader", Selector.class "klar-permissions__th--locked", Selector.text "Administrator" ]
                        ]
        , test "there is no checkbox in a read-only matrix" <|
            \_ ->
                viewIt []
                    |> H.none [ Selector.attribute (Attr.type_ "checkbox") ]
        , test "a header checkbox is remembered by the matrix, as the whole column" <|
            \_ ->
                let
                    event =
                        ( "change", Encode.object [ insideTarget { row = 0, column = 3 } ] )
                in
                internalFor state event |> Expect.notEqual Nothing
        , test "and as the whole row" <|
            \_ ->
                internalFor state ( "change", Encode.object [ insideTarget { row = 4, column = 0 } ] )
                    |> Expect.notEqual Nothing
        , test "a change that does not come from a header checkbox is not remembered" <|
            \_ ->
                Expect.all
                    [ \_ -> internalFor state ( "change", Encode.object [ target { row = 4, column = 3 } ] ) |> Expect.equal Nothing
                    , \_ -> internalFor state ( "change", Encode.object [ ( "target", Encode.object [] ) ] ) |> Expect.equal Nothing
                    ]
                    ()
        ]



-- THE FILTER AND THE GROUPS


filterTests : Test
filterTests =
    describe "the filter"
        [ test "the filter box is named, and sends what is typed" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "input", Selector.id "roles-filter" ]
                    |> Expect.all
                        [ \_ -> viewIt editable |> H.has [ Selector.tag "label", Selector.containing [ Selector.text "Filter permissions" ] ]
                        , \_ -> PermissionMatrix.query (typed "stock") |> Expect.equal "stock"
                        ]
        , test "only the permissions that match are shown, with their group, and the count" <|
            \_ ->
                viewWith editable (PermissionMatrix.setQuery "adjust" state)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-permissions__th--permission" ] >> Query.count (Expect.equal 1)
                        , Query.has [ Selector.class "klar-permissions__th--group", Selector.text "Stock" ]
                        , Query.hasNot [ Selector.text "Edit orders" ]
                        , Query.has [ Selector.class "klar-permissions__note", Selector.text "1 of 6 permissions match" ]
                        ]
        , test "no match: no grid, and a state that says what was searched for" <|
            \_ ->
                viewWith editable (PermissionMatrix.setQuery "zzz" state)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.tag "table" ]
                        , Query.has [ Selector.text "No permission matches \"zzz\"" ]
                        ]
        , test "groups with a match are open while the filter is used, even when folded" <|
            \_ ->
                viewWith editable (state |> PermissionMatrix.setCollapsedGroups [ "Orders", "Stock" ] |> PermissionMatrix.setQuery "view")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-permissions__th--permission" ]
                    |> Query.count (Expect.equal 2)
        , test "the folded groups come back when the filter is cleared" <|
            \_ ->
                viewWith editable (state |> PermissionMatrix.setCollapsedGroups [ "Orders" ] |> PermissionMatrix.setQuery "view" |> PermissionMatrix.setQuery "")
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-permissions__th--permission" ]
                    |> Query.count (Expect.equal 3)
        , test "a column checkbox acts on the permissions that are shown, and says so" <|
            \_ ->
                let
                    html =
                        viewWith editable (PermissionMatrix.setQuery "stock" state)
                in
                Expect.all
                    [ \_ ->
                        html
                            |> Query.fromHtml
                            |> Query.find (checkboxNamed "Grant the 2 permissions shown for Supervisor")
                            |> Event.simulate (Event.check True)
                            |> Event.toResult
                            |> Result.map fromMsg
                            |> Expect.equal (Ok [ the AdjustStock Supervisor ])
                    , \_ -> H.none (checkboxNamed "Grant all permissions for Supervisor") html
                    ]
                    ()
        , test "the state keeps what was typed" <|
            \_ ->
                PermissionMatrix.query (PermissionMatrix.setQuery "stock" state) |> Expect.equal "stock"
        ]


{-| The state after text was typed in the filter box.
-}
typed : String -> PermissionMatrix.State
typed text =
    case
        viewIt editable
            |> Query.fromHtml
            |> Query.find [ Selector.tag "input", Selector.id "roles-filter" ]
            |> Event.simulate (Event.input text)
            |> Event.toResult
    of
        Ok (MatrixMsg inner) ->
            Tuple.first (PermissionMatrix.update inner state)

        _ ->
            state


groupTests : Test
groupTests =
    describe "folded groups"
        [ test "a folded group has its row and no permissions, and says what it holds" <|
            \_ ->
                viewWith editable (PermissionMatrix.setCollapsedGroups [ "Stock" ] state)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-permissions__th--permission" ] >> Query.count (Expect.equal 4)
                        , Query.has [ H.attr "aria-label" "Stock, Supervisor: 1 of 2 granted", Selector.text "1/2" ]
                        , Query.has [ Selector.class "klar-permissions__th--group", H.attr "aria-expanded" "false" ]
                        ]
        , test "every group row counts its members per role from the one pass, folded or open, also under a filter" <|
            \_ ->
                let
                    labels collapsed query =
                        viewWith editable (state |> PermissionMatrix.setCollapsedGroups collapsed |> PermissionMatrix.setQuery query)
                            |> Query.fromHtml
                            |> Query.findAll [ Selector.class "klar-permissions__cell--summary" ]
                            |> Query.count (Expect.equal 8)
                in
                Expect.all
                    [ \_ -> labels [] ""
                    , \_ ->
                        viewWith editable (PermissionMatrix.setCollapsedGroups [ "Orders", "Stock" ] state)
                            |> Query.fromHtml
                            |> Expect.all
                                [ Query.has [ H.attr "aria-label" "Orders, Picker: 1 of 3 granted" ]
                                , Query.has [ H.attr "aria-label" "Orders, Supervisor: 2 of 3 granted" ]
                                , Query.has [ H.attr "aria-label" "Orders, Administrator: 3 of 3 granted" ]
                                , Query.has [ H.attr "aria-label" "Stock, Dispatcher: 1 of 2 granted" ]
                                , Query.has [ H.attr "aria-label" "Stock, Administrator: 2 of 2 granted" ]
                                ]
                    , \_ ->
                        -- the filter shows "view orders" and "view stock": the groups count those only
                        viewWith editable (PermissionMatrix.setQuery "view" state)
                            |> Query.fromHtml
                            |> Expect.all
                                [ Query.has [ H.attr "aria-label" "Orders, Supervisor: 1 of 1 granted" ]
                                , Query.has [ H.attr "aria-label" "Stock, Dispatcher: 1 of 1 granted" ]
                                ]
                    ]
                    ()
        , test "the folded groups are in the state, in order" <|
            \_ ->
                PermissionMatrix.collapsedGroups (PermissionMatrix.setCollapsedGroups [ "Stock", "Orders" ] state)
                    |> Expect.equal [ "Orders", "Stock" ]
        , test "a column checkbox still acts on the permissions of a folded group" <|
            \_ ->
                viewWith editable (PermissionMatrix.setCollapsedGroups [ "Stock", "Orders" ] state)
                    |> Query.fromHtml
                    |> Query.find (checkboxNamed "Grant all permissions for Supervisor")
                    |> Event.simulate (Event.check True)
                    |> Event.toResult
                    |> Result.map fromMsg
                    |> Expect.equal (Ok [ the CancelOrders Supervisor, the AdjustStock Supervisor, the ExportReports Supervisor ])
        , test "names are read from the matrix of each render, so the same state shows them in another language" <|
            \_ ->
                let
                    norwegian =
                        PermissionMatrix.matrix
                            { roles = [ PermissionMatrix.role Picker "Plukker" ]
                            , roleKey = roleKey
                            , permissions =
                                [ PermissionMatrix.permission ViewOrders "Se ordrer" |> PermissionMatrix.inGroup "Ordrer"
                                , PermissionMatrix.permission ViewStock "Se lager" |> PermissionMatrix.inGroup "Lager"
                                ]
                            , permissionKey = permissionKey
                            , cell = cellOf grants
                            }

                    folded =
                        -- the folded groups are remembered by name: the application folds the same
                        -- groups under their new names when it switches language
                        PermissionMatrix.setCollapsedGroups [ "Lager" ] state
                in
                PermissionMatrix.view MatrixMsg editable folded norwegian
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.text "Ordrer" ]
                        , Query.has [ Selector.text "Plukker" ]
                        , Query.has [ Selector.text "Se ordrer" ]
                        , Query.hasNot [ Selector.text "Se lager" ]
                        , Query.findAll [ Selector.class "klar-permissions__th--group", H.attr "aria-expanded" "false" ]
                            >> Query.first
                            >> Query.has [ Selector.text "Lager" ]
                        ]
        ]



-- UNSAVED CHANGES


baseline : Role -> Permission -> PermissionMatrix.Cell
baseline role permission =
    -- as saved: the supervisor could not edit orders, and the dispatcher had view orders directly
    if role == Supervisor && permission == EditOrders then
        PermissionMatrix.direct PermissionMatrix.denied

    else if role == Dispatcher && permission == ViewOrders then
        PermissionMatrix.direct PermissionMatrix.granted

    else
        cellOf grants role permission


savedTests : Test
savedTests =
    describe "unsaved changes"
        [ test "cells that differ from the saved value are marked with a dot and the words, and counted" <|
            \_ ->
                viewIt (PermissionMatrix.saved baseline :: editable)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has (cellNamed "Supervisor, Edit orders, granted, unsaved change")
                        , Query.find (cellNamed "Supervisor, Edit orders, granted, unsaved change")
                            >> Query.has [ Selector.class "klar-permissions__cell--changed", Selector.class "klar-permissions__dot" ]
                        , Query.find [ Selector.class "klar-permissions__changes" ]
                            >> Query.has [ Selector.text "2 unsaved changes" ]
                        ]
        , test "an own access against inheriting is a change, even when what is shown is the same" <|
            \_ ->
                viewIt (PermissionMatrix.saved baseline :: editable)
                    |> H.has (cellNamed "Dispatcher, View orders, granted, inherited from Picker, unsaved change")
        , test "one change is counted in the singular" <|
            \_ ->
                viewIt (PermissionMatrix.saved (\r p -> cellOf (Set.insert ( roleKey Supervisor, permissionKey CancelOrders ) grants) r p) :: editable)
                    |> H.inside [ Selector.class "klar-permissions__changes" ] [ Selector.text "1 unsaved change" ]
        , test "nothing differs: no marks, and no count" <|
            \_ ->
                viewIt (PermissionMatrix.saved (cellOf grants) :: editable)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.hasNot [ Selector.class "klar-permissions__cell--changed" ]
                        , Query.find [ Selector.class "klar-permissions__changes" ] >> Query.hasNot [ Selector.text "unsaved" ]
                        ]
        , test "without saved values there is no count and no mark" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ H.none [ Selector.class "klar-permissions__changes" ]
                        , H.none [ Selector.class "klar-permissions__cell--changed" ]
                        ]
        , test "the count is of the whole matrix, not of what the filter shows" <|
            \_ ->
                viewWith (PermissionMatrix.saved baseline :: editable) (PermissionMatrix.setQuery "stock" state)
                    |> H.inside [ Selector.class "klar-permissions__changes" ] [ Selector.text "2 unsaved changes" ]
        , test "unsavedChanges lists the cells that are counted, with the own access they have now, for the save" <|
            \_ ->
                PermissionMatrix.unsavedChanges baseline (theMatrix (cellOf grants))
                    |> summaryOf
                    |> Expect.equal
                        [ -- the dispatcher inherits view orders now: what was stored for it goes
                          inheritingAgain ViewOrders Dispatcher
                        , the EditOrders Supervisor
                        ]
        , test "unsavedChanges is empty when nothing differs, and leaves out a key that was seen before" <|
            \_ ->
                let
                    twice =
                        PermissionMatrix.matrix
                            { roles = [ PermissionMatrix.role Picker "Picker", PermissionMatrix.role Picker "Picker again" ]
                            , roleKey = roleKey
                            , permissions = [ PermissionMatrix.permission ViewOrders "View orders" ]
                            , permissionKey = permissionKey
                            , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.granted
                            }
                in
                Expect.all
                    [ \_ -> PermissionMatrix.unsavedChanges (cellOf grants) (theMatrix (cellOf grants)) |> Expect.equal []
                    , \_ ->
                        PermissionMatrix.unsavedChanges (\_ _ -> PermissionMatrix.direct PermissionMatrix.denied) twice
                            |> summaryOf
                            |> Expect.equal [ the ViewOrders Picker ]
                    ]
                    ()
        , test "unsavedChanges agrees with the count above the grid in a big matrix" <|
            \_ ->
                let
                    before r p =
                        PermissionMatrix.direct (PermissionMatrix.fromBool (modBy 7 (r * 3 + p) == 0))
                in
                PermissionMatrix.unsavedChanges (\r p -> before r p) (bigMatrix 120 9)
                    |> List.length
                    |> (\n ->
                            PermissionMatrix.view (\_ -> ()) [ PermissionMatrix.onChange (\_ -> ()), PermissionMatrix.saved before ] state (bigMatrix 120 9)
                                |> Query.fromHtml
                                |> Query.find [ Selector.class "klar-permissions__changes" ]
                                |> Query.has [ Selector.text (String.fromInt n ++ " unsaved changes") ]
                       )
        ]



-- ANNOUNCEMENTS


announcementTests : Test
announcementTests =
    let
        live html =
            html
                |> Query.fromHtml
                |> Query.find [ H.attr "aria-live" "polite" ]

        announced given current =
            PermissionMatrix.view MatrixMsg editable current (theMatrix (cellOf given))
                |> live
    in
    describe "announcements"
        [ test "nothing is announced before the person has done something" <|
            \_ ->
                announced grants state |> Query.hasNot [ Selector.text "granted" ]
        , test "a change is announced from the value that the application gave afterwards" <|
            \_ ->
                let
                    acted =
                        state |> through (click (place CancelOrders Supervisor))

                    now =
                        Set.insert ( roleKey Supervisor, permissionKey CancelOrders ) grants
                in
                announced now acted |> Query.has [ Selector.text "Cancel orders granted to Supervisor" ]
        , test "a change that the application did not make is not announced as made" <|
            \_ ->
                let
                    acted =
                        state |> through (click (place CancelOrders Supervisor))
                in
                announced grants acted |> Query.has [ Selector.text "Cancel orders denied to Supervisor" ]
        , test "a denied change is announced too" <|
            \_ ->
                let
                    acted =
                        state |> through (keyDown " " (place EditOrders Supervisor))

                    now =
                        Set.remove ( roleKey Supervisor, permissionKey EditOrders ) grants
                in
                announced now acted |> Query.has [ Selector.text "Edit orders denied to Supervisor" ]
        , test "a whole role is announced as how much of it is granted" <|
            \_ ->
                let
                    acted =
                        state |> through ( "change", Encode.object [ insideTarget { row = 0, column = 3 } ] )
                in
                announced grants acted |> Query.has [ Selector.text "Supervisor: 3 of 6 permissions granted" ]
        , test "a whole permission is announced as how many roles have it, the locked ones too, as the row shows them" <|
            \_ ->
                let
                    acted =
                        state |> through ( "change", Encode.object [ insideTarget { row = 4, column = 0 } ] )
                in
                announced grants acted |> Query.has [ Selector.text "Cancel orders: granted to 1 of 4 roles" ]
        , test "the region is polite and always on the page" <|
            \_ ->
                viewIt editable
                    |> H.has [ H.attr "aria-live" "polite", H.attr "role" "status" ]
        ]



-- READ ONLY


readOnlyTests : Test
readOnlyTests =
    describe "read-only"
        [ test "without onChange nothing can be changed, and the grid says so" <|
            \_ ->
                viewIt []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find theTable >> Query.has [ H.attr "aria-readonly" "true" ]
                        , Query.has [ Selector.class "klar-permissions--readonly" ]
                        , Query.hasNot [ Selector.class "klar-permissions__cell--editable" ]
                        ]
        , test "no click or key makes a change, and no event is listened to on the table" <|
            \_ ->
                viewIt []
                    |> Expect.all
                        [ \html -> H.sends theTable (click (place CancelOrders Supervisor)) html |> Expect.err
                        , \html -> H.sends theTable (keyDown " " (place CancelOrders Supervisor)) html |> Expect.err
                        ]
        , test "every cell shows its state as an icon and a word" <|
            \_ ->
                viewIt []
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find (cellNamed "Supervisor, Cancel orders, denied")
                            >> Query.has [ Selector.text "Denied", Selector.class "klar-icon--minus" ]
                        , Query.find (cellNamed "Supervisor, Edit orders, granted")
                            >> Query.has [ Selector.text "Granted", Selector.class "klar-icon--check" ]
                        ]
        , test "the grid can still be moved through with the keys, and a group folded" <|
            \_ ->
                H.sends theScroll (keyDown "ArrowDown" { row = 2, column = 1 }) (viewIt [])
                    |> Result.map (always ())
                    |> Expect.equal (Ok ())
        ]



-- LOCKED ROLES


lockedMatrix : List ( String, Maybe String ) -> Query.Single PermissionMatrix.Msg
lockedMatrix roles =
    PermissionMatrix.view identity
        []
        (PermissionMatrix.init "same")
        (PermissionMatrix.matrix
            { roles =
                List.map
                    (\( key, reason ) ->
                        case reason of
                            Just text ->
                                PermissionMatrix.role key (String.toUpper key) |> PermissionMatrix.locked text

                            Nothing ->
                                PermissionMatrix.role key (String.toUpper key)
                    )
                    roles
            , roleKey = identity
            , permissions = [ PermissionMatrix.permission "view" "View orders" ]
            , permissionKey = identity
            , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.granted
            }
        )
        |> Query.fromHtml


lockedTests : Test
lockedTests =
    describe "locked roles"
        [ test "the reason is written under the grid, with a lock" <|
            \_ ->
                viewIt editable
                    |> H.inside [ Selector.class "klar-permissions__locked-list" ]
                        [ Selector.text "Administrator: "
                        , Selector.text "Administrator always has every permission"
                        , Selector.containing [ Selector.class "klar-icon--lock" ]
                        ]
        , test "a role column is wide enough for the word Administrator with its lock" <|
            \_ -> Expect.equal True (String.contains "--_col-w: 132px" Css.rules)
        , test "a long word of a role's name may break at syllables, and nothing is lost" <|
            \_ ->
                [ "Administrator", "Regnskapsmedarbeider", "Customer representative", "Representative (north) administrator", "Økonomimedarbeider", "WWWWWWWWWWWWWWWWWW", "", "a  b" ]
                    |> List.map (View.nameParts >> String.join "-")
                    |> Expect.equal [ "Administrator", "Regnskaps-medar-bei-der", "Customer repre-sen-tative", "Repre-sen-tative (north) administrator", "Øko-nomi-medar-bei-der", "WWWWWWWWWWWWWWWWWW", "", "a  b" ]
        , fuzz Fuzz.string "the parts of a name are the name" <|
            \name -> String.concat (View.nameParts name) |> Expect.equal name
        , test "a header is named by its role" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-permissions__th--locked" ]
                    |> Query.has [ H.attr "aria-label" "Administrator" ]
        , test "roles locked for the same reason share one line, and one id, with their names before it" <|
            \_ ->
                Expect.all
                    [ Query.findAll [ Selector.tag "li" ] >> Query.count (Expect.equal 2)
                    , Query.has [ Selector.text "A, C: " ]
                    , Query.has [ Selector.text "B: " ]

                    -- what the headers and cells are described by: the reason, without the names
                    , Query.find [ Selector.id "same/reason/a" ] >> Query.has [ Selector.exactText "Set by the head office" ]
                    , Query.find [ Selector.id "same/reason/a" ] >> Query.hasNot [ Selector.text "A, C: " ]
                    , Query.find [ Selector.id "same/reason/b" ] >> Query.has [ Selector.exactText "Not in use" ]
                    , Query.find [ Selector.id "same/reason/b" ] >> Query.hasNot [ Selector.text "B: " ]
                    , Query.findAll [ Selector.tag "th", H.attr "aria-describedby" "same/reason/a" ] >> Query.count (Expect.equal 2)
                    ]
                    (lockedMatrix [ ( "a", Just "Set by the head office" ), ( "b", Just "Not in use" ), ( "c", Just "Set by the head office" ), ( "d", Nothing ) ])
        , test "when every role is locked for the same reason the line is the reason alone" <|
            \_ ->
                Expect.all
                    [ Query.findAll [ Selector.tag "li" ] >> Query.count (Expect.equal 1)
                    , Query.find [ Selector.id "same/reason/a" ] >> Query.has [ Selector.exactText "Set by the head office" ]
                    , Query.hasNot [ Selector.text "A, B, C: " ]
                    , Query.findAll [ Selector.tag "th", H.attr "aria-describedby" "same/reason/a" ] >> Query.count (Expect.equal 3)
                    ]
                    (lockedMatrix (List.map (\key -> ( key, Just "Set by the head office" )) [ "a", "b", "c" ]))
        , test "the header and every cell of the column refer to the reason, and it is on the page" <|
            \_ ->
                let
                    reasonId =
                        "roles/reason/administrator"
                in
                viewIt editable
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.id reasonId ]
                        , Query.find (cellNamed "Administrator, Cancel orders, granted, locked") >> Query.has [ H.attr "aria-describedby" reasonId ]
                        , Query.find [ Selector.class "klar-permissions__th--locked" ] >> Query.has [ H.attr "aria-describedby" reasonId ]
                        ]
        , test "the header of a locked role is the stop itself: it has an id and a place" <|
            \_ ->
                viewIt editable
                    |> H.has [ Selector.class "klar-permissions__th--locked", Selector.id "roles/h/radministrator", H.attr "data-c" "4" ]
        , test "a locked role without a reason still says that it is locked" <|
            \_ ->
                PermissionMatrix.view MatrixMsg
                    editable
                    state
                    (PermissionMatrix.matrix
                        { roles = [ PermissionMatrix.role Picker "Picker" |> PermissionMatrix.locked "  " ]
                        , roleKey = roleKey
                        , permissions = [ PermissionMatrix.permission ViewOrders "View orders" ]
                        , permissionKey = permissionKey
                        , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
                        }
                    )
                    |> H.has [ Selector.text "Picker: ", Selector.text "This role cannot be changed" ]
        , test "no role is locked: no list" <|
            \_ ->
                PermissionMatrix.view MatrixMsg
                    editable
                    state
                    (PermissionMatrix.matrix
                        { roles = [ PermissionMatrix.role Picker "Picker" ]
                        , roleKey = roleKey
                        , permissions = [ PermissionMatrix.permission ViewOrders "View orders" ]
                        , permissionKey = permissionKey
                        , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
                        }
                    )
                    |> H.none [ Selector.class "klar-permissions__locked-list" ]
        ]



-- REMOTE


remoteTests : Test
remoteTests =
    let
        remote data =
            PermissionMatrix.viewRemote MatrixMsg [ PermissionMatrix.onRetry Reload ] state data
    in
    describe "remote data"
        [ test "loading and not asked show a skeleton in the shape of a grid, busy, with a status" <|
            \_ ->
                Expect.all
                    (List.map
                        (\data -> \_ -> remote data |> H.has [ H.attr "aria-busy" "true", Selector.class "klar-permissions--skeleton" ])
                        [ Remote.NotAsked, Remote.Loading ]
                    )
                    ()
        , test "the skeleton has a header row and rows of cells" <|
            \_ ->
                remote Remote.Loading
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-permissions__skeleton-row" ] >> Query.count (Expect.equal 7)
                        , Query.has [ H.attr "role" "status", Selector.text "Loading permissions" ]
                        ]
        , test "a failure shows the problem and a retry button that sends the message" <|
            \_ ->
                let
                    html =
                        remote (Remote.Failed (Remote.problem Remote.network))
                in
                Expect.all
                    [ \_ -> H.has [ Selector.text "Try again" ] html
                    , \_ -> H.sends [ Selector.tag "button", Selector.containing [ Selector.text "Try again" ] ] ( "click", Encode.object [] ) html |> Expect.equal (Ok Reload)
                    ]
                    ()
        , test "success shows the matrix" <|
            \_ ->
                remote (Remote.Loaded (theMatrix (cellOf grants)))
                    |> H.has [ Selector.tag "table" ]
        , test "no roles and no permissions have states of their own" <|
            \_ ->
                let
                    none roles permissions =
                        PermissionMatrix.view MatrixMsg
                            editable
                            state
                            (PermissionMatrix.matrix
                                { roles = roles
                                , roleKey = roleKey
                                , permissions = permissions
                                , permissionKey = permissionKey
                                , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
                                }
                            )
                in
                Expect.all
                    [ \_ -> none [] [ PermissionMatrix.permission ViewOrders "View orders" ] |> H.has [ Selector.text "No roles to show" ]
                    , \_ -> none [ PermissionMatrix.role Picker "Picker" ] [] |> H.has [ Selector.text "No permissions to show" ]
                    ]
                    ()
        , test "the frame has the id of init and can take focus in every state, so Klar.focus finds it after Try again" <|
            \_ ->
                Expect.all
                    (List.map
                        (\data ->
                            \_ ->
                                remote data
                                    |> Query.fromHtml
                                    |> Query.has
                                        [ Selector.id "roles"
                                        , Selector.attribute (Attr.tabindex -1)
                                        , Selector.class "klar-permissions"

                                        -- a named group, so a screen reader says where the focus landed
                                        , H.attr "role" "group"
                                        , H.attr "aria-label" "Permissions"
                                        ]
                        )
                        [ Remote.NotAsked
                        , Remote.Loading
                        , Remote.Failed (Remote.problem Remote.network)
                        , Remote.Loaded (theMatrix (cellOf grants))
                        , Remote.refresh (Remote.Loaded (theMatrix (cellOf grants)))
                        , oldData
                        , Remote.Loaded (PermissionMatrix.matrix { roles = [], roleKey = roleKey, permissions = [], permissionKey = permissionKey, cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied })
                        ]
                    )
                    ()
        , test "the name of the frame is the name of the grid: the one given, or the default" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        PermissionMatrix.viewRemote MatrixMsg [ PermissionMatrix.ariaLabel "Warehouse roles" ] state Remote.Loading
                            |> Query.fromHtml
                            |> Query.has [ H.attr "role" "group", H.attr "aria-label" "Warehouse roles" ]
                    , \_ ->
                        PermissionMatrix.viewRemote MatrixMsg [ PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) ] state (Remote.Failed (Remote.problem Remote.network))
                            |> Query.fromHtml
                            |> Query.has [ H.attr "role" "group", H.attr "aria-label" "Tilganger" ]
                    ]
                    ()
        , test "the status is the first child of the frame in Loading, Failed and Loaded: empty at first, the failure said by the same element, no alert" <|
            \_ ->
                let
                    first data =
                        remote data |> Query.fromHtml |> Query.children [] |> Query.index 0

                    failed =
                        Remote.Failed (Remote.problem Remote.network)
                in
                Expect.all
                    [ \_ -> first Remote.Loading |> Query.has [ H.attr "role" "status", Selector.text "Loading permissions" ]
                    , \_ -> first failed |> Query.has [ H.attr "role" "status", Selector.text (Remote.title Locale.en (Remote.problem Remote.network)) ]
                    , \_ -> first (Remote.Loaded (theMatrix (cellOf grants))) |> Query.has [ H.attr "role" "status", H.attr "aria-live" "polite" ]
                    , \_ -> remote failed |> Query.fromHtml |> Query.findAll [ H.attr "role" "alert" ] |> Query.count (Expect.equal 0)
                    ]
                    ()
        , test "the frame holds the same slots in Loaded, while refreshing and with old data: toolbar, grid, notes" <|
            \_ ->
                let
                    slots data =
                        remote data |> Query.fromHtml |> Query.children []

                    shape data =
                        Expect.all
                            [ \_ -> slots data |> Query.index 0 |> Query.has [ H.attr "role" "status" ]
                            , \_ -> slots data |> Query.index 1 |> Query.has [ Selector.class "klar-permissions__toolbar" ]
                            , \_ -> slots data |> Query.index 2 |> Query.has [ Selector.class "klar-permissions__scroll" ]
                            , \_ -> slots data |> Query.count (\n -> slots (Remote.Loaded (theMatrix (cellOf grants))) |> Query.count (Expect.equal n))
                            , \_ -> remote data |> Query.fromHtml |> Query.find [ Selector.class "klar-permissions__toolbar" ] |> Query.children [] |> Query.index 0 |> Query.has [ Selector.class "klar-permissions__filter" ]
                            ]
                            ()
                in
                Expect.all
                    [ \_ -> shape (Remote.Loaded (theMatrix (cellOf grants)))
                    , \_ -> shape (Remote.refresh (Remote.Loaded (theMatrix (cellOf grants))))
                    , \_ -> shape oldData
                    ]
                    ()
        , test "data that is being refreshed stays as it is, editable, dimmed and busy" <|
            \_ ->
                remote (Remote.refresh (Remote.Loaded (theMatrix (cellOf grants))))
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.id "roles", Selector.class "klar-refreshing", H.attr "aria-busy" "true" ]
                        , Query.find [ Selector.tag "table" ] >> Query.has [ H.attr "role" "grid" ]
                        , Query.hasNot [ Selector.class "klar-stale" ]
                        ]
        , test "the frame and the grid are the same in Loaded and while refreshing, so the focus in the grid stays" <|
            \_ ->
                let
                    shape html =
                        html
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "table" ]
                            |> Query.findAll [ Selector.attribute (Attr.tabindex 0) ]
                            |> Query.count (Expect.equal 1)
                in
                Expect.all
                    [ \_ -> shape (remote (Remote.Loaded (theMatrix (cellOf grants))))
                    , \_ -> shape (remote (Remote.refresh (Remote.Loaded (theMatrix (cellOf grants)))))
                    , \_ -> shape (remote oldData)
                    ]
                    ()
        , test "old data whose refresh failed says so above the grid, with a retry that sends the message" <|
            \_ ->
                let
                    html =
                        remote oldData
                in
                Expect.all
                    [ \_ -> html |> H.inside [ Selector.class "klar-permissions__toolbar" ] [ Selector.class "klar-stale", Selector.text "Old data from 00:00" ]
                    , \_ -> html |> H.has [ Selector.tag "table" ]
                    , \_ -> html |> H.hasNot [ Selector.class "klar-refreshing" ]
                    , \_ -> H.sends [ Selector.class "klar-stale", Selector.tag "button" ] ( "click", Encode.object [] ) html |> Expect.equal (Ok Reload)
                    ]
                    ()
        , test "the time of old data is in the zone of the settings" <|
            \_ ->
                PermissionMatrix.viewRemote MatrixMsg
                    [ PermissionMatrix.settings (Settings.withZone (Time.customZone 120 []) Settings.default) ]
                    state
                    oldData
                    |> H.has [ Selector.class "klar-stale", Selector.text "Old data from 02:00" ]
        , test "old data that is refreshed again is busy, and its retry shows that it is on its way" <|
            \_ ->
                remote (Remote.refresh oldData)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.id "roles", Selector.class "klar-refreshing", H.attr "aria-busy" "true" ]
                        , Query.find [ Selector.class "klar-stale", Selector.tag "button" ] >> Query.has [ H.attr "aria-busy" "true" ]
                        ]
        ]


{-| Grants that were loaded at midnight (UTC), and then a refresh a minute later that failed.
-}
oldData : Remote.Remote (Matrix Role Permission)
oldData =
    let
        loaded =
            Remote.refreshWith Remote.Loading (Ok (theMatrix (cellOf grants))) (Time.millisToPosix 0)
    in
    Remote.refreshWith (Remote.refresh loaded) (Err (Remote.problem Remote.network)) (Time.millisToPosix 60000)



-- NORWEGIAN


localeTests : Test
localeTests =
    describe "Norwegian"
        [ test "the names of cells, the filter, the checkboxes and the notes" <|
            \_ ->
                viewIt (PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) :: PermissionMatrix.saved baseline :: editable)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ H.attr "aria-label" "Tilganger" ]
                        , Query.has (cellNamed "Supervisor, Cancel orders, nektet")
                        , Query.has (cellNamed "Dispatcher, View orders, tillatt, arvet fra Picker, ulagret endring")
                        , Query.has (cellNamed "Administrator, View orders, tillatt, låst")
                        , Query.has (checkboxNamed "Gi Supervisor alle tilganger")
                        , Query.has (checkboxNamed "Gi Cancel orders til alle roller")
                        , Query.has [ Selector.tag "label", Selector.containing [ Selector.text "Filtrer tilganger" ] ]
                        , Query.has [ Selector.text "2 ulagrede endringer" ]
                        ]
        , test "read-only words and the skeleton in Norwegian" <|
            \_ ->
                viewIt [ PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) ]
                    |> H.has [ Selector.text "Nektet", Selector.text "Tillatt", Selector.text "Picker" ]
        , test "the failure and the empty states in Norwegian" <|
            \_ ->
                Expect.all
                    [ \_ -> PermissionMatrix.viewRemote MatrixMsg [ PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) ] state Remote.Loading |> H.has [ Selector.text "Laster tilganger" ]
                    , \_ -> viewWith [ PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) ] (PermissionMatrix.setQuery "zzz" state) |> H.has [ Selector.text "Ingen tilganger samsvarer med «zzz»" ]
                    ]
                    ()
        , test "an announcement in Norwegian" <|
            \_ ->
                let
                    acted =
                        state |> through (click (place CancelOrders Supervisor))
                in
                PermissionMatrix.view MatrixMsg (PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) :: editable) acted (theMatrix (cellOf (Set.insert ( roleKey Supervisor, permissionKey CancelOrders ) grants)))
                    |> H.has [ Selector.text "Cancel orders: tillatt for Supervisor" ]
        ]



-- THE ORDER OF THE ATTRIBUTES


listTests : Test
listTests =
    describe "attributes"
        [ test "the order does not matter" <|
            \_ ->
                let
                    a =
                        viewIt [ PermissionMatrix.onChange Changed, PermissionMatrix.saved baseline, PermissionMatrix.ariaLabel "x" ]

                    b =
                        viewIt [ PermissionMatrix.ariaLabel "x", PermissionMatrix.saved baseline, PermissionMatrix.onChange Changed ]
                in
                Expect.equal (Query.fromHtml a |> Query.find [ Selector.class "klar-permissions__changes" ] |> Query.has [ Selector.text "2 unsaved changes" ])
                    (Query.fromHtml b |> Query.find [ Selector.class "klar-permissions__changes" ] |> Query.has [ Selector.text "2 unsaved changes" ])
        , test "a later attribute wins" <|
            \_ ->
                viewIt [ PermissionMatrix.ariaLabel "first", PermissionMatrix.ariaLabel "second" ]
                    |> H.inside theTable [ H.attr "aria-label" "second" ]
        ]



-- SIZE


bigPermissions : Int -> List (PermissionMatrix.Permission Int)
bigPermissions n =
    List.range 1 n
        |> List.map (\i -> PermissionMatrix.permission i ("Permission " ++ String.fromInt i))


bigRoles : Int -> List (PermissionMatrix.Role Int)
bigRoles n =
    List.range 1 n
        |> List.map (\i -> PermissionMatrix.role i ("Role " ++ String.fromInt i))


bigMatrix : Int -> Int -> Matrix Int Int
bigMatrix permissions roles =
    PermissionMatrix.matrix
        { roles = bigRoles roles
        , roleKey = String.fromInt
        , permissions = bigPermissions permissions
        , permissionKey = String.fromInt
        , cell =
            \r p ->
                PermissionMatrix.direct (PermissionMatrix.fromBool (modBy 3 (r + p) == 0))
        }


sizeTests : Test
sizeTests =
    describe "size"
        [ test "200 permissions and 25 roles: 5 000 cells, and none of them has a handler of its own" <|
            \_ ->
                PermissionMatrix.view (\_ -> ()) [ PermissionMatrix.onChange (\_ -> ()) ] state (bigMatrix 200 25)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ H.attr "role" "gridcell" ] >> Query.count (Expect.equal 5000)
                        , Query.find theTable >> Query.has [ H.attr "aria-rowcount" "201", H.attr "aria-colcount" "26" ]
                        ]
        , test "more than 500 permissions are cut, and the note says how many there are" <|
            \_ ->
                PermissionMatrix.view (\_ -> ()) [ PermissionMatrix.onChange (\_ -> ()) ] state (bigMatrix 620 3)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-permissions__th--permission" ] >> Query.count (Expect.equal 500)
                        , Query.has [ Selector.class "klar-permissions__note", Selector.text "Showing the first 500 of 620 permissions. Use the filter to narrow the list." ]
                        ]
        , test "a header checkbox acts on all the permissions, also those that are cut" <|
            \_ ->
                PermissionMatrix.view (\_ -> 0) [ PermissionMatrix.onChange List.length ] state (bigMatrix 620 3)
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "input", H.attr "aria-label" "Grant all permissions for Role 1" ]
                    |> Event.simulate (Event.check True)
                    |> Event.toResult
                    -- 207 of the 620 are granted already (every third one), so 413 change
                    |> Expect.equal (Ok 413)
        , test "200 permissions and 12 roles: the counts, the unsaved count and the header summaries come out right" <|
            \_ ->
                let
                    -- role 1 has everything, role 2 nothing, the others the even permissions; role 12 is locked
                    granted r p =
                        r == 1 || (r >= 3 && modBy 2 p == 0)

                    theBig =
                        PermissionMatrix.matrix
                            { roles =
                                List.range 1 12
                                    |> List.map
                                        (\r ->
                                            if r == 12 then
                                                PermissionMatrix.role r ("Role " ++ String.fromInt r) |> PermissionMatrix.locked "Fixed"

                                            else
                                                PermissionMatrix.role r ("Role " ++ String.fromInt r)
                                        )
                            , roleKey = String.fromInt
                            , permissions = List.range 1 200 |> List.map (\p -> PermissionMatrix.permission p ("Permission " ++ String.fromInt p))
                            , permissionKey = String.fromInt
                            , cell = \r p -> PermissionMatrix.direct (PermissionMatrix.fromBool (granted r p))
                            }

                    viewBig attributes =
                        PermissionMatrix.view (\_ -> 0) attributes state theBig
                            |> Query.fromHtml

                    clicked label yes =
                        viewBig [ PermissionMatrix.onChange List.length ]
                            |> Query.find [ Selector.tag "input", H.attr "aria-label" label ]
                            |> Event.simulate (Event.check yes)
                            |> Event.toResult
                in
                -- granted cells: role 1 has 200, roles 3 to 12 have 100 each: 1 200; all of them differ from "all denied"
                Expect.all
                    [ \_ -> viewBig [] |> Query.findAll [ H.attr "role" "gridcell" ] |> Query.count (Expect.equal 2400)
                    , \_ ->
                        PermissionMatrix.view (\_ -> 0) [ PermissionMatrix.onChange List.length, PermissionMatrix.saved (\_ _ -> PermissionMatrix.direct PermissionMatrix.denied) ] state theBig
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-permissions__changes", Selector.text "1,200 unsaved changes" ]
                    , \_ ->
                        -- 9 roles (role 1 has all, role 2 none, the locked one no checkbox) and 200 rows, all partly granted
                        viewBig [ PermissionMatrix.onChange List.length ]
                            |> Query.findAll [ Selector.class "klar-check--indeterminate" ]
                            |> Query.count (Expect.equal 209)
                    , \_ -> clicked "Grant all permissions for Role 1" False |> Expect.equal (Ok 200)
                    , \_ -> clicked "Grant all permissions for Role 2" True |> Expect.equal (Ok 200)
                    , \_ -> clicked "Grant all permissions for Role 3" True |> Expect.equal (Ok 100)
                    , -- row 7: role 1 only of the 11 unlocked roles, so ten change; row 8: all but role 2, so one changes
                      \_ -> clicked "Grant Permission 7 to all roles" True |> Expect.equal (Ok 10)
                    , \_ -> clicked "Grant Permission 8 to all roles" True |> Expect.equal (Ok 1)
                    ]
                    ()
        ]



-- INHERITANCE: OVERRIDING AND INHERITING AGAIN


{-| Cells for the tests of inheritance. The picker has "view orders" directly. The dispatcher
only inherits it from the picker. The supervisor has an own value over what it inherits from
the dispatcher: denied for "view orders" (the inherited value is granted), granted for "edit
orders" (the inherited value is granted too), and nothing inherited for "cancel orders".
-}
inheritanceCell : Role -> Permission -> PermissionMatrix.Cell
inheritanceCell role permission =
    case ( role, permission ) of
        ( Picker, ViewOrders ) ->
            PermissionMatrix.direct PermissionMatrix.granted

        ( Dispatcher, ViewOrders ) ->
            PermissionMatrix.cell { own = Nothing, inherited = Just { access = PermissionMatrix.granted, from = Just "Picker" } }

        ( Supervisor, ViewOrders ) ->
            PermissionMatrix.cell { own = Just PermissionMatrix.denied, inherited = Just { access = PermissionMatrix.granted, from = Just "Dispatcher" } }

        ( Supervisor, EditOrders ) ->
            PermissionMatrix.cell { own = Just PermissionMatrix.granted, inherited = Just { access = PermissionMatrix.granted, from = Just "Dispatcher" } }

        ( Supervisor, CancelOrders ) ->
            PermissionMatrix.cell { own = Nothing, inherited = Nothing }

        _ ->
            PermissionMatrix.direct PermissionMatrix.denied


inheritanceView : List (PermissionMatrix.Attribute Role Permission Msg) -> Html Msg
inheritanceView attributes =
    PermissionMatrix.view MatrixMsg attributes state (theMatrix inheritanceCell)


withReset : Place -> ( String, Encode.Value )
withReset at =
    ( "click"
    , Encode.object
        [ ( "target"
          , Encode.object
                [ ( "dataset"
                  , Encode.object
                        [ ( "r", Encode.string (String.fromInt at.row) )
                        , ( "c", Encode.string (String.fromInt at.column) )
                        , ( "reset", Encode.string "1" )
                        ]
                  )
                ]
          )
        ]
    )


inheritanceTests : Test
inheritanceTests =
    let
        html =
            inheritanceView editable
    in
    describe "inheritance"
        [ test "an access can be made and asked about, and kept as a value" <|
            \_ ->
                Expect.all
                    [ \_ -> PermissionMatrix.isGranted PermissionMatrix.granted |> Expect.equal True
                    , \_ -> PermissionMatrix.isGranted PermissionMatrix.denied |> Expect.equal False
                    , \_ -> PermissionMatrix.fromBool True |> Expect.equal PermissionMatrix.granted
                    , \_ -> PermissionMatrix.fromBool False |> Expect.equal PermissionMatrix.denied
                    ]
                    ()
        , test "a cell that only inherits is toggled to an own value of the opposite" <|
            \_ ->
                changesFor (click (place ViewOrders Dispatcher)) html
                    |> Expect.equal (Just [ denying ViewOrders Dispatcher ])
        , test "an own value that is toggled to what would be inherited goes back to inheriting" <|
            \_ ->
                changesFor (click (place ViewOrders Supervisor)) html
                    |> Expect.equal (Just [ inheritingAgain ViewOrders Supervisor ])
        , test "an own value that equals the inherited one is toggled to the opposite, as any value" <|
            \_ ->
                changesFor (click (place EditOrders Supervisor)) html
                    |> Expect.equal (Just [ denying EditOrders Supervisor ])
        , test "a cell with nothing to inherit gets an own value either way" <|
            \_ ->
                Expect.all
                    [ \_ -> changesFor (click (place ViewOrders Picker)) html |> Expect.equal (Just [ denying ViewOrders Picker ])
                    , \_ -> changesFor (click (place CancelOrders Supervisor)) html |> Expect.equal (Just [ the CancelOrders Supervisor ])
                    ]
                    ()
        , test "Delete and Backspace return a cell with an own value over an inherited one to inheriting" <|
            \_ ->
                Expect.all
                    [ \_ -> changesFor (keyDown "Delete" (place ViewOrders Supervisor)) html |> Expect.equal (Just [ inheritingAgain ViewOrders Supervisor ])
                    , \_ -> changesFor (keyDown "Backspace" (place EditOrders Supervisor)) html |> Expect.equal (Just [ inheritingAgain EditOrders Supervisor ])
                    ]
                    ()
        , test "Delete asks for nothing where there is nothing to go back to: inheriting, direct, or locked" <|
            \_ ->
                Expect.all
                    [ \_ -> changesFor (keyDown "Delete" (place ViewOrders Dispatcher)) html |> Expect.equal Nothing
                    , \_ -> changesFor (keyDown "Delete" (place ViewOrders Picker)) html |> Expect.equal Nothing
                    , \_ -> changesFor (keyDown "Delete" (place CancelOrders Supervisor)) html |> Expect.equal Nothing
                    , \_ -> changesFor (keyDown "Delete" (place ViewOrders Administrator)) html |> Expect.equal Nothing
                    ]
                    ()
        , test "a click on the inherit again mark does the same, and only where it is offered" <|
            \_ ->
                Expect.all
                    [ \_ -> changesFor (withReset (place ViewOrders Supervisor)) html |> Expect.equal (Just [ inheritingAgain ViewOrders Supervisor ])
                    , \_ -> changesFor (withReset (place ViewOrders Picker)) html |> Expect.equal Nothing
                    , \_ -> changesFor (withReset (place ViewOrders Dispatcher)) html |> Expect.equal Nothing
                    ]
                    ()
        , test "the mark, the key shortcuts and a class are on the cells that can go back, and only there" <|
            \_ ->
                let
                    markIn name =
                        html
                            |> Query.fromHtml
                            |> Query.find (cellNamed name)
                in
                Expect.all
                    [ \_ -> markIn "Supervisor, View orders, denied, overrides inherited granted from Dispatcher" |> Query.has [ Selector.class "klar-permissions__cell--override", H.attr "aria-keyshortcuts" "Space Enter Delete Backspace", Selector.containing [ Selector.class "klar-permissions__reset" ] ]
                    , \_ -> markIn "Dispatcher, View orders, granted, inherited from Picker" |> Query.hasNot [ Selector.containing [ Selector.class "klar-permissions__reset" ] ]
                    , \_ -> markIn "Picker, View orders, granted" |> Query.hasNot [ Selector.containing [ Selector.class "klar-permissions__reset" ] ]
                    , \_ -> inheritanceView [] |> H.none [ Selector.class "klar-permissions__reset" ]
                    ]
                    ()
        , test "the mark is named for the pointer, and is not a stop of its own" <|
            \_ ->
                html
                    |> H.has [ Selector.class "klar-permissions__reset", H.attr "title" "Inherit again", H.attr "aria-hidden" "true", H.attr "data-reset" "1" ]
        , test "a header checkbox that grants returns an own value to inheriting where inheriting gives the same" <|
            \_ ->
                html
                    |> Query.fromHtml
                    |> Query.find (checkboxNamed "Grant all permissions for Supervisor")
                    |> Event.simulate (Event.check True)
                    |> Event.toResult
                    |> Result.map fromMsg
                    |> Expect.equal
                        (Ok
                            [ inheritingAgain ViewOrders Supervisor
                            , the CancelOrders Supervisor
                            , the ViewStock Supervisor
                            , the AdjustStock Supervisor
                            , the ExportReports Supervisor
                            ]
                        )
        , test "what is inherited does not count as a change from the saved value: only the own access does" <|
            \_ ->
                let
                    sameOwnOtherParent role permission =
                        if role == Supervisor && permission == ViewOrders then
                            PermissionMatrix.cell { own = Just PermissionMatrix.denied, inherited = Just { access = PermissionMatrix.denied, from = Just "Dispatcher" } }

                        else
                            inheritanceCell role permission
                in
                inheritanceView (PermissionMatrix.saved sameOwnOtherParent :: editable)
                    |> H.none [ Selector.class "klar-permissions__cell--changed" ]
        , test "giving an own value up is a change from the saved value, and so is taking one" <|
            \_ ->
                let
                    before role permission =
                        if role == Supervisor && permission == ViewOrders then
                            PermissionMatrix.cell { own = Nothing, inherited = Just { access = PermissionMatrix.granted, from = Just "Dispatcher" } }

                        else
                            inheritanceCell role permission
                in
                inheritanceView (PermissionMatrix.saved before :: editable)
                    |> H.has [ Selector.class "klar-permissions__cell--changed" ]
        , test "the texts of the mark and of an override, in Norwegian" <|
            \_ ->
                inheritanceView (PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) :: editable)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ H.attr "aria-label" "Supervisor, View orders, nektet, overstyrer arvet verdi (tillatt) fra Dispatcher" ]
                        , Query.has [ H.attr "title" "Bruk arvet verdi igjen" ]
                        ]
        ]



-- WHAT THE REVIEW FOUND


heldKey : String -> Place -> ( String, Encode.Value )
heldKey key at =
    ( "keydown"
    , Encode.object
        [ ( "key", Encode.string key )
        , ( "ctrlKey", Encode.bool False )
        , ( "metaKey", Encode.bool False )
        , ( "shiftKey", Encode.bool False )
        , ( "altKey", Encode.bool False )
        , ( "repeat", Encode.bool True )
        , target at
        ]
    )


liveRegion : Html Msg -> Query.Single Msg
liveRegion html =
    html
        |> Query.fromHtml
        |> Query.find [ H.attr "aria-live" "polite" ]


reviewTests : Test
reviewTests =
    describe "found by the review"
        [ test "what was announced is not said again while the filter is typed: the region says how many match" <|
            \_ ->
                let
                    acted =
                        state |> through ( "change", Encode.object [ insideTarget { row = 0, column = 3 } ] )
                in
                Expect.all
                    [ \_ -> viewWith editable acted |> liveRegion |> Query.has [ Selector.text "Supervisor: 3 of 6 permissions granted" ]
                    , \_ -> viewWith editable (PermissionMatrix.setQuery "stock" acted) |> liveRegion |> Query.has [ Selector.text "2 of 6 permissions match" ]
                    , \_ -> viewWith editable (PermissionMatrix.setQuery "stock" acted) |> liveRegion |> Query.hasNot [ Selector.text "Supervisor" ]
                    , \_ -> viewWith editable (typedFrom acted "stock") |> liveRegion |> Query.has [ Selector.text "2 of 6 permissions match" ]
                    ]
                    ()
        , test "the region says that nothing matches, and says nothing when there is no filter" <|
            \_ ->
                Expect.all
                    [ \_ -> viewWith editable (PermissionMatrix.setQuery "zzz" state) |> liveRegion |> Query.has [ Selector.text "No permission matches \"zzz\"" ]
                    , \_ -> viewWith editable state |> liveRegion |> Query.hasNot [ Selector.text "match" ]
                    ]
                    ()
        , test "there is one live region, and the count of unsaved changes is plain text in the line above" <|
            \_ ->
                viewIt (PermissionMatrix.saved baseline :: editable)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ H.attr "aria-live" "polite" ] >> Query.count (Expect.equal 1)
                        , Query.findAll [ H.attr "role" "status" ] >> Query.count (Expect.equal 1)
                        , Query.find [ Selector.class "klar-permissions__changes" ] >> Query.has [ Selector.text "2 unsaved changes" ]
                        ]
        , test "the announcement of a change is followed by how many changes are unsaved" <|
            \_ ->
                let
                    acted =
                        state |> throughWith (PermissionMatrix.saved baseline :: editable) (click (place CancelOrders Supervisor))

                    now =
                        Set.insert ( roleKey Supervisor, permissionKey CancelOrders ) grants
                in
                PermissionMatrix.view MatrixMsg (PermissionMatrix.saved baseline :: editable) acted (theMatrix (cellOf now))
                    |> liveRegion
                    |> Query.has [ Selector.text "Cancel orders granted to Supervisor. 3 unsaved changes" ]
        , test "a save after the change does not change the announcement, so it is not said again" <|
            \_ ->
                let
                    acted =
                        state |> throughWith (PermissionMatrix.saved baseline :: editable) (click (place CancelOrders Supervisor))

                    now =
                        Set.insert ( roleKey Supervisor, permissionKey CancelOrders ) grants

                    textWith savedCells =
                        PermissionMatrix.view MatrixMsg (PermissionMatrix.saved savedCells :: editable) acted (theMatrix (cellOf now))
                            |> liveRegion
                            |> Query.has [ Selector.text "Cancel orders granted to Supervisor. 3 unsaved changes" ]
                in
                Expect.all
                    [ \_ -> textWith baseline

                    -- saved: the count above the grid is gone, the announcement stays as it was
                    , \_ -> textWith (cellOf now)
                    , \_ ->
                        PermissionMatrix.view MatrixMsg (PermissionMatrix.saved (cellOf now) :: editable) acted (theMatrix (cellOf now))
                            |> Query.fromHtml
                            |> Query.find [ Selector.class "klar-permissions__changes" ]
                            |> Query.hasNot [ Selector.text "unsaved" ]
                    ]
                    ()
        , test "a change that the application refused is said as the cell is, without a count" <|
            \_ ->
                let
                    acted =
                        state |> throughWith (PermissionMatrix.saved baseline :: editable) (click (place CancelOrders Supervisor))
                in
                PermissionMatrix.view MatrixMsg (PermissionMatrix.saved baseline :: editable) acted (theMatrix (cellOf grants))
                    |> liveRegion
                    |> Expect.all
                        [ Query.has [ Selector.text "Cancel orders denied to Supervisor" ]
                        , Query.hasNot [ Selector.text "unsaved" ]
                        ]
        , test "a header checkbox is followed by the count it leads to, once the application made the change" <|
            \_ ->
                let
                    -- the checkbox of Supervisor grants the three permissions Supervisor does not have
                    acted =
                        state |> throughWith (PermissionMatrix.saved baseline :: editable) ( "change", Encode.object [ insideTarget { row = 0, column = 3 } ] )

                    now =
                        List.foldl (\p -> Set.insert ( roleKey Supervisor, permissionKey p )) grants [ CancelOrders, AdjustStock, ExportReports ]

                    html =
                        PermissionMatrix.view MatrixMsg (PermissionMatrix.saved baseline :: editable) acted (theMatrix (cellOf now))
                in
                Expect.all
                    [ \_ -> html |> liveRegion |> Query.has [ Selector.text "Supervisor: 6 of 6 permissions granted. 5 unsaved changes" ]
                    , \_ -> html |> H.inside [ Selector.class "klar-permissions__changes" ] [ Selector.text "5 unsaved changes" ]
                    ]
                    ()
        , test "a header checkbox that the application refused is said as the role is, without a count" <|
            \_ ->
                let
                    acted =
                        state |> throughWith (PermissionMatrix.saved baseline :: editable) ( "change", Encode.object [ insideTarget { row = 0, column = 3 } ] )
                in
                PermissionMatrix.view MatrixMsg (PermissionMatrix.saved baseline :: editable) acted (theMatrix (cellOf grants))
                    |> liveRegion
                    |> Expect.all
                        [ Query.has [ Selector.text "Supervisor: 3 of 6 permissions granted" ]
                        , Query.hasNot [ Selector.text "unsaved" ]
                        ]
        , test "a change the application made together with others gets no count: the one above the grid is the true one" <|
            \_ ->
                let
                    acted =
                        state |> throughWith (PermissionMatrix.saved baseline :: editable) (click (place CancelOrders Supervisor))

                    -- cancelling orders needs editing them: the application grants Dispatcher both
                    now =
                        grants
                            |> Set.insert ( roleKey Supervisor, permissionKey CancelOrders )
                            |> Set.insert ( roleKey Dispatcher, permissionKey EditOrders )

                    html =
                        PermissionMatrix.view MatrixMsg (PermissionMatrix.saved baseline :: editable) acted (theMatrix (cellOf now))
                in
                Expect.all
                    [ \_ -> html |> liveRegion |> Query.has [ Selector.text "Cancel orders granted to Supervisor" ]
                    , \_ -> html |> liveRegion |> Query.hasNot [ Selector.text "unsaved" ]
                    , \_ -> html |> H.inside [ Selector.class "klar-permissions__changes" ] [ Selector.text "4 unsaved changes" ]
                    ]
                    ()
        , test "a change that is made later (after the server answered) gets its count then" <|
            \_ ->
                let
                    acted =
                        state |> throughWith (PermissionMatrix.saved baseline :: editable) (click (place CancelOrders Supervisor))

                    textWith given =
                        PermissionMatrix.view MatrixMsg (PermissionMatrix.saved baseline :: editable) acted (theMatrix (cellOf given))
                            |> liveRegion
                in
                Expect.all
                    [ \_ -> textWith grants |> Query.hasNot [ Selector.text "unsaved" ]
                    , \_ -> textWith (Set.insert ( roleKey Supervisor, permissionKey CancelOrders ) grants) |> Query.has [ Selector.text "Cancel orders granted to Supervisor. 3 unsaved changes" ]
                    ]
                    ()
        , test "a key that is held down changes a cell once: the application hears nothing from a repeat" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ \html -> changesFor (keyDown " " (place CancelOrders Supervisor)) html |> Expect.notEqual Nothing
                        , \html -> changesFor (heldKey " " (place CancelOrders Supervisor)) html |> Expect.equal Nothing
                        , \html -> changesFor (heldKey "Enter" (place CancelOrders Supervisor)) html |> Expect.equal Nothing
                        , \html -> changesFor (heldKey "Delete" (place ViewOrders Supervisor)) html |> Expect.equal Nothing
                        ]
        , test "and the matrix does not remember it again, but still keeps the page from scrolling" <|
            \_ ->
                Expect.all
                    [ \_ -> internalFor state (heldKey " " (place CancelOrders Supervisor)) |> Expect.notEqual Nothing
                    , \_ ->
                        viewWith editable (state |> through (heldKey " " (place CancelOrders Supervisor)))
                            |> liveRegion
                            |> Query.hasNot [ Selector.text "Cancel orders" ]
                    ]
                    ()
        , test "the arrow keys keep moving while they are held" <|
            \_ ->
                let
                    moved =
                        state
                            |> through ( "focusin", Encode.object [ target (place CancelOrders Supervisor) ] )
                            |> through (heldKey "ArrowRight" (place CancelOrders Supervisor))
                in
                viewWith editable moved
                    |> stopsIn
                    |> Query.index 0
                    |> Query.has [ Selector.id "roles/pcancel-orders/radministrator" ]
        , test "Space on a stop that changes nothing does not scroll the page: a read-only grid, a label, a locked cell" <|
            \_ ->
                Expect.all
                    [ \_ -> H.sends theScroll (keyDown " " (place CancelOrders Supervisor)) (viewIt []) |> Result.map (always ()) |> Expect.equal (Ok ())
                    , \_ -> H.sends theScroll (keyDown " " { row = 0, column = 4 }) (viewIt editable) |> Result.map (always ()) |> Expect.equal (Ok ())
                    , \_ -> H.sends theScroll (keyDown " " (place ViewOrders Administrator)) (viewIt editable) |> Result.map (always ()) |> Expect.equal (Ok ())
                    , \_ -> H.sends theScroll (keyDown "Enter" (place CancelOrders Supervisor)) (viewIt []) |> Expect.err
                    ]
                    ()
        , test "the cut note counts what was cut, not what is folded" <|
            \_ ->
                let
                    groupedBig =
                        PermissionMatrix.matrix
                            { roles = bigRoles 2
                            , roleKey = String.fromInt
                            , permissions =
                                List.range 1 620
                                    |> List.map
                                        (\i ->
                                            PermissionMatrix.permission i ("Permission " ++ String.fromInt i)
                                                |> PermissionMatrix.inGroup
                                                    (if i <= 100 then
                                                        "Folded"

                                                     else
                                                        "Open"
                                                    )
                                        )
                            , permissionKey = String.fromInt
                            , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
                            }
                in
                PermissionMatrix.view (\_ -> ()) [ PermissionMatrix.onChange (\_ -> ()) ] (PermissionMatrix.setCollapsedGroups [ "Folded" ] state) groupedBig
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.findAll [ Selector.class "klar-permissions__th--permission" ] >> Query.count (Expect.equal 500)
                        , Query.has [ Selector.class "klar-permissions__note", Selector.text "Showing the first 500 of 520 permissions." ]
                        ]
        , test "a duplicate key is said above the grid, in the singular and in the plural" <|
            \_ ->
                let
                    twice roles permissions =
                        PermissionMatrix.view MatrixMsg
                            editable
                            state
                            (PermissionMatrix.matrix
                                { roles = roles
                                , roleKey = roleKey
                                , permissions = permissions
                                , permissionKey = permissionKey
                                , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
                                }
                            )

                    picker =
                        PermissionMatrix.role Picker "Picker"

                    view1 =
                        PermissionMatrix.permission ViewOrders "View orders"
                in
                Expect.all
                    [ \_ -> twice [ picker, picker ] [ view1 ] |> H.has [ Selector.class "klar-permissions__note--warning", Selector.text "1 duplicate role was ignored." ]
                    , \_ -> twice [ picker ] [ view1, view1, view1 ] |> H.has [ Selector.class "klar-permissions__note--warning", Selector.text "2 duplicate permissions were ignored." ]
                    , \_ -> twice [ picker, picker ] [ view1, view1 ] |> H.has [ Selector.text "1 duplicate role and 1 duplicate permission were ignored." ]
                    , \_ -> twice [ picker ] [ view1 ] |> H.none [ Selector.class "klar-permissions__note--warning" ]
                    ]
                    ()
        , test "the duplicates note in Norwegian" <|
            \_ ->
                PermissionMatrix.view MatrixMsg
                    (PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) :: editable)
                    state
                    (PermissionMatrix.matrix
                        { roles = [ PermissionMatrix.role Picker "Picker" ]
                        , roleKey = roleKey
                        , permissions = [ PermissionMatrix.permission ViewOrders "View orders", PermissionMatrix.permission ViewOrders "View orders" ]
                        , permissionKey = permissionKey
                        , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
                        }
                    )
                    |> H.has [ Selector.text "1 duplisert tilgang ble ignorert." ]
        , test "a header that holds a checkbox is named after the role or the permission, once" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.find [ H.attr "role" "columnheader", Selector.containing (checkboxNamed "Grant all permissions for Supervisor") ]
                            >> Query.has [ H.attr "aria-label" "Supervisor" ]
                        , Query.find [ H.attr "role" "rowheader", Selector.containing (checkboxNamed "Grant Cancel orders to all roles") ]
                            >> Query.has [ H.attr "aria-label" "Cancel orders" ]
                        ]
        , test "a locked cell is read-only, not disabled: it can be focused and read" <|
            \_ ->
                viewIt editable
                    |> Query.fromHtml
                    |> Query.find (cellNamed "Administrator, Cancel orders, granted, locked")
                    |> Expect.all
                        [ Query.has [ H.attr "aria-readonly" "true" ]
                        , Query.hasNot [ H.attr "aria-disabled" "true" ]
                        ]
        , test "the list of locked roles is a list for every screen reader" <|
            \_ ->
                viewIt editable
                    |> H.has [ Selector.tag "ul", Selector.class "klar-permissions__locked-list", H.attr "role" "list" ]
        , test "the Norwegian of the checkbox names reads as a sentence" <|
            \_ ->
                viewWith (PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) :: editable) (PermissionMatrix.setQuery "stock" state)
                    |> H.has (checkboxNamed "Gi Supervisor de 2 viste tilgangene")
        , test "the Norwegian announcement of an inherited cell says where it comes from" <|
            \_ ->
                let
                    acted =
                        state |> through (click (place ViewOrders Dispatcher))
                in
                PermissionMatrix.view MatrixMsg (PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) :: editable) acted (theMatrix (cellOf grants))
                    |> liveRegion
                    |> Query.has [ Selector.text "View orders: tillatt for Dispatcher (arvet fra Picker)" ]
        , test "the Norwegian count of matches" <|
            \_ ->
                viewWith [ PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) ] (PermissionMatrix.setQuery "stock" state)
                    |> liveRegion
                    |> Query.has [ Selector.text "2 av 6 tilganger samsvarer" ]
        , test "an editable grid is described by what the keys do, and the description is on the page" <|
            \_ ->
                viewIt editable
                    |> Expect.all
                        [ H.inside theTable [ H.attr "aria-describedby" "roles/how" ]
                        , H.has [ Selector.id "roles/how", Selector.text "Space or Enter changes a cell. Delete or Backspace makes an overriding cell inherit again." ]
                        ]
        , test "the description says nothing of inheriting where no cell inherits, and a read-only grid has none" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange (always Reload) ] state (bigMatrixOf 3 2)
                            |> H.has [ Selector.id "roles/how", Selector.text "Space or Enter changes a cell." ]
                    , \_ ->
                        PermissionMatrix.view MatrixMsg [ PermissionMatrix.onChange (always Reload) ] state (bigMatrixOf 3 2)
                            |> H.hasNot [ Selector.text "inherit again" ]
                    , \_ -> viewIt [] |> H.none [ Selector.id "roles/how" ]
                    , \_ -> viewIt [] |> H.none [ H.attr "aria-describedby" "roles/how" ]
                    ]
                    ()
        , test "every cell that can change names Space and Enter, a locked or read-only cell names nothing" <|
            \_ ->
                Expect.all
                    [ \_ -> viewIt editable |> H.inside (cellNamed "Supervisor, Cancel orders, denied") [ H.attr "aria-keyshortcuts" "Space Enter" ]
                    , \_ -> viewIt editable |> Query.fromHtml |> Query.find (cellNamed "Administrator, Cancel orders, granted, locked") |> Query.hasNot [ Selector.attribute (Attr.attribute "aria-keyshortcuts" "Space Enter") ]
                    , \_ -> viewIt [] |> H.none [ Selector.attribute (Attr.attribute "aria-keyshortcuts" "Space Enter") ]
                    ]
                    ()
        , test "the description in Norwegian" <|
            \_ ->
                viewIt (PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default) :: editable)
                    |> H.has [ Selector.id "roles/how", Selector.text "Mellomrom eller Enter endrer en celle." ]
        ]


{-| A matrix of Int roles and permissions with no inheritance, for the description test.
-}
bigMatrixOf : Int -> Int -> Matrix Int Int
bigMatrixOf permissions roles =
    PermissionMatrix.matrix
        { roles = List.map (\r -> PermissionMatrix.role r ("Role " ++ String.fromInt r)) (List.range 1 roles)
        , roleKey = String.fromInt
        , permissions = List.map (\p -> PermissionMatrix.permission p ("Permission " ++ String.fromInt p)) (List.range 1 permissions)
        , permissionKey = String.fromInt
        , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied
        }


{-| The state after text is typed in the filter of a matrix that is in this state.
-}
typedFrom : PermissionMatrix.State -> String -> PermissionMatrix.State
typedFrom current text =
    case
        viewWith editable current
            |> Query.fromHtml
            |> Query.find [ Selector.tag "input", Selector.id "roles-filter" ]
            |> Event.simulate (Event.input text)
            |> Event.toResult
    of
        Ok (MatrixMsg inner) ->
            Tuple.first (PermissionMatrix.update inner current)

        _ ->
            current
