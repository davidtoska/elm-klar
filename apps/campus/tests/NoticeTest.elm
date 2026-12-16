module NoticeTest exposing (suite)

import Api.Attendance exposing (Status(..))
import Api.Notices as Notices
import Api.StudentAttendance as Data
import Expect
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Date as Date
import Page.NoticeSpec as Spec
import Test exposing (Test, describe, test)


values : Maybe Spec.Values
values =
    Maybe.map2
        (\a b -> { student = 7, period = ( a, b ), reason = "illness", text = Just "Flu", reportedBy = Nothing })
        (Date.fromIso "2026-12-14")
        (Date.fromIso "2026-12-15")


suite : Test
suite =
    describe "Absence notices"
        [ test "the body of a save carries the version, the days as ISO text and empty text for none" <|
            \_ ->
                values
                    |> Maybe.map (Spec.encode 3 >> Encode.encode 0)
                    |> Expect.equal (Just "{\"version\":3,\"studentId\":7,\"from\":\"2026-12-14\",\"to\":\"2026-12-15\",\"reason\":\"illness\",\"text\":\"Flu\",\"reportedBy\":\"\"}")
        , test "the preview is asked again only when the student or the days change" <|
            \_ ->
                values
                    |> Maybe.map (\v -> ( Spec.valuesKey v == Spec.valuesKey { v | reason = "family", text = Nothing }, Spec.valuesKey v == Spec.valuesKey { v | student = 8 } ))
                    |> Expect.equal (Just ( True, False ))
        , test "a saved answer has the notice and the number of marks it changed; a delete has no notice" <|
            \_ ->
                Expect.equal ( Ok 1, Ok Nothing )
                    ( Decode.decodeString (Decode.map .marksChanged Notices.savedDecoder) "{\"notice\":{\"id\":1,\"version\":1,\"studentId\":2,\"student\":\"Emma Haugen\",\"number\":\"S-1\",\"group\":\"10A\",\"from\":\"2026-12-14\",\"to\":\"2026-12-14\",\"reason\":\"illness\",\"text\":\"\",\"source\":\"office\",\"reportedBy\":\"\",\"recordedBy\":\"Marte\",\"recordedAt\":1},\"marksChanged\":1}" |> Result.mapError (always ())
                    , Decode.decodeString (Decode.map .notice Notices.savedDecoder) "{\"marksChanged\":0}" |> Result.mapError (always ())
                    )
        , test "the attendance answer reads the week, the courses and the limit" <|
            \_ ->
                Decode.decodeString (Decode.map (\a -> ( List.map .status a.week, List.map .overLimit a.courses, a.limitBp )) Data.decoder) attendanceJson
                    |> Expect.equal (Ok ( [ Absent, Present ], [ True ], 1000 ))
        ]


attendanceJson : String
attendanceJson =
    "{\"from\":\"2026-09-01\",\"to\":\"2026-12-14\",\"today\":\"2026-12-14\",\"days\":[{\"date\":\"2026-12-11\",\"marks\":6,\"absent\":1,\"late\":0,\"excused\":0}],"
        ++ "\"counts\":{\"present\":5,\"absent\":1,\"late\":0,\"excused\":0,\"activity\":0},"
        ++ "\"week\":{\"from\":\"2026-12-07\",\"to\":\"2026-12-11\",\"marks\":["
        ++ "{\"date\":\"2026-12-11\",\"period\":1,\"section\":\"Physics 11-2\",\"course\":\"Physics\",\"status\":\"absent\",\"minutesLate\":null,\"note\":\"\"},"
        ++ "{\"date\":\"2026-12-11\",\"period\":2,\"section\":\"English 11-2\",\"course\":\"English\",\"status\":\"present\",\"minutesLate\":null,\"note\":\"\"}]},"
        ++ "\"courses\":[{\"sectionId\":3,\"section\":\"Physics 11-2\",\"course\":\"Physics\",\"marks\":8,\"absent\":1,\"shareBp\":1250,\"overLimit\":true,\"warning\":false}],"
        ++ "\"limitBp\":1000,\"warnBp\":700,\"limitFromYear\":11,\"yearLevel\":11}"
