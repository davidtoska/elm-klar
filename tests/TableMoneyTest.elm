module TableMoneyTest exposing (suite)

{-| Amounts that arrive as minor units (`"balance": 123450`), decoded with
`Money.minorDecoder` into the row and shown with `Table.money`, the one way the
documentation of `Table.money` gives:

  - the decoder leaves no `Maybe` in the row and fails on an amount out of range;
  - the column is right-aligned with tabular digits and in the format of the locale;
  - it sorts by amount and adds up exactly in the footer;
  - a group row adds up its own amounts, and the CSV export is a plain decimal.

-}

import Expect
import Html exposing (Html)
import Json.Decode as Decode exposing (Decoder)
import Klar.Locale as Locale
import Klar.Money as Money exposing (Money)
import Klar.Remote exposing (Remote(..))
import Klar.Table as Table
import Support.Ids as Ids
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Account =
    { code : String, kind : String, balance : Money }


accountDecoder : Decoder Account
accountDecoder =
    Decode.map3 Account
        (Decode.field "code" Decode.string)
        (Decode.field "kind" Decode.string)
        (Decode.field "balance" (Money.minorDecoder Money.nok))


json : String
json =
    """
    [ { "code": "1000", "kind": "asset", "balance": 100000 }
    , { "code": "1500", "kind": "asset", "balance": 90000 }
    , { "code": "2000", "kind": "liability", "balance": -2550 }
    ]
    """


accounts : List Account
accounts =
    Decode.decodeString (Decode.list accountDecoder) json
        |> Result.withDefault []


nok : Int -> Money
nok minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


balance : Table.ColumnId
balance =
    Table.columnId "balance"


accountTable : List (Table.Attribute String Account Table.Msg) -> Table.State String -> Html Table.Msg
accountTable attributes state =
    Table.view identity
        ([ Table.columns
            [ Table.text (Table.columnId "code") "Code" .code []
            , Table.text (Table.columnId "kind") "Kind" .kind []
            , Table.money balance "Balance" .balance [ Table.footerSum ]
            ]
         , Table.remote (Loaded accounts)
         , Table.rowId Ids.strings .code
         , Table.ariaLabel "Accounts"
         ]
            ++ attributes
        )
        state


start : Table.State String
start =
    Table.init "accounts"


suite : Test
suite =
    describe "Table.money with amounts decoded from minor units"
        [ test "the decoder reads every row, with no Maybe left" <|
            \_ -> List.map .balance accounts |> Expect.equal [ nok 100000, nok 90000, nok -2550 ]
        , test "the decoder fails on an amount beyond the exact range" <|
            \_ ->
                Decode.decodeString (Money.minorDecoder Money.nok) "9007199254740992"
                    |> Result.toMaybe
                    |> Expect.equal Nothing
        , test "an amount is right-aligned with tabular digits, in the format of the locale" <|
            \_ ->
                accountTable [] start
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "accounts-row-0" ]
                    |> Query.find [ Selector.class "klar-table__td--right" ]
                    |> Query.has [ Selector.class "klar-tabular", Selector.text (Money.toString Locale.en (nok 100000)) ]
        , test "it sorts by amount: -25.50, then 900.00, then 1,000.00" <|
            \_ ->
                accountTable [] (Table.setSort [ ( balance, Table.Ascending ) ] start)
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "accounts-row-1" ]
                    |> Query.has [ Selector.text "1500" ]
        , test "and descending, 1,000.00 first" <|
            \_ ->
                accountTable [] (Table.setSort [ ( balance, Table.Descending ) ] start)
                    |> Query.fromHtml
                    |> Query.find [ Selector.id "accounts-row-0" ]
                    |> Query.has [ Selector.text "1000" ]
        , test "the footer adds up every amount exactly" <|
            \_ ->
                accountTable [] start
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "tfoot" ]
                    |> Query.has [ Selector.text (Money.toString Locale.en (nok 187450)) ]
        , test "a group row adds up the amounts of its own rows" <|
            \_ ->
                accountTable [ Table.groupBy (Table.columnId "kind") ] start
                    |> Query.fromHtml
                    |> Query.findAll [ Selector.class "klar-table__group-row" ]
                    |> Query.index 0
                    |> Query.has [ Selector.text (Money.toString Locale.en (nok 190000)) ]
        , test "the CSV export writes the plain amount" <|
            \_ ->
                let
                    click selectors state =
                        accountTable [ Table.exportCsv "accounts.csv" ] state
                            |> Query.fromHtml
                            |> Query.find selectors
                            |> Event.simulate Event.click
                            |> Event.toResult
                in
                click [ Selector.id "accounts-trigger-export" ] start
                    |> Result.map (\msg -> Tuple.first (Table.update msg start))
                    |> Result.andThen (click [ Selector.id "accounts-popup-export-option-0" ])
                    |> Result.map (Debug.toString >> exportedPayload)
                    |> Expect.equal (Ok (Just ("\"accounts.csv\" " ++ Debug.toString "Code,Kind,Balance\u{000D}\n1000,asset,1000.00\u{000D}\n1500,asset,900.00\u{000D}\n2000,liability,-25.50")))
        ]


{-| The file name and CSV text an export click carries, in the text of the
message: what follows `ExportClicked`, without the closing parentheses of the
constructors around it. It does not depend on how `Table.Msg` wraps its payload.
-}
exportedPayload : String -> Maybe String
exportedPayload text =
    case String.split "ExportClicked " text of
        [ _, rest ] ->
            Just (dropClosing rest)

        _ ->
            Nothing


dropClosing : String -> String
dropClosing text =
    if String.endsWith ")" text then
        dropClosing (String.dropRight 1 text)

    else
        text
