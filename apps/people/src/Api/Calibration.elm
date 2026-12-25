module Api.Calibration exposing
    ( Calibration
    , Department
    , Row
    , bodyOf
    , conflictVersions
    , decoder
    , savedDecoder
    )

{-| The calibration of one department as the server sends it (screen 21), and the body of
its all-or-nothing save.
-}

import Api exposing (Failure, andMap)
import Dict
import Json.Decode as D exposing (Decoder)
import Json.Encode as E


type alias Row =
    { employeeId : Int
    , name : String
    , level : Int
    , tenureMonths : Int
    , managerId : Int
    , managerName : String
    , proposed : Int
    , final : Int
    , potential : String
    , note : String
    , version : Int
    }


type alias Department =
    { id : Int, name : String, count : Int }


type alias Calibration =
    { cycleName : String
    , status : String
    , departments : List Department
    , department : Int
    , rows : List Row
    , editable : Bool
    }


rowDecoder : Decoder Row
rowDecoder =
    D.succeed Row
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "level" D.int)
        |> andMap (D.field "tenureMonths" D.int)
        |> andMap (D.field "managerId" D.int)
        |> andMap (D.field "managerName" D.string)
        |> andMap (D.field "proposed" D.int)
        |> andMap (D.field "final" D.int)
        |> andMap (D.field "potential" D.string)
        |> andMap (D.field "note" D.string)
        |> andMap (D.field "version" D.int)


decoder : Decoder Calibration
decoder =
    D.succeed Calibration
        |> andMap (D.at [ "cycle", "name" ] D.string)
        |> andMap (D.at [ "cycle", "status" ] D.string)
        |> andMap
            (D.field "departments"
                (D.list
                    (D.map3 Department
                        (D.field "id" D.int)
                        (D.field "name" D.string)
                        (D.field "count" D.int)
                    )
                )
            )
        |> andMap (D.field "department" D.int)
        |> andMap (D.field "rows" (D.list rowDecoder))
        |> andMap (D.field "editable" D.bool)


savedDecoder : Decoder (List Row)
savedDecoder =
    D.field "rows" (D.list rowDecoder)


{-| The body of a save: every changed row, with the version it was read at.
-}
bodyOf : (Int -> Int) -> List Row -> E.Value
bodyOf versionOf rows =
    E.object
        [ ( "rows"
          , E.list
                (\r ->
                    E.object
                        [ ( "employeeId", E.int r.employeeId )
                        , ( "final", E.int r.final )
                        , ( "potential", E.string r.potential )
                        , ( "note", E.string r.note )
                        , ( "version", E.int (versionOf r.employeeId) )
                        ]
                )
                rows
          )
        ]


{-| A 409 names the stale rows by their place in the request (`rows.N.final`, with the
other value) and the version they have now (`rows.N.version`): the place, the message and
the version.
-}
conflictVersions : Failure -> List ( Int, String, Int )
conflictVersions failure =
    Dict.toList failure.fields
        |> List.filterMap
            (\( key, message ) ->
                case String.split "." key of
                    [ "rows", n, "final" ] ->
                        Maybe.map2 (\i v -> ( i, message, v ))
                            (String.toInt n)
                            (Dict.get ("rows." ++ n ++ ".version") failure.fields |> Maybe.andThen String.toInt)

                    _ ->
                        Nothing
            )
        |> List.sortBy (\( i, _, _ ) -> i)
