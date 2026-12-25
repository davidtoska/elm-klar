module Page.People.List exposing (Model, Msg, addressChanged, enter, init, update, view)

{-| The people directory (screen 14, N13a): 5 000 people searched, filtered, sorted and paged by the
server. Built as `Page.Events` describes; it has no saved views, and it asks for the departments and
the sites once, before the list, because the filters in the address need them.
-}

import Api exposing (Failure)
import Api.EventEdit
import Api.People as People exposing (Person)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Events
import Copy.People as Copy
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Table as Table
import Links
import Route
import Time


type Csv
    = NoCsv
    | Preparing
    | Ready String
    | CsvFailed


type alias Model =
    { list : ServerList.State String Person
    , departments : Maybe (List String)
    , sites : Maybe (List { value : String, label : String })
    , query : String
    , csv : Csv
    }


type Msg
    = ListMsg (ServerList.Msg Person)
    | GotRows ServerList.Request (Result Problem (ServerList.Answer Person))
    | GotDepartments (Result Failure (List String))
    | GotSites (Result Failure (List { value : String, label : String }))
    | Refresh
    | ExportCsv
    | GotCsv (Result Problem String)


init : Model
init =
    { list = (ServerList.init "people" []).state
    , departments = Nothing
    , sites = Nothing
    , query = ""
    , csv = NoCsv
    }


{-| The filters. Their names are the server's parameters (`Api.People.parameters`).
-}
fieldsOf : Context -> Model -> List (Rule.Field Person)
fieldsOf ctx model =
    let
        l =
            Context.locale ctx

        several name label choices get =
            Rule.choiceField name label choices get |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]

        yesNo name label get =
            Rule.choiceField name
                label
                (Copy.Events.yesNoChoices l)
                (\p ->
                    if get p then
                        "yes"

                    else
                        "no"
                )
                |> Rule.withOperators [ Rule.Is ]
    in
    [ several "department" (Copy.department l) (Maybe.withDefault [] model.departments |> List.map (\d -> { value = d, label = d })) .department
    , several "site" (Copy.site l) (Maybe.withDefault [] model.sites) .siteId
    , several "role" (Copy.role l) (Copy.roles l) .role
    , yesNo "active" (Copy.active l) .active
    , yesNo "hasCalendar" (Copy.calendar l) .hasCalendar
    , yesNo "hasAccount" (Copy.account l) .hasAccount
    ]


{-| The page opened: the choices of the filters first, the first time; then the list the address names.
-}
enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key query model =
    if model.departments == Nothing || model.sites == Nothing then
        ( { model | query = query, csv = NoCsv }, Cmd.batch [ People.options GotDepartments, Api.EventEdit.siteChoices GotSites ] )

    else
        let
            step =
                ServerList.fromQueryString query model.list
        in
        follow ctx
            key
            { model | query = query, csv = NoCsv }
            (if List.isEmpty step.requests then
                ServerList.refresh step.state

             else
                step
            )


addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key query model =
    if model.departments == Nothing || model.sites == Nothing then
        ( { model | query = query }, Cmd.none )

    else
        follow ctx key model (ServerList.fromQueryString query model.list)


follow : Context -> Nav.Key -> Model -> ServerList.Step String Person -> ( Model, Cmd Msg )
follow ctx key model step =
    ( { model | list = step.state }
    , Cmd.batch
        [ Cmd.map ListMsg step.cmd
        , Cmd.batch (List.map (\request -> People.fetch (fieldsOf ctx model) request (GotRows request)) step.requests)
        , if List.isEmpty step.requests then
            Cmd.none

          else
            Links.replace key
                { open = ctx.page, own = Route.PeoplePage }
                (case ServerList.toQueryString step.state of
                    "" ->
                        "#/people"

                    query ->
                        "#/people?" ++ query
                )
        ]
    )


