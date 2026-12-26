module Page.StatementKit exposing
    ( Params
    , amountLink
    , compareText
    , fromQuery
    , ledgerHref
    , nameOf
    , noParams
    , pairs
    , query
    , rangeValue
    , sectionFooter
    , sectionTotal
    , showDay
    , showRange
    , statusBadge
    )

{-| What the three statements share (S19): the address (`?from=&to=&at=&compare=`), the link
from an amount to the account ledger of the same range, and the balanced badge.
-}

import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.Format as Format
import Klar.Link as Link
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Ui
import Url
import Url.Builder


type alias Params =
    { from : String
    , to : String
    , at : String
    , compare : String
    }


noParams : Params
noParams =
    { from = "", to = "", at = "", compare = "" }


query : List ( String, String ) -> String
query parameters =
    Url.Builder.toQuery (List.filterMap (\( n, v ) -> ifPresent n v) parameters)


ifPresent : String -> String -> Maybe Url.Builder.QueryParameter
ifPresent name value =
    if value == "" then
        Nothing

    else
        Just (Url.Builder.string name value)


{-| The name and value pairs of a query string.
-}
pairs : String -> List ( String, String )
pairs text =
    text
        |> String.split "&"
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ name, value ] ->
                        Url.percentDecode value |> Maybe.map (Tuple.pair name)

                    _ ->
                        Nothing
            )


fromQuery : String -> Params
fromQuery text =
    let
        get name =
            pairs text |> List.filter (\( n, _ ) -> n == name) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        day name =
            if Date.fromIso (get name) == Nothing then
                ""

            else
                get name
    in
    { from = day "from", to = day "to", at = day "at", compare = get "compare" }


{-| The account ledger of one account for the range the figure was computed over.
-}
ledgerHref : Int -> String -> String -> String
ledgerHref id from to =
    "/accounts/" ++ String.fromInt id ++ query [ ( "from", from ), ( "to", to ) ]


amountLink : Settings -> String -> Money -> Html msg
amountLink settings href amount =
    Link.view [ Link.settings settings ] (Link.internal href) (Ui.amount settings amount)


nameOf : Locale.Locale -> { a | name : String, nameNb : String } -> String
nameOf locale row =
    if Locale.toCode locale == "nb" && row.nameNb /= "" then
        row.nameNb

    else
        row.name


rangeValue : String -> String -> Maybe ( Date.Date, Date.Date )
rangeValue from to =
    -- the picker would turn a range around that the server refuses, and show dates nobody asked for
    if from > to then
        Nothing

    else
        Maybe.map2 Tuple.pair (Date.fromIso from) (Date.fromIso to)


{-| The period the server answered for, in the field, unless the person is typing in it.
-}
showRange : String -> String -> DateRangePicker.State -> DateRangePicker.State
showRange from to range =
    if DateRangePicker.isEditing range then
        range

    else
        DateRangePicker.setValue (rangeValue from to) range


{-| The day the server answered for, in the field, unless the person is typing in it.
-}
showDay : String -> DatePicker.State -> DatePicker.State
showDay at date =
    if DatePicker.text date /= "" then
        date

    else
        DatePicker.setValue (Date.fromIso at) date


statusBadge : Bool -> String -> Html msg
statusBadge ok text =
    Badge.status
        (if ok then
            Theme.Success

         else
            Theme.Danger
        )
        text


{-| `sectionTotal` under a column of a statement: on each section's row and on the totals row.
-}
sectionFooter : Settings -> String -> ({ r | section : String } -> Money) -> Table.ColumnAttribute { r | section : String } msg
sectionFooter settings first get =
    Table.footer (sectionTotal first get >> Ui.money settings)


{-| The sum of the rows of one section. Over several sections it is the `first` one less the others,
since every section is written as a positive amount: revenue less costs is the result, and assets
less liabilities and equity are 0.
-}
sectionTotal : String -> ({ r | section : String } -> Money) -> List { r | section : String } -> Money
sectionTotal first get rows =
    let
        ( leading, others ) =
            List.partition (\r -> r.section == first) rows

        sum =
            List.map get >> Money.sum Money.nok >> Result.withDefault (Money.zero Money.nok)
    in
    if List.isEmpty leading then
        sum others

    else
        Money.subtract (sum leading) (sum others) |> Result.withDefault (Money.zero Money.nok)


{-| Change in percent of the comparison, "-" when there is nothing to compare with.
-}
compareText : Locale.Locale -> Money -> Money -> String
compareText locale amount compare =
    if Money.isZero compare then
        "-"

    else
        Format.signed (Format.percent locale 1) ((Money.toFloat amount - Money.toFloat compare) / abs (Money.toFloat compare))
