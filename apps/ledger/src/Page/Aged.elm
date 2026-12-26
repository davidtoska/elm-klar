module Page.Aged exposing (Model, Msg, enter, overlays, update, view)

{-| Aged balances (`/reports/aged?side=receivables&at=2026-12-13`): what customers owe, or what is
owed to suppliers, by age at a date. The total is the balance of the control account on that
date, and the page says so. An amount opens the documents it is the sum of.
-}

import Api
import Api.Reminders exposing (Aged, AgedDoc)
import Copy.Reminders as R
import Copy.Statements as S
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings as Settings exposing (Settings)
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Page.StatementKit as Kit
import Route
import Ui exposing (Effect(..))


type alias Row =
    { partyId : Int
    , name : String
    , docs : List AgedDoc
    }


{-| A cell of the table: a party and a bucket, `Nothing` for all of them.
-}
type alias Cell =
    { partyId : Int
    , name : String
    , bucket : Maybe Int
    }


type alias Model =
    { side : String
    , at : String
    , report : Remote Aged
    , table : Table.State Int
    , date : DatePicker.State
    , drawer : Drawer.State
    , cell : Maybe Cell
    , docs : Table.State Int
    }


type Msg
    = Got ( String, String ) (Result Api.Failure Aged)
    | Reload
    | SideChosen String
    | DateMsg DatePicker.Msg
    | TableMsg Table.Msg
    | Open String Cell
    | Close
    | DrawerMsg Drawer.Msg
    | DocsMsg Table.Msg


{-| The page is opened, or its address changed. A new side or day is a new report; another search
is the same one.
-}
enter : String -> Maybe Model -> ( Model, Cmd Msg )
enter query before =
    let
        params =
            Kit.pairs query

        side =
            if List.member ( "side", "payables" ) params then
                "payables"

            else
                "receivables"

        at =
            params |> List.filter (\( name, value ) -> name == "at" && Date.fromIso value /= Nothing) |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""
    in
    case
        before
            |> Maybe.andThen
                (\model ->
                    if model.side == side && model.at == at then
                        Just model

                    else
                        Nothing
                )
    of
        Just model ->
            ( { model | table = ListKit.searchFrom query model.table }, Cmd.none )

        Nothing ->
            ( { side = side
              , at = at
              , report = Remote.refresh Remote.NotAsked
              , table = ListKit.searchFrom query (Table.init "aged")
              , date = DatePicker.setValue (Date.fromIso at) (DatePicker.init "aged-date")
              , drawer = Drawer.init "aged-drawer"
              , cell = Nothing
              , docs = Table.init "aged-docs"
              }
            , load side at
            )


load : String -> String -> Cmd Msg
load side at =
    Ui.get ("/api/reports/aged" ++ Kit.query [ ( "side", side ), ( "at", at ) ]) Api.Reminders.agedDecoder (Got ( side, at ))


address : String -> String -> String -> String
address side at search =
    Route.href Route.Aged ++ Kit.query [ ( "side", side ), ( "at", at ), ( "search", search ) ]


searchOf : Model -> String
searchOf model =
    (Table.query model.table).search


{-| The day the figures are for: the server's when the address names none.
-}
shownAt : Model -> String
shownAt model =
    Remote.toMaybe model.report |> Maybe.map .at |> Maybe.withDefault model.at


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Got asked result ->
            if asked /= ( model.side, model.at ) then
                -- the report of a side or a day that is left behind
                ( model, Cmd.none, NoEffect )

            else
                answered result model

        Reload ->
            ( { model | report = Remote.refresh model.report }, load model.side model.at, NoEffect )

        SideChosen side ->
            ( model, Cmd.none, GoTo (address side (shownAt model) "") )

        DateMsg inner ->
            let
                ( date, cmd ) =
                    DatePicker.update inner model.date

                picked =
                    DatePicker.value date |> Maybe.map Date.toIso |> Maybe.withDefault ""
            in
            ( { model | date = date }
            , Cmd.map DateMsg cmd
            , if picked /= "" && picked /= shownAt model then
                GoTo (address model.side picked (searchOf model))

              else
                NoEffect
            )

        TableMsg inner ->
            Table.update inner model.table
                |> (\( table, cmd ) ->
                        ( { model | table = table }, Cmd.map TableMsg cmd, ListKit.searchTo (address model.side model.at) model.table table )
                   )

        Open opener cell ->
            Drawer.open opener model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer, cell = Just cell }, Cmd.map DrawerMsg cmd, NoEffect ))

        Close ->
            Drawer.close model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect ))

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> (\( drawer, cmd ) -> ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect ))

        DocsMsg inner ->
            Table.update inner model.docs |> (\( table, cmd ) -> ( { model | docs = table }, Cmd.map DocsMsg cmd, NoEffect ))


