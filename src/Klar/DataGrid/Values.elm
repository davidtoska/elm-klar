module Klar.DataGrid.Values exposing (answered, atRow, cellEditable, dataRows, draftOf, editedCells, firstFrom, formatNumber, isErr, isNumeric, isSearched, keyed, outsideRange, pinCount, removeColumnId, rowProblems, rowSaveOf, seenIn, seriesOf, serverProblem, setTyped, shownOf, shownSave, totalOf, typedFor, typedText, verdict, verdictAt, written)

{-| The cells' values: how a column shows, reads and checks a typed text, and the rows' saves.
-}

import Dict exposing (Dict)
import Klar.Calendar.Parse as Parse
import Klar.DataGrid.Series as Series
import Klar.DataGrid.Types exposing (Amounts(..), ColumnData, Config, Edited, Kind(..), RowSave(..), StateData, Total(..))
import Klar.Date as Date exposing (Date)
import Klar.Format as Format
import Klar.Internal.Number as Number
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Currency)
import Klar.Remote as Remote exposing (Remote)


typedText : String -> String -> Dict String (Dict String String) -> Maybe String
typedText row column typed =
    Dict.get row typed |> Maybe.andThen (Dict.get column)


{-| The typed text of a cell that can be edited in its row: a cell that `readOnly` or
`readOnlyWhen` locks has none (text typed before its row became read-only is not shown,
copied, filled from, counted or saved; the state keeps it until a revert or `accept`).
-}
typedFor : ColumnData row -> String -> row -> Dict String (Dict String String) -> Maybe String
typedFor c key row typed =
    if cellEditable c row then
        typedText key c.id typed

    else
        Nothing


setTyped : String -> String -> Maybe String -> Dict String (Dict String String) -> Dict String (Dict String String)
setTyped row column value typed =
    let
        cells =
            Dict.get row typed |> Maybe.withDefault Dict.empty

        next =
            case value of
                Just v ->
                    Dict.insert column v cells

                Nothing ->
                    Dict.remove column cells
    in
    if Dict.isEmpty next then
        Dict.remove row typed

    else
        Dict.insert row next typed


{-| How many leading columns stay in view (`pinned`), as `Klar.Table`: the run of
`pinned` columns at the start (a pinned column after one that scrolls scrolls too),
leaving at least one column to scroll.
-}
pinCount : Config id row msg -> Int
pinCount config =
    let
        run =
            config.columns
                |> List.foldl
                    (\c acc ->
                        if acc.open && c.pinned then
                            { acc | count = acc.count + 1 }

                        else
                            { acc | open = False }
                    )
                    { open = True, count = 0 }
                |> .count
    in
    -- the grid's own column of Remove buttons (`onRemove`) is not one that scrolls
    min run (List.length (List.filter (\c -> not c.removes) config.columns) - 1)
        |> max 0


{-| The id of the grid's own last column of Remove buttons (`onRemove`), with a
colon so that it is not a field name an application would give `columnId` (the cells'
DOM ids escape it).
-}
removeColumnId : String
removeColumnId =
    "klar:remove"


{-| The row as it is being edited: the valid typed values of its cells written in (what
`changes` would save), for a `computed` column.
-}
draftOf : Config id row msg -> StateData -> String -> row -> row
draftOf config s key row =
    written row (editedCells config s key row)


{-| The row with its valid edits written in, those of the `moneyIn` columns last, wherever
the columns stand: the `set` of the currency column may empty the amount (`baseOf` has read
the typed text in the new currency by then), and must not empty the one just typed.
-}
written : row -> List (Edited row) -> row
written row edits =
    let
        ( amounts, others ) =
            List.partition (\e -> readsCurrency e.column) edits
    in
    List.foldl
        (\e r ->
            case e.verdict of
                Ok write ->
                    write r

                Err _ ->
                    r
        )
        row
        (others ++ amounts)


{-| The row as a cell of this column reads it: a `computed` column the row as it is being
edited (`draftOf`), a `moneyIn` column the row with the edits of the other columns written
in (its currency may be one of them), every other column the row as it is. Give it a row
once and ask for each column.
-}
seenIn : Config id row msg -> StateData -> String -> row -> (ColumnData row -> row)
seenIn config s key row =
    if Dict.member key s.typed then
        let
            draft =
                if List.any .live config.columns then
                    draftOf config s key row

                else
                    row

            base =
                baseOf config s key row
        in
        \c ->
            if c.live then
                draft

            else if readsCurrency c then
                base

            else
                row

    else
        always row


