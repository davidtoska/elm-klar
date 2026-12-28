module Page.EmployeeHistory exposing (Model, Msg, init, update, view)

{-| History and compare (screen 9).

  - "As of": a date that asks the server for the record as it was then; a banner names
    the date and "Back to today" clears it.
  - The field timeline (`Timeline`): a click shows what the change was as a `Diff`.
  - Compare: tick two to four job records in the table and read them side by side
    (`Compare`, "only differences"). A fifth tick is refused with a message.

-}

import Api exposing (Page)
import Api.Employee exposing (Detail, HistoryEntry, JobRecord, Records)
import Context exposing (Context, Out(..))
import Copy.Employee as C
import Copy.Labels as Labels
import Copy.Leave as L
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Compare as Compare
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Route
import Ui
import Ui.Change


type alias Model =
    { id : Int
    , wanted : Maybe Int
    , detail : Remote Detail
    , asOf : Remote Detail
    , asOfDate : Maybe Date.Date
    , picker : DatePicker.State
    , records : Remote Records
    , history : Remote (Page HistoryEntry)
    , table : Table.State Int
    , onlyDifferences : Bool
    , picked : Maybe HistoryEntry
    }


type Msg
    = GotDetail (Result Remote.Problem Detail)
    | GotAsOf (Result Remote.Problem Detail)
    | GotRecords (Result Remote.Problem Records)
    | GotHistory (Result Remote.Problem (Page HistoryEntry))
    | PickerMsg DatePicker.Msg
    | BackToToday
    | TableMsg Table.Msg
    | OnlyDifferences Bool
    | Pick HistoryEntry
    | Retry


path : Int -> String
path id =
    "/api/employees/" ++ String.fromInt id


{-| The page was opened at an address: `?record=<history id>` is the change the timeline
shows once the history has loaded.
-}
init : Context -> Int -> String -> ( Model, Cmd Msg )
init ctx id query =
    ( { id = id
      , wanted = recordOf query
      , detail = Remote.Loading
      , asOf = Remote.NotAsked
      , asOfDate = Nothing
      , picker = DatePicker.init "history-as-of"
      , records = Remote.Loading
      , history = Remote.Loading
      , table = Table.init "history-records"
      , onlyDifferences = False
      , picked = Nothing
      }
    , loadAll ctx id
    )


recordOf : String -> Maybe Int
recordOf query =
    String.split "&" query
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ "record", value ] ->
                        String.toInt value

                    _ ->
                        Nothing
            )
        |> List.head


loadAll : Context -> Int -> Cmd Msg
loadAll ctx id =
    Cmd.batch
        [ Api.get (Ui.lang ctx) (path id) Api.Employee.detailDecoder GotDetail
        , Api.get (Ui.lang ctx) (path id ++ "/records") Api.Employee.recordsDecoder GotRecords
        , Api.get (Ui.lang ctx) (path id ++ "/history?pageSize=100") Api.Employee.historyPageDecoder GotHistory
        ]


maxCompared : Int
maxCompared =
    4


