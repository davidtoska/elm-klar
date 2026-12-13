module PermissionMatrixNamesTest exposing (suite)

{-| Klar.PermissionMatrix: the name, the DOM id, the place and the reason of every cell, written
out in full, so that a change in how a row hands its cells their parts (the role's part of the
name, the end of the id) cannot change what is drawn. The roles have names with a comma and with
the character the lazy rows use to separate parts, a locked role, an inherited cell and an
unsaved change, in a group row and in a row of its own.
-}

import Expect
import Html exposing (Html)
import Klar.PermissionMatrix as PermissionMatrix exposing (Matrix)
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Role =
    { key : String, label : String }


type alias Permission =
    { key : String, label : String, group : Maybe String }


roles : List Role
roles =
    [ { key = "lead", label = "Lead, night shift" }
    , { key = "odd key", label = "Odd\u{0000}name" }
    , { key = "admin", label = "Admin" }
    ]


permissions : List Permission
permissions =
    [ { key = "view", label = "View orders", group = Just "Orders" }
    , { key = "edit", label = "Edit, cancel orders", group = Just "Orders" }
    , { key = "export", label = "Export", group = Nothing }
    ]


cellOf : Role -> Permission -> PermissionMatrix.Cell
cellOf r p =
    if r.key == "odd key" && p.key == "view" then
        PermissionMatrix.cell { own = Nothing, inherited = Just { access = PermissionMatrix.granted, from = Just "Lead, night shift" } }

    else
        PermissionMatrix.direct (PermissionMatrix.fromBool (r.key == "admin" || p.key == "export"))


savedOf : Role -> Permission -> PermissionMatrix.Cell
savedOf r p =
    if r.key == "lead" && p.key == "edit" then
        PermissionMatrix.direct PermissionMatrix.granted

    else
        cellOf r p


theMatrix : Matrix Role Permission
theMatrix =
    PermissionMatrix.matrix
        { roles =
            List.map
                (\r ->
                    if r.key == "admin" then
                        PermissionMatrix.role r r.label |> PermissionMatrix.locked "Always everything"

                    else
                        PermissionMatrix.role r r.label
                )
                roles
        , roleKey = .key
        , permissions =
            List.map
                (\p ->
                    case p.group of
                        Just group ->
                            PermissionMatrix.permission p p.label |> PermissionMatrix.inGroup group

                        Nothing ->
                            PermissionMatrix.permission p p.label
                )
                permissions
        , permissionKey = .key
        , cell = cellOf
        }


viewIt : Html (List (PermissionMatrix.Change Role Permission))
viewIt =
    PermissionMatrix.view (\_ -> [])
        [ PermissionMatrix.onChange identity, PermissionMatrix.saved savedOf ]
        (PermissionMatrix.init "pm")
        theMatrix


{-| Every cell: its id, row, column, name and the reason it points to ("" for none).
-}
expected : List { id : String, row : String, column : String, name : String, reason : String }
expected =
    [ { id = "pm/pview/rlead", row = "2", column = "1", name = "Lead, night shift, View orders, denied", reason = "" }
    , { id = "pm/pview/rodd%20key", row = "2", column = "2", name = "Odd�name, View orders, granted, inherited from Lead, night shift", reason = "" }
    , { id = "pm/pview/radmin", row = "2", column = "3", name = "Admin, View orders, granted, locked", reason = "pm/reason/admin" }
    , { id = "pm/pedit/rlead", row = "3", column = "1", name = "Lead, night shift, Edit, cancel orders, denied, unsaved change", reason = "" }
    , { id = "pm/pedit/rodd%20key", row = "3", column = "2", name = "Odd�name, Edit, cancel orders, denied", reason = "" }
    , { id = "pm/pedit/radmin", row = "3", column = "3", name = "Admin, Edit, cancel orders, granted, locked", reason = "pm/reason/admin" }
    , { id = "pm/pexport/rlead", row = "4", column = "1", name = "Lead, night shift, Export, granted", reason = "" }
    , { id = "pm/pexport/rodd%20key", row = "4", column = "2", name = "Odd�name, Export, granted", reason = "" }
    , { id = "pm/pexport/radmin", row = "4", column = "3", name = "Admin, Export, granted, locked", reason = "pm/reason/admin" }
    ]


suite : Test
suite =
    describe "Klar.PermissionMatrix cell names"
        [ test "there are exactly as many cells as roles times permissions: six granted, three denied" <|
            \_ ->
                viewIt
                    |> Expect.all
                        [ H.count 6 [ H.attr "role" "gridcell", Selector.class "klar-permissions__cell--granted" ]
                        , H.count 3 [ H.attr "role" "gridcell", Selector.class "klar-permissions__cell--denied" ]
                        , H.count 3 [ H.attr "role" "gridcell", H.attr "aria-describedby" "pm/reason/admin" ]
                        ]
        , describe "each cell has its name, id and place"
            (List.map
                (\c ->
                    test c.id <|
                        \_ ->
                            viewIt
                                |> Query.fromHtml
                                |> Query.find [ Selector.id c.id ]
                                |> Query.has
                                    ([ H.attr "role" "gridcell"
                                     , H.attr "aria-label" c.name
                                     , H.attr "data-r" c.row
                                     , H.attr "data-c" c.column
                                     ]
                                        ++ (if c.reason == "" then
                                                []

                                            else
                                                [ H.attr "aria-describedby" c.reason ]
                                           )
                                    )
                )
                expected
            )
        , test "the header of a role that can be changed: its name, and a checkbox with the id of the stop" <|
            \_ ->
                viewIt
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "pm/h/rlead" ]
                    |> Query.has
                        [ Selector.tag "input"
                        , H.attr "aria-label" "Grant all permissions for Lead, night shift"
                        ]
        , test "the header of a locked role: the stop itself, with its place and its reason" <|
            \_ ->
                viewIt
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "pm/h/radmin" ]
                    |> Query.has
                        [ Selector.tag "th"
                        , H.attr "role" "columnheader"
                        , H.attr "data-r" "0"
                        , H.attr "data-c" "3"
                        , H.attr "aria-describedby" "pm/reason/admin"
                        , Selector.class "klar-permissions__th--locked"
                        ]
        ]