answered : Result Api.Failure Aged -> Model -> ( Model, Cmd Msg, Effect )
answered result model =
    let
        ( report, effect ) =
            Ui.settle model.report result
    in
    ( { model
        | report = report
        , date =
            case result of
                Ok aged ->
                    Kit.showDay aged.at model.date

                Err _ ->
                    model.date
      }
    , Cmd.none
    , effect
    )



-- VIEW


rowsOf : Aged -> List Row
rowsOf report =
    List.foldr
        (\doc rows ->
            case rows of
                first :: rest ->
                    if first.partyId == doc.partyId then
                        { first | docs = doc :: first.docs } :: rest

                    else
                        { partyId = doc.partyId, name = doc.partyName, docs = [ doc ] } :: rows

                [] ->
                    [ { partyId = doc.partyId, name = doc.partyName, docs = [ doc ] } ]
        )
        []
        report.docs


inBucket : Maybe Int -> List AgedDoc -> List AgedDoc
inBucket bucket docs =
    case bucket of
        Just n ->
            List.filter (\d -> d.bucket == n) docs

        Nothing ->
            docs


sumOf : List AgedDoc -> Money
sumOf docs =
    Money.sum Money.nok (List.map .amount docs) |> Result.withDefault (Money.zero Money.nok)


bucketName : Locale -> Maybe Int -> String
bucketName locale bucket =
    R.bucket locale (Maybe.withDefault -1 bucket)


