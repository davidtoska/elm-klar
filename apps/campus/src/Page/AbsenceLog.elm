module Page.AbsenceLog exposing (Model, Msg, enter, init, overlays, refresh, update, view)

{-| Screen 17, the absence log: the marks that are not "present" in a required range (at most 92
days, the last 14 by default), filters in the address, saved views, and one bulk action for the
office, "Mark excused" with a reason, on the selection or on everything that matches. The server
counts what would change before the confirmation; over 500 rows the dialog asks the person to
type a word, over 5 000 the page asks them to narrow the filter.
-}

import Api
import Api.AbsenceLog as Log exposing (LogRow)
import Api.People exposing (Group)
import Api.Views
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes as Attributes
import Json.Decode as Decode
import Json.Encode as Encode
import Klar
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.DateRangePicker as DateRangePicker
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.Table as Table
import Page.AbsenceLogColumns as Columns
import Page.AbsenceLogParts as Parts
import Page.ListKit as ListKit
import Page.LogFilters as Filters exposing (Filters)
import Page.LogSections as LogSections
import Page.TimetableLesson exposing (text)
import Plural
import Route
import RouteTitle
import Ui exposing (Effect(..))
import Url.Builder


type alias Model =
    { list : ServerList.State Int LogRow
    , filters : Filters
    , range : DateRangePicker.State
    , groups : Remote (List Group)
    , groupSelect : Select.State Int
    , sectionSelect : Select.State Int
    , sections : Remote (List (Select.Option Int))
    , sectionTyped : String
    , sectionName : String
    , views : SavedViews.State
    , viewsAsked : Bool
    , reason : String
    , reasonMissing : Bool
    , pending : Maybe Pending
    , confirm : ConfirmDialog.State
    , counter : Int
    }


type alias Pending =
    { count : Int
    , target : Target
    , note : String
    }


type Target
    = Picked (List Int)
    | Matching { filters : Filters, search : String, except : List Int }


type Msg
    = ListMsg (ServerList.Msg LogRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer LogRow))
    | RetrySections
    | GotGroups (Result Api.Failure (List Group))
    | RetryGroups
    | RangeMsg DateRangePicker.Msg
    | StatusChosen String
    | YearChosen String
    | NoNoticeChosen Bool
    | GroupMsg (Select.Msg Int)
    | SectionMsg (Select.Msg Int)
    | GotSections String (Result Api.Failure (List (Select.Option Int)))
    | GotSectionName Int (Result Api.Failure (Select.Option Int))
    | ClearFilters
    | ViewsMsg SavedViews.Msg
    | GotViews (Result Api.Failure (Maybe (List SavedViews.SavedView)))
    | ViewsSaved (Result Api.Failure (Maybe (List SavedViews.SavedView)))
    | ReasonInput String
    | ReasonFocused
    | Ask
    | GotCount Target (Result Api.Failure ( Int, Int ))
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed
    | CancelExcuse
    | Excused (Result Api.Failure ( Int, Int ))
    | Refresh


init : Model
init =
    { list = (ServerList.init "absence-log" []).state |> ServerList.setParamNames Filters.names
    , filters = Filters.defaults "" ""
    , range = DateRangePicker.init "log-range"
    , groups = Remote.Loading
    , groupSelect = Select.init "log-group"
    , sectionSelect = Select.init "log-section"
    , sections = Remote.Loaded []
    , sectionTyped = ""
    , sectionName = ""
    , views = SavedViews.init "log-views"
    , viewsAsked = False
    , reason = ""
    , reasonMissing = False
    , pending = Nothing
    , confirm = ConfirmDialog.init "log-excuse-dialog"
    , counter = 0
    }


{-| The last 14 days, in school time.
-}
defaultRange : Context -> Filters
defaultRange context =
    case Settings.today context.settings of
        Just today ->
            Filters.defaults (Date.toIso (Date.addDays -13 today)) (Date.toIso today)

        Nothing ->
            Filters.defaults "2000-01-03" "2000-01-14"


