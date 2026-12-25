module Page.ReportEquality exposing (Model, Msg(..), init, update, view)

{-| The equality statement (screen 29): one year's pay and conditions by level group and
gender, women's pay in percent of men's as a chart, the CSV and the printed version. The
printed page (`Page.PrintEquality`) shares this model.
-}

import Api exposing (Failure)
import Api.Equality as Equality exposing (Report)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Table as Table
import Klar.Theme as Theme
import Ports
import Route
import Ui
import Ui.Equality as Statement


type alias Model =
    { year : Maybe Int, select : Select.State Int, report : Remote Report, table : Table.State String }


type Msg
    = Got (Maybe Int) (Result Failure Report)
    | YearMsg (Select.Msg Int)
    | TableMsg Table.Msg
    | Download Int
    | PrintClicked
    | Retry


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx year =
    ( { year = year, select = Select.init "equality-year", report = Remote.Loading, table = Table.init "equality-table" }, fetch ctx year )


fetch : Context -> Maybe Int -> Cmd Msg
fetch ctx year =
    Api.get (Ui.lang ctx) (Equality.path year) Equality.decoder (Got year)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        Got year result ->
            if year == model.year then
                ( { model
                    | report = Ui.settle model.report result
                    , select =
                        case result of
                            Ok report ->
                                Select.setValue (Just report.year) model.select

                            Err _ ->
                                model.select
                  }
                , Cmd.none
                , Ui.expired result
                )

            else
                ( model, Cmd.none, False )

        YearMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.select
            in
            if Select.value select /= Select.value model.select then
                ( { model | select = select, year = Select.value select, report = Remote.refresh model.report }, Cmd.batch [ Cmd.map YearMsg cmd, fetch ctx (Select.value select) ], False )

            else
                ( { model | select = select }, Cmd.map YearMsg cmd, False )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, False ))

        Download year ->
            ( model, Api.download (Equality.exportPath year), False )

        PrintClicked ->
            ( model, Ports.printPage (), False )

        Retry ->
            ( { model | report = Remote.refresh model.report }, fetch ctx model.year, False )


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        actions =
            case Remote.toMaybe model.report of
                Just report ->
                    [ Button.view [ Button.secondary, Button.id "equality-csv", Button.icon Icon.download, Button.onClick (Download report.year), Button.settings ctx.settings ] (t "Last ned CSV" "Download CSV")
                    , Button.view [ Button.secondary, Button.id "equality-print", Button.icon Icon.print, Button.href (Link.internal (Route.toPath (Route.PrintEquality report.year))), Button.newTab, Button.settings ctx.settings ] (t "Utskriftsversjon" "Print version")
                    ]

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t "Likestillingsredegjørelse" "Equality statement")
            , PageHeader.subtitle (t "Lønn og vilkår etter kjønn, slik arbeidsgivere i Norge skal offentliggjøre dem" "Pay and conditions by gender, as employers in Norway must publish them")
            , PageHeader.actions actions
            ]
        , Layout.container [ Layout.maxWidth 220, Layout.alignStart ]
            [ Select.view YearMsg
                [ Select.label (t "År" "Year")
                , Select.options (model.report |> Remote.toMaybe |> Maybe.map (.years >> List.map (\y -> Select.option y (String.fromInt y))) |> Maybe.withDefault [])
                , Select.settings ctx.settings
                ]
                model.select
            ]
        , Layout.stack [ Layout.gap 6 ] (Ui.block ctx Retry "equality-body" model.report (body ctx model))
        ]


body : Context -> Model -> Report -> List (Html Msg)
body ctx model report =
    let
        t =
            Ui.pick ctx

        withheld =
            List.filter (\g -> g.withheld && g.group /= "all") report.groups
    in
    (if List.isEmpty withheld then
        []

     else
        [ Alert.view [ Alert.tone Theme.Info, Alert.id "equality-withheld", Alert.settings ctx.settings ]
            (t "Vises uten tall fordi færre enn 5 kvinner eller menn er i gruppen: " "Shown without figures because fewer than 5 women or men are in the group: "
                ++ String.join ", " (List.map (.group >> Statement.groupLabel ctx) withheld)
                ++ "."
            )
        ]
    )
        ++ [ Card.view [ Card.id "equality-table-card", Card.title (t "Lønn og vilkår" "Pay and conditions") ] [ Statement.table ctx TableMsg model.table report ]
           , Card.view [ Card.id "equality-chart-card", Card.title (t "Kvinners lønn i prosent av menns" "Women's pay in percent of men's") ] [ Statement.chart ctx report ]
           , Card.view [ Card.id "equality-definitions", Card.title (t "Definisjoner" "Definitions") ] [ Statement.definitions ctx report ]
           ]