columns : Settings -> String -> List (Table.Column Row Msg)
columns settings side =
    let
        locale =
            Settings.locale settings

        party =
            if side == "payables" then
                ( R.supplier locale, Route.SupplierDetail )

            else
                ( R.customer locale, Route.CustomerDetail )

        amount bucket =
            let
                key =
                    bucket |> Maybe.map String.fromInt |> Maybe.withDefault "all"
            in
            Table.money (Table.columnId ("bucket" ++ key))
                (bucketName locale bucket)
                (\r -> sumOf (inBucket bucket r.docs))
                [ Table.footerSum
                , Table.width 122
                , Table.cell
                    (\r ->
                        let
                            total =
                                sumOf (inBucket bucket r.docs)

                            id =
                                "aged-" ++ String.fromInt r.partyId ++ "-" ++ key
                        in
                        if List.isEmpty (inBucket bucket r.docs) then
                            Html.text (Ui.amount settings total)

                        else
                            Button.view
                                [ Button.link
                                , Button.small
                                , Button.id id
                                , Button.ariaLabel (r.name ++ ", " ++ bucketName locale bucket ++ ": " ++ Ui.amount settings total)
                                , Button.onClick (Open id { partyId = r.partyId, name = r.name, bucket = bucket })
                                , Button.settings settings
                                ]
                                (Ui.amount settings total)
                    )
                ]
    in
    Table.text (Table.columnId "party")
        (Tuple.first party)
        .name
        [ Table.minWidth 170
        , Table.cell (\r -> Link.view [ Link.settings settings ] (Link.internal (Route.href (Tuple.second party r.partyId))) r.name)
        ]
        :: List.map (Just >> amount) [ 0, 1, 2, 3, 4 ]
        ++ [ amount Nothing ]


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = R.aged locale, subtitle = R.agedIntro locale, back = Nothing, actions = [], badges = [] }
        , Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
            [ SegmentedControl.view
                [ SegmentedControl.id "aged-side"
                , SegmentedControl.label (R.side locale)
                , SegmentedControl.options [ SegmentedControl.option "receivables" (R.receivables locale), SegmentedControl.option "payables" (R.payables locale) ]
                , SegmentedControl.selected model.side
                , SegmentedControl.onChange SideChosen
                , SegmentedControl.settings settings
                ]
            , DatePicker.view DateMsg [ DatePicker.label (R.at locale), DatePicker.settings settings ] model.date
            , Button.view
                [ Button.settings settings
                , Button.id "aged-export"
                , Button.icon Icon.download
                , Button.href (Link.serverFile { url = "/api/reports/aged/export.csv" ++ Kit.query [ ( "side", model.side ), ( "at", shownAt model ) ], fileName = "aged.csv" })
                ]
                (S.exportCsv locale)
            ]
        , case Remote.toMaybe model.report of
            Just report ->
                let
                    ok =
                        report.total == report.balance
                in
                Alert.view
                    [ Alert.tone
                        (if ok then
                            Theme.Success

                         else
                            Theme.Danger
                        )
                    , Alert.id "aged-control"
                    , Alert.settings settings
                    ]
                    ((if ok then
                        R.ties

                      else
                        R.differs
                     )
                        locale
                        report.account
                        (Ui.money settings report.balance)
                    )

            Nothing ->
                Html.text ""
        , Card.view [ Card.title (R.asOf locale (Ui.date settings (shownAt model))), Card.headingLevel 2, Card.id "aged-chart-card" ]
            [ Chart.barRemote
                [ Chart.id "aged-chart"
                , Chart.ariaLabel (R.aged locale)
                , Chart.valueFormat (\value -> Money.fromMinor Money.nok (round (value * 100)) |> Maybe.map (Ui.amount settings) |> Maybe.withDefault "")
                , Chart.horizontal
                , Chart.valueLabels
                , Chart.hideLegend
                , Chart.onRetry Reload
                , Chart.emptyText (R.nothingOwed locale)
                , Chart.settings settings
                ]
                (Remote.map
                    (\report ->
                        Chart.byCategory (List.map (R.bucket locale) [ 0, 1, 2, 3, 4 ])
                            [ Chart.series (R.aged locale) (List.map Money.toFloat report.buckets) |> Chart.withTone Theme.Info ]
                    )
                    model.report
                )
            ]
        , Table.view TableMsg
            [ Table.ariaLabel (R.aged locale)
            , Table.settings settings
            , Table.columns (columns settings model.side)
            , Table.rowId Ids.int .partyId
            , Table.remote (Remote.map rowsOf model.report)
            , Table.onRetry Reload
            , Table.searchable
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.emptyState [ EmptyState.title (R.nothingOwed locale) ]
            ]
            model.table
        ]


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        name =
            model.cell |> Maybe.map .name |> Maybe.withDefault ""

        bucket =
            Maybe.andThen .bucket model.cell

        docs =
            Remote.map (\report -> report.docs |> List.filter (\d -> Just d.partyId == Maybe.map .partyId model.cell) |> inBucket bucket) model.report

        document d =
            Route.href
                (if model.side == "payables" then
                    Route.BillDetail d.id

                 else
                    Route.InvoiceDetail d.id
                )
    in
    [ Drawer.view DrawerMsg
        [ Drawer.large
        , Drawer.subtitle (bucketName locale bucket ++ " - " ++ R.asOf locale (Ui.date settings (shownAt model)))
        , Drawer.footer [ Button.view [ Button.id "aged-close", Button.onClick Close, Button.settings settings ] (R.close locale) ]
        , Drawer.settings settings
        ]
        model.drawer
        name
        [ Table.view DocsMsg
            [ Table.ariaLabel name
            , Table.settings settings
            , Table.columns
                [ Table.text (Table.columnId "number") (R.document locale) .number [ Table.minWidth 130, Table.cell (\d -> Link.view [ Link.settings settings ] (Link.internal (document d)) d.number) ]
                , Table.text (Table.columnId "due") (R.due locale) (.dueDate >> Ui.date settings) [ Table.minWidth 120, Table.unsortable ]
                , Table.int (Table.columnId "late") (R.daysLate locale) (.daysLate >> max 0) []
                , Table.money (Table.columnId "amount") (R.amount locale) .amount [ Table.footerSum ]
                ]
            , Table.rowId Ids.int .id
            , Table.remote docs
            , Table.unpaged
            ]
            model.docs
        ]
    ]