{-| Whether the column reads its currency from the row (`moneyIn`).
-}
readsCurrency : ColumnData row -> Bool
readsCurrency c =
    case c.kind of
        MoneyKind k ->
            case k.amounts of
                InRow _ ->
                    True

                _ ->
                    False

        _ ->
            False


{-| The row with the valid typed values of every column but the `moneyIn` columns, whose
currency is read from it.
-}
baseOf : Config id row msg -> StateData -> String -> row -> row
baseOf config s key row =
    if List.any readsCurrency config.columns then
        written row (List.filterMap (editedCell config s key row (always row)) (List.filter (\c -> not (readsCurrency c)) config.columns))

    else
        row


{-| The currency a text in this row is read in: `Nothing` where nothing is typed.
-}
currencyFor : Amounts row -> row -> Maybe Currency
currencyFor amounts row =
    case amounts of
        InOne currency ->
            Just currency

        InRow currencyOf ->
            Just (currencyOf row)

        Carried ->
            Nothing


{-| The option of a server's answer a typed text names, as a `choice` reads it: the one
whose whole label it is, else the one label it starts; `Nothing` when it names none or
several.
-}
answered : List { key : String, label : String } -> String -> Maybe { key : String, label : String }
answered options typed =
    let
        norm text =
            String.toLower (String.trim text)
    in
    case List.filter (\o -> norm o.label == norm typed) options of
        [ one ] ->
            Just one

        [] ->
            case List.filter (\o -> String.startsWith (norm typed) (norm o.label)) options of
                [ one ] ->
                    if norm typed == "" then
                        Nothing

                    else
                        Just one

                _ ->
                    Nothing

        _ ->
            Nothing


{-| The column as the cell of the row with this key reads it: a `serverChoice` column
reads the cell's pin, or the answer when it is the searched cell (`Search.at`).
-}
atRow : String -> ColumnData row -> ColumnData row
atRow key c =
    case c.search of
        Just search ->
            { c | kind = search.at key }

        Nothing ->
            c


{-| Whether the column is a `serverChoice` column.
-}
isSearched : ColumnData row -> Bool
isSearched c =
    case c.search of
        Just _ ->
            True

        Nothing ->
            False


{-| `verdict` of the cell of the row with this key (`atRow`); the row is the one the column
reads (`seenIn`).
-}
verdictAt : { a | locale : Locale, today : Maybe Date } -> String -> ColumnData row -> row -> String -> Result String (row -> row)
verdictAt reading key c seen typed =
    verdict reading (atRow key c) seen typed


{-| The rows there are to read: those of `Loaded` and of `Kept`, none otherwise.
-}
dataRows : Config id row msg -> Maybe (List row)
dataRows config =
    Remote.toMaybe config.remote


{-| The rows with their keys: from `rowId`, else their position.
-}
keyed : Config id row msg -> List ( String, row )
keyed config =
    List.indexedMap (\index row -> ( config.rowKey index row, row )) (Maybe.withDefault [] (dataRows config))


{-| Whether the column's cell of this row can be edited: the column is not `readOnly`
and its `readOnlyWhen` (if any) does not hold for the row.
-}
cellEditable : ColumnData row -> row -> Bool
cellEditable c row =
    c.editable
        && (case c.lockedWhen of
                Just locked ->
                    not (locked row)

                Nothing ->
                    True
           )


isNumeric : ColumnData row -> Bool
isNumeric c =
    case c.kind of
        NumberKind _ ->
            True

        MoneyKind _ ->
            True

        TextKind _ ->
            False

        DateKind _ ->
            False

        ChoiceKind _ ->
            False


{-| The text of a cell from the row the column reads (`seenIn`), as the language writes it.
-}
shownOf : Locale -> ColumnData row -> row -> String
shownOf locale c row =
    case c.kind of
        TextKind k ->
            k.get row

        NumberKind k ->
            case k.get row of
                Just value ->
                    formatNumber locale value

                Nothing ->
                    ""

        MoneyKind k ->
            case k.get row of
                Just amount ->
                    case k.amounts of
                        InOne currency ->
                            if Money.currencyOf amount == currency then
                                Money.toAmountString locale amount

                            else
                                -- an amount of another currency says so: an edit reads the column's
                                Money.toString locale amount

                        _ ->
                            Money.toString locale amount

                Nothing ->
                    ""

        DateKind k ->
            Maybe.map (Format.date locale) (k.get row) |> Maybe.withDefault ""

        ChoiceKind k ->
            k.label row


