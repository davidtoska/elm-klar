module Page.Reports.Shell exposing (Model, Msg, Report, addressChanged, enter, init, tableMsg, update, view)

{-| What the two reports share: a period and one choice (a department, a site), both in the address,
one request for the whole report, and its CSV file. A page gives its `Report` and draws the answer.
-}

import Api exposing (Failure)
import Api.Csv
import Api.Reports as Reports
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Events
import Copy.Reports as Copy
import Dict
import Html exposing (Html)
import Json.Decode exposing (Decoder)
import Klar.Button as Button
import Klar.Date as Date exposing (Date)
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Table as Table
import Page.EventEdit.Wall exposing (queryPairs)
import Url.Builder as Builder


{-| `name` is the report's name in the address and at the server, `parameter` that of its choice.
-}
type alias Report data =
    { name : String, parameter : String, decoder : Decoder data }


type alias Asked =
    { from : Date, to : Date, choice : Maybe String }


type Csv
    = NoCsv
    | Preparing
    | Ready String
    | CsvFailed


type alias Model data =
    { period : DateRangePicker.State
    , choice : Select.State String
    , table : Table.State String
    , asked : Maybe Asked
    , answer : Remote data
    , rangeError : Maybe String
    , csv : Csv
    }


type Msg data
    = PeriodMsg DateRangePicker.Msg
    | ChoiceMsg (Select.Msg String)
    | TableMsg Table.Msg
    | Got Asked (Result Failure data)
    | Retry
    | ExportCsv
    | GotCsv Asked (Result Problem String)


tableMsg : Table.Msg -> Msg data
tableMsg =
    TableMsg


init : Report data -> Table.ColumnId -> Model data
init report sort =
    { period = DateRangePicker.init (report.name ++ "-report-period")
    , choice = Select.init (report.name ++ "-report-" ++ report.parameter)
    , table = Table.init (report.name ++ "-report-table") |> Table.setSort [ ( sort, Table.Descending ) ]
    , asked = Nothing
    , answer = Remote.NotAsked
    , rangeError = Nothing
    , csv = NoCsv
    }


{-| The page was opened: what the address asks for is read again.
-}
enter : Context -> Nav.Key -> Report data -> String -> Model data -> ( Model data, Cmd (Msg data) )
enter ctx key report query model =
    ask key report (wanted ctx report query) model


{-| Only the address changed. The page's own change of it comes back here and asks nothing.
-}
addressChanged : Context -> Nav.Key -> Report data -> String -> Model data -> ( Model data, Cmd (Msg data) )
addressChanged ctx key report query model =
    if model.asked == Just (wanted ctx report query) then
        ( model, Cmd.none )

    else
        enter ctx key report query model


{-| Without a period in the address: this week and the eleven before it.
-}
wanted : Context -> Report data -> String -> Asked
wanted ctx report query =
    let
        pairs =
            Dict.fromList (queryPairs query)

        monday =
            Date.startOfWeek 1 ctx.today

        day name =
            Dict.get name pairs |> Maybe.andThen Date.fromIso
    in
    { from = day "from" |> Maybe.withDefault (Date.addDays -77 monday)
    , to = day "to" |> Maybe.withDefault (Date.addDays 6 monday)
    , choice = Dict.get report.parameter pairs |> Maybe.andThen filled
    }


filled : String -> Maybe String
filled text =
    if text == "" then
        Nothing

    else
        Just text


parameters : Report data -> Asked -> List ( String, String )
parameters report asked =
    [ ( "from", Date.toIso asked.from ), ( "to", Date.toIso asked.to ) ]
        ++ (asked.choice |> Maybe.map (\value -> [ ( report.parameter, value ) ]) |> Maybe.withDefault [])


queryOf : Report data -> Asked -> List Builder.QueryParameter
queryOf report asked =
    parameters report asked |> List.map (\( name, value ) -> Builder.string name value)


ask : Nav.Key -> Report data -> Asked -> Model data -> ( Model data, Cmd (Msg data) )
ask key report asked model =
    ( { model
        | asked = Just asked
        , answer = Remote.refresh model.answer
        , rangeError = Nothing
        , csv = NoCsv
        , period = DateRangePicker.setValue (Just ( asked.from, asked.to )) model.period
        , choice = Select.setValue (Just (Maybe.withDefault "" asked.choice)) model.choice
      }
    , Cmd.batch
        [ Reports.fetch report.name (parameters report asked) report.decoder (Got asked)
        , Nav.replaceUrl key ("#/reports/" ++ report.name ++ Builder.toQuery (queryOf report asked))
        ]
    )


