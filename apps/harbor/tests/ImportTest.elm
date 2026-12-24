module ImportTest exposing (suite)

import Api.Import as Import
import Dict
import Expect
import Test exposing (Test, describe, test)


file : String
file =
    "Varenummer;\"Navn; langt\";Ny pris\nKIT-0000;\"Dock; Pro\";2.150\nKIT-0002;\"Arm 24\"\"\";6200,00\n"


suite : Test
suite =
    describe "Import"
        [ test "the header is divided by its own character, quotation marks held together" <|
            \_ -> Import.headers file |> Expect.equal [ "Varenummer", "Navn; langt", "Ny pris" ]
        , test "the first values of a column" <|
            \_ ->
                ( Import.samples file "Ny pris", Import.samples file "Navn; langt", Import.samples file "Pris" )
                    |> Expect.equal ( [ "2.150", "6200,00" ], [ "Dock; Pro", "Arm 24\"" ], [] )
        , test "the refused rows come in the order of the file" <|
            \_ ->
                Import.rowProblems (Dict.fromList [ ( "row:10", "b" ), ( "csv", "x" ), ( "row:9", "a" ) ])
                    |> Expect.equal [ ( 9, "a" ), ( 10, "b" ) ]
        ]