{-| The series a line of source texts makes in a column of this kind, for the fill
handle (`Klar.DataGrid.Series`): the text at each place (0 is the first source cell), as
the column shows it. Numbers, amounts and dates make a series; text and choices repeat
(`Nothing`), and so does a source with a blank or unreadable text in it. The texts are
read with the column's own reading but without its rules: a value of the series that
breaks `range` or `whole` is written all the same and shows its problem, as if typed.
An amount the currency cannot hold is `Nothing` at its place (the cell repeats its source).
Each text comes with the row its column reads (`seenIn`): amounts of a `moneyIn` column are a
series when they are of one currency, which the series writes, so none lands in a row of
another currency as an amount of that one.
-}
seriesOf : { a | locale : Locale, today : Maybe Date } -> ColumnData row -> List ( row, String ) -> Maybe (Int -> Maybe String)
seriesOf reading c sources =
    let
        locale =
            reading.locale

        texts =
            List.map Tuple.second sources

        all read =
            List.foldr (\t acc -> Maybe.map2 (::) (read t) acc) (Just []) texts
    in
    case c.kind of
        NumberKind _ ->
            all (\t -> Result.toMaybe (Number.read locale t))
                |> Maybe.andThen Series.decimal
                |> Maybe.map (\at i -> Just (formatNumber locale (at i)))

        MoneyKind k ->
            let
                amountsOf currency write =
                    all (\t -> Result.toMaybe (Money.parse locale currency t) |> Maybe.map Money.toMinor)
                        |> Maybe.andThen Series.whole
                        |> Maybe.map (\at i -> Money.fromMinor currency (at i) |> Maybe.map write)
            in
            case k.amounts of
                InOne currency ->
                    amountsOf currency (Money.toAmountString locale)

                InRow currencyOf ->
                    case List.map (Tuple.first >> currencyOf) sources of
                        currency :: rest ->
                            if List.all ((==) currency) rest then
                                amountsOf currency (Money.toString locale)

                            else
                                Nothing

                        [] ->
                            Nothing

                Carried ->
                    Nothing

        DateKind _ ->
            all
                (\t ->
                    Parse.date { locale = locale, today = reading.today, min = Nothing, max = Nothing, isDisabled = \_ -> False } t
                        |> Result.toMaybe
                        |> Maybe.andThen identity
                        |> Maybe.map Date.toEpochDay
                )
                |> Maybe.andThen Series.whole
                |> Maybe.map (\at i -> Just (Format.date locale (Date.fromEpochDay (at i))))

        TextKind _ ->
            Nothing

        ChoiceKind _ ->
            Nothing


formatNumber : Locale -> Float -> String
formatNumber locale value =
    let
        -- the fewest decimals (at most 10) that write the value exactly; reading
        -- String.fromFloat would miss "1e-7"
        exact p =
            let
                scale =
                    10 ^ toFloat p
            in
            p >= 10 || toFloat (round (value * scale)) / scale == value

        places =
            firstFrom 0 exact
    in
    Format.decimal locale places value


firstFrom : Int -> (Int -> Bool) -> Int
firstFrom n ok =
    if ok n then
        n

    else
        firstFrom (n + 1) ok


