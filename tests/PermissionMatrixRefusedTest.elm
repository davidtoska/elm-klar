module PermissionMatrixRefusedTest exposing (suite)

{-| Klar.PermissionMatrix.refused: a cell whose change the application refused shows the access
it has (the toggle reverts), is marked, is described by its reason (also its tooltip and a line
under the grid), still asks for a change, and says why in the polite region after the person
changed it, in both languages.
-}

import Expect exposing (Expectation)
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as Encode
import Klar.Locale as Locale
import Klar.PermissionMatrix as PermissionMatrix exposing (Change, Matrix)
import Klar.Settings as Settings
import Support.FlowHtml as H
import Test exposing (Test, describe, test)
import Test.Html.Query as Query
import Test.Html.Selector as Selector exposing (Selector)


type alias Role =
    { key : String, label : String }


type alias Permission =
    { key : String, label : String }


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | Changed (List (Change Role Permission))


owner : Role
owner =
    { key = "owner", label = "Owner" }


member : Role
member =
    { key = "member", label = "Member" }


billing : Permission
billing =
    { key = "billing", label = "Billing" }


orders : Permission
orders =
    { key = "orders", label = "Orders" }


ownersReason : String
ownersReason =
    "Owners always have billing access"


{-| Owner has every permission; Owner's Billing was refused (the application put it back).
-}
cellWith : String -> Role -> Permission -> PermissionMatrix.Cell
cellWith reason r p =
    let
        base =
            PermissionMatrix.direct (PermissionMatrix.fromBool (r.key == "owner"))
    in
    if r.key == "owner" && p.key == "billing" then
        PermissionMatrix.refused reason base

    else
        base


theMatrix : { lockOwner : Bool } -> (Role -> Permission -> PermissionMatrix.Cell) -> Matrix Role Permission
theMatrix options cellOf =
    PermissionMatrix.matrix
        { roles =
            [ if options.lockOwner then
                PermissionMatrix.role owner owner.label |> PermissionMatrix.locked "Fixed"

              else
                PermissionMatrix.role owner owner.label
            , PermissionMatrix.role member member.label
            ]
        , roleKey = .key
        , permissions = [ PermissionMatrix.permission billing billing.label, PermissionMatrix.permission orders orders.label ]
        , permissionKey = .key
        , cell = cellOf
        }


editable : List (PermissionMatrix.Attribute Role Permission Msg)
editable =
    [ PermissionMatrix.onChange Changed ]


norwegian : PermissionMatrix.Attribute Role Permission Msg
norwegian =
    PermissionMatrix.settings (Settings.withLocale Locale.nb Settings.default)


viewWith : List (PermissionMatrix.Attribute Role Permission Msg) -> PermissionMatrix.State -> Html Msg
viewWith attributes current =
    PermissionMatrix.view MatrixMsg attributes current (theMatrix { lockOwner = False } (cellWith ownersReason))


state : PermissionMatrix.State
state =
    PermissionMatrix.init "pm"


refusedId : String
refusedId =
    "pm/pbilling/rowner/refused"


ownerBilling : String
ownerBilling =
    "pm/pbilling/rowner"


{-| The element with this id has all these.
-}
byIdHas : String -> List Selector -> Html msg -> Expectation
byIdHas domId selectors html =
    html |> Query.fromHtml |> Query.find [ Selector.id domId ] |> Query.has selectors


title : String -> Selector
title text =
    Selector.attribute (Attr.title text)


{-| A click on the cell in this row and column, as the browser sends it.
-}
click : Int -> Int -> ( String, Encode.Value )
click row column =
    ( "click"
    , Encode.object
        [ ( "target"
          , Encode.object
                [ ( "dataset"
                  , Encode.object
                        [ ( "r", Encode.string (String.fromInt row) )
                        , ( "c", Encode.string (String.fromInt column) )
                        ]
                  )
                ]
          )
        ]
    )


{-| The state after the person clicked Owner's Billing.
-}
clicked : List (PermissionMatrix.Attribute Role Permission Msg) -> PermissionMatrix.State
clicked attributes =
    case H.sends [ Selector.class "klar-permissions__scroll" ] (click 1 1) (viewWith attributes state) of
        Ok (MatrixMsg inner) ->
            Tuple.first (PermissionMatrix.update inner state)

        _ ->
            state


live : Html msg -> Query.Single msg
live html =
    html |> Query.fromHtml |> Query.find [ H.attr "aria-live" "polite" ]


