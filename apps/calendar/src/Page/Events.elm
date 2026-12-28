module Page.Events exposing (Model, Msg, addressChanged, enter, init, overlays, update, view)

{-| The events list: every occurrence the person may read, searched, filtered, sorted
and paged by the server (`api/events`), with saved views and a CSV file.

This is the pattern for the app's lists, and the part to copy is small:

  - `ServerList.State String Row` is the whole list: the table, the filter bar, the saved
    views, the current page and the ticket of the latest question.
  - `follow` is the one place that turns a `ServerList.Step` into commands: it asks the
    server for what the step wants, writes the list into the address and stores the
    views when the step says so.
  - `Api.Events.fetch` is the one place that turns the list's request into an address,
    and the answer into rows.
  - `enter` is called when the page opens (and for every address of it): the first
    time it asks for the first page, later it asks again for the page on the screen.
  - `fieldsOf` holds the filters. The same fields draw the filter bar and read the
    rule back into the server's parameters.

-}

import Api
import Api.Events as Events exposing (Row)
import Api.Occurrences as Occurrences
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Events as Copy
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Rule as Rule
import Klar.SavedViews as SavedViews exposing (SavedView)
import Klar.ServerList as ServerList
import Klar.Table as Table
import Klar.Theme as Theme
import Links
import Page.Events.Cancel as Cancel
import Route
import Time


{-| The state of the CSV file next to the list: made on request, from the list as it is
then, and offered as a download link.
-}
type Csv
    = NoCsv
    | Preparing
    | Ready String
    | CsvFailed


{-| `views` is what is known of the saved views, `turn` the number of the latest question about them (read or
saved), of which only the answer counts, and `storing` that it is a save.
-}
type alias Model =
    { list : ServerList.State String Row
    , stored : List SavedView
    , views : Remote ()
    , turn : Int
    , storing : Bool
    , keys : KlarApi.Keys
    , csv : Csv
    , cancel : Cancel.Model
    }


type Msg
    = ListMsg (ServerList.Msg Row)
    | GotRows ServerList.Request (Result Problem (ServerList.Answer Row))
    | GotViews Int (Result Problem (List SavedView))
    | ViewsSaved Int (KlarApi.Reply ())
    | ReadViews
    | Refresh
    | ClearFilters
    | ExportCsv
    | GotCsv (Result Problem String)
    | AskCancel
    | CancelMsg Cancel.Msg


{-| The list before anyone is signed in: it asks for nothing until `enter`.
-}
init : String -> Model
init seed =
    { list = (ServerList.init "events" []).state
    , stored = []
    , views = Remote.NotAsked
    , turn = 0
    , storing = False
    , keys = KlarApi.keys (seed ++ "-events-views")
    , csv = NoCsv
    , cancel = Cancel.init seed
    }



-- THE FILTERS


{-| The filters, as the filter bar and the saved views know them. Every one is a choice,
so the server reads each with `Rule.valuesOf`.
-}
fieldsOf : Context -> List (Rule.Field Row)
fieldsOf ctx =
    let
        l =
            Context.locale ctx

        several name label choices get =
            Rule.choiceField name label choices get
                |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]

        one name label choices get =
            Rule.choiceField name label choices get
                |> Rule.withOperators [ Rule.Is ]

        yesNo is =
            if is then
                "yes"

            else
                "no"
    in
    [ several "response"
        (Copy.myReply l)
        (Copy.replyChoices l)
        (\row ->
            if row.occurrence.response == "" then
                "needsAction"

            else
                row.occurrence.response
        )
    , several "calendar"
        (Copy.calendarFilter l)
        (List.map (\entry -> { value = entry.id, label = entry.summary }) ctx.calendars)
        (\row -> row.occurrence.calendarId)
    , one "hasRoom" (Copy.hasRoom l) (Copy.yesNoChoices l ++ [ { value = "needed", label = Copy.roomNeeded l } ]) (\row -> yesNo row.occurrence.hasRoom)
    , one "repeats" (Copy.repeats l) (Copy.yesNoChoices l) (\row -> yesNo row.occurrence.recurring)
    , one "conflict" (Copy.conflict l) (Copy.yesNoChoices l) (\row -> yesNo row.conflict)
    , one "organizer" (Copy.organiser l) [ { value = "me", label = ctx.user.name } ] (\_ -> "")
    , one "period" (Copy.period l) (Copy.periodChoices l) (\_ -> "upcoming")
    ]