{-| What a typed text means for the row (`seenIn`): how to write it in, or the problem.
-}
verdict : { a | locale : Locale, today : Maybe Date } -> ColumnData row -> row -> String -> Result String (row -> row)
verdict reading c seen typed =
    let
        locale =
            reading.locale

        blank =
            String.trim typed == ""

        requiredText =
            Locale.pick locale { nb = "Må fylles ut", en = "Required" }
    in
    if blank && c.required then
        Err requiredText

    else
        case c.kind of
            TextKind k ->
                Ok (k.set typed)

            MoneyKind k ->
                case ( blank, currencyFor k.amounts seen ) of
                    ( False, Just currency ) ->
                        Money.parse locale currency typed
                            |> Result.mapError (Money.problemText locale)
                            |> Result.andThen
                                (\amount ->
                                    if c.whole && modBy (10 ^ Money.decimals currency) (Money.toMinor amount) /= 0 then
                                        Err (Locale.pick locale { nb = "Må være et helt beløp", en = "Must be a whole amount" })

                                    else
                                        case c.range of
                                            Just ( low, high ) ->
                                                if Money.toFloat amount < low || Money.toFloat amount > high then
                                                    Err (outsideRange locale low high)

                                                else
                                                    Ok (k.set (Just amount))

                                            Nothing ->
                                                Ok (k.set (Just amount))
                                )

                    _ ->
                        Ok (k.set Nothing)

            DateKind k ->
                case Parse.date { locale = locale, today = reading.today, min = Nothing, max = Nothing, isDisabled = \_ -> False } typed of
                    Ok value ->
                        Ok (k.set value)

                    Err problem ->
                        Err (Parse.message locale problem)

            ChoiceKind k ->
                if blank then
                    Ok k.clear

                else
                    let
                        picked =
                            k.pick typed
                    in
                    case ( picked.exact, picked.starting ) of
                        ( [ Just write ], _ ) ->
                            Ok write

                        ( [ Nothing ], _ ) ->
                            -- a disabled option, named in full: never another one by its start
                            Err (Locale.pick locale { nb = "Dette valget kan ikke velges", en = "This option cannot be chosen" })

                        ( _ :: _ :: _, _ ) ->
                            -- never pick one of two options with the same name behind the user's back
                            Err (Locale.pick locale { nb = "Flere valg har dette navnet", en = "Several options have this name" })

                        ( [], [ write ] ) ->
                            -- the start of one option's name alone, as a code: "30" for "3000 Bank"
                            Ok write

                        ( [], [] ) ->
                            Err (Locale.pick locale { nb = "Velg et av valgene", en = "Choose one of the options" })

                        ( [], _ ) ->
                            Err (Locale.pick locale { nb = "Flere valg begynner med dette", en = "Several options start with this" })

            NumberKind k ->
                if blank then
                    Ok (k.set Nothing)

                else
                    case Number.read locale typed of
                        Err failure ->
                            Err (Maybe.withDefault (Locale.pick locale { nb = "Må være et tall", en = "Must be a number" }) (Number.failureText locale failure))

                        Ok value ->
                            if c.whole && toFloat (round value) /= value then
                                Err (Locale.pick locale { nb = "Må være et helt tall", en = "Must be a whole number" })

                            else
                                case c.range of
                                    Just ( low, high ) ->
                                        if value < low || value > high then
                                            Err (outsideRange locale low high)

                                        else
                                            Ok (k.set (Just value))

                                    Nothing ->
                                        Ok (k.set (Just value))


outsideRange : Locale -> Float -> Float -> String
outsideRange locale low high =
    Locale.pick locale
        { nb = "Må være mellom " ++ formatNumber locale low ++ " og " ++ formatNumber locale high
        , en = "Must be between " ++ formatNumber locale low ++ " and " ++ formatNumber locale high
        }


editedCells : Config id row msg -> StateData -> String -> row -> List (Edited row)
editedCells config s key row =
    if Dict.member key s.typed then
        let
            base =
                baseOf config s key row

            seen c =
                if readsCurrency c then
                    base

                else
                    row
        in
        List.filterMap (editedCell config s key row seen) config.columns

    else
        []


{-| The cell of this column, when its typed text differs from the text of the row it reads.
-}
editedCell : Config id row msg -> StateData -> String -> row -> (ColumnData row -> row) -> ColumnData row -> Maybe (Edited row)
editedCell config s key row seen c =
    case typedText key c.id s.typed of
        Just value ->
            if cellEditable c row && value /= shownOf config.locale c (seen c) then
                Just { column = c, typed = value, verdict = verdictAt config key c (seen c) value }

            else
                Nothing

        Nothing ->
            Nothing



-- TOTALS


