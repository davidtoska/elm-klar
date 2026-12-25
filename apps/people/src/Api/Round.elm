module Api.Round exposing (Applied, Line, Round, Rounds, Sheet, Sheets, Total, appliedDecoder, conflicts, decisionPath, decoder, linesBody, path, problems, roundsDecoder, sheetsDecoder)

{-| The pay round (S22): the rounds, one round with one sheet, and the body of a save.
An amount is `Money` in the currency of its line.
-}

import Api exposing (Failure, andMap)
import Api.Leave as Leave
import Dict
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Money as Money exposing (Currency, Money)


type alias Round =
    { id : Int
    , name : String
    , effectiveDate : String
    , budgetBp : Int
    , status : String
    , createdByName : String
    , people : Int
    , changed : Int
    , totals : List Total
    , steps : List Leave.Step
    , flow : String
    , canEdit : Bool
    , canSubmit : Bool
    , canDecide : Bool
    , canApply : Bool
    }


type alias Total =
    { currency : String, current : Int, used : Int, budget : Int, left : Int }


type alias Rounds =
    { items : List Round, canCreate : Bool }


type alias Sheet =
    { id : Int, name : String, people : Int, changed : Int }


type alias Sheets =
    { round : Round, sheets : List Sheet, department : Int, lines : List Line }


type alias Line =
    { id : Int
    , name : String
    , title : String
    , currency : Currency
    , current : Money
    , proposed : Maybe Money
    , rating : Int
    , suggestedBp : Maybe Int
    , mid : Money
    , note : String
    , version : Int
    , canEdit : Bool
    }


type alias Applied =
    { applied : Int, skipped : List { name : String, reason : String } }


path : Int -> String
path id =
    "/api/pay/rounds/" ++ String.fromInt id


decisionPath : Int -> String
decisionPath id =
    path id ++ "/decision"


roundsDecoder : Decoder Rounds
roundsDecoder =
    D.map2 Rounds (D.field "items" (D.list decoder)) (D.field "canCreate" D.bool)


sheetsDecoder : Decoder Sheets
sheetsDecoder =
    D.map4 Sheets
        (D.field "round" decoder)
        (D.field "sheets" (D.list sheetDecoder))
        (D.field "department" D.int)
        (D.field "lines" (D.list lineDecoder))


sheetDecoder : Decoder Sheet
sheetDecoder =
    D.map4 Sheet (D.field "id" D.int) (D.field "name" D.string) (D.field "people" D.int) (D.field "changed" D.int)


appliedDecoder : Decoder Applied
appliedDecoder =
    D.map2 Applied
        (D.field "applied" D.int)
        (D.field "skipped" (D.list (D.map2 (\name reason -> { name = name, reason = reason }) (D.field "name" D.string) (D.field "reason" D.string))))


decoder : Decoder Round
decoder =
    D.succeed Round
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "effectiveDate" D.string)
        |> andMap (D.field "budgetBp" D.int)
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "createdByName" D.string)
        |> andMap (D.field "people" D.int)
        |> andMap (D.field "changed" D.int)
        |> andMap (D.field "totals" (D.list totalDecoder))
        |> andMap (D.field "steps" Leave.stepsDecoder)
        |> andMap (D.field "flow" D.string)
        |> andMap (D.field "canEdit" D.bool)
        |> andMap (D.field "canSubmit" D.bool)
        |> andMap (D.field "canDecide" D.bool)
        |> andMap (D.field "canApply" D.bool)


totalDecoder : Decoder Total
totalDecoder =
    D.map5 Total
        (D.field "currency" D.string)
        (D.field "current" D.int)
        (D.field "used" D.int)
        (D.field "budget" D.int)
        (D.field "left" D.int)


lineDecoder : Decoder Line
lineDecoder =
    D.field "currency" D.string
        |> D.andThen
            (\code ->
                case Money.currency code of
                    Just currency ->
                        lineIn currency

                    Nothing ->
                        D.fail ("Unknown currency " ++ code)
            )


lineIn : Currency -> Decoder Line
lineIn currency =
    let
        amount =
            Money.minorDecoder currency
    in
    D.succeed Line
        |> andMap (D.field "employeeId" D.int)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.succeed currency)
        |> andMap (D.field "currentMinor" amount)
        |> andMap (D.field "proposedMinor" (D.map Just amount))
        |> andMap (D.field "rating" D.int)
        |> andMap (D.field "suggestedBp" (D.nullable D.int))
        |> andMap (D.field "midMinor" amount)
        |> andMap (D.field "note" D.string)
        |> andMap (D.field "version" D.int)
        |> andMap (D.field "canEdit" D.bool)


linesBody : (Int -> Int) -> List Line -> E.Value
linesBody versionOf lines =
    E.object
        [ ( "rows"
          , E.list
                (\l ->
                    E.object
                        [ ( "employeeId", E.int l.id )
                        , ( "proposedMinor", Money.encodeMinor (Maybe.withDefault l.current l.proposed) )
                        , ( "note", E.string l.note )
                        , ( "version", E.int (versionOf l.id) )
                        ]
                )
                lines
          )
        ]


{-| The cells a 422 or a 409 names: place in the request, field and message.
-}
problems : Failure -> List ( Int, String, String )
problems failure =
    Dict.toList failure.fields
        |> List.filterMap
            (\( key, message ) ->
                case String.split "." key of
                    [ "rows", n, field ] ->
                        if field == "version" then
                            Nothing

                        else
                            String.toInt n |> Maybe.map (\i -> ( i, field, message ))

                    _ ->
                        Nothing
            )
        |> List.sortBy
            (\( i, field, _ ) ->
                ( i
                , if field == "note" then
                    1

                  else
                    0
                )
            )


{-| The newer versions a 409 names, by place in the request.
-}
conflicts : Failure -> List ( Int, Int )
conflicts failure =
    Dict.toList failure.fields
        |> List.filterMap
            (\( key, message ) ->
                case String.split "." key of
                    [ "rows", n, "version" ] ->
                        Maybe.map2 Tuple.pair (String.toInt n) (String.toInt message)

                    _ ->
                        Nothing
            )