update : Nav.Key -> Report data -> Msg data -> Model data -> ( Model data, Cmd (Msg data) )
update key report msg model =
    case msg of
        PeriodMsg inner ->
            let
                ( period, cmd ) =
                    DateRangePicker.update inner model.period

                next =
                    { model | period = period }
            in
            case ( DateRangePicker.value period, model.asked ) of
                ( Just ( from, to ), Just asked ) ->
                    if ( from, to ) == ( asked.from, asked.to ) then
                        ( next, Cmd.map PeriodMsg cmd )

                    else
                        ask key report { asked | from = from, to = to } next |> also (Cmd.map PeriodMsg cmd)

                _ ->
                    ( next, Cmd.map PeriodMsg cmd )

        ChoiceMsg inner ->
            let
                ( choice, cmd ) =
                    Select.update inner model.choice

                next =
                    { model | choice = choice }

                chosen =
                    Select.value choice |> Maybe.andThen filled
            in
            case model.asked of
                Just asked ->
                    if chosen == asked.choice then
                        ( next, Cmd.map ChoiceMsg cmd )

                    else
                        ask key report { asked | choice = chosen } next |> also (Cmd.map ChoiceMsg cmd)

                Nothing ->
                    ( next, Cmd.map ChoiceMsg cmd )

        TableMsg inner ->
            Table.update inner model.table |> Tuple.mapBoth (\table -> { model | table = table }) (Cmd.map TableMsg)

        Got asked result ->
            if model.asked /= Just asked then
                ( model, Cmd.none )

            else
                ( { model
                    | answer = Remote.settle model.answer (Result.mapError Api.toProblem result)
                    , rangeError =
                        case result of
                            Err failure ->
                                List.filterMap (\name -> Dict.get name failure.fields) [ "from", "to" ] |> List.head

                            Ok _ ->
                                Nothing
                  }
                , Cmd.none
                )

        Retry ->
            case model.asked of
                Just asked ->
                    ask key report asked model

                Nothing ->
                    ( model, Cmd.none )

        ExportCsv ->
            case model.asked of
                Just asked ->
                    ( { model | csv = Preparing }
                    , Api.Csv.get (GotCsv asked) (Builder.relative [ "api", "reports", report.name ++ ".csv" ] (queryOf report asked))
                    )

                Nothing ->
                    ( model, Cmd.none )

        GotCsv asked result ->
            if model.asked /= Just asked then
                ( model, Cmd.none )

            else
                ( { model | csv = Result.map Ready result |> Result.withDefault CsvFailed }, Cmd.none )


also : Cmd msg -> ( model, Cmd msg ) -> ( model, Cmd msg )
also more ( model, cmd ) =
    ( model, Cmd.batch [ more, cmd ] )


{-| The page: `choices` are the options of the choice once the report is here, `all` the one for none.
-}
view :
    Context
    -> Report data
    ->
        { title : String
        , subtitle : String
        , choice : String
        , all : String
        , choices : data -> List ( String, String )
        , csvLink : String
        , body : data -> List (Html (Msg data))
        }
    -> Model data
    -> Html (Msg data)
view ctx report texts model =
    let
        l =
            Context.locale ctx

        known =
            Remote.toMaybe model.answer |> Maybe.map texts.choices |> Maybe.withDefault []

        asked =
            model.asked |> Maybe.andThen .choice

        -- What the address asks for has a name of its own until the report brings the names.
        options =
            Select.option "" texts.all
                :: List.map (\( value, name ) -> Select.option value name) known
                ++ (case asked of
                        Just value ->
                            if List.any (Tuple.first >> (==) value) known then
                                []

                            else
                                [ Select.option value value ]

                        Nothing ->
                            []
                   )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title texts.title
            , PageHeader.subtitle texts.subtitle
            , PageHeader.actions
                (if List.member "export.csv" ctx.permissions then
                    [ csvControl ctx report texts.csvLink model.csv ]

                 else
                    []
                )
            ]
        , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignStart ]
            [ DateRangePicker.view PeriodMsg
                [ DateRangePicker.label (Copy.period l), DateRangePicker.maxRangeDays 366, DateRangePicker.errorMaybe model.rangeError, DateRangePicker.settings ctx.settings ]
                model.period
            , Select.view ChoiceMsg [ Select.label texts.choice, Select.options options, Select.settings ctx.settings ] model.choice
            ]
        , Layout.stack [ Layout.gap 4 ]
            (if model.rangeError /= Nothing then
                []

             else
                RemoteView.view
                    [ RemoteView.id (report.name ++ "-report")
                    , RemoteView.onRetry Retry
                    , RemoteView.emptyState [ EmptyState.title texts.title ]
                    , RemoteView.settings ctx.settings
                    ]
                    model.answer
                    texts.body
            )
        ]


csvControl : Context -> Report data -> String -> Csv -> Html (Msg data)
csvControl ctx report link csv =
    let
        l =
            Context.locale ctx

        button text =
            Button.view [ Button.id (report.name ++ "-report-export"), Button.icon Icon.download, Button.onClick ExportCsv, Button.disabled (csv == Preparing), Button.settings ctx.settings ] text
    in
    case csv of
        Ready text ->
            Link.view [ Link.icon Icon.download, Link.settings ctx.settings ] (Link.download { fileName = report.name ++ ".csv", mimeType = "text/csv", content = text }) link

        Preparing ->
            button (Copy.Events.csvPreparing l)

        CsvFailed ->
            button (Copy.Events.csvFailed l)

        NoCsv ->
            button (Copy.Events.exportCsv l)
