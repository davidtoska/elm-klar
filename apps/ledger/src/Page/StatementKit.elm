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
    , statusBadge
    , sumOf
    )

{-| What the three statements share (S19): the address (`?from=&to=&at=&compare=`), the link
from an amount to the account ledger of the same range, and the balanced badge.
-}

import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Date as Date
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
    Maybe.map2 Tuple.pair (Date.fromIso from) (Date.fromIso to)


statusBadge : Bool -> String -> Html msg
statusBadge ok text =
    Badge.status
        (if ok then
            Theme.Success

         else
            Theme.Danger
        )
        text


{-| The sum of a column in NOK, on each group and in the totals row, written as the amounts above it.
-}
sumOf : Settings -> (row -> Money) -> Table.ColumnAttribute row msg
sumOf settings get =
    -- KLAR GAP: Table.footerSum writes "SUM NOK 6,952,620.35" and cuts it in a column that fits the amount
    Table.footer
        (\rows ->
            Money.sum Money.nok (List.map get rows)
                |> Result.map (Ui.amount settings)
                |> Result.withDefault ""
        )


{-| Change in percent of the comparison, "-" when there is nothing to compare with.
-}
compareText : Locale.Locale -> Money -> Money -> String
compareText locale amount compare =
    if Money.isZero compare then
        "-"

    else
        Format.signed (Format.percent locale 1) ((Money.toFloat amount - Money.toFloat compare) / abs (Money.toFloat compare))
