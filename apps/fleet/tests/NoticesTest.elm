module NoticesTest exposing (suite)

import Copy.Notices as Words
import Dict
import Expect
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


read : String -> List ( String, String ) -> List ( String, String )
read kind params =
    let
        item =
            { kind = kind, params = Dict.fromList params }
    in
    List.map (\locale -> ( Words.title locale item, Words.body locale item )) [ Locale.nb, Locale.en ]


suite : Test
suite =
    describe "the words of a notification, from the parts the server sends"
        [ test "an exception" <|
            \_ ->
                read "exception" [ ( "number", "EX-1" ), ( "code", "damaged" ), ( "ref", "NF-1" ) ]
                    |> Expect.equal [ ( "EX-1: Skadet", "NF-1" ), ( "EX-1: Damaged", "NF-1" ) ]
        , test "a route, published or without a driver" <|
            \_ ->
                (read "route" [ ( "route", "OSL-1" ), ( "state", "published" ) ] ++ read "route" [ ( "route", "OSL-1" ), ( "state", "needsDriver" ) ])
                    |> Expect.equal
                        [ ( "Rute OSL-1 er publisert", "Du har en ny kjøreliste" )
                        , ( "Route OSL-1 is published", "You have a new run sheet" )
                        , ( "Rute OSL-1 trenger sjåfør", "Utkast uten sjåfør" )
                        , ( "Route OSL-1 needs a driver", "Draft with no driver" )
                        ]
        , test "an import, of one order and of several" <|
            \_ ->
                (read "import" [ ( "file", "a.csv" ), ( "orders", "1" ) ] ++ read "import" [ ( "file", "a.csv" ), ( "orders", "12" ) ])
                    |> Expect.equal
                        [ ( "Import a.csv er fullført", "1 ordre" )
                        , ( "Import a.csv is committed", "1 order" )
                        , ( "Import a.csv er fullført", "12 ordrer" )
                        , ( "Import a.csv is committed", "12 orders" )
                        ]
        , test "a work order and a maintenance plan" <|
            \_ ->
                (read "workOrder" [ ( "order", "WO-1 Brakes" ), ( "plate", "CT 30319" ) ] ++ read "plan" [ ( "plan", "Inspection" ), ( "plate", "CT 30319" ) ])
                    |> Expect.equal
                        [ ( "Arbeidsordre forfaller: WO-1 Brakes", "CT 30319" )
                        , ( "Work order due: WO-1 Brakes", "CT 30319" )
                        , ( "Plan går tom for datoer: Inspection", "CT 30319" )
                        , ( "Plan runs out of dates: Inspection", "CT 30319" )
                        ]
        , test "a standing order says how often it repeats" <|
            \_ ->
                read "standing" [ ( "customer", "Fjord Fish" ), ( "repeat", "FREQ=WEEKLY;BYDAY=MO,TH" ) ]
                    |> Expect.equal
                        [ ( "Fast ordre går tom for datoer: Fjord Fish", "Ukentlig på mandag og torsdag" )
                        , ( "Standing order runs out of dates: Fjord Fish", "Weekly on Monday and Thursday" )
                        ]
        , test "a rule that takes its day from a start nobody sent is not guessed" <|
            \_ ->
                List.map Tuple.second (read "standing" [ ( "customer", "Fjord Fish" ), ( "repeat", "FREQ=YEARLY" ) ])
                    |> Expect.equal [ "FREQ=YEARLY", "FREQ=YEARLY" ]
        , test "a note" <|
            \_ ->
                read "note" [ ( "number", "NF-1" ), ( "by", "Mats Manager" ), ( "text", "Call first" ) ]
                    |> Expect.equal [ ( "Notat på NF-1 fra Mats Manager", "Call first" ), ( "Note on NF-1 from Mats Manager", "Call first" ) ]
        , test "a kind from a newer server is shown by its name" <|
            \_ ->
                List.map Tuple.first (read "somethingNew" []) |> Expect.equal [ "somethingNew", "somethingNew" ]
        , test "a row from before the server sent the parts keeps its sentence, translated" <|
            \_ ->
                (read "exception" [ ( "title", "EX-1 damaged" ), ( "body", "NF-1" ) ]
                    ++ read "note" [ ( "title", "Note on E-1007 from Mats Manager" ), ( "body", "Call first" ) ]
                    ++ read "standing" [ ( "title", "Standing order runs out of dates: Fjord Fish" ), ( "body", "FREQ=WEEKLY;BYDAY=MO" ) ]
                )
                    |> Expect.equal
                        [ ( "EX-1: Skadet", "NF-1" )
                        , ( "EX-1: Damaged", "NF-1" )
                        , ( "Notat på E-1007 fra Mats Manager", "Call first" )
                        , ( "Note on E-1007 from Mats Manager", "Call first" )
                        , ( "Fast ordre går tom for datoer: Fjord Fish", "Hver mandag" )
                        , ( "Standing order runs out of dates: Fjord Fish", "Weekly on Monday" )
                        ]
        ]