{-| The views every person has; they cannot be renamed or deleted.
-}
builtinViews : Locale -> List SavedView
builtinViews l =
    let
        built key name rule =
            SavedViews.savedView name rule
                |> SavedViews.withKey key
                |> SavedViews.asLocked
    in
    [ built "unanswered" (Copy.unanswered l) (Rule.is "response" "needsAction")
    , built "without-room" (Copy.withoutRoom l) (Rule.is "hasRoom" "no")
    , built "room-needed" (Copy.roomNeededView l) (Rule.is "hasRoom" "needed")
    , built "i-organise" (Copy.iOrganise l) (Rule.is "organizer" "me")
    , built "conflicts-this-week" (Copy.conflictsThisWeek l) (Rule.allOf [ Rule.is "conflict" "yes", Rule.is "period" "week" ])
    ]


allViews : Locale -> Model -> List SavedView
allViews l model =
    builtinViews l ++ model.stored



-- STEPS


{-| The page opened, or its address changed: show the list the address names. The
views are asked for each time the page opens, so another tab's views arrive too.
-}
enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key query model =
    let
        l =
            Context.locale ctx

        withViews =
            ServerList.setViews (allViews l model) model.list

        step =
            ServerList.fromQueryString query withViews.state

        asked =
            if List.isEmpty step.requests then
                ServerList.refresh step.state

            else
                step

        -- What is on its way to the server is newer than what it would tell.
        ( read, readCmd ) =
            if model.storing then
                ( model, Cmd.none )

            else
                readViews model
    in
    follow ctx key { read | csv = NoCsv } asked
        |> dropOuts
        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, readCmd ])


readViews : Model -> ( Model, Cmd Msg )
readViews model =
    ( { model | views = Remote.refresh model.views, turn = model.turn + 1, storing = False }, Events.getViews (GotViews (model.turn + 1)) )


{-| The address of the open page changed (Back, a link, or the list's own address, which the
list recognises and does not ask again for).
-}
addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key query model =
    follow ctx key model (ServerList.fromQueryString query model.list)
        |> dropOuts


dropOuts : ( Model, Cmd Msg, List Out ) -> ( Model, Cmd Msg )
dropOuts ( model, cmd, _ ) =
    ( model, cmd )


{-| The one place that turns a step of the list into commands.
-}
follow : Context -> Nav.Key -> Model -> ServerList.Step String Row -> ( Model, Cmd Msg, List Out )
follow ctx key model step =
    let
        ( saved, saveCmd ) =
            -- A save replaces the whole list, so none is sent before the views have come.
            case ( step.save, Remote.toMaybe model.views ) of
                ( Just views, Just () ) ->
                    let
                        stored =
                            List.filter (not << .isLocked) views

                        ( keys, cmd ) =
                            Api.writeAnew (Events.putViews stored) (ViewsSaved (model.turn + 1)) model.keys
                    in
                    ( { model | stored = stored, keys = keys, turn = model.turn + 1, storing = True }, cmd )

                _ ->
                    ( model, Cmd.none )
    in
    ( { saved | list = step.state }
    , Cmd.batch
        [ Cmd.map ListMsg step.cmd
        , Cmd.batch (List.map (\request -> Events.fetch (fieldsOf ctx) request (GotRows request)) step.requests)
        , saveCmd
        , if List.isEmpty step.requests then
            Cmd.none

          else
            Links.replace key { open = ctx.page, own = Route.EventsPage } (addressOf step.state)
        ]
    , []
    )


addressOf : ServerList.State String Row -> String
addressOf list =
    case ServerList.toQueryString list of
        "" ->
            "#/events"

        query ->
            "#/events?" ++ query


