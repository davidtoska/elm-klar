module Page.Pay exposing (Model, Msg, init, update, view)

{-| Pay and bands, the People tab (screen 24): everyone's salary with the band, the compa-ratio
and the last change, as a `ServerList` with search, sort, paging and a filter bar (outside the
band, level, department); totals per currency over everything the filter matches (never a sum
across currencies); a scatter of salary by level for each currency on the page; a CSV of the
same list (the server writes an audit row). The list is in the address.
-}

import Api exposing (Department)
import Api.Pay as Pay exposing (Person, Total)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Theme as Theme
import Route
import Ui
import Ui.Pay as Frame


type alias Model =
    { list : ServerList.State Int Person
    , departments : Remote (List Department)
    , totals : List Total
    , last : Maybe ServerList.Request
    }


type Msg
    = ListMsg (ServerList.Msg Person)
    | Answered ServerList.Request (Result Remote.Problem ( ServerList.Answer Person, List Total ))
    | GotDepartments (Result Remote.Problem (List Department))
    | ExportCsv


init : Context -> String -> ( Model, Cmd Msg )
init ctx query =
    let
        start =
            { list = (ServerList.init "pay" []).state
            , departments = Remote.Loading
            , totals = []
            , last = Nothing
            }

        ( model, cmd, _ ) =
            follow ctx start (ServerList.fromQueryString query start.list)
    in
    ( model
    , Cmd.batch [ cmd, Api.get (Ui.lang ctx) "/api/departments" Api.departmentsDecoder GotDepartments ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        ListMsg inner ->
            follow ctx model (ServerList.update inner model.list)

        Answered request result ->
            let
                remembered =
                    { model | last = Just request }
            in
            case result of
                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( remembered, Cmd.none, [ SessionEnded ] )

                    else
                        follow ctx remembered (ServerList.update (ServerList.got request (Err failure)) remembered.list)

                Ok ( answer, totals ) ->
                    follow ctx { remembered | totals = totals } (ServerList.update (ServerList.got request (Ok answer)) remembered.list)

        GotDepartments result ->
            let
                next =
                    { model | departments = Remote.settle model.departments result }
            in
            if Ui.expired result then
                ( next, Cmd.none, [ SessionEnded ] )

            else if departmentFilterOn next then
                follow ctx next (ServerList.refresh next.list)

            else
                ( next, Cmd.none, [] )

        ExportCsv ->
            case model.last of
                Just request ->
                    ( model, Api.download (String.replace "/api/pay/people?" "/api/pay/people/export.csv?" (requestUrl model request)), [] )

                Nothing ->
                    ( model, Cmd.none, [] )


follow : Context -> Model -> ServerList.Step Int Person -> ( Model, Cmd Msg, List Out )
follow ctx model step =
    let
        next =
            { model | list = step.state }
    in
    ( next
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (fetch ctx next) step.requests)
    , if List.isEmpty step.requests then
        []

      else
        [ ReplaceQuery (ServerList.toQueryString step.state) ]
    )


departmentFilterOn : Model -> Bool
departmentFilterOn model =
    Rule.valuesOf (knownFields model) "department" (ServerList.rule model.list) /= Nothing


knownFields : Model -> List (Rule.Field Person)
knownFields model =
    fieldsOf Locale.en (Remote.toMaybe model.departments |> Maybe.withDefault [])


fetch : Context -> Model -> ServerList.Request -> Cmd Msg
fetch ctx model request =
    Api.get (Ui.lang ctx) (requestUrl model request) Pay.peopleDecoder (Answered request)


requestUrl : Model -> ServerList.Request -> String
requestUrl model request =
    Api.listUrl "pay/people" (Api.choiceParams (knownFields model) [ "outside", "department", "level" ] request) request


fieldsOf : Locale -> List Department -> List (Rule.Field Person)
fieldsOf lang departments =
    let
        pick nb en =
            Locale.pick lang { nb = nb, en = en }

        only =
            Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    in
    [ Rule.bareField "outside" (pick "Utenfor bånd" "Outside band") (Rule.choiceKind [ { value = "1", label = pick "Ja" "Yes" } ]) |> Rule.withOperators [ Rule.Is ]
    , Rule.bareField "level" (pick "Nivå" "Level") (Rule.choiceKind (List.map (\n -> { value = String.fromInt n, label = String.fromInt n }) (List.range 1 7))) |> only
    , Rule.bareField "department" (pick "Avdeling" "Department") (Rule.choiceKind (List.map (\d -> { value = String.fromInt d.id, label = String.repeat d.depth "  " ++ d.name }) departments)) |> only
    ]



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx

        rows =
            ServerList.rows model.list |> Remote.toMaybe |> Maybe.withDefault []
    in
    Frame.frame ctx
        Frame.People
        [ Button.view [ Button.secondary, Button.id "pay-export", Button.icon Icon.download, Button.onClick ExportCsv, Button.settings ctx.settings ] (t "Last ned CSV" "Download CSV") ]
        [ totalsView ctx model
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf lang (Remote.toMaybe model.departments |> Maybe.withDefault []))
            , FilterBar.settings ctx.settings
            , FilterBar.ariaLabel (t "Lønn" "Pay")
            ]
            model.list
        , ServerList.viewTable ListMsg
            [ Table.rowId Ids.int .id
            , Table.rowLabel .name
            , Table.columns
                [ Table.text (Table.columnId "name") (t "Navn" "Name") .name [ Table.cell (nameCell ctx), Table.minWidth 200 ]
                , Table.text (Table.columnId "number") (t "Nummer" "Number") .number [ Table.width 100, Table.hiddenByDefault ]
                , Table.text (Table.columnId "department") (t "Avdeling" "Department") .departmentName [ Table.minWidth 150 ]
                , Table.text (Table.columnId "level") (t "Nivå" "Level") (.level >> String.fromInt) [ Table.width 80 ]
                , Table.money (Table.columnId "salary") (t "Årslønn" "Annual salary") .salary []
                , Table.text (Table.columnId "compa") (t "Compa-ratio" "Compa-ratio") (Pay.compaText (Ui.lang ctx)) [ Table.width 120 ]
                , Table.status (Table.columnId "band")
                    (t "Bånd" "Band")
                    (\p ->
                        if not p.hasBand then
                            ( Theme.Neutral, t "Ingen bånd" "No band" )

                        else if p.outsideBand then
                            ( Theme.Warning, t "Utenfor" "Outside" )

                        else
                            ( Theme.Success, t "Innenfor" "Inside" )
                    )
                    [ Table.unsortable ]
                , Table.text (Table.columnId "lastChange") (t "Siste endring" "Last change") .lastChange [ Table.cell (\r -> Html.text (Ui.day ctx r.lastChange)), Table.width 130 ]
                ]
            , Table.searchable
            , Table.searchPlaceholder (t "Søk etter navn, nummer eller stilling" "Search by name, number or title")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.settings ctx.settings
            , Table.ariaLabel (t "Lønn per person" "Pay per person")
            , Table.emptyState [ EmptyState.title (t "Ingen personer passer" "No people match") ]
            ]
            model.list
        , scatters ctx rows
        ]


