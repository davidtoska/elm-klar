module Page.JournalLines exposing
    ( Account
    , Meta
    , Problem
    , Row
    , VatCode
    , accountCol
    , accountLabel
    , amounts
    , cellOf
    , columnLabel
    , creditCol
    , debitCol
    , emptyRow
    , encodeEntry
    , isUsed
    , memoCol
    , metaDecoder
    , nameCol
    , positive
    , problems
    , rowsFromEntry
    , used
    , vatCol
    )

{-| What the journal entry grid knows about its lines that does not depend on the page's model:
the chart and the VAT codes from `GET /api/meta`, a row of the grid, the problems a row can have,
the lines of an entry to copy, and the body of `POST /api/journal`.
-}

import Api.Journal
import Copy.Journal as Words
import Copy.JournalNew as Text_
import Dict exposing (Dict)
import Json.Decode as Decode exposing (Decoder)
import Json.Encode as Encode
import Klar.DataGrid as Grid
import Klar.Date as Date
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Ledger.Balance as Balance



-- THE CHART AND THE VAT CODES


type alias Account =
    { id : Int
    , code : String
    , name : String
    , nameNb : String
    , postable : Bool
    , active : Bool
    }


type alias VatCode =
    { code : String
    , rateBp : Int
    , direction : String
    , account : String
    , reverseAccount : String
    , active : Bool
    }


type alias Meta =
    { byCode : Dict String Account
    , vatCodes : List VatCode
    }


metaDecoder : Decoder Meta
metaDecoder =
    let
        account =
            Decode.map6 Account
                (Decode.field "id" Decode.int)
                (Decode.field "code" Decode.string)
                (Decode.field "name" Decode.string)
                (Decode.field "nameNb" Decode.string)
                (Decode.field "postable" Decode.bool)
                (Decode.field "active" Decode.bool)

        vat =
            Decode.map6 VatCode
                (Decode.field "code" Decode.string)
                (Decode.field "rateBp" Decode.int)
                (Decode.field "direction" Decode.string)
                (Decode.field "account" Decode.string)
                (Decode.field "reverseAccount" Decode.string)
                (Decode.field "active" Decode.bool)
    in
    Decode.map2
        (\chart codes -> { byCode = chart |> List.map (\a -> ( a.code, a )) |> Dict.fromList, vatCodes = codes })
        (Decode.field "chart" (Decode.list account))
        (Decode.field "vatCodes" (Decode.list vat))


accountLabel : Locale.Locale -> Account -> String
accountLabel locale a =
    Locale.pick locale { nb = a.nameNb, en = a.name }



-- ROWS AND COLUMNS


type alias Row =
    { id : Int
    , account : String
    , memo : String
    , debit : Maybe Money
    , credit : Maybe Money
    , vat : Maybe String
    }


emptyRow : Int -> Row
emptyRow id =
    { id = id, account = "", memo = "", debit = Nothing, credit = Nothing, vat = Nothing }


isUsed : Row -> Bool
isUsed r =
    String.trim r.account /= "" || String.trim r.memo /= "" || r.debit /= Nothing || r.credit /= Nothing || r.vat /= Nothing


positive : Maybe Money -> Bool
positive amount =
    Maybe.map Money.isPositive amount == Just True


used : List Row -> List ( Int, Row )
used rows =
    List.indexedMap Tuple.pair rows |> List.filter (\( _, r ) -> isUsed r)


amounts : List Row -> List Balance.Amounts
amounts rows =
    List.map (\r -> { debit = r.debit, credit = r.credit }) rows


accountCol : Grid.ColumnId
accountCol =
    Grid.columnId "account"


nameCol : Grid.ColumnId
nameCol =
    Grid.columnId "name"


memoCol : Grid.ColumnId
memoCol =
    Grid.columnId "memo"


debitCol : Grid.ColumnId
debitCol =
    Grid.columnId "debit"


creditCol : Grid.ColumnId
creditCol =
    Grid.columnId "credit"


vatCol : Grid.ColumnId
vatCol =
    Grid.columnId "vat"


columnOrder : List String
columnOrder =
    [ "account", "name", "memo", "debit", "credit", "vat" ]


columnLabel : Locale.Locale -> String -> String
columnLabel locale name =
    case name of
        "account" ->
            Words.account locale

        "memo" ->
            Words.memo locale

        "debit" ->
            Words.debit locale

        "credit" ->
            Words.credit locale

        "vat" ->
            Words.vatCode locale

        _ ->
            Text_.accountName locale



-- PROBLEMS


type alias Problem =
    { row : Int
    , line : Int
    , column : String
    , message : String
    }


{-| Receivables and payables are posted by invoices and bills; the server refuses them by their
system key and the chart does not carry it, so the page knows the two codes.
-}
controlCodes : List String
controlCodes =
    [ "1500", "2400" ]


{-| The problems of the lines, in order: the grid's own (a text a column refuses, a cell the
server refused) and what only the chart knows. `fromGrid` is (row id, column, message). The
rows are the effective rows, in grid order.
-}
problems : Locale.Locale -> Maybe Meta -> List Row -> List ( Int, String, String ) -> List Problem
problems locale maybeMeta rows fromGrid =
    let
        lineOf id =
            List.indexedMap Tuple.pair rows
                |> List.filter (\( _, r ) -> r.id == id)
                |> List.head
                |> Maybe.map (\( i, _ ) -> i + 1)
                |> Maybe.withDefault 0

        own =
            List.map (\( id, column, message ) -> { row = id, line = lineOf id, column = column, message = message }) fromGrid

        external =
            case maybeMeta of
                Nothing ->
                    []

                Just meta ->
                    used rows
                        |> List.concatMap
                            (\( i, r ) ->
                                rowProblems locale meta r
                                    |> List.map (\( column, message ) -> { row = r.id, line = i + 1, column = column, message = message })
                            )

        known p =
            List.any (\g -> g.row == p.row && g.column == p.column) own

        order p =
            ( p.line, columnOrder |> List.indexedMap Tuple.pair |> List.filter (\( _, n ) -> n == p.column) |> List.head |> Maybe.map Tuple.first |> Maybe.withDefault 9 )
    in
    (own ++ List.filter (known >> not) external) |> List.sortBy order


rowProblems : Locale.Locale -> Meta -> Row -> List ( String, String )
rowProblems locale meta r =
    let
        code =
            String.trim r.account

        account =
            if code == "" then
                [ ( "account", Text_.accountEmpty locale ) ]

            else
                case Dict.get code meta.byCode of
                    Nothing ->
                        [ ( "account", Text_.accountUnknown locale code ) ]

                    Just a ->
                        if not a.postable then
                            [ ( "account", Text_.accountHeader locale code ) ]

                        else if not a.active then
                            [ ( "account", Text_.accountInactive locale code ) ]

                        else if List.member code controlCodes then
                            [ ( "account", Text_.accountControl locale code ) ]

                        else
                            []

        sides =
            if positive r.debit && positive r.credit then
                [ ( "debit", Text_.bothSides locale ) ]

            else if not (positive r.debit) && not (positive r.credit) then
                [ ( "debit", Text_.noAmount locale ) ]

            else
                []

        vat =
            case r.vat of
                Just v ->
                    if List.any (\c -> c.code == v && c.active) meta.vatCodes then
                        []

                    else
                        [ ( "vat", Text_.unknownVat locale v ) ]

                Nothing ->
                    []
    in
    account ++ sides ++ vat



-- COPY TO NEW


{-| The lines of an entry as rows: the generated VAT lines are folded back into the gross
amount of the line they belong to (not for reverse charge, whose amount is the net).
-}
rowsFromEntry : Meta -> Int -> List Api.Journal.EntryLine -> List Row
rowsFromEntry meta start lines =
    let
        nonZero m =
            if Money.isZero m then
                Nothing

            else
                Just m

        grow current extra =
            case Maybe.map (\m -> Money.add m extra) current of
                Just (Ok sum) ->
                    Just sum

                _ ->
                    current

        step line acc =
            if not line.generated then
                { id = start + List.length acc
                , account = line.accountCode
                , memo = line.memo
                , debit = nonZero line.debit
                , credit = nonZero line.credit
                , vat =
                    if line.vatCode == "" then
                        Nothing

                    else
                        Just line.vatCode
                }
                    :: acc

            else
                case acc of
                    last :: older ->
                        let
                            reverse =
                                List.any (\v -> v.code == line.vatCode && v.direction == "reverse") meta.vatCodes

                            debitSide =
                                positive last.debit && not (Money.isZero line.debit)

                            creditSide =
                                positive last.credit && not (Money.isZero line.credit)
                        in
                        if reverse || last.vat /= Just line.vatCode then
                            acc

                        else if debitSide then
                            { last | debit = grow last.debit line.debit } :: older

                        else if creditSide then
                            { last | credit = grow last.credit line.credit } :: older

                        else
                            acc

                    [] ->
                        acc
    in
    List.foldl step [] lines |> List.reverse



-- SAVING


{-| The body of `POST /api/journal`: the header values and the used rows, amounts in minor units.
-}
encodeEntry : Meta -> { date : Date.Date, memo : String, currency : String, ratePpm : Int } -> List Row -> Encode.Value
encodeEntry meta header rows =
    let
        minor amount =
            amount |> Maybe.map Money.toMinor |> Maybe.withDefault 0

        line r =
            Encode.object
                ([ ( "accountId", Encode.int (Dict.get (String.trim r.account) meta.byCode |> Maybe.map .id |> Maybe.withDefault 0) )
                 , ( "debit", Encode.int (minor r.debit) )
                 , ( "credit", Encode.int (minor r.credit) )
                 , ( "memo", Encode.string (String.trim r.memo) )
                 ]
                    ++ (case r.vat of
                            Just code ->
                                [ ( "vatCode", Encode.string code ) ]

                            Nothing ->
                                []
                       )
                )
    in
    Encode.object
        [ ( "date", Encode.string (Date.toIso header.date) )
        , ( "memo", Encode.string header.memo )
        , ( "currency", Encode.string header.currency )
        , ( "ratePpm", Encode.int header.ratePpm )
        , ( "lines", Encode.list line rows )
        ]


{-| `lines.2.accountId` is the account of the third line sent.
-}
cellOf : List Row -> ( String, String ) -> Maybe { row : Row, column : Grid.ColumnId, problem : String }
cellOf sent ( key, message ) =
    case String.split "." key of
        [ "lines", index, name ] ->
            Maybe.map2 (\row column -> { row = row, column = column, problem = message })
                (String.toInt index |> Maybe.andThen (\i -> List.drop i sent |> List.head))
                (case name of
                    "accountId" ->
                        Just accountCol

                    "debit" ->
                        Just debitCol

                    "credit" ->
                        Just creditCol

                    "memo" ->
                        Just memoCol

                    "vatCode" ->
                        Just vatCol

                    _ ->
                        Nothing
                )

        _ ->
            Nothing
