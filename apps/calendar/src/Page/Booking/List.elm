module Page.Booking.List exposing (Model, Msg, addressChanged, enter, init, update, view)

{-| The booking pages (E1): one's own, or everybody's for an administrator. The switch of a row opens or
closes its page at once; when the server says no, the switch goes back and says why where it stands.
-}

import Api
import Api.Booking as Booking exposing (Page)
import Browser.Navigation as Nav
import Context exposing (Context, Out(..))
import Copy.Booking as Copy
import Copy.Events
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Icon.Calendar as CalendarIcon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Problem)
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.Theme as Theme
import Links
import Route


{-| A switch that is on its way, or was refused.
-}
type Turning
    = Turning Bool
    | Refused String


type alias Model =
    { list : ServerList.State String Page
    , turning : Dict String Turning
    , keys : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Page)
    | GotRows ServerList.Request (Result Problem (ServerList.Answer Page))
    | Refresh
    | Turn Page Bool
    | Turned String (KlarApi.Reply Page)


init : String -> Model
init seed =
    { list = (ServerList.init "booking-pages" []).state, turning = Dict.empty, keys = KlarApi.keys (seed ++ "-booking-switch") }


seesAll : Context -> Bool
seesAll ctx =
    List.member "booking.manageAny" ctx.permissions


fieldsOf : Context -> List (Rule.Field Page)
fieldsOf ctx =
    let
        l =
            Context.locale ctx

        active =
            Rule.choiceField "active"
                (Copy.active l)
                (Copy.Events.yesNoChoices l)
                (\page ->
                    if page.active then
                        "yes"

                    else
                        "no"
                )
                |> Rule.withOperators [ Rule.Is ]

        whose =
            Rule.choiceField "owner"
                (Copy.owner l)
                [ { value = "me", label = Copy.mine l }, { value = "all", label = Copy.everybody l } ]
                (\page ->
                    if page.mine then
                        "me"

                    else
                        "all"
                )
                |> Rule.withOperators [ Rule.Is ]
    in
    if seesAll ctx then
        [ whose, active ]

    else
        [ active ]


enter : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
enter ctx key query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow ctx
        key
        { model | turning = Dict.empty }
        (if List.isEmpty step.requests then
            ServerList.refresh step.state

         else
            step
        )


addressChanged : Context -> Nav.Key -> String -> Model -> ( Model, Cmd Msg )
addressChanged ctx key query model =
    follow ctx key model (ServerList.fromQueryString query model.list)


follow : Context -> Nav.Key -> Model -> ServerList.Step String Page -> ( Model, Cmd Msg )
follow ctx key model step =
    ( { model | list = step.state }
    , Cmd.batch
        [ Cmd.map ListMsg step.cmd
        , Cmd.batch (List.map (\request -> Booking.fetch (fieldsOf ctx) request (GotRows request)) step.requests)
        , if List.isEmpty step.requests then
            Cmd.none

          else
            Links.replace key
                { open = ctx.page, own = Route.BookingPagesPage }
                (case ServerList.toQueryString step.state of
                    "" ->
                        Links.bookingPages

                    query ->
                        Links.bookingPages ++ "?" ++ query
                )
        ]
    )


update : Context -> Nav.Key -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx key msg model =
    let
        quiet ( next, cmd ) =
            ( next, cmd, [] )

        l =
            Context.locale ctx
    in
    case msg of
        ListMsg inner ->
            follow ctx key model (ServerList.update inner model.list) |> quiet

        GotRows request result ->
            follow ctx key model (ServerList.update (ServerList.got request result) model.list) |> quiet

        Refresh ->
            follow ctx key model (ServerList.refresh model.list) |> quiet

        Turn page on ->
            let
                ( keys, cmd ) =
                    Api.write (Booking.setActive on page) (Turned page.id) model.keys
            in
            ( { model | keys = keys, turning = Dict.insert page.id (Turning on) model.turning }, cmd, [] )

        Turned id reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok page ) ->
                    ( { model
                        | keys = keys
                        , turning = Dict.remove id model.turning
                        , list = ServerList.mapRows (replace page) model.list
                      }
                    , Cmd.none
                    , [ Notify Theme.Success (Copy.turned l page.active page.title) ]
                    )

                ( keys, Err failure ) ->
                    if KlarApi.sessionEnded failure then
                        ( { model | turning = Dict.remove id model.turning }, Cmd.none, [ SessionLost ] )

                    else
                        -- The rows are read again: another window may have changed the page (409).
                        follow ctx
                            key
                            { model | keys = keys, turning = Dict.insert id (Refused (Api.message l failure)) model.turning }
                            (ServerList.refresh model.list)
                            |> quiet