rangeLimits : Context -> List (DateRangePicker.Attribute msg)
rangeLimits context =
    List.filterMap identity
        [ Just (DateRangePicker.settings context.settings)
        , Maybe.map DateRangePicker.max (Settings.today context.settings)
        , Just (DateRangePicker.maxRangeDays 92)
        ]


loadGroups : Context -> Cmd Msg
loadGroups context =
    Ui.get context.settings "/api/groups" Api.People.groupsDecoder GotGroups


{-| The route was entered, or its address changed.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        wanted =
            Filters.fromQuery (defaultRange context) query

        range =
            case ( Date.fromIso wanted.from, Date.fromIso wanted.to ) of
                ( Just a, Just b ) ->
                    DateRangePicker.setValue (Just ( a, b )) model.range

                _ ->
                    model.range

        wantedSection =
            String.toInt wanted.section

        sectionKnown =
            Select.value model.sectionSelect == wantedSection

        synced =
            { model
                | filters = wanted
                , range = range
                , groupSelect = Select.setValue (String.toInt wanted.group) model.groupSelect
                , sectionSelect =
                    if sectionKnown || wantedSection /= Nothing then
                        model.sectionSelect

                    else
                        Select.clear model.sectionSelect
                , sectionName =
                    if wantedSection == Nothing then
                        ""

                    else
                        model.sectionName
            }

        ( next, cmd, effect ) =
            follow context synced (ListKit.enter Filters.names (Filters.params wanted) query model.list)
    in
    ( { next | viewsAsked = True }
    , Cmd.batch
        [ cmd
        , loadGroups context
        , case wantedSection of
            Just id ->
                if sectionKnown then
                    Cmd.none

                else
                    LogSections.lookup context id (GotSectionName id)

            Nothing ->
                if model.viewsAsked then
                    Cmd.none

                else
                    LogSections.search context "" (GotSections "")
        , if model.viewsAsked then
            Cmd.none

          else
            Api.Views.getViews (Context.language context.settings) "absence-log" GotViews
        ]
    , effect
    )


{-| The message that reads the page again, when a bulk change was undone from its toast.
-}
refresh : Msg
refresh =
    Refresh


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        GotGroups result ->
            Ui.settle model.groups result |> (\( groups, effect ) -> ( { model | groups = groups }, Cmd.none, effect ))

        RetryGroups ->
            ( { model | groups = Remote.refresh model.groups }, loadGroups context, NoEffect )

        RangeMsg inner ->
            let
                ( range, cmd ) =
                    DateRangePicker.update inner model.range

                f =
                    model.filters
            in
            case DateRangePicker.value range of
                Just ( a, b ) ->
                    if Date.toIso a /= f.from || Date.toIso b /= f.to then
                        let
                            ( next, _, effect ) =
                                toAddress { model | range = range, filters = { f | from = Date.toIso a, to = Date.toIso b } }
                        in
                        ( next, Cmd.map RangeMsg cmd, effect )

                    else
                        ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )

                Nothing ->
                    ( { model | range = range }, Cmd.map RangeMsg cmd, NoEffect )

        StatusChosen status ->
            toAddress { model | filters = (\f -> { f | status = status }) model.filters }

        YearChosen year ->
            toAddress { model | filters = (\f -> { f | year = year }) model.filters }

        NoNoticeChosen on ->
            toAddress
                { model
                    | filters =
                        (\f ->
                            { f
                                | noNotice =
                                    if on then
                                        "true"

                                    else
                                        ""
                            }
                        )
                            model.filters
                }

        GroupMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.groupSelect

                group =
                    Select.value select |> Maybe.map String.fromInt |> Maybe.withDefault ""

                moved =
                    { model | groupSelect = select, filters = (\f -> { f | group = group }) model.filters }
            in
            if moved.filters /= model.filters then
                let
                    ( next, _, effect ) =
                        toAddress moved
                in
                ( next, Cmd.map GroupMsg cmd, effect )

            else
                ( moved, Cmd.map GroupMsg cmd, NoEffect )

        SectionMsg inner ->
            let
                ( select, cmd ) =
                    Select.update inner model.sectionSelect

                typed =
                    Select.query select

                section =
                    Select.value select |> Maybe.map String.fromInt |> Maybe.withDefault ""

                f =
                    model.filters

                named =
                    case ( Select.value select, model.sections ) of
                        ( Just id, Remote.Loaded options ) ->
                            options |> List.filter (\o -> Select.optionValue o == id) |> List.head |> Maybe.map Select.optionLabel |> Maybe.withDefault model.sectionName

                        _ ->
                            model.sectionName

                moved =
                    { model | sectionSelect = select, sectionName = named, filters = { f | section = section } }
            in
            if section /= f.section then
                let
                    ( next, _, effect ) =
                        toAddress moved
                in
                ( next, Cmd.map SectionMsg cmd, effect )

            else if typed /= model.sectionTyped then
                ( { moved | sectionTyped = typed, sections = Remote.refresh model.sections }
                , Cmd.batch [ Cmd.map SectionMsg cmd, LogSections.search context typed (GotSections typed) ]
                , NoEffect
                )

            else
                ( moved, Cmd.map SectionMsg cmd, NoEffect )

        GotSections typed result ->
            if typed /= model.sectionTyped then
                ( model, Cmd.none, NoEffect )

            else
                Ui.settle model.sections result |> (\( sections, effect ) -> ( { model | sections = sections }, Cmd.none, effect ))

        RetrySections ->
            ( { model | sections = Remote.refresh model.sections }, LogSections.search context model.sectionTyped (GotSections model.sectionTyped), NoEffect )

        GotSectionName id (Ok option) ->
            if String.fromInt id == model.filters.section then
                ( { model | sectionSelect = Select.setOption option model.sectionSelect, sectionName = Select.optionLabel option }, Cmd.none, NoEffect )

            else
                ( model, Cmd.none, NoEffect )

        GotSectionName _ (Err failure) ->
            ( model, Cmd.none, unauthorizedOn failure )

        ClearFilters ->
            let
                f =
                    model.filters
            in
            toAddress { model | filters = Filters.defaults f.from f.to, groupSelect = Select.clear model.groupSelect, sectionSelect = Select.clear model.sectionSelect, sectionName = "" }

        ViewsMsg inner ->
            let
                ( views, cmd ) =
                    SavedViews.update inner model.views

                moved =
                    { model | views = views }

                save =
                    if SavedViews.views views /= SavedViews.views model.views then
                        saveViews context moved

                    else
                        Cmd.none
            in
            if SavedViews.revision views /= SavedViews.revision model.views then
                let
                    filters =
                        SavedViews.active views
                            |> Maybe.map .rule
                            |> Maybe.withDefault Rule.emptyGroup
                            |> (\rule -> Filters.fromRule (Settings.locale context.settings) (Remote.withDefault [] model.groups) rule model.filters)

                    ( next, _, effect ) =
                        toAddress { moved | filters = filters, groupSelect = Select.setValue (String.toInt filters.group) model.groupSelect }
                in
                ( next, Cmd.batch [ Cmd.map ViewsMsg cmd, save ], effect )

            else
                ( moved, Cmd.batch [ Cmd.map ViewsMsg cmd, save ], NoEffect )

        GotViews result ->
            let
                stored =
                    case result of
                        Ok (Just views) ->
                            views

                        _ ->
                            Filters.seededViews (Settings.locale context.settings)
            in
            ( { model | views = SavedViews.setViews stored model.views }, Cmd.none, resultEffect result )

        ViewsSaved result ->
            ( model, Cmd.none, resultEffect result )

        ReasonInput reason ->
            ( { model | reason = reason, reasonMissing = False }, Cmd.none, NoEffect )

        ReasonFocused ->
            ( model, Cmd.none, NoEffect )

        Ask ->
            if String.isEmpty (String.trim model.reason) then
                ( { model | reasonMissing = True }, Klar.focus "log-reason" ReasonFocused, NoEffect )

            else
                case ServerList.target Ids.int model.list of
                    Nothing ->
                        ( model, Cmd.none, NoEffect )

                    Just (ServerList.Picked ids) ->
                        askCount context (Picked ids) model

                    Just (ServerList.Matching { query, except }) ->
                        askCount context (Matching { filters = model.filters, search = String.trim query.search, except = except }) model

        GotCount target (Ok ( count, limit )) ->
            let
                locale =
                    Settings.locale context.settings
            in
            if count == 0 then
                ( model, Cmd.none, Caution (text locale "Fravær" "Absence") (text locale "Ingen fravær eller forsentkomminger å endre." "No absent or late marks to change.") )

            else if count > limit then
                ( model
                , Cmd.none
                , Caution (text locale "Fravær" "Absence")
                    (Plural.count locale count { nb = ( "rad", "rader" ), en = ( "row", "rows" ) } ++ text locale " treffer. Snevre inn filteret til høyst " " match. Narrow the filter to at most " ++ String.fromInt limit ++ ".")
                )

            else
                let
                    note =
                        case target of
                            Matching m ->
                                text locale "Alt som treffer: " "Everything that matches: " ++ Filters.describe locale (Remote.withDefault [] model.groups) model.sectionName m.filters

                            Picked _ ->
                                ""

                    ( confirm, cmd ) =
                        ConfirmDialog.open "log-excuse" model.confirm
                in
                ( { model | confirm = confirm, pending = Just { count = count, target = target, note = note } }, Cmd.map ConfirmMsg cmd, NoEffect )

        GotCount _ (Err failure) ->
            ( model, Cmd.none, failed context failure )

        ConfirmMsg inner ->
            let
                ( confirm, cmd ) =
                    ConfirmDialog.update inner model.confirm
            in
            ( { model | confirm = confirm }, Cmd.map ConfirmMsg cmd, NoEffect )

        Confirmed ->
            case model.pending of
                Just pending ->
                    ( { model | confirm = ConfirmDialog.setBusy model.confirm, counter = model.counter + 1 }
                    , Api.request
                        { language = Context.language context.settings
                        , method = "POST"
                        , path = "/api/attendance/log/excuse"
                        , key = "campus-" ++ context.keySeed ++ "-excuse" ++ String.fromInt model.counter
                        , body = Just (Encode.object (( "reason", Encode.string (String.trim model.reason) ) :: targetFields pending.target))
                        , decoder = Decode.map2 Tuple.pair Api.Views.countDecoder (Decode.field "batchId" Decode.int)
                        , toMsg = Excused
                        }
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        CancelExcuse ->
            if ConfirmDialog.isBusy model.confirm then
                ( model, Cmd.none, NoEffect )

            else
                closeConfirm model

        Refresh ->
            follow context model (ServerList.refresh model.list)

        Excused (Ok ( count, batch )) ->
            let
                ( closed, closeCmd, _ ) =
                    closeConfirm model

                cleared =
                    ServerList.mapTable Table.clearSelection closed.list

                ( next, cmd, _ ) =
                    follow context { closed | reason = "" } (ServerList.refresh cleared.state)

                locale =
                    Settings.locale context.settings
            in
            ( next
            , Cmd.batch [ closeCmd, cmd ]
            , UndoNotice (text locale "Endringen er lagret" "Change saved")
                (Plural.count locale count { nb = ( "fravær markert som dokumentert.", "fravær markert som dokumentert." ), en = ( "absence marked as excused.", "absences marked as excused." ) })
                batch
            )

        Excused (Err failure) ->
            ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm }, Cmd.none, unauthorizedOn failure )


