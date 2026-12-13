module Main exposing (main)

{-| T301: one app, the component is chosen by the flag `case`.
Cases: table, table-virtual, tree-top, tree-all, tree-virtual, tree-keys, select, multiselect, treeselect,
matrix-25, matrix-100, matrix-25-saved, matrix-100-saved (T302: 500 roles x 25 or 100 permissions),
matrix-100-virtual, matrix-100-saved-virtual (the same with PermissionMatrix.virtual).
-}

import Array
import Browser
import Dict exposing (Dict)
import Html exposing (Html)
import Html.Lazy
import Klar
import Klar.Ids as Ids
import Klar.Locale as Locale
import Klar.MultiSelect as MultiSelect
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Picking as Picking
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Table as Table
import Klar.Tree as Tree
import Klar.TreeSelect as TreeSelect


type alias Order =
    { id : String, customer : String, city : String, items : Int, amount : Int }


type alias Flags =
    { case_ : String, n : Int }


type Model
    = TableM Bool (Table.Rows Order) (Table.State String)
    | TreeM Bool (Tree.State String) (List (Tree.Node String))
    | SelectM (List (Select.Option String)) (Select.State String)
    | MultiM (List (Select.Option String)) (MultiSelect.State String)
    | TreeSelectM (List (Picking.Node String)) (TreeSelect.State TreeSelect.Single String)
    | MatrixM MatrixSetup (Dict ( Int, Int ) Bool) PermissionMatrix.State


type alias MatrixSetup =
    { permissions : Int, withSaved : Bool, virtual : Bool }


type Msg
    = TableMsg Table.Msg
    | TreeMsg Tree.Msg
    | SelectMsg (Select.Msg String)
    | MultiMsg (MultiSelect.Msg String)
    | TreeSelectMsg (TreeSelect.Msg String)
    | MatrixMsg PermissionMatrix.Msg
    | MatrixChanged (List (PermissionMatrix.Change Int Int))


matrixRoles : Int
matrixRoles =
    500


{-| What the server has: every third cell is granted.
-}
baseGranted : Int -> Int -> Bool
baseGranted r p =
    modBy 3 (r + p) == 0


matrixCell : Dict ( Int, Int ) Bool -> Int -> Int -> PermissionMatrix.Cell
matrixCell own r p =
    PermissionMatrix.direct
        (PermissionMatrix.fromBool (Dict.get ( r, p ) own |> Maybe.withDefault (baseGranted r p)))