replace : Page -> Page -> Page
replace page row =
    if row.id == page.id then
        page

    else
        row



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.listTitle l)
            , PageHeader.subtitle (Copy.listSubtitle l)
            , PageHeader.actions
                [ Button.view [ Button.primary, Button.id "booking-new", Button.icon Icon.plus, Button.href (Link.internal Links.newBookingPage), Button.settings ctx.settings ] (Copy.new l) ]
            ]
        , ServerList.viewFilterBar ListMsg
            [ FilterBar.fields (fieldsOf ctx), FilterBar.ariaLabel (Copy.filters l), FilterBar.settings ctx.settings, FilterBar.onRetry Refresh ]
            model.list
        , ServerList.viewTable ListMsg (table ctx model) model.list
        ]


table : Context -> Model -> List (Table.Attribute String Page Msg)
table ctx model =
    let
        l =
            Context.locale ctx

        id =
            Table.columnId
    in
    [ Table.columns
        (List.concat
            [ [ Table.link (id "title") (Copy.title l) { text = .title, target = .id >> Links.bookingPage >> Link.internal } []
              , Table.custom (id "active") (Copy.active l) (switch ctx model.turning) []
              ]
            , if seesAll ctx then
                [ Table.text (id "owner") (Copy.owner l) .ownerName [] ]

              else
                []
            , [ Table.int (id "minutes") (Copy.duration l) .minutes []
              , Table.int (id "upcoming") (Copy.upcoming l) .upcoming []
              , Table.text (id "where") (Copy.where_ l) placeOf [ Table.wrap ]
              , Table.text (id "slug") (Copy.slugLabel l) (.slug >> Copy.slug) []
              ]
            ]
        )
    , Table.rowId Ids.string .id
    , Table.ariaLabel (Copy.listTitle l)
    , Table.searchable
    , Table.searchPlaceholder (Copy.search l)
    , Table.sortableColumns (List.map id [ "title", "owner", "minutes" ])
    , Table.onRetry Refresh
    , Table.emptyState
        [ EmptyState.icon CalendarIcon.calendarDays
        , EmptyState.title (Copy.noPages l)
        , EmptyState.description (Copy.noPagesHelp l)
        ]
    , Table.noMatchState [ EmptyState.icon CalendarIcon.calendarDays, EmptyState.title (Copy.noMatch l) ]
    , Table.settings ctx.settings
    ]


placeOf : Page -> String
placeOf page =
    List.filter (\text -> text /= "") [ page.roomName, page.location ] |> String.join ", "


switch : Context -> Dict String Turning -> Page -> Html Msg
switch ctx turning page =
    let
        now =
            Dict.get page.id turning
    in
    if not page.ownerActive then
        -- Closed for visitors whatever the switch says.
        Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (Copy.ownerLeft (Context.locale ctx))

    else
        Switch.view
            [ Switch.id ("booking-active-" ++ page.slug)
            , Switch.ariaLabel (Copy.activeHelp (Context.locale ctx) page.title)
            , Switch.checked
                (case now of
                    Just (Turning on) ->
                        on

                    _ ->
                        page.active
                )
            , Switch.loading
                (case now of
                    Just (Turning _) ->
                        True

                    _ ->
                        False
                )
            , Switch.errorMaybe
                (case now of
                    Just (Refused why) ->
                        Just why

                    _ ->
                        Nothing
                )
            , Switch.onCheck (Turn page)
            , Switch.settings ctx.settings
            ]
