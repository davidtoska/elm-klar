module AdminTest exposing (suite)

import Api.Admin as Admin
import Dict
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Test exposing (Test, describe, test)


settingsJson : String
settingsJson =
    """{"sellerName":"Fjordbase AS","sellerAddress":"Sjøgata 12, 0150 Oslo","sellerOrgNumber":"923 456 783 MVA","dunningDays":[3,7,14],"paymentTermsDays":14,"templates":{"invitation":{"subject":"Hi {{tenant}}","body":"[Go]({{link}})"}},"templateKinds":["invitation"],"variables":["tenant"],"version":4}"""


suite : Test
suite =
    describe "Api.Admin"
        [ test "the settings decode with their templates and version" <|
            \_ ->
                case Decode.decodeString Admin.settingsDecoder settingsJson of
                    Ok s ->
                        Expect.equal ( s.version, s.dunningDays, Dict.get "invitation" s.templates ) ( 4, [ 3, 7, 14 ], Just { subject = "Hi {{tenant}}", body = "[Go]({{link}})" } )

                    Err e ->
                        Expect.fail (Decode.errorToString e)
        , test "the saved settings carry the version and no field the server does not know" <|
            \_ ->
                case Decode.decodeString Admin.settingsDecoder settingsJson of
                    Ok s ->
                        let
                            sent =
                                Admin.settingsEncode s
                        in
                        Expect.equal
                            ( Decode.decodeValue (Decode.field "version" Decode.int) sent
                            , Decode.decodeValue (Decode.field "templateKinds" (Decode.list Decode.string)) sent |> Result.toMaybe
                            )
                            ( Ok 4, Nothing )

                    Err e ->
                        Expect.fail (Decode.errorToString e)
        , test "a staff list decodes with the fixed role table" <|
            \_ ->
                Decode.decodeString Admin.staffDataDecoder
                    ("""{"items":[{"id":1,"name":"Astrid Lund","email":"astrid@fjordbase.example","role":"admin","active":true,"mfa":"none","lastSeenAt":null,"version":1}],"""
                        ++ """"roles":[{"role":"admin","permissions":["tenant.read"]}],"permissions":["tenant.read","tenant.create"]}"""
                    )
                    |> Result.map (\d -> ( List.length d.items, List.length d.roles, List.length d.permissions ))
                    |> Expect.equal (Ok ( 1, 1, 2 ))
        , test "a note keeps its parent" <|
            \_ ->
                Decode.decodeString Admin.notesDecoder """{"items":[{"id":2,"parentId":1,"authorId":3,"authorName":"Ingrid","body":"Answered","at":1700000000000,"editedAt":null,"resolved":false}]}"""
                    |> Result.map (List.map .parentId)
                    |> Expect.equal (Ok [ 1 ])
        , test "the encoder writes whole numbers for the days" <|
            \_ ->
                Encode.list Encode.int [ 3, 7, 14 ]
                    |> Encode.encode 0
                    |> Expect.equal "[3,7,14]"
        ]