matrixData : MatrixSetup -> Dict ( Int, Int ) Bool -> PermissionMatrix.Matrix Int Int
matrixData setup own =
    PermissionMatrix.matrix
        { roles = List.range 0 (matrixRoles - 1) |> List.map (\r -> PermissionMatrix.role r ("Role " ++ String.fromInt r))
        , roleKey = String.fromInt
        , permissions =
            List.range 0 (setup.permissions - 1)
                |> List.map
                    (\p ->
                        PermissionMatrix.permission p ("Permission " ++ String.fromInt p)
                            |> PermissionMatrix.inGroup ("Group " ++ String.fromInt (p // 10))
                    )
        , permissionKey = String.fromInt
        , cell = matrixCell own
        }


applyChange : PermissionMatrix.Change Int Int -> Dict ( Int, Int ) Bool -> Dict ( Int, Int ) Bool
applyChange change own =
    let
        key =
            ( PermissionMatrix.changedRole change, PermissionMatrix.changedPermission change )
    in
    case PermissionMatrix.newAccess change of
        Just access ->
            Dict.insert key (PermissionMatrix.isGranted access) own

        Nothing ->
            Dict.remove key own


cities : Array.Array String
cities =
    Array.fromList [ "Oslo", "Bergen", "Trondheim", "Stavanger", "Tromso", "Drammen", "Kristiansand" ]


makeOrder : Int -> Order
makeOrder i =
    { id = "ord-" ++ String.fromInt i
    , customer = "Customer " ++ String.fromInt (modBy 9973 (i * 7919))
    , city = Array.get (modBy 7 i) cities |> Maybe.withDefault "Oslo"
    , items = modBy 50 (i * 31) + 1
    , amount = modBy 100000 (i * 7)
    }


columns : List (Table.Column Order Msg)
columns =
    [ Table.text (Table.columnId "id") "Order" .id [ Table.pinned ]
    , Table.text (Table.columnId "customer") "Customer" .customer []
    , Table.text (Table.columnId "city") "City" .city []
    , Table.int (Table.columnId "items") "Items" .items [ Table.footerSum ]
    , Table.int (Table.columnId "amount") "Amount" .amount [ Table.footerSum ]
    ]


options : Int -> List (Select.Option String)
options n =
    List.range 0 (n - 1)
        |> List.map (\i -> Select.option ("o" ++ String.fromInt i) ("Option " ++ String.fromInt i ++ " item"))


{-| 100 roots x 10 groups x (n / 1000) leaves.
-}
treeNodes : Int -> List (Tree.Node String)
treeNodes n =
    let
        per =
            max 1 (n // 1000)
    in
    List.range 0 99
        |> List.map
            (\r ->
                Tree.branch Ids.string
                    ("r" ++ String.fromInt r)
                    ("Region " ++ String.fromInt r)
                    (List.range 0 9
                        |> List.map
                            (\g ->
                                let
                                    gid =
                                        "r" ++ String.fromInt r ++ "g" ++ String.fromInt g
                                in
                                Tree.branch Ids.string
                                    gid
                                    ("Group " ++ String.fromInt r ++ "." ++ String.fromInt g)
                                    (List.range 0 (per - 1)
                                        |> List.map
                                            (\l ->
                                                Tree.leaf Ids.string
                                                    (gid ++ "l" ++ String.fromInt l)
                                                    ("Leaf " ++ String.fromInt r ++ "." ++ String.fromInt g ++ "." ++ String.fromInt l)
                                            )
                                    )
                            )
                    )
            )


pickingNodes : Int -> List (Picking.Node String)
pickingNodes n =
    let
        per =
            max 1 (n // 1000)
    in
    List.range 0 99
        |> List.map
            (\r ->
                Picking.branch Ids.string
                    ("r" ++ String.fromInt r)
                    ("Region " ++ String.fromInt r)
                    (List.range 0 9
                        |> List.map
                            (\g ->
                                let
                                    gid =
                                        "r" ++ String.fromInt r ++ "g" ++ String.fromInt g
                                in
                                Picking.branch Ids.string
                                    gid
                                    ("Group " ++ String.fromInt r ++ "." ++ String.fromInt g)
                                    (List.range 0 (per - 1)
                                        |> List.map
                                            (\l ->
                                                Picking.leaf Ids.string
                                                    (gid ++ "l" ++ String.fromInt l)
                                                    ("Leaf " ++ String.fromInt r ++ "." ++ String.fromInt g ++ "." ++ String.fromInt l)
                                            )
                                    )
                            )
                    )
            )


init : Flags -> ( Model, Cmd Msg )
init flags =
    case flags.case_ of
        "table" ->
            ( TableM False (Table.prepareRows Locale.default columns (Array.initialize flags.n makeOrder)) (Table.init "t"), Cmd.none )

        "table-virtual" ->
            ( TableM True (Table.prepareRows Locale.default columns (Array.initialize flags.n makeOrder)) (Table.init "t"), Cmd.none )

        "tree-top" ->
            let
                nodes =
                    treeNodes flags.n
            in
            ( TreeM False (Tree.init "tr" |> Tree.setExpandedIds Ids.string (List.range 0 99 |> List.map (\r -> "r" ++ String.fromInt r))) nodes, Cmd.none )

        "tree-all" ->
            let
                nodes =
                    treeNodes flags.n
            in
            ( TreeM False (Tree.init "tr" |> Tree.expandAll nodes) nodes, Cmd.none )

        "tree-virtual" ->
            let
                nodes =
                    treeNodes flags.n
            in
            ( TreeM True (Tree.init "tr" |> Tree.expandAll nodes) nodes, Cmd.none )

        "tree-keys" ->
            let
                nodes =
                    treeNodes flags.n
            in
            ( TreeM True (Tree.init "tr" |> Tree.expandAll nodes) nodes, Cmd.none )

        "matrix-25" ->
            ( MatrixM { permissions = 25, withSaved = False, virtual = False } Dict.empty (PermissionMatrix.init "pm"), Cmd.none )

        "matrix-100" ->
            ( MatrixM { permissions = 100, withSaved = False, virtual = False } Dict.empty (PermissionMatrix.init "pm"), Cmd.none )

        "matrix-25-saved" ->
            ( MatrixM { permissions = 25, withSaved = True, virtual = False } Dict.empty (PermissionMatrix.init "pm"), Cmd.none )

        "matrix-100-saved" ->
            ( MatrixM { permissions = 100, withSaved = True, virtual = False } Dict.empty (PermissionMatrix.init "pm"), Cmd.none )

        "matrix-100-virtual" ->
            ( MatrixM { permissions = 100, withSaved = False, virtual = True } Dict.empty (PermissionMatrix.init "pm"), Cmd.none )

        "matrix-100-saved-virtual" ->
            ( MatrixM { permissions = 100, withSaved = True, virtual = True } Dict.empty (PermissionMatrix.init "pm"), Cmd.none )

        "select" ->
            ( SelectM (options flags.n) (Select.init "s"), Cmd.none )

        "multiselect" ->
            ( MultiM (options flags.n) (MultiSelect.init "m"), Cmd.none )

        _ ->
            ( TreeSelectM (pickingNodes flags.n) (TreeSelect.init "ts" TreeSelect.single), Cmd.none )


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case ( msg, model ) of
        ( TableMsg m, TableM v r s ) ->
            let
                ( s2, c ) =
                    Table.update m s
            in
            ( TableM v r s2, Cmd.map TableMsg c )

        ( TreeMsg m, TreeM v s n ) ->
            let
                ( s2, c ) =
                    Tree.update m s
            in
            ( TreeM v s2 n, Cmd.map TreeMsg c )

        ( SelectMsg m, SelectM o s ) ->
            let
                ( s2, c ) =
                    Select.update m s
            in
            ( SelectM o s2, Cmd.map SelectMsg c )

        ( MultiMsg m, MultiM o s ) ->
            let
                ( s2, c ) =
                    MultiSelect.update m s
            in
            ( MultiM o s2, Cmd.map MultiMsg c )

        ( TreeSelectMsg m, TreeSelectM o s ) ->
            let
                ( s2, c ) =
                    TreeSelect.update m s
            in
            ( TreeSelectM o s2, Cmd.map TreeSelectMsg c )

        ( MatrixMsg m, MatrixM setup own s ) ->
            let
                ( s2, c ) =
                    PermissionMatrix.update m s
            in
            ( MatrixM setup own s2, Cmd.map MatrixMsg c )

        ( MatrixChanged changes, MatrixM setup own s ) ->
            ( MatrixM setup (List.foldl applyChange own changes) s, Cmd.none )

        _ ->
            ( model, Cmd.none )


treeView : Bool -> Tree.State String -> List (Tree.Node String) -> Html Msg
treeView isVirtual state nodes =
    Tree.view TreeMsg
        ([ Tree.ariaLabel "Tree", Tree.filterBox ]
            ++ (if isVirtual then
                    [ Tree.virtual { rowHeight = 32, height = 480 } ]

                else
                    [ Tree.maxHeight 480 ]
               )
        )
        state
        nodes


view : Model -> Html Msg
view model =
    Html.div []
        [ Klar.stylesheet
        , case model of
            TableM virtual rows state ->
                Table.view TableMsg
                    ([ Table.columns columns
                     , Table.remotePrepared (Remote.Loaded rows)
                     , Table.rowId Ids.string .id
                     , Table.ariaLabel "Orders"
                     , Table.searchable
                     ]
                        ++ (if virtual then
                                [ Table.virtual ]

                            else
                                []
                           )
                    )
                    state

            TreeM v state nodes ->
                Html.Lazy.lazy3 treeView v state nodes

            SelectM o state ->
                Select.view SelectMsg [ Select.label "Pick", Select.options o ] state

            MultiM o state ->
                MultiSelect.view MultiMsg [ MultiSelect.label "Pick", MultiSelect.options o ] state

            TreeSelectM nodes state ->
                TreeSelect.view TreeSelectMsg [ TreeSelect.label "Pick", TreeSelect.nodes nodes ] state

            MatrixM setup own state ->
                PermissionMatrix.view MatrixMsg
                    ([ PermissionMatrix.ariaLabel "Role access"
                     , PermissionMatrix.onChange MatrixChanged
                     ]
                        ++ (if setup.withSaved then
                                [ PermissionMatrix.saved (\r p -> PermissionMatrix.direct (PermissionMatrix.fromBool (baseGranted r p))) ]

                            else
                                []
                           )
                        ++ (if setup.virtual then
                                [ PermissionMatrix.virtual { rowHeight = 40, height = 600 } ]

                            else
                                []
                           )
                    )
                    state
                    (matrixData setup own)
        ]


main : Program { case_ : String, n : Int } Model Msg
main =
    Browser.element
        { init = init
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }
