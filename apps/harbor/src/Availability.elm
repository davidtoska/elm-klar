module Availability exposing (Incoming, Line, decoder, label, marginBasisPoints, summary)

{-| Signature A on the client (H12): the server's availability of a line (plan section 5 A) as
a label and the document summary ("8 lines in stock, 4 lines short (40 units), earliest
2027-01-12"), and the margin in basis points. Pure, so elm-test pins the words down.
-}

import Copy exposing (pick)
import Date.Text
import Json.Decode as D exposing (Decoder)
import Klar.Locale exposing (Locale)


type alias Incoming =
    { quantity : Int, date : String, purchase : String }


type alias Line =
    { reserved : Int
    , inStock : Int
    , incoming : List Incoming
    , transfer : String
    , short : Int
    , earliest : String
    }


decoder : Decoder Line
decoder =
    D.map6 Line
        (D.field "reserved" D.int)
        (D.field "inStock" D.int)
        (D.oneOf [ D.field "incoming" (D.list (D.map3 Incoming (D.field "quantity" D.int) (D.field "date" D.string) (D.field "purchase" D.string))), D.succeed [] ])
        (D.oneOf [ D.field "transfer" D.string, D.succeed "" ])
        (D.field "short" D.int)
        (D.oneOf [ D.field "earliest" D.string, D.succeed "" ])


{-| One line: "In stock", "10 incoming 2026-12-15", "Short 10, earliest 2027-01-12", joined
when a line has more than one part.
-}
label : Locale -> Line -> String
label locale line =
    let
        incoming =
            List.map (\part -> pick locale (String.fromInt part.quantity ++ " incoming " ++ part.date) (String.fromInt part.quantity ++ " på vei " ++ part.date)) line.incoming

        short =
            if line.short > 0 then
                [ pick locale "Short " "Mangler " ++ String.fromInt line.short ++ earliest locale line.earliest ]

            else
                []
    in
    case ( incoming, short ) of
        ( [], [] ) ->
            pick locale "In stock" "På lager"

        _ ->
            String.join "; " (incoming ++ short)


earliest : Locale -> String -> String
earliest locale date =
    if date == "" then
        ""

    else
        pick locale ", earliest " ", tidligst " ++ Date.Text.short locale date


{-| The document: lines covered (from stock or incoming in time), lines short with their units,
and the latest of the earliest dates.
-}
summary : Locale -> List Line -> String
summary locale lines =
    let
        shortLines =
            List.filter (\l -> l.short > 0) lines

        covered =
            List.length lines - List.length shortLines

        units =
            List.sum (List.map .short shortLines)

        latest =
            shortLines |> List.map .earliest |> List.maximum |> Maybe.withDefault ""

        coveredText =
            pick locale (count covered "line" "lines" ++ " in stock") (count covered "linje" "linjer" ++ " på lager")
    in
    if List.isEmpty shortLines then
        coveredText

    else
        coveredText
            ++ ", "
            ++ pick locale (count (List.length shortLines) "line" "lines" ++ " short (" ++ count units "unit" "units" ++ ")") (count (List.length shortLines) "linje" "linjer" ++ " mangler (" ++ count units "enhet" "enheter" ++ ")")
            ++ earliest locale latest


count : Int -> String -> String -> String
count n one many =
    String.fromInt n
        ++ " "
        ++ (if n == 1 then
                one

            else
                many
           )


{-| The margin of a net amount over a cost in basis points (3000 is 30,0 %); 0 for no net.
-}
marginBasisPoints : { net : Int, cost : Int } -> Int
marginBasisPoints { net, cost } =
    if net == 0 then
        0

    else
        round (toFloat ((net - cost) * 10000) / toFloat net)
