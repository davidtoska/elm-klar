module StatusTest exposing (suite)

import Api.Status as Status
import Copy.Status as Copy
import Expect
import Json.Decode as D
import Klar.Locale as Locale
import Test exposing (Test, describe, test)


pageJson : String
pageJson =
    """{"title":"Status","intro":"Hello","status":"degraded","now":1000,"components":[{"id":1,"group":"Shopping","name":"Web shop","description":"","status":"degraded","uptimePercent":99.5,"days":[0,1,3]}],"active":[{"id":4,"kind":"incident","title":"Slow","state":"identified","impact":"degraded","startsAt":10,"endsAt":null,"components":[{"id":1,"name":"Web shop"}],"updates":[{"at":20,"state":"identified","body":"We know."}]}],"scheduled":[],"past":[]}"""


suite : Test
suite =
    describe "Status page"
        [ test "the public answer decodes with its posts and 90-day cells" <|
            \_ ->
                case D.decodeString Status.pageDecoder pageJson of
                    Ok page ->
                        Expect.equal ( List.map .days page.components, List.map .components page.active ) ( [ [ 0, 1, 3 ] ], [ [ "Web shop" ] ] )

                    Err err ->
                        Expect.fail (D.errorToString err)
        , test "the Update template keeps the status investigating" <|
            \_ ->
                Expect.equal "investigating" (Tuple.first (Copy.template Locale.en "update"))
        , test "every template names a status the server knows" <|
            \_ ->
                Copy.templateOptions
                    |> List.map (\name -> Tuple.first (Copy.template Locale.nb name))
                    |> List.all (\state -> List.member state [ "investigating", "identified", "monitoring", "resolved" ])
                    |> Expect.equal True
        , test "both languages name every status" <|
            \_ ->
                [ "operational", "degraded", "partial", "major", "maintenance" ]
                    |> List.all (\s -> Copy.statusName Locale.en s /= Copy.statusName Locale.nb s || s == "maintenance")
                    |> Expect.equal True
        ]