suite : Test
suite =
    describe "Klar.PermissionMatrix.refused"
        [ test "the refused cell shows the access it has: the toggle reverted" <|
            \_ ->
                viewWith editable state
                    |> byIdHas ownerBilling [ Selector.class "klar-permissions__cell--granted", Selector.class "klar-permissions__cell--refused" ]
        , test "its name says the change was refused, its description and its tooltip are the reason" <|
            \_ ->
                viewWith editable state
                    |> byIdHas ownerBilling
                        [ H.attr "aria-label" "Owner, Billing, granted, change refused"
                        , H.attr "aria-describedby" refusedId
                        , title ownersReason
                        ]
        , test "the reason is written under the grid, with the cell's names, and its id holds the reason alone" <|
            \_ ->
                viewWith editable state
                    |> Expect.all
                        [ \html ->
                            html
                                |> Query.fromHtml
                                |> Query.find [ Selector.class "klar-permissions__refused-list" ]
                                |> Query.has [ Selector.text "Owner, Billing: " ]
                        , byIdHas refusedId [ Selector.text ownersReason ]
                        ]
        , test "the warning mark is decoration" <|
            \_ ->
                viewWith editable state
                    |> Query.fromHtml
                    |> Query.find [ Selector.id ownerBilling ]
                    |> Query.find [ Selector.class "klar-permissions__refused-mark" ]
                    |> Query.has [ H.attr "aria-hidden" "true" ]
        , test "other cells are not refused" <|
            \_ ->
                viewWith editable state
                    |> Expect.all
                        [ H.count 1 [ Selector.class "klar-permissions__cell--refused" ]
                        , byIdHas "pm/pbilling/rmember" [ H.attr "aria-label" "Member, Billing, denied" ]
                        ]
        , test "without a refused cell there is no list of refusals" <|
            \_ ->
                PermissionMatrix.view MatrixMsg editable state (theMatrix { lockOwner = False } (\r _ -> PermissionMatrix.direct (PermissionMatrix.fromBool (r.key == "owner"))))
                    |> H.none [ Selector.class "klar-permissions__refused-list" ]
        , test "a refused cell can still be changed: a click asks again" <|
            \_ ->
                case H.sends [ Selector.tag "table" ] (click 1 1) (viewWith editable state) of
                    Ok (Changed changes) ->
                        changes
                            |> List.map (\c -> ( PermissionMatrix.changedRole c, PermissionMatrix.changedPermission c, Maybe.map PermissionMatrix.isGranted (PermissionMatrix.newAccess c) ))
                            |> Expect.equal [ ( owner, billing, Just False ) ]

                    _ ->
                        Expect.fail "a click on a refused cell asked for nothing"
        , test "after the person changed the cell, the region says what it still shows and why" <|
            \_ ->
                viewWith editable (clicked editable)
                    |> live
                    |> Query.has [ Selector.text ("Billing granted to Owner. Not changed: " ++ ownersReason) ]
        , test "a blank reason says the change was not allowed" <|
            \_ ->
                PermissionMatrix.view MatrixMsg editable state (theMatrix { lockOwner = False } (cellWith "  "))
                    |> Expect.all
                        [ byIdHas refusedId [ Selector.text "This change was not allowed" ]
                        , byIdHas ownerBilling [ title "This change was not allowed" ]
                        ]
        , test "in Norwegian: the name, the default reason and the announcement" <|
            \_ ->
                let
                    attributes =
                        norwegian :: editable

                    html current =
                        PermissionMatrix.view MatrixMsg attributes current (theMatrix { lockOwner = False } (cellWith ""))
                in
                Expect.all
                    [ \_ -> html state |> byIdHas ownerBilling [ H.attr "aria-label" "Owner, Billing, tillatt, endring avvist" ]
                    , \_ -> html state |> byIdHas ownerBilling [ title "Denne endringen ble ikke tillatt" ]
                    , \_ ->
                        html (clicked attributes)
                            |> live
                            |> Query.has [ Selector.text "Ikke endret: Denne endringen ble ikke tillatt" ]
                    ]
                    ()
        , test "a refused cell of a locked role is described by both reasons" <|
            \_ ->
                PermissionMatrix.view MatrixMsg editable state (theMatrix { lockOwner = True } (cellWith ownersReason))
                    |> byIdHas ownerBilling [ H.attr "aria-describedby" ("pm/reason/owner " ++ refusedId) ]
        , test "texts with the characters the rows use to separate parts keep the source and the reason apart" <|
            \_ ->
                let
                    odd r p =
                        if r.key == "member" && p.key == "orders" then
                            PermissionMatrix.cell { own = Nothing, inherited = Just { access = PermissionMatrix.granted, from = Just "Team\u{0001}A" } }
                                |> PermissionMatrix.refused "No\u{0000}way\u{0001}here"

                        else
                            PermissionMatrix.direct PermissionMatrix.denied
                in
                PermissionMatrix.view MatrixMsg editable state (theMatrix { lockOwner = False } odd)
                    |> byIdHas "pm/porders/rmember"
                        [ H.attr "aria-label" "Member, Orders, granted, inherited from Team�A, change refused"
                        , title "No�way�here"
                        ]
        , saveTests
        , placeTests
        , bulkTests
        , capTests
        ]