askCount : Context -> Target -> Model -> ( Model, Cmd Msg, Effect )
askCount context target model =
    ( model
    , Api.request
        { language = Context.language context.settings
        , method = "POST"
        , path = "/api/attendance/log/excuse/count"
        , key = ""
        , body = Just (Encode.object (targetFields target))
        , decoder = Log.countDecoder
        , toMsg = GotCount target
        }
    , NoEffect
    )


targetFields : Target -> List ( String, Encode.Value )
targetFields target =
    case target of
        Picked ids ->
            [ ( "ids", Encode.list Encode.int ids ) ]

        Matching m ->
            [ ( "query"
              , Encode.object
                    (List.map (\( name, value ) -> ( name, Encode.string value )) (Filters.params m.filters ++ [ ( "q", m.search ) ] |> List.filter (\( _, v ) -> v /= "")))
              )
            , ( "except", Encode.list Encode.int m.except )
            ]


closeConfirm : Model -> ( Model, Cmd Msg, Effect )
closeConfirm model =
    let
        ( confirm, cmd ) =
            ConfirmDialog.close model.confirm
    in
    ( { model | confirm = confirm, pending = Nothing }, Cmd.map ConfirmMsg cmd, NoEffect )


unauthorizedOn : Api.Failure -> Effect
unauthorizedOn failure =
    if failure.status == 401 then
        Unauthorized

    else
        NoEffect