{-| The footer text of a column with a total (`sum`, `average`, `count`): its label and
its value over every row as it stands now, a valid typed text written in (an invalid
one counts with the row's own value, what `changes` would save). Numbers are added as
floats and shown at the most decimals of the values added (so 0.1 + 0.2 shows 0.3), an
average at those, one at least (as `Klar.Table.footerAverage`); amounts are added
exactly in minor units: in a column of one currency those of another are left out, else
each currency has its own total, in the order of their codes (as `Klar.Table`).
-}
totalOf : Config id row msg -> StateData -> List ( String, row ) -> ColumnData row -> Maybe { label : String, value : String }
totalOf config s rows c =
    let
        locale =
            config.locale

        -- the row with the cell's valid typed text written in (a typed cell is rare: the
        -- other rows cost one Dict.get)
        current ( key, row ) =
            case Dict.get key s.typed of
                Nothing ->
                    row

                Just _ ->
                    let
                        seen =
                            seenIn config s key row c
                    in
                    case typedFor c key row s.typed of
                        Just value ->
                            case verdictAt config key c seen value of
                                Ok write ->
                                    write seen

                                Err _ ->
                                    seen

                        Nothing ->
                            seen

        now =
            if Dict.isEmpty s.typed then
                List.map Tuple.second rows

            else
                List.map current rows

        dash =
            "–"

        -- the texts of Klar.Table's footer
        label total =
            case total of
                Sum ->
                    Locale.pick locale { en = "Sum", nb = "Sum" }

                Average ->
                    Locale.pick locale { en = "Avg", nb = "Snitt" }

                Count ->
                    Locale.pick locale { en = "Count", nb = "Antall" }

        numbers values total =
            let
                -- the most decimals of the values (only a value with a fraction is looked at)
                places =
                    List.foldl
                        (\v p ->
                            if v == toFloat (round v) then
                                p

                            else
                                max p (decimalsOf v 1 10)
                        )
                        0
                        values

                added =
                    List.sum values
            in
            case total of
                Sum ->
                    Just (Format.decimal locale places added)

                Average ->
                    if List.isEmpty values then
                        Just dash

                    else
                        -- the decimals of the column, one at least (Klar.Table.footerAverage)
                        Just (Format.decimal locale (max 1 places) (added / toFloat (List.length values)))

                Count ->
                    Nothing

        amounts write currency values total =
            let
                minor =
                    List.filter (\m -> Money.currencyOf m == currency) values |> List.map Money.toMinor

                shown n =
                    Money.fromMinor currency n |> Maybe.map write
            in
            case total of
                Sum ->
                    shown (List.sum minor)

                Average ->
                    if List.isEmpty minor then
                        Just dash

                    else
                        shown (round (toFloat (List.sum minor) / toFloat (List.length minor)))

                Count ->
                    Nothing

        amountsByCurrency values total =
            let
                currencies =
                    List.foldl (\m -> Dict.insert (Money.currencyCode (Money.currencyOf m)) (Money.currencyOf m)) Dict.empty values
                        |> Dict.values
            in
            if List.isEmpty currencies then
                Just dash

            else
                -- none of them left out without a word: a total out of range hides them all
                List.foldr (\currency -> Maybe.map2 (::) (amounts (Money.toString locale) currency values total)) (Just []) currencies
                    |> Maybe.map (String.join " · ")
    in
    c.total
        |> Maybe.andThen
            (\total ->
                (case ( total, c.kind ) of
                    ( Count, _ ) ->
                        -- by the column's own value, never formatted
                        let
                            filled row =
                                case c.kind of
                                    TextKind k ->
                                        String.trim (k.get row) /= ""

                                    NumberKind k ->
                                        k.get row /= Nothing

                                    MoneyKind k ->
                                        k.get row /= Nothing

                                    DateKind k ->
                                        k.get row /= Nothing

                                    ChoiceKind k ->
                                        k.label row /= ""
                        in
                        Just (Format.decimal locale 0 (toFloat (List.length (List.filter filled now))))

                    ( _, NumberKind k ) ->
                        numbers (List.filterMap k.get now) total

                    ( _, MoneyKind k ) ->
                        case k.amounts of
                            InOne currency ->
                                amounts (Money.toAmountString locale) currency (List.filterMap k.get now) total

                            _ ->
                                amountsByCurrency (List.filterMap k.get now) total

                    _ ->
                        Nothing
                )
                    |> Maybe.map (\value -> { label = label total, value = value })
            )


{-| The fewest decimals (from `n`, at most 10) that write a value with a fraction
exactly; `scale` is 10 to the power `n`, multiplied as it goes (no `^` per step).
-}
decimalsOf : Float -> Int -> Float -> Int
decimalsOf v n scale =
    if n >= 10 || toFloat (round (v * scale)) / scale == v then
        n

    else
        decimalsOf v (n + 1) (scale * 10)



-- CHANGES


