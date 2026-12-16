module Api.Org exposing (Dept, DeptDetail, Member, Planned, Tree, deptDecoder, detailDecoder, membersDecoder, plannedDecoder, plannedRows, treeDecoder)

{-| The organisation: the department tree with its people counts, the planned moves on a
day, one department and its members.
-}

import Json.Decode as D exposing (Decoder)


type alias Dept =
    { id : Int
    , name : String
    , parentId : Int
    , headId : Int
    , headName : String
    , hrPartnerId : Int
    , hrPartnerName : String
    , costCenter : String
    , minCoveragePercent : Int
    , version : Int
    , people : Int
    , direct : Int
    }


type alias Tree =
    { items : List Dept, rootId : Int, rootName : String, rootTitle : String }


type alias DeptDetail =
    { department : Dept, children : List Dept, spanOfControl : Int }


type alias Member =
    { id : Int, number : String, name : String, title : String, status : String }


type alias Planned =
    { employeeId : Int
    , number : String
    , name : String
    , effectiveFrom : String
    , oldTitle : String
    , newTitle : String
    , oldDepartment : String
    , newDepartment : String
    , oldManager : String
    , newManager : String
    }


andMap : Decoder a -> Decoder (a -> b) -> Decoder b
andMap =
    D.map2 (|>)


withDefault : String -> a -> Decoder a -> Decoder a
withDefault name fallback decoder =
    D.oneOf [ D.field name decoder, D.succeed fallback ]


deptDecoder : Decoder Dept
deptDecoder =
    D.succeed Dept
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "parentId" D.int)
        |> andMap (D.field "headId" D.int)
        |> andMap (D.field "headName" D.string)
        |> andMap (D.field "hrPartnerId" D.int)
        |> andMap (D.field "hrPartnerName" D.string)
        |> andMap (D.field "costCenter" D.string)
        |> andMap (D.field "minCoveragePercent" D.int)
        |> andMap (D.field "version" D.int)
        |> andMap (withDefault "people" 0 D.int)
        |> andMap (withDefault "direct" 0 D.int)


treeDecoder : Decoder Tree
treeDecoder =
    D.map4 Tree
        (D.field "items" (D.list deptDecoder))
        (D.field "rootId" D.int)
        (D.field "rootName" D.string)
        (D.field "rootTitle" D.string)


detailDecoder : Decoder DeptDetail
detailDecoder =
    D.map3 DeptDetail
        (D.field "department" deptDecoder)
        (D.field "children" (D.list deptDecoder))
        (D.field "spanOfControl" D.int)


membersDecoder : Decoder (List Member)
membersDecoder =
    D.field "items"
        (D.list
            (D.map5 Member
                (D.field "id" D.int)
                (D.field "number" D.string)
                (D.field "name" D.string)
                (D.field "title" D.string)
                (D.field "status" D.string)
            )
        )


plannedDecoder : Decoder (List Planned)
plannedDecoder =
    D.field "items"
        (D.list
            (D.succeed Planned
                |> andMap (D.field "employeeId" D.int)
                |> andMap (D.field "number" D.string)
                |> andMap (D.field "name" D.string)
                |> andMap (D.field "effectiveFrom" D.string)
                |> andMap (D.field "oldTitle" D.string)
                |> andMap (D.field "newTitle" D.string)
                |> andMap (D.field "oldDepartment" D.string)
                |> andMap (D.field "newDepartment" D.string)
                |> andMap (D.field "oldManager" D.string)
                |> andMap (D.field "newManager" D.string)
            )
        )


{-| The rows of a `Diff.fields` for a planned move: old against new, the same text on
both sides where nothing changes.
-}
plannedRows : { title : String, department : String, manager : String } -> Planned -> List { label : String, before : Maybe String, after : Maybe String }
plannedRows labels p =
    let
        row label before after =
            { label = label, before = nonEmpty before, after = nonEmpty after }
    in
    [ row labels.title p.oldTitle p.newTitle
    , row labels.department p.oldDepartment p.newDepartment
    , row labels.manager p.oldManager p.newManager
    ]


nonEmpty : String -> Maybe String
nonEmpty s =
    if String.trim s == "" then
        Nothing

    else
        Just s