{-| A refused save: Member's Billing was saved denied, the person granted it, and the save of
that unsaved change was refused; the application keeps the unsaved value and marks the cell.
-}
saveTests : Test
saveTests =
    let
        lastSaved r _ =
            PermissionMatrix.direct (PermissionMatrix.fromBool (r.key == "owner"))

        unsavedRefused reason r p =
            if r.key == "member" && p.key == "billing" then
                PermissionMatrix.direct PermissionMatrix.granted |> PermissionMatrix.refused reason

            else
                lastSaved r p

        html attributes reason =
            PermissionMatrix.view MatrixMsg (PermissionMatrix.saved lastSaved :: attributes) state (theMatrix { lockOwner = False } (unsavedRefused reason))

        memberBilling =
            "pm/pbilling/rmember"

        memberRefusedId =
            "pm/pbilling/rmember/refused"

        serverSays =
            "You need the Owner role to change billing"
    in
    describe "a refused save keeps the unsaved value"
        [ test "the cell shows the unsaved value, marked as unsaved and refused" <|
            \_ ->
                html editable serverSays
                    |> byIdHas memberBilling
                        [ Selector.class "klar-permissions__cell--granted"
                        , Selector.class "klar-permissions__cell--changed"
                        , Selector.class "klar-permissions__cell--refused"
                        ]
        , test "its name says both, and it is described by the reason under the grid" <|
            \_ ->
                html editable serverSays
                    |> Expect.all
                        [ byIdHas memberBilling
                            [ H.attr "aria-label" "Member, Billing, granted, unsaved change, change refused"
                            , H.attr "aria-describedby" memberRefusedId
                            ]
                        , byIdHas memberRefusedId [ Selector.text serverSays ]
                        , exists memberRefusedId
                        ]
        , test "the unsaved change is still one to save" <|
            \_ ->
                PermissionMatrix.unsavedChanges lastSaved (theMatrix { lockOwner = False } (unsavedRefused serverSays))
                    |> List.map (\c -> ( PermissionMatrix.changedRole c, PermissionMatrix.changedPermission c ))
                    |> Expect.equal [ ( member, billing ) ]
        , test "in Norwegian" <|
            \_ ->
                html (norwegian :: editable) ""
                    |> Expect.all
                        [ byIdHas memberBilling [ H.attr "aria-label" "Member, Billing, tillatt, ulagret endring, endring avvist" ]
                        , byIdHas memberRefusedId [ Selector.text "Denne endringen ble ikke tillatt" ]
                        ]
        ]


{-| Exactly one element has this id: what a description names exists, once.
-}
exists : String -> Html msg -> Expectation
exists domId html =
    html |> Query.fromHtml |> Query.findAll [ Selector.id domId ] |> Query.count (Expect.equal 1)


{-| Nothing has this id: the cell is not drawn.
-}
notDrawn : String -> Html msg -> Expectation
notDrawn domId html =
    html |> Query.fromHtml |> Query.findAll [ Selector.id domId ] |> Query.count (Expect.equal 0)


{-| Many permissions "p1" .. "pN"; Owner's are all granted, the ones `isRefused` says are refused.
-}
manyMatrix : Int -> (Int -> Bool) -> Matrix Role Permission
manyMatrix count isRefused =
    let
        numbered =
            List.range 1 count |> List.map (\n -> { key = "p" ++ String.fromInt n, label = "Permission " ++ String.fromInt n })
    in
    PermissionMatrix.matrix
        { roles = [ PermissionMatrix.role owner owner.label, PermissionMatrix.role member member.label ]
        , roleKey = .key
        , permissions = List.map (\p -> PermissionMatrix.permission p p.label) numbered
        , permissionKey = .key
        , cell =
            \r p ->
                let
                    base =
                        PermissionMatrix.direct (PermissionMatrix.fromBool (r.key == "owner"))
                in
                if r.key == "owner" && isRefused (String.toInt (String.dropLeft 1 p.key) |> Maybe.withDefault 0) then
                    PermissionMatrix.refused ("Reason " ++ p.key) base

                else
                    base
        }


placeTests : Test
placeTests =
    describe "a refused cell wherever it is"
        [ test "filtered out: the cell is not drawn, its reason is still under the grid" <|
            \_ ->
                viewWith editable (PermissionMatrix.setQuery "orders" state)
                    |> Expect.all
                        [ notDrawn ownerBilling
                        , exists refusedId
                        , byIdHas refusedId [ Selector.text ownersReason ]
                        ]
        , test "in a virtual matrix, out of view: not drawn, its reason still there" <|
            \_ ->
                PermissionMatrix.view MatrixMsg (PermissionMatrix.virtual { rowHeight = 32, height = 160 } :: editable) state (manyMatrix 200 (\n -> n == 1 || n == 190))
                    |> Expect.all
                        [ notDrawn "pm/pp190/rowner"
                        , exists "pm/pp190/rowner/refused"
                        , byIdHas "pm/pp1/rowner" [ H.attr "aria-describedby" "pm/pp1/rowner/refused" ]
                        , exists "pm/pp1/rowner/refused"
                        ]
        , test "keys with a space and a slash make ids that the description finds" <|
            \_ ->
                let
                    oddRole =
                        { key = "team lead/x", label = "Team lead" }

                    oddPermission =
                        { key = "a b/c", label = "Export" }

                    cellId =
                        "pm/pa%20b%2Fc/rteam%20lead%2Fx"
                in
                PermissionMatrix.view MatrixMsg
                    editable
                    state
                    (PermissionMatrix.matrix
                        { roles = [ PermissionMatrix.role oddRole oddRole.label ]
                        , roleKey = .key
                        , permissions = [ PermissionMatrix.permission oddPermission oddPermission.label ]
                        , permissionKey = .key
                        , cell = \_ _ -> PermissionMatrix.direct PermissionMatrix.denied |> PermissionMatrix.refused "No"
                        }
                    )
                    |> Expect.all
                        [ byIdHas cellId [ H.attr "aria-describedby" (cellId ++ "/refused") ]
                        , exists (cellId ++ "/refused")
                        ]
        ]


bulkTests : Test
bulkTests =
    let
        -- Member has nothing, and the application refused Member's Orders
        memberRefused r p =
            if r.key == "member" && p.key == "orders" then
                PermissionMatrix.direct PermissionMatrix.denied |> PermissionMatrix.refused "Members cannot see orders"

            else
                PermissionMatrix.direct (PermissionMatrix.fromBool (r.key == "owner"))

        html attributes current =
            PermissionMatrix.view MatrixMsg attributes current (theMatrix { lockOwner = False } memberRefused)

        -- the checkbox in the header of Member (row 0, column 2) was checked
        checkedMember attributes =
            case
                H.sends [ Selector.class "klar-permissions__scroll" ]
                    ( "change"
                    , Encode.object
                        [ ( "target"
                          , Encode.object
                                [ ( "parentElement"
                                  , Encode.object [ ( "dataset", Encode.object [ ( "r", Encode.string "0" ), ( "c", Encode.string "2" ) ] ) ]
                                  )
                                ]
                          )
                        ]
                    )
                    (html attributes state)
            of
                Ok (MatrixMsg inner) ->
                    Tuple.first (PermissionMatrix.update inner state)

                _ ->
                    state
    in
    describe "after a whole role was changed"
        [ test "the region says how many of its changes were not made" <|
            \_ ->
                html editable (checkedMember editable)
                    |> live
                    |> Query.has [ Selector.text "Member: 0 of 2 permissions granted. 1 change not made" ]
        , test "in Norwegian" <|
            \_ ->
                html (norwegian :: editable) (checkedMember (norwegian :: editable))
                    |> live
                    |> Query.has [ Selector.text "1 endring ikke gjort" ]
        ]


capTests : Test
capTests =
    let
        html =
            PermissionMatrix.view MatrixMsg editable state (manyMatrix 25 (\_ -> True))

        lines =
            html |> Query.fromHtml |> Query.find [ Selector.class "klar-permissions__refused-list" ] |> Query.children []
    in
    describe "many refused cells"
        [ test "the first 20 are written out, the rest are counted" <|
            \_ ->
                html
                    |> Query.fromHtml
                    |> Query.find [ Selector.class "klar-permissions__refused-more" ]
                    |> Query.has [ Selector.text "and 5 more refused changes" ]
        , test "the rest stay, hidden, as what their cells are described by" <|
            \_ ->
                Expect.all
                    [ \_ -> lines |> Query.count (Expect.equal 26)
                    , \_ -> lines |> Query.index 20 |> Query.has [ Selector.attribute (Attr.hidden True) ]
                    , \_ -> lines |> Query.index 19 |> Query.hasNot [ Selector.attribute (Attr.hidden True) ]
                    , \_ -> exists "pm/pp25/rowner/refused" html
                    , \_ -> byIdHas "pm/pp25/rowner" [ H.attr "aria-describedby" "pm/pp25/rowner/refused" ] html
                    ]
                    ()
        ]