rowSaveOf : Remote () -> Maybe RowSave
rowSaveOf save =
    case save of
        Remote.NotAsked ->
            Nothing

        Remote.Loading ->
            Just Saving

        Remote.Loaded () ->
            Just Saved

        Remote.Failed problem ->
            Just (NotSaved { problem = problem, retrying = Remote.isRefreshing save })

        Remote.Kept _ ->
            case Remote.staleProblem save of
                Just problem ->
                    Just (NotSaved { problem = problem, retrying = Remote.isRefreshing save })

                Nothing ->
                    if Remote.isRefreshing save then
                        Just Saving

                    else
                        Just Saved


{-| The save a row shows, with the row's id: none without `saves` or `rowId`. A row
that was saved and has typed text again (`edited`: a cell whose text differs from the
row) shows no "saved", which would say the opposite of its "changed" marks.
-}
shownSave : Config id row msg -> Bool -> row -> Maybe ( id, RowSave )
shownSave config edited row =
    case ( config.saves, config.toId ) of
        ( Just saveOf, Just toId ) ->
            let
                id =
                    toId row
            in
            case rowSaveOf (saveOf id) of
                Just Saved ->
                    if edited then
                        Nothing

                    else
                        Just ( id, Saved )

                other ->
                    Maybe.map (Tuple.pair id) other

        _ ->
            Nothing



-- IDS


isErr : Result e a -> Bool
isErr result =
    case result of
        Err _ ->
            True

        Ok _ ->
            False


{-| The problem the server found in a cell (`rejected`), while the cell holds the value
that was sent: its typed text read by the column and shown again as the row would show
it (so "1000" typed matches "1,000" sent), or the row's own text. Editing the cell hides
it; a step back to the refused value shows it again. Only a row with server problems
reads anything more than one `Dict.get`.
-}
serverProblem : { a | locale : Locale, today : Maybe Date } -> StateData -> String -> row -> row -> ColumnData row -> Maybe String
serverProblem reading s key row seen c =
    Dict.get key s.server
        |> Maybe.andThen (Dict.get c.id)
        |> Maybe.andThen
            (\found ->
                let
                    now =
                        case ( cellEditable c row, typedText key c.id s.typed ) of
                            ( True, Just value ) ->
                                case verdictAt reading key c seen value of
                                    Ok write ->
                                        shownOf reading.locale c (write seen)

                                    Err _ ->
                                        value

                            _ ->
                                shownOf reading.locale c seen
                in
                if now == found.shown then
                    Just found.problem

                else
                    Nothing
            )


{-| The cells of a row that need attention, in the order of the columns: a typed text the
column's rules refuse, else a problem the server found (`serverProblem`). A row without
server problems reads only its typed cells.
-}
rowProblems : Config id row msg -> StateData -> String -> row -> List { column : ColumnData row, typed : String, problem : String }
rowProblems config s key row =
    let
        unreadableOf colId =
            Dict.get key s.unreadable |> Maybe.andThen (Dict.get colId)

        addUnreadable existing =
            let
                seenCols =
                    List.map (\p -> p.column.id) existing
            in
            existing
                ++ List.filterMap
                    (\c ->
                        if List.member c.id seenCols || typedText key c.id s.typed /= Nothing then
                            Nothing

                        else
                            unreadableOf c.id
                                |> Maybe.map (\u -> { column = c, typed = u.text, problem = u.problem })
                    )
                    config.columns
    in
    addUnreadable <|
        case Dict.get key s.server of
            Nothing ->
                editedCells config s key row
                    |> List.filterMap
                        (\e ->
                            case e.verdict of
                                Err problem ->
                                    Just { column = e.column, typed = e.typed, problem = problem }

                                Ok _ ->
                                    Nothing
                        )

            Just _ ->
                let
                    seenBy =
                        seenIn config s key row
                in
                List.filterMap
                    (\c ->
                        let
                            seen =
                                seenBy c

                            own =
                                shownOf config.locale c seen

                            typed =
                                typedText key c.id s.typed

                            shown =
                                Maybe.withDefault own typed

                            rule =
                                if cellEditable c row && typed /= Nothing && shown /= own then
                                    case verdictAt config key c seen shown of
                                        Err problem ->
                                            Just problem

                                        Ok _ ->
                                            Nothing

                                else
                                    Nothing
                        in
                        case rule of
                            Just problem ->
                                Just { column = c, typed = shown, problem = problem }

                            Nothing ->
                                serverProblem config s key row seen c
                                    |> Maybe.map (\problem -> { column = c, typed = shown, problem = problem })
                    )
                    config.columns
