module Api.Pay exposing
    ( Band
    , Bands
    , Person
    , Total
    , bandsBody
    , bandsDecoder
    , bandsSavedDecoder
    , compaText
    , conflictVersions
    , peopleDecoder
    , problemsOf
    )

{-| Pay and bands as the server sends them (screen 24): everyone's salary with the band and
the compa-ratio, the totals per currency, and the bands of one currency. Amounts are `Money`
where the row is decoded, never a `Float`.
-}

import Api exposing (Failure, andMap)
import Dict
import Json.Decode as D exposing (Decoder)
import Json.Encode as E
import Klar.Format as Format
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.ServerList as ServerList


type alias Person =
    { id : Int
    , number : String
    , name : String
    , title : String
    , departmentName : String
    , level : Int
    , salary : Money
    , currency : String
    , compaPermille : Int
    , hasBand : Bool
    , outsideBand : Bool
    , lastChange : String
    }


type alias Total =
    { count : Int, amount : Money }


moneyIn : String -> String -> Decoder Money
moneyIn currencyField field =
    D.field currencyField D.string
        |> D.andThen
            (\code ->
                case Money.currency code of
                    Just cur ->
                        D.field field (Money.minorDecoder cur)

                    Nothing ->
                        D.fail ("Unknown currency " ++ code)
            )


personDecoder : Decoder Person
personDecoder =
    D.succeed Person
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "number" D.string)
        |> andMap (D.field "name" D.string)
        |> andMap (D.field "title" D.string)
        |> andMap (D.field "departmentName" D.string)
        |> andMap (D.field "level" D.int)
        |> andMap (moneyIn "currency" "salaryMinor")
        |> andMap (D.field "currency" D.string)
        |> andMap (D.field "compaPermille" D.int)
        |> andMap (D.map (\mid -> mid > 0) (D.field "bandMidMinor" D.int))
        |> andMap (D.field "outsideBand" D.bool)
        |> andMap (D.field "lastChange" D.string)


totalDecoder : Decoder Total
totalDecoder =
    D.map2 Total (D.field "count" D.int) (moneyIn "currency" "salaryMinor")


{-| The rows of one page and the totals per currency of everything the filter matches.
-}
peopleDecoder : Decoder ( ServerList.Answer Person, List Total )
peopleDecoder =
    D.map2 Tuple.pair
        (D.map2 (\rows total -> { rows = rows, total = Just total })
            (D.field "items" (D.list personDecoder))
            (D.field "total" D.int)
        )
        (D.field "totals" (D.list totalDecoder))


{-| The compa-ratio in percent with one decimal: 985 is "98.5 %", no band is "-".
-}
compaText : Locale -> Person -> String
compaText locale p =
    if p.hasBand then
        Format.decimal locale 1 (toFloat p.compaPermille / 10) ++ " %"

    else
        "-"



-- Bands


type alias Band =
    { id : Int
    , jobFamily : String
    , level : Int
    , min : Maybe Money
    , mid : Maybe Money
    , max : Maybe Money
    , version : Int
    }


type alias Bands =
    { currency : String
    , currencies : List String
    , rows : List Band
    , editable : Bool
    }


bandDecoder : Money.Currency -> Decoder Band
bandDecoder cur =
    let
        amount field =
            D.field field (Money.minorDecoder cur) |> D.map Just
    in
    D.succeed Band
        |> andMap (D.field "id" D.int)
        |> andMap (D.field "jobFamily" D.string)
        |> andMap (D.field "level" D.int)
        |> andMap (amount "minMinor")
        |> andMap (amount "midMinor")
        |> andMap (amount "maxMinor")
        |> andMap (D.field "version" D.int)


currencyDecoder : Decoder Money.Currency
currencyDecoder =
    D.string
        |> D.andThen
            (\code ->
                case Money.currency code of
                    Just cur ->
                        D.succeed cur

                    Nothing ->
                        D.fail ("Unknown currency " ++ code)
            )


bandsDecoder : Decoder Bands
bandsDecoder =
    D.field "currency" currencyDecoder
        |> D.andThen
            (\cur ->
                D.map4 Bands
                    (D.field "currency" D.string)
                    (D.field "currencies" (D.list D.string))
                    (D.field "rows" (D.list (bandDecoder cur)))
                    (D.field "editable" D.bool)
            )


bandsSavedDecoder : String -> Decoder (List Band)
bandsSavedDecoder code =
    case Money.currency code of
        Just cur ->
            D.field "rows" (D.list (bandDecoder cur))

        Nothing ->
            D.fail ("Unknown currency " ++ code)


{-| The body of a save: every changed row with the version it was read at.
-}
bandsBody : String -> (Int -> Int) -> List Band -> E.Value
bandsBody currency versionOf rows =
    let
        minor m =
            m |> Maybe.map Money.toMinor |> Maybe.withDefault 0
    in
    E.object
        [ ( "currency", E.string currency )
        , ( "rows"
          , E.list
                (\r ->
                    E.object
                        [ ( "id", E.int r.id )
                        , ( "minMinor", E.int (minor r.min) )
                        , ( "midMinor", E.int (minor r.mid) )
                        , ( "maxMinor", E.int (minor r.max) )
                        , ( "version", E.int (versionOf r.id) )
                        ]
                )
                rows
          )
        ]


{-| A 409 names the stale rows by their place in the request (`rows.N.min`, with the other
values) and the version they have now (`rows.N.version`).
-}
conflictVersions : Failure -> List ( Int, String, Int )
conflictVersions failure =
    Dict.toList failure.fields
        |> List.filterMap
            (\( key, message ) ->
                case String.split "." key of
                    [ "rows", n, "min" ] ->
                        Maybe.map2 (\i v -> ( i, message, v ))
                            (String.toInt n)
                            (Dict.get ("rows." ++ n ++ ".version") failure.fields |> Maybe.andThen String.toInt)

                    _ ->
                        Nothing
            )
        |> List.sortBy (\( i, _, _ ) -> i)


{-| The cells a 422 names: place in the request, column name (`min`, `mid`, `max`), message.
In the order of the grid, so the first is where the focus goes.
-}
problemsOf : Failure -> List ( Int, String, String )
problemsOf failure =
    Dict.toList failure.fields
        |> List.filterMap
            (\( key, message ) ->
                case String.split "." key of
                    [ "rows", n, field ] ->
                        String.toInt n |> Maybe.map (\i -> ( i, field, message ))

                    _ ->
                        Nothing
            )
        |> List.sortBy (\( i, field, _ ) -> ( i, columnOrder field ))


columnOrder : String -> Int
columnOrder field =
    case field of
        "min" ->
            0

        "mid" ->
            1

        _ ->
            2