{-| Both choices are here (or could not be had: then their filters are empty): ask for the list.
-}
ready : Context -> Nav.Key -> Model -> ( Model, Cmd Msg )
ready ctx key model =
    if model.departments == Nothing || model.sites == Nothing then
        ( model, Cmd.none )

    else
        enter ctx key model.query model


update : Context -> Nav.Key -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx key msg model =
    (case msg of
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

        GotDepartments result ->
            ready ctx key { model | departments = Just (Result.withDefault [] result) }

        GotSites result ->
            ready ctx key { model | sites = Just (Result.withDefault [] result) }

        Refresh ->
            follow ctx key model (ServerList.refresh model.list)

        ExportCsv ->
            ( { model | csv = Preparing }
            , People.csv (fieldsOf ctx model) { query = ServerList.query model.list, rule = ServerList.rule model.list } GotCsv
            )

        GotCsv (Ok text) ->
            ( { model | csv = Ready text }, Cmd.none )

        GotCsv (Err _) ->
            ( { model | csv = CsvFailed }, Cmd.none )
    )
        |> (\( next, cmd ) -> ( next, cmd, [] ))



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.title l)
            , PageHeader.subtitle (Copy.subtitle l)
            , PageHeader.actions
                (if List.member "export.csv" ctx.permissions then
                    [ csvControl ctx model.csv ]

                 else
                    []
                )
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf ctx model), FilterBar.ariaLabel (Copy.filters l), FilterBar.settings ctx.settings, FilterBar.onRetry Refresh ]
            model.list
        , ServerList.viewTable ListMsg (tableAttributes ctx) model.list
        ]


csvControl : Context -> Csv -> Html Msg
csvControl ctx csv =
    let
        l =
            Context.locale ctx

        button text =
            Button.view [ Button.id "people-export", Button.icon Icon.download, Button.onClick ExportCsv, Button.disabled (csv == Preparing), Button.settings ctx.settings ] text
    in
    case csv of
        Ready text ->
            Link.view [ Link.settings ctx.settings, Link.icon Icon.download ] (Link.download { fileName = "people.csv", mimeType = "text/csv", content = text }) (Copy.csvLink l)

        Preparing ->
            button (Copy.Events.csvPreparing l)

        CsvFailed ->
            button (Copy.Events.csvFailed l)

        NoCsv ->
            button (Copy.exportCsv l)


tableAttributes : Context -> List (Table.Attribute String Person Msg)
tableAttributes ctx =
    let
        l =
            Context.locale ctx

        text name label get =
            Table.text (Table.columnId name) label get []
    in
    [ Table.columns
        [ Table.link (Table.columnId "name") (Copy.name l) { text = .name, target = .email >> Links.person >> Link.internal } []
        , text "title" (Copy.jobTitle l) .title
        , text "department" (Copy.department l) .department
        , text "site" (Copy.site l) .site
        , text "time" (Copy.localTime l) (localTime ctx)
        , text "manager" (Copy.manager l) .manager
        , text "calendar" (Copy.calendar l) (.hasCalendar >> Copy.yesNo l)
        , text "active" (Copy.active l) (.active >> Copy.yesNo l)
        ]
    , Table.rowId Ids.string .email
    , Table.ariaLabel (Copy.listLabel l)
    , Table.searchable
    , Table.searchPlaceholder (Copy.search l)
    , Table.sortableColumns (List.map Table.columnId [ "name", "title", "department", "site", "manager" ])
    , Table.onRetry Refresh
    , Table.emptyState [ EmptyState.icon Icon.users, EmptyState.title (Copy.noPeople l) ]
    , Table.noMatchState
        [ EmptyState.icon Icon.users
        , EmptyState.title (Copy.noMatch l)
        , EmptyState.description (Copy.noMatchHelp l)
        ]
    , Table.settings ctx.settings
    ]


localTime : Context -> Person -> String
localTime ctx person =
    Format.time (Time.customZone person.offset []) ctx.now