nameCell : Context -> Person -> Html Msg
nameCell ctx p =
    Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.EmployeeJob p.id))) p.name


people : Context -> Int -> String
people ctx n =
    Ui.count ctx n ( "person", "personer" ) ( "person", "people" )


{-| One tile per currency over everything the filter matches: the people and their total.
-}
totalsView : Context -> Model -> Html Msg
totalsView ctx model =
    if List.isEmpty model.totals then
        Html.text ""

    else
        Stat.row
            (List.map
                (\total ->
                    Stat.view
                        [ Stat.label (Money.currencyCode (Money.currencyOf total.amount) ++ ": " ++ Ui.pick ctx "sum av årslønn" "total annual salary")
                        , Stat.value (Money.toString (Ui.lang ctx) total.amount)
                        , Stat.caption (people ctx total.count)
                        , Stat.settings ctx.settings
                        ]
                )
                model.totals
            )


{-| Salary by level, one chart for each currency among the people on the page.
-}
scatters : Context -> List Person -> Html Msg
scatters ctx rows =
    let
        t =
            Ui.pick ctx

        currencies =
            List.map .currency rows
                |> List.foldr
                    (\c acc ->
                        if List.member c acc then
                            acc

                        else
                            c :: acc
                    )
                    []
                |> List.sort
    in
    if List.isEmpty rows then
        Html.text ""

    else
        Layout.grid [ Layout.columns 2, Layout.minColumn 360, Layout.gap 4 ]
            (List.map
                (\currency ->
                    Card.view [ Card.title (t "Lønn etter nivå, " "Salary by level, " ++ currency), Card.id ("pay-scatter-" ++ currency) ]
                        [ Chart.scatter
                            [ Chart.id ("pay-chart-" ++ currency)
                            , Chart.ariaLabel (t "Årslønn mot nivå for personene på siden, i " "Annual salary against level for the people on the page, in " ++ currency)
                            , Chart.xAxisLabel (t "Nivå" "Level")
                            , Chart.yAxisLabel (t "Årslønn" "Annual salary" ++ " (" ++ currency ++ ")")
                            , Chart.xMin 0
                            , Chart.showTable
                            , Chart.settings ctx.settings
                            ]
                            [ Chart.pointSeries (t "Personer på siden" "People on the page")
                                (rows
                                    |> List.filter (\p -> p.currency == currency)
                                    |> List.map (\p -> Chart.point (toFloat p.level) (Money.toFloat p.salary) |> Chart.pointLabel p.name)
                                )
                            ]
                        ]
                )
                currencies
            )