update : Context -> Nav.Key -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx key msg model =
    case msg of
        ListMsg inner ->
            let
                step =
                    ServerList.update inner model.list
            in
            -- The file is of the list it was made from: a moved focus does not take it away.
            if ServerList.toQueryString step.state == ServerList.toQueryString model.list then
                follow ctx key model step

            else
                follow ctx key { model | csv = NoCsv } step

        GotRows request result ->
            follow ctx key model (ServerList.update (ServerList.got request result) model.list)

        GotViews turn result ->
            if turn /= model.turn then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok views ->
                        let
                            stored =
                                List.filter (not << .isLocked) views
                        in
                        follow ctx key { model | stored = stored, views = Remote.Loaded () } (ServerList.setViews (builtinViews (Context.locale ctx) ++ stored) model.list)

                    Err failure ->
                        ( { model | views = Remote.settle model.views (Err failure) }, Cmd.none, [] )

        ViewsSaved turn reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                settled =
                    { model | keys = keys, storing = model.storing && turn /= model.turn }
            in
            case result of
                Ok () ->
                    ( settled, Cmd.none, [] )

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        ( settled, Cmd.none, [ SessionLost ] )

                    else if turn /= model.turn then
                        ( settled, Cmd.none, [] )

                    else
                        -- Read back, so that the list never shows a view that is not kept.
                        readViews settled |> (\( next, cmd ) -> ( next, cmd, [ Notify Theme.Danger (Copy.viewsFailed (Context.locale ctx)) ] ))

        ReadViews ->
            readViews model |> (\( next, cmd ) -> ( next, cmd, [] ))

        Refresh ->
            follow ctx key model (ServerList.refresh model.list)

        ClearFilters ->
            follow ctx key model (ServerList.clearFilters model.list)

        ExportCsv ->
            ( { model | csv = Preparing }
            , Events.csv (fieldsOf ctx) { query = ServerList.query model.list, rule = ServerList.rule model.list } GotCsv
            , []
            )

        GotCsv (Ok text) ->
            ( { model | csv = Ready text }, Cmd.none, [] )

        GotCsv (Err _) ->
            ( { model | csv = CsvFailed }, Cmd.none, [] )

        AskCancel ->
            Cancel.ask "events-cancel" (Table.selectedIds Ids.string (ServerList.table model.list)) model.cancel
                |> (\( cancel, cmd ) -> ( { model | cancel = cancel }, Cmd.map CancelMsg cmd, [] ))

        CancelMsg inner ->
            let
                ( cancel, cmd, result ) =
                    Cancel.update inner model.cancel

                next =
                    { model | cancel = cancel }
            in
            case result of
                Cancel.Quiet ->
                    ( next, Cmd.map CancelMsg cmd, [] )

                Cancel.Lost ->
                    ( next, Cmd.map CancelMsg cmd, [ SessionLost ] )

                Cancel.Cancelled count ->
                    -- The bar with the button that had the focus is gone with the selection.
                    let
                        cleared =
                            ServerList.mapTable Table.clearSelection model.list

                        ( asked, askCmd, _ ) =
                            follow ctx key next (ServerList.refresh cleared.state)
                    in
                    ( asked
                    , Cmd.batch [ Cmd.map CancelMsg cmd, Cmd.map ListMsg cleared.cmd, askCmd, Cmd.map ListMsg (ServerList.focus cleared.state) ]
                    , [ Notify Theme.Success (Copy.cancelled (Context.locale ctx) count) ]
                    )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx

        can =
            List.member "export.csv" ctx.permissions
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.pageTitle l)
            , PageHeader.subtitle (Copy.pageSubtitle l)
            , PageHeader.actions
                (if can then
                    [ csvControl ctx model.csv ]

                 else
                    []
                )
            ]
        , ServerList.viewSavedViews ListMsg [ SavedViews.label (Copy.viewsLabel l), SavedViews.remote model.views, SavedViews.onRetry ReadViews, SavedViews.settings ctx.settings ] model.list
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf ctx)
            , FilterBar.ariaLabel (Copy.filtersLabel l)
            , FilterBar.settings ctx.settings
            , FilterBar.onRetry Refresh
            ]
            model.list
        , ServerList.viewTable ListMsg (tableAttributes ctx) model.list
        ]


