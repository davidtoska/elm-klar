module Jump exposing (toDate, toWeek)

{-| What a person writes after "date" and "week" in the command palette: `2027-01-15`, `15.1`,
`15.1.2027` or `15/1`, and `51` or `51 2027`. A day or a week without a year is in this year.
-}

import Klar.Date as Date exposing (Date)


toDate : Date -> String -> Maybe Date
toDate today text =
    case Date.fromIso (String.trim text) of
        Just date ->
            Just date

        Nothing ->
            case numbers text of
                Just [ day, month ] ->
                    ofParts (Date.year today) month day

                Just [ day, month, year ] ->
                    ofParts year month day

                _ ->
                    Nothing


{-| Only a day that exists: 31.2 is no date.
-}
ofParts : Int -> Int -> Int -> Maybe Date
ofParts year month day =
    Date.fromIso (String.padLeft 4 '0' (String.fromInt year) ++ "-" ++ two month ++ "-" ++ two day)


two : Int -> String
two n =
    String.padLeft 2 '0' (String.fromInt n)


numbers : String -> Maybe (List Int)
numbers text =
    let
        parts =
            String.map
                (\c ->
                    if c == '.' || c == '/' || c == '-' then
                        ' '

                    else
                        c
                )
                text
                |> String.words
                |> List.filter ((/=) "")

        read =
            List.filterMap String.toInt parts
    in
    if List.length read == List.length parts then
        Just read

    else
        Nothing


toWeek : Date -> String -> Maybe { week : Int, year : Int, monday : Date }
toWeek today text =
    case numbers text of
        Just [ week ] ->
            weekOf (Date.isoWeekYear today) week

        Just [ week, year ] ->
            weekOf year week

        _ ->
            Nothing


weekOf : Int -> Int -> Maybe { week : Int, year : Int, monday : Date }
weekOf year week =
    ofParts year 1 4
        |> Maybe.andThen
            (\fourth ->
                let
                    monday =
                        Date.addDays (7 * (week - 1) + 1 - Date.weekday fourth) fourth
                in
                if week >= 1 && Date.isoWeek monday == week && Date.isoWeekYear monday == year then
                    Just { week = week, year = year, monday = monday }

                else
                    Nothing
            )