ended : Result Remote.Problem a -> List Out
ended result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail result }, Cmd.none, ended result )

        GotAsOf result ->
            ( { model | asOf = Remote.settle model.asOf result }, Cmd.none, ended result )

        GotRecords result ->
            ( { model | records = Remote.settle model.records result }, Cmd.none, ended result )

        GotHistory result ->
            let
                history =
                    Remote.settle model.history result

                fromAddress =
                    Maybe.map2 (\id page -> List.filter (\h -> h.id == id) page.items |> List.head) model.wanted (Remote.toMaybe history)
                        |> Maybe.andThen identity
            in
            ( { model | history = history, picked = fromAddress }, Cmd.none, ended result )

        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    DatePicker.update inner model.picker

                date =
                    DatePicker.value picker
            in
            if date /= model.asOfDate then
                ( { model | picker = picker, asOfDate = date, asOf = Maybe.map (\_ -> Remote.Loading) date |> Maybe.withDefault Remote.NotAsked }
                , Cmd.batch
                    [ Cmd.map PickerMsg cmd
                    , case date of
                        Just d ->
                            Api.get (Ui.lang ctx) (path model.id ++ "?asOf=" ++ Date.toIso d) Api.Employee.detailDecoder GotAsOf

                        Nothing ->
                            Cmd.none
                    ]
                , []
                )

            else
                ( { model | picker = picker }, Cmd.map PickerMsg cmd, [] )

        BackToToday ->
            ( { model | picker = DatePicker.clear model.picker, asOfDate = Nothing, asOf = Remote.NotAsked }, Cmd.none, [] )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, [] )

        OnlyDifferences on ->
            ( { model | onlyDifferences = on }, Cmd.none, [] )

        Pick entry ->
            ( { model | picked = Just entry, wanted = Just entry.id }, Cmd.none, [ ReplaceQuery ("record=" ++ String.fromInt entry.id) ] )

        Retry ->
            ( { model | detail = Remote.Loading, records = Remote.Loading, history = Remote.Loading }, loadAll ctx model.id, [] )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    let
        name =
            Remote.toMaybe model.detail |> Maybe.map (\d -> d.employee.firstName ++ " " ++ d.employee.lastName) |> Maybe.withDefault ""
    in
    Layout.stack [ Layout.gap 6 ]
        (PageHeader.view
            [ PageHeader.title (Ui.pick ctx "Historikk" "History")
            , PageHeader.subtitle name
            , PageHeader.backLink { href = Route.toPath (Route.Employee model.id), label = Ui.pick ctx "Tilbake til ansatt" "Back to employee" }
            ]
            :: RemoteView.view [ RemoteView.id "employee-history", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.detail
                (\detail -> [ asOfCard ctx model, timelineCard ctx detail model, compareCard ctx model ])
        )


asOfCard : Context -> Model -> Html Msg
asOfCard ctx model =
    Card.view [ Card.title (Ui.pick ctx "Se som på en dato" "As of a date") ]
        [ Layout.stack [ Layout.gap 3 ]
            ([ DatePicker.view PickerMsg [ DatePicker.label (Ui.pick ctx "Som på" "As of"), DatePicker.settings ctx.settings ] model.picker ]
                ++ (case model.asOfDate of
                        Nothing ->
                            []

                        Just date ->
                            [ Alert.view
                                [ Alert.tone Theme.Info
                                , Alert.polite
                                , Alert.settings ctx.settings
                                , Alert.actions
                                    [ Button.view [ Button.secondary, Button.small, Button.id "back-to-today", Button.onClick BackToToday, Button.settings ctx.settings ]
                                        (Ui.pick ctx "Tilbake til i dag" "Back to today")
                                    ]
                                ]
                                (Ui.pick ctx ("Viser posten slik den var " ++ L.date (Ui.lang ctx) (Date.toIso date) ++ ".") ("Showing the record as it was on " ++ L.date (Ui.lang ctx) (Date.toIso date) ++ "."))
                            , RemoteView.view [ RemoteView.id "as-of", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                                model.asOf
                                (\d -> [ asOfFacts ctx d ])
                                |> Layout.stack [ Layout.gap 2 ]
                            ]
                   )
            )
        ]


asOfFacts : Context -> Detail -> Html Msg
asOfFacts ctx d =
    let
        e =
            d.employee
    in
    DescriptionList.view [ DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (Ui.pick ctx "Stilling" "Job title") e.title
        , DescriptionList.text (Ui.pick ctx "Avdeling" "Department") e.departmentName
        , DescriptionList.text (Ui.pick ctx "Leder" "Manager") e.managerName
        , DescriptionList.text (Ui.pick ctx "Nivå" "Level") (String.fromInt e.level)
        ]


timelineCard : Context -> Detail -> Model -> Html Msg
timelineCard ctx detail model =
    let
        text h value =
            if value == "" then
                Ui.pick ctx "Ikke satt" "Not set"

            else
                Ui.Change.value ctx (Maybe.withDefault "" detail.currency) h.field value

        -- "Created" has nothing before it: only what it was made as is said.
        change h =
            if h.field == "created" then
                text h h.new

            else
                text h h.old ++ " → " ++ text h h.new

        event h =
            Timeline.event (String.fromInt h.id) h.at (Labels.field (Ui.lang ctx) h.field ++ ": " ++ change h)
                |> Timeline.withAuthor h.actor
                |> Timeline.withOnClick (Pick h)
    in
    Card.view [ Card.title (Ui.pick ctx "Endringer" "Changes") ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Timeline.viewRemote
                [ Timeline.id "history-timeline"
                , Timeline.ariaLabel (Ui.pick ctx "Endringer" "Changes")
                , Timeline.onRetry Retry
                , Timeline.emptyTitle (Ui.pick ctx "Ingen endringer ennå" "No changes yet")
                , Timeline.settings ctx.settings
                ]
                (Remote.map (\p -> List.map event p.items) model.history)
            , case model.picked of
                Nothing ->
                    Text.muted (Ui.pick ctx "Velg en endring for å se hva som ble endret." "Choose a change to see what was changed.")

                Just h ->
                    Diff.viewStatic [ Diff.ariaLabel (Ui.pick ctx "Valgt endring" "Chosen change"), Diff.settings ctx.settings ]
                        (Diff.fields
                            [ { label = Labels.field (Ui.lang ctx) h.field
                              , before =
                                    if h.field == "created" then
                                        Nothing

                                    else
                                        Just (text h h.old)
                              , after = Just (text h h.new)
                              }
                            ]
                        )
            ]
        ]


compareCard : Context -> Model -> Html Msg
compareCard ctx model =
    let
        title =
            Ui.pick ctx "Sammenlign poster" "Compare records"

        chosen records =
            let
                ids =
                    Table.selectedIds Ids.int model.table
            in
            List.filter (\r -> List.member r.id ids) records
    in
    Card.view [ Card.title title ]
        (case Remote.map .job model.records of
            Remote.Loaded Nothing ->
                [ Text.muted (Ui.pick ctx "Du har ikke tilgang til stillingspostene." "You may not see the job records.") ]

            remote ->
                [ Layout.stack [ Layout.gap 3 ]
                    ([ Table.view TableMsg
                        [ Table.rowId Ids.int .id
                        , Table.rowLabel (.effectiveFrom >> Ui.day ctx)
                        , Table.maxSelection maxCompared
                        , Table.remote (Remote.map (Maybe.withDefault []) remote)
                        , Table.columns
                            [ Table.text (Table.columnId "from") (Ui.pick ctx "Fra" "From") .effectiveFrom [ Table.cell (\r -> Html.text (Ui.day ctx r.effectiveFrom)), Table.width 120 ]
                            , Table.text (Table.columnId "title") (Ui.pick ctx "Stilling" "Job title") .title []
                            , Table.text (Table.columnId "department") (Ui.pick ctx "Avdeling" "Department") .departmentName []
                            , Table.text (Table.columnId "state") (Ui.pick ctx "Status" "State") (\r -> C.recordState r.state (Ui.lang ctx)) []
                            ]
                        , Table.settings ctx.settings
                        , Table.onRetry Retry
                        , Table.ariaLabel (Ui.pick ctx "Stillingsposter å sammenligne" "Job records to compare")
                        , Table.emptyState [ EmptyState.title (Ui.pick ctx "Ingen poster" "No records") ]
                        ]
                        model.table
                     ]
                        ++ [ case Remote.toMaybe remote |> Maybe.map (Maybe.withDefault [] >> chosen) of
                                Just rows ->
                                    if List.length rows >= 2 then
                                        compare ctx model rows

                                    else
                                        Text.muted (Ui.pick ctx "Velg to til fire poster for å sammenligne dem." "Tick two to four records to compare them.")

                                Nothing ->
                                    Html.text ""
                           ]
                    )
                ]
        )


compare : Context -> Model -> List JobRecord -> Html Msg
compare ctx model rows =
    Compare.view
        [ Compare.id "compare-records"
        , Compare.onlyDifferences model.onlyDifferences
        , Compare.onOnlyDifferences OnlyDifferences
        , Compare.settings ctx.settings
        ]
        { ariaLabel = Ui.pick ctx "Sammenligning av poster" "Record comparison"
        , ids = Ids.int
        , id = .id
        , header = \r -> Html.text (L.date (Ui.lang ctx) r.effectiveFrom)
        , fields =
            [ Compare.text (Ui.pick ctx "Stilling" "Job title") .title
            , Compare.text (Ui.pick ctx "Avdeling" "Department") .departmentName
            , Compare.text (Ui.pick ctx "Leder" "Manager") .managerName
            , Compare.text (Ui.pick ctx "Sted" "Location") .location
            , Compare.text (Ui.pick ctx "Nivå" "Level") (.level >> String.fromInt)
            , Compare.text (Ui.pick ctx "Stillingsprosent" "FTE %") (.ftePercent >> String.fromInt)
            , Compare.text (Ui.pick ctx "Årsak" "Reason") (.reason >> Labels.reasonLabel (Ui.lang ctx))
            ]
        }
        rows
