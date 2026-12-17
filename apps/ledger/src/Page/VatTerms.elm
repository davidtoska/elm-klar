module Page.VatTerms exposing (Model, Msg, init, update, view)

{-| The VAT terms (screen 21): the six terms of a year with the due date, the status and the
amount to pay or to receive. A row opens the return of the term.
-}

import Api
import Api.Vat exposing (Return)
import Copy.Vat as V
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui exposing (Effect(..))


type alias Model =
    { terms : Remote (List Return)
    , table : Table.State String
    }


type Msg
    = Got (Result Api.Failure (List Return))
    | TableMsg Table.Msg
    | Reload


init : ( Model, Cmd Msg )
init =
    ( { terms = Remote.NotAsked |> Remote.refresh, table = Table.init "vat-terms" }, load )


load : Cmd Msg
load =
    Ui.get "/api/vat/terms" Api.Vat.termsDecoder Got


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Got result ->
            let
                ( terms, effect ) =
                    Ui.settle model.terms result
            in
            ( { model | terms = terms }, Cmd.none, effect )

        Reload ->
            ( { model | terms = Remote.refresh model.terms }, load, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )


columns : Settings -> List (Table.Column Return Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "term") (V.colTerm locale) .term [ Table.width 120, Table.unsortable, Table.cell (\r -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Route.VatReturn r.term))) r.term) ]
    , Table.text (Table.columnId "period") (V.colPeriod locale) (\r -> Ui.date settings r.from ++ " - " ++ Ui.date settings r.to) [ Table.unsortable, Table.minWidth 200 ]
    , Table.text (Table.columnId "due") (V.colDue locale) (\r -> Ui.date settings r.dueDate) [ Table.unsortable, Table.width 130 ]
    , Table.badge (Table.columnId "status")
        (V.colStatus locale)
        (\r ->
            ( if r.status == "filed" then
                Theme.Success

              else
                Theme.Neutral
            , V.statusLabel locale r.status
            )
        )
        [ Table.unsortable ]
    , Table.money (Table.columnId "payable") (V.colPayable locale) .payable [ Table.unsortable ]
    ]


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = V.vatTerms locale, subtitle = V.termsIntro locale, back = Nothing, actions = [], badges = [] }
        , Alert.view [ Alert.tone Theme.Info, Alert.settings settings ] (V.notSent locale)
        , Card.view [ Card.title (V.vatTerms locale), Card.headingLevel 2, Card.id "vat-terms-body" ]
            [ Table.view TableMsg
                [ Table.ariaLabel (V.vatTerms locale)
                , Table.settings settings
                , Table.columns (columns settings)
                , Table.rowId Ids.string .term
                , Table.remote model.terms
                , Table.onRetry Reload
                , Table.unpaged
                , Table.emptyState [ EmptyState.title (V.nothingToReport locale) ]
                ]
                model.table
            ]
        ]