csvControl : Context -> Csv -> Html Msg
csvControl ctx csv =
    let
        l =
            Context.locale ctx
    in
    case csv of
        Ready text ->
            Link.view [ Link.settings ctx.settings, Link.icon Icon.download ]
                (Link.download { fileName = "events.csv", mimeType = "text/csv", content = text })
                (Copy.csvLink l)

        _ ->
            Button.view
                [ Button.settings ctx.settings
                , Button.id "events-export"
                , Button.icon Icon.download
                , Button.onClick ExportCsv
                , Button.disabled (csv == Preparing)
                ]
                (if csv == Preparing then
                    Copy.csvPreparing l

                 else if csv == CsvFailed then
                    Copy.csvFailed l

                 else
                    Copy.exportCsv l
                )


tableAttributes : Context -> List (Table.Attribute String Row Msg)
tableAttributes ctx =
    let
        l =
            Context.locale ctx
    in
    [ Table.columns (columns ctx)
    , Table.rowId Ids.string Events.rowId
    , Table.ariaLabel (Copy.listLabel l)
    , Table.searchable
    , Table.searchPlaceholder (Copy.searchPlaceholder l)
    , Table.sortableColumns (List.map Table.columnId [ "start", "title", "calendar", "organizer" ])
    , Table.onRetry Refresh
    , Table.emptyState
        [ EmptyState.icon Icon.list
        , EmptyState.title (Copy.noEventsTitle l)
        , EmptyState.description (Copy.noEventsHelp l)
        ]
    , Table.noMatchState
        [ EmptyState.icon Icon.list
        , EmptyState.title (Copy.noMatchTitle l)
        , EmptyState.description (Copy.noMatchHelp l)
        , EmptyState.actions [ Button.view [ Button.settings ctx.settings, Button.id "events-clear", Button.onClick ClearFilters ] (Copy.clearFilters l) ]
        ]
    , Table.settings ctx.settings
    ]
        -- Before the permissions are known the column is there: it would push the others aside when it came.
        ++ (if List.isEmpty ctx.permissions || List.member "calendar.write" ctx.permissions then
                [ Table.maxSelection 100
                , Table.bulkActions [ Button.view [ Button.small, Button.danger, Button.id "events-cancel", Button.onClick AskCancel, Button.settings ctx.settings ] (Copy.cancelSelected l) ]
                ]

            else
                []
           )


columns : Context -> List (Table.Column Row Msg)
columns ctx =
    let
        l =
            Context.locale ctx

        text name label width get =
            Table.text (Table.columnId name) label get [ Table.minWidth width ]

        reply row =
            Copy.replyChoices l
                |> List.filter (\choice -> choice.value == row.occurrence.response)
                |> List.head
                |> Maybe.map .label
                |> Maybe.withDefault ""
    in
    [ text "start" (Copy.start l) 140 (startText l ctx)

    -- The title is the link to the event: a phone shows two columns.
    , Table.link (Table.columnId "title")
        (Copy.title l)
        { text = .occurrence >> .title
        , target = \row -> Link.internal (Route.href (Route.EventDetail { calendarId = row.occurrence.calendarId, eventId = row.occurrence.eventId, at = Just row.occurrence.startMs }))
        }
        [ Table.minWidth 200 ]
    , text "end" (Copy.end l) 140 (endText l ctx)
    , text "calendar" (Copy.calendar l) 130 .calendar
    , text "organizer" (Copy.organiser l) 120 (.occurrence >> .organizerName)
    , text "room" (Copy.room l) 70 (.occurrence >> .hasRoom >> Copy.yes l)
    , Table.int (Table.columnId "attendees") (Copy.attendees l) (.occurrence >> .attendeeCount) []
    , text "reply" (Copy.myReply l) 100 reply
    , text "repeats" (Copy.repeats l) 80 (.occurrence >> .recurring >> Copy.yes l)
    ]


startText : Locale -> Context -> Row -> String
startText l ctx row =
    case ( row.occurrence.allDay, row.occurrence.from ) of
        ( True, Just date ) ->
            Copy.allDay l (Format.date l date)

        _ ->
            Format.dateTime l ctx.zone (Time.millisToPosix row.occurrence.startMs)


endText : Locale -> Context -> Row -> String
endText l ctx row =
    case ( row.occurrence.allDay, row.occurrence.to ) of
        ( True, Just date ) ->
            Format.date l date

        _ ->
            Format.dateTime l ctx.zone (Time.millisToPosix row.occurrence.endMs)


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    [ Cancel.view ctx model.cancel |> Overlay.map CancelMsg ]