resultEffect : Result Api.Failure a -> Effect
resultEffect result =
    case result of
        Err failure ->
            unauthorizedOn failure

        Ok _ ->
            NoEffect


failed : Context -> Api.Failure -> Effect
failed context failure =
    if failure.status == 401 then
        Unauthorized

    else
        Caution (text (Settings.locale context.settings) "Kunne ikke telle" "Could not count") (Api.reason (Settings.locale context.settings) failure)


saveViews : Context -> Model -> Cmd Msg
saveViews context model =
    Api.Views.putViews (Context.language context.settings)
        ("campus-" ++ context.keySeed ++ "-logviews" ++ String.fromInt model.counter)
        "absence-log"
        (SavedViews.views model.views)
        ViewsSaved


toAddress : Model -> ( Model, Cmd Msg, Effect )
toAddress wanted =
    ( wanted
    , Cmd.none
    , GoTo (Route.href Route.AbsenceLog ++ Url.Builder.toQuery (List.map (\( n, v ) -> Url.Builder.string n v) (Filters.params wanted.filters)))
    )


follow : Context -> Model -> ServerList.Step Int LogRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "attendance/log"
                , route = Route.AbsenceLog
                , params = []
                , decoder = Log.logRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state }, cmd, effect )


{-| The confirmation of the bulk excuse, for the shell's overlays.
-}
overlays : Settings.Settings -> Model -> List (Overlay Msg)
overlays settings model =
    Parts.confirmation settings
        { count = model.pending |> Maybe.map .count |> Maybe.withDefault 0
        , note = model.pending |> Maybe.map .note |> Maybe.withDefault ""
        , reason = model.reason
        , state = model.confirm
        , toMsg = ConfirmMsg
        , onConfirm = Confirmed
        , onCancel = CancelExcuse
        }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tx nb en =
            text locale nb en

        f =
            model.filters

        office =
            Context.can context "attendance.amend"

        narrowed =
            f.status /= "" || f.year /= "" || f.group /= "" || f.section /= "" || f.noNotice /= ""

        exportLink =
            Html.a
                [ Attributes.href (Api.exportUrl "attendance/log/export.csv" (Filters.params f) (ServerList.query model.list))
                , Attributes.download ""
                , Attributes.id "log-export"
                ]
                [ Html.text (tx "Eksporter alle (CSV)" "Export all (CSV)") ]
    in
    ListKit.frame
        { title = RouteTitle.title locale Route.AbsenceLog
        , intro = tx "Fravær og forsentkomminger i en periode på høyst 92 dager." "Absent and late marks in a period of at most 92 days."
        , actions = [ exportLink ]
        }
        (Layout.stack [ Layout.gap 3 ]
            [ Layout.row [ Layout.gap 4, Layout.wrap, Layout.alignEnd ]
                [ DateRangePicker.view RangeMsg (DateRangePicker.label (tx "Periode" "Period") :: rangeLimits context) model.range
                , SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (tx "Status" "Status")
                    , SegmentedControl.id "log-status"
                    , SegmentedControl.options
                        (SegmentedControl.option "" (tx "Ikke til stede" "Not present")
                            :: List.map (\s -> SegmentedControl.option s (Columns.statusName settings s)) Filters.statuses
                        )
                    , SegmentedControl.selected f.status
                    , SegmentedControl.onChange StatusChosen
                    ]
                , SegmentedControl.view
                    [ SegmentedControl.settings settings
                    , SegmentedControl.label (tx "Trinn" "Year")
                    , SegmentedControl.id "log-year"
                    , SegmentedControl.options
                        (SegmentedControl.option "" (tx "Alle" "All")
                            :: List.map (\y -> SegmentedControl.option y y) Filters.years
                        )
                    , SegmentedControl.selected f.year
                    , SegmentedControl.onChange YearChosen
                    ]
                , Select.view GroupMsg
                    [ Select.label (tx "Klasse" "Group")
                    , Select.remote (Remote.map (List.map (\g -> Select.option g.id g.name)) model.groups)
                    , Select.onRetry RetryGroups
                    , Select.clearable
                    , Select.settings settings
                    ]
                    model.groupSelect
                , Select.view SectionMsg
                    [ Select.label (tx "Gruppe" "Section")
                    , Select.remote model.sections
                    , Select.onRetry RetrySections
                    , Select.serverSearch
                    , Select.searchPlaceholder (tx "Søk etter gruppe" "Search sections")
                    , Select.clearable
                    , Select.settings settings
                    ]
                    model.sectionSelect
                , Switch.view
                    [ Switch.id "log-no-notice"
                    , Switch.label (tx "Uten melding" "No notice")
                    , Switch.checked (f.noNotice == "true")
                    , Switch.onCheck NoNoticeChosen
                    , Switch.settings settings
                    ]
                , SavedViews.view ViewsMsg
                    [ SavedViews.currentRule (Filters.ruleOf f)
                    , SavedViews.label (tx "Lagrede visninger" "Saved views")
                    , SavedViews.settings settings
                    ]
                    model.views
                , if narrowed then
                    Button.view [ Button.secondary, Button.small, Button.id "log-clear", Button.onClick ClearFilters, Button.settings settings ] (tx "Nullstill filtre" "Clear filters")

                  else
                    Html.text ""
                ]
            , ServerList.viewTable ListMsg
                ([ Table.ariaLabel (tx "Fraværslogg" "Absence log")
                 , Table.settings settings
                 , Table.columns (Columns.columns settings)
                 , Table.rowId Ids.int .id
                 , Table.searchable
                 , Table.searchPlaceholder (tx "Søk etter elev" "Search by student")
                 , Table.pageSizes [ 25, 50, 100 ]
                 , Table.sortableColumns [ Table.columnId "date" ]
                 , Table.emptyState [ EmptyState.title (tx "Ingen fravær i perioden." "No absence in this period.") ]
                 ]
                    ++ (if office then
                            [ Table.selectable, Table.bulkActions (Parts.bulkButtons settings { reason = model.reason, missing = model.reasonMissing, onReason = ReasonInput, onAsk = Ask }) ]

                        else
                            []
                       )
                )
                model.list
            ]
        )
