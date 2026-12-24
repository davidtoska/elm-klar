module Page.FeesTab exposing (Model, Msg, Whose(..), activate, init, update, view)

{-| The Fees tab of a student and of a guardian (S30): what is open per currency, and the invoices.
Asked when the tab is opened.
-}

import Api
import Api.Fees as Data exposing (Account)
import Context exposing (Context)
import Copy.Fees as Words
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { path : String, id : String, whose : Whose, account : Remote Account, table : Table.State Int }


type Msg
    = Got (Result Api.Failure Account)
    | Reload
    | TableMsg Table.Msg


{-| Whose account it is. A payer can have several children, so the child has a column and there is a
statement to print; in the portal an invoice opens as its document.
-}
type Whose
    = Student
    | Payer Int
    | Portal


init : Whose -> String -> String -> Model
init whose path id =
    { path = path, id = id, whose = whose, account = Remote.NotAsked, table = Table.init id }


activate : Context -> Model -> ( Model, Cmd Msg )
activate context model =
    if Remote.isNotAsked model.account then
        ( { model | account = Remote.Loading }, load context model )

    else
        ( model, Cmd.none )


load : Context -> Model -> Cmd Msg
load context model =
    Ui.get context.settings model.path Data.accountDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            Ui.settle model.account result |> (\( account, effect ) -> ( { model | account = account }, Cmd.none, effect ))

        Reload ->
            ( { model | account = Remote.refresh model.account }, load context model, NoEffect )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect ))


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [] <|
        RemoteView.view [ RemoteView.settings settings, RemoteView.onRetry Reload ]
            model.account
            (\account ->
                List.singleton <|
                    Layout.stack [ Layout.gap 4 ]
                        [ if List.isEmpty account.balances then
                            Html.text ""

                          else
                            Stat.row
                                (List.map
                                    (\open ->
                                        Stat.view
                                            [ Stat.id (model.id ++ "-open-" ++ Money.currencyCode (Money.currencyOf open))
                                            , Stat.label (text locale "Åpent" "Open")
                                            , Stat.money open
                                            , Stat.settings settings
                                            ]
                                    )
                                    account.balances
                                )
                        , case model.whose of
                            Payer guardian ->
                                Layout.row [] [ Button.view [ Button.secondary, Button.id "fees-statement", Button.href (Link.internal (Route.href (Route.PrintStatement guardian))), Button.settings settings ] (text locale "Kontoutskrift" "Statement") ]

                            _ ->
                                Html.text ""
                        , Table.view TableMsg
                            [ Table.ariaLabel (text locale "Fakturaer" "Invoices")
                            , Table.settings settings
                            , Table.rowId Ids.int .id
                            , Table.remote (Remote.Loaded account.invoices)
                            , Table.columns
                                (List.filterMap identity
                                    [ Just <|
                                        Table.text (Table.columnId "number")
                                            (text locale "Nummer" "Number")
                                            .number
                                            [ Table.width 150
                                            , Table.cell
                                                (\i ->
                                                    ListKit.link settings
                                                        (if model.whose == Portal then
                                                            Route.PrintInvoice i.id

                                                         else
                                                            Route.InvoiceDetail i.id
                                                        )
                                                        (if i.number == "" then
                                                            text locale "Kladd " "Draft " ++ String.fromInt i.id

                                                         else
                                                            i.number
                                                        )
                                                )
                                            ]
                                    , if model.whose /= Student && model.whose /= Portal then
                                        Just (Table.text (Table.columnId "student") (text locale "Elev" "Student") .student [ Table.minWidth 160 ])

                                      else
                                        Nothing
                                    , Just <| Table.text (Table.columnId "kind") (text locale "Gjelder" "For") (\i -> Words.kind locale i.kind ++ " " ++ i.term) [ Table.minWidth 180 ]
                                    , Just <|
                                        Table.badge (Table.columnId "status")
                                            "Status"
                                            (\i ->
                                                ( Words.tone i
                                                , if i.overdue then
                                                    Words.overdue locale

                                                  else
                                                    Words.status locale i.status
                                                )
                                            )
                                            [ Table.width 130 ]
                                    , Just <| Table.text (Table.columnId "dueOn") (text locale "Forfall" "Due") (.dueOn >> Maybe.map (Ui.date settings) >> Maybe.withDefault "-") [ Table.width 130 ]
                                    , Just <| Table.money (Table.columnId "total") (text locale "Beløp" "Total") .total [ Table.width 130 ]
                                    , Just <| Table.money (Table.columnId "balance") (text locale "Rest" "Balance") .balance [ Table.width 130 ]
                                    ]
                                )
                            , Table.emptyState [ EmptyState.title (text locale "Ingen fakturaer" "No invoices") ]
                            ]
                            model.table
                        ]
            )
