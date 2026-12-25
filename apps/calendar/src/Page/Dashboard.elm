module Page.Dashboard exposing (Model, Msg, enter, init, permitted, quietly, update, view)

{-| The dashboard (screen 13): what needs the person, by role. Every tile and chart has its own request,
its own failure and its own "Try again"; the tiles of a team are for those who assign work, those of
the rooms for those who decide room requests.
-}

import Api exposing (Failure)
import Api.Dashboard as Dashboard exposing (Free, Meeting, NoRoom, Requests, RoomsNow, Site, Team, Weeks)
import Context exposing (Context, Out(..))
import Copy.Dashboard as Copy
import Copy.Events
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Chart as Chart
import Klar.Date as Date
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Text as Text
import Klar.Theme as Theme
import Links
import Route
import Time
import Url
import When


type alias Model =
    { conflicts : Remote Int
    , unanswered : Remote Int
    , noRoom : Remote NoRoom
    , focus : Remote Int
    , nextFree : Remote Free
    , coming : Remote (List Meeting)
    , weeks : Remote Weeks
    , team : Remote Team
    , roomsNow : Remote RoomsNow
    , requests : Remote Requests
    , overCapacity : Remote Int
    , sites : Remote (List Site)
    }


type Tile
    = Conflicts
    | Unanswered
    | NoRoomTile
    | Focus
    | NextFree
    | Coming
    | WeeksTile
    | TeamTile
    | RoomsNowTile
    | RequestsTile
    | OverCapacity
    | SitesTile


type Msg
    = Load (List Tile)
    | GotConflicts (Result Failure Int)
    | GotUnanswered (Result Failure Int)
    | GotNoRoom (Result Failure NoRoom)
    | GotFocus (Result Failure Int)
    | GotNextFree (Result Failure Free)
    | GotComing (Result Failure (List Meeting))
    | GotWeeks (Result Failure Weeks)
    | GotTeam (Result Failure Team)
    | GotRoomsNow (Result Failure RoomsNow)
    | GotRequests (Result Failure Requests)
    | GotOverCapacity (Result Failure Int)
    | GotSites (Result Failure (List Site))
    | OpenPerson Int
    | OpenSite Int


init : Model
init =
    { conflicts = Remote.NotAsked
    , unanswered = Remote.NotAsked
    , noRoom = Remote.NotAsked
    , focus = Remote.NotAsked
    , nextFree = Remote.NotAsked
    , coming = Remote.NotAsked
    , weeks = Remote.NotAsked
    , team = Remote.NotAsked
    , roomsNow = Remote.NotAsked
    , requests = Remote.NotAsked
    , overCapacity = Remote.NotAsked
    , sites = Remote.NotAsked
    }


ownTiles : List Tile
ownTiles =
    [ Conflicts, Unanswered, NoRoomTile, Focus, NextFree, Coming, WeeksTile ]


teamTiles : List Tile
teamTiles =
    [ TeamTile ]


roomTiles : List Tile
roomTiles =
    [ RoomsNowTile, RequestsTile, OverCapacity, SitesTile ]


leads : Context -> Bool
leads ctx =
    List.member "report.read" ctx.permissions && List.member "work.assign" ctx.permissions


runsRooms : Context -> Bool
runsRooms ctx =
    List.member "room.decide" ctx.permissions


when : Bool -> List a -> List a
when is list =
    if is then
        list

    else
        []


{-| The tiles that come with the person's permissions.
-}
roleTiles : Context -> List Tile
roleTiles ctx =
    when (leads ctx) teamTiles ++ when (runsRooms ctx) roomTiles


{-| The page was opened: everything is read again, and what is on screen stays until the answer comes.
-}
enter : Context -> Model -> ( Model, Cmd Msg )
enter ctx =
    load ctx (ownTiles ++ roleTiles ctx)


{-| The session said what the person may do, after the page was opened.
-}
permitted : Context -> Model -> ( Model, Cmd Msg )
permitted ctx =
    load ctx (roleTiles ctx)


{-| Others changed an event.
-}
quietly : Context -> Model -> ( Model, Cmd Msg )
quietly =
    enter


load : Context -> List Tile -> Model -> ( Model, Cmd Msg )
load ctx tiles model =
    List.foldl
        (\tile ( m, cmds ) -> ask ctx tile m |> Tuple.mapSecond (\cmd -> cmd :: cmds))
        ( model, [] )
        tiles
        |> Tuple.mapSecond Cmd.batch


ask : Context -> Tile -> Model -> ( Model, Cmd Msg )
ask ctx tile model =
    let
        get name =
            Dashboard.tile ctx.zoneName name
    in
    case tile of
        Conflicts ->
            ( { model | conflicts = Remote.refresh model.conflicts }, get "conflicts" Dashboard.count GotConflicts )

        Unanswered ->
            ( { model | unanswered = Remote.refresh model.unanswered }, get "unanswered" Dashboard.count GotUnanswered )

        NoRoomTile ->
            ( { model | noRoom = Remote.refresh model.noRoom }, get "no-room" Dashboard.noRoom GotNoRoom )

        Focus ->
            ( { model | focus = Remote.refresh model.focus }, get "focus" Dashboard.focus GotFocus )

        NextFree ->
            ( { model | nextFree = Remote.refresh model.nextFree }, get "next-free" Dashboard.nextFree GotNextFree )

        Coming ->
            ( { model | coming = Remote.refresh model.coming }, get "next" Dashboard.meetings GotComing )

        WeeksTile ->
            ( { model | weeks = Remote.refresh model.weeks }, get "hours-by-week" Dashboard.weeks GotWeeks )

        TeamTile ->
            ( { model | team = Remote.refresh model.team }, get "team-hours" Dashboard.team GotTeam )

        RoomsNowTile ->
            ( { model | roomsNow = Remote.refresh model.roomsNow }, get "rooms-now" Dashboard.roomsNow GotRoomsNow )

        RequestsTile ->
            ( { model | requests = Remote.refresh model.requests }, get "requests" Dashboard.requests GotRequests )

        OverCapacity ->
            ( { model | overCapacity = Remote.refresh model.overCapacity }, get "over-capacity" Dashboard.count GotOverCapacity )

        SitesTile ->
            ( { model | sites = Remote.refresh model.sites }, get "sites-today" Dashboard.sites GotSites )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        settled old result =
            Remote.settle old (Result.mapError Api.toProblem result)

        stay next =
            ( next, Cmd.none, [] )
    in
    case msg of
        Load tiles ->
            load ctx tiles model |> (\( next, cmd ) -> ( next, cmd, [] ))

        GotConflicts result ->
            stay { model | conflicts = settled model.conflicts result }

        GotUnanswered result ->
            stay { model | unanswered = settled model.unanswered result }

        GotNoRoom result ->
            stay { model | noRoom = settled model.noRoom result }

        GotFocus result ->
            stay { model | focus = settled model.focus result }

        GotNextFree result ->
            stay { model | nextFree = settled model.nextFree result }

        GotComing result ->
            stay { model | coming = settled model.coming result }

        GotWeeks result ->
            stay { model | weeks = settled model.weeks result }

        GotTeam result ->
            stay { model | team = settled model.team result }

        GotRoomsNow result ->
            stay { model | roomsNow = settled model.roomsNow result }

        GotRequests result ->
            stay { model | requests = settled model.requests result }

        GotOverCapacity result ->
            stay { model | overCapacity = settled model.overCapacity result }

        GotSites result ->
            stay { model | sites = settled model.sites result }

        OpenPerson index ->
            open model index (Remote.map .items model.team) (.email >> Links.person)

        OpenSite index ->
            open model index (Remote.map openSites model.sites) (\site -> Links.room ctx site.id)


open : Model -> Int -> Remote (List a) -> (a -> String) -> ( Model, Cmd Msg, List Out )
open model index items address =
    ( model
    , Cmd.none
    , Remote.toMaybe items
        |> Maybe.andThen (List.drop index >> List.head)
        |> Maybe.map (\item -> [ Go (address item) ])
        |> Maybe.withDefault []
    )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        ([ PageHeader.view [ PageHeader.title (Copy.title l), PageHeader.subtitle (Copy.subtitle l) ]
         , Alert.stale [ Alert.settings ctx.settings ] (Load (ownTiles ++ roleTiles ctx)) (staleParts l model)
         , ownStats ctx model
         , Layout.grid [ Layout.columns 2, Layout.minColumn 320, Layout.gap 4 ] [ comingCard ctx model, freeCard ctx model ]
         , weeksCard ctx model
         ]
            ++ when (leads ctx) [ teamCard ctx model ]
            ++ when (runsRooms ctx) [ roomStats ctx model, sitesCard ctx model ]
        )


staleParts : Locale -> Model -> List String
staleParts l model =
    List.concat
        [ Remote.staleIn (Copy.conflicts l) model.conflicts
        , Remote.staleIn (Copy.unanswered l) model.unanswered
        , Remote.staleIn (Copy.noRoom l) model.noRoom
        , Remote.staleIn (Copy.focus l) model.focus
        , Remote.staleIn (Copy.nextFree l) model.nextFree
        , Remote.staleIn (Copy.coming l) model.coming
        , Remote.staleIn (Copy.weeks l) model.weeks
        , Remote.staleIn (Copy.team l) model.team
        , Remote.staleIn (Copy.roomsNow l) model.roomsNow
        , Remote.staleIn (Copy.requests l) model.requests
        , Remote.staleIn (Copy.overCapacity l) model.overCapacity
        , Remote.staleIn (Copy.sites l) model.sites
        ]


stat : Context -> String -> Tile -> String -> Remote a -> (a -> List (Stat.Attribute Msg)) -> List (Stat.Attribute Msg) -> Html Msg
stat ctx id tile label data numbers more =
    Stat.view ([ Stat.id id, Stat.label label, Stat.settings ctx.settings, Stat.onRetry (Load [ tile ]), Stat.remote data numbers ] ++ more)


savedView : (Locale -> String) -> Context -> Stat.Attribute Msg
savedView name ctx =
    Stat.href (Link.internal (Route.href Route.Events ++ "?view=" ++ Url.percentEncode (name (Context.locale ctx))))


ownStats : Context -> Model -> Html Msg
ownStats ctx model =
    let
        l =
            Context.locale ctx
    in
    Stat.row
        [ stat ctx "stat-conflicts" Conflicts (Copy.conflicts l) model.conflicts (\n -> [ Stat.int n ]) [ Stat.caption (Copy.conflictsNote l), savedView Copy.Events.conflictsThisWeek ctx ]
        , stat ctx "stat-unanswered" Unanswered (Copy.unanswered l) model.unanswered (\n -> [ Stat.int n ]) [ Stat.caption (Copy.unansweredNote l), Stat.href (Link.internal (Route.href Route.Invitations)) ]
        , stat ctx "stat-no-room" NoRoomTile (Copy.noRoom l) model.noRoom (\found -> [ Stat.int found.count ]) [ Stat.caption (Copy.noRoomNote l), noRoomLink ctx model.noRoom ]
        , stat ctx "stat-focus" Focus (Copy.focus l) model.focus (\minutes -> [ Stat.decimal 1 (hours minutes), Stat.unit (Copy.hourUnit l) ]) [ Stat.caption (Copy.focusNote l) ]
        ]


{-| The meeting itself when there is one, else the list of the meetings that are counted.
-}
noRoomLink : Context -> Remote NoRoom -> Stat.Attribute Msg
noRoomLink ctx found =
    case Remote.toMaybe found |> Maybe.map .items of
        Just [ only ] ->
            Stat.href (Link.internal (Links.event only))

        _ ->
            savedView Copy.Events.roomNeededView ctx


comingCard : Context -> Model -> Html Msg
comingCard ctx model =
    let
        l =
            Context.locale ctx

        row meeting =
            ListItem.view
                [ ListItem.href (Links.event meeting)
                , ListItem.icon Icon.calendar
                , ListItem.secondary (String.join " · " (List.filter ((/=) "") [ whenOf ctx meeting, meeting.location ]))
                ]
                meeting.title
    in
    Card.view [ Card.title (Copy.coming l), Card.flush ]
        (RemoteView.view [ RemoteView.id "dashboard-next", RemoteView.onRetry (Load [ Coming ]), RemoteView.settings ctx.settings ]
            model.coming
            (\items ->
                if List.isEmpty items then
                    [ EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.calendar, EmptyState.title (Copy.comingNone l) ] ]

                else
                    [ ListItem.list [ ListItem.ariaLabel (Copy.coming l) ] (List.map row items) ]
            )
        )


whenOf : Context -> { a | startMs : Int, endMs : Int } -> String
whenOf ctx span =
    When.between ctx span.startMs span.endMs


freeCard : Context -> Model -> Html Msg
freeCard ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.nextFree l) ]
        (RemoteView.view [ RemoteView.id "dashboard-free", RemoteView.onRetry (Load [ NextFree ]), RemoteView.settings ctx.settings ]
            model.nextFree
            (\free ->
                case free.span of
                    Just span ->
                        [ Layout.stack [ Layout.gap 3, Layout.alignStart ]
                            [ Text.lead (whenOf ctx span)
                            , if List.member "calendar.write" ctx.permissions then
                                Button.view
                                    [ Button.settings ctx.settings, Button.icon Icon.plus, Button.href (Link.internal (Links.newEventAt ctx span.startMs span.endMs)) ]
                                    (Copy.useIt l)

                              else
                                Html.text ""
                            ]
                        ]

                    Nothing ->
                        [ Text.muted (Copy.nextFreeNone l free.days) ]
            )
        )


hours : Int -> Float
hours minutes =
    toFloat minutes / 60


weeksCard : Context -> Model -> Html Msg
weeksCard ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view []
        [ Chart.lineRemote
            [ Chart.id "dashboard-weeks"
            , Chart.title (Copy.weeks l)
            , Chart.description (Copy.weeksHelp l)
            , Chart.unit (Copy.hourUnit l)
            , Chart.includeZero
            , Chart.height 220
            , Chart.settings ctx.settings
            , Chart.annotations
                (Remote.toMaybe model.weeks
                    |> Maybe.andThen (.thisWeek >> Date.fromIso)
                    |> Maybe.map (\day -> [ Chart.annotationAt (Time.millisToPosix (Date.toEpochDay day * 86400000)) (Copy.thisWeek l) ])
                    |> Maybe.withDefault []
                )
            , Chart.onRetry (Load [ WeeksTile ])
            ]
            (Remote.map
                (\found -> Chart.byDate (List.map .date found.items) [ Chart.series (Copy.hours l) (List.map (.minutes >> hours) found.items) ])
                model.weeks
            )
        ]


teamCard : Context -> Model -> Html Msg
teamCard ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        [ Stat.row
            [ stat ctx "stat-over" TeamTile (Copy.over l 25) model.team (\team -> [ Stat.int team.over ]) [ Stat.caption (Copy.overNote l) ] ]
        , Card.view []
            [ Chart.barRemote
                [ Chart.id "dashboard-team"
                , Chart.title (Copy.team l)
                , Chart.description (Copy.teamHelp l)
                , Chart.unit (Copy.hourUnit l)
                , Chart.horizontal
                , Chart.referenceLine 25 (Copy.teamLimit l)
                , Chart.emptyText (Copy.teamNone l)
                , Chart.settings ctx.settings
                , Chart.onSelect OpenPerson
                , Chart.onRetry (Load [ TeamTile ])
                ]
                (Remote.map
                    (\team -> Chart.byCategory (List.map .name team.items) [ Chart.series (Copy.hours l) (List.map (.minutes >> hours) team.items) ])
                    model.team
                )
            ]
        ]


roomStats : Context -> Model -> Html Msg
roomStats ctx model =
    let
        l =
            Context.locale ctx

        queue found =
            [ Stat.int found.count
            , Stat.caption
                (if found.count == 0 then
                    Copy.queueEmpty l

                 else
                    Copy.oldest l found.oldestDays
                )
            ]
    in
    Stat.row
        [ stat ctx "stat-rooms-now" RoomsNowTile (Copy.roomsNow l) model.roomsNow (\now -> [ Stat.int now.inUse, Stat.caption (Copy.ofRooms l now.rooms) ]) [ Stat.href (Link.internal (Route.href (Route.RoomsBoard Nothing))) ]
        , stat ctx "stat-requests" RequestsTile (Copy.requests l) model.requests queue [ Stat.href (Link.internal (Route.href Route.RoomRequests)) ]
        , stat ctx "stat-over-capacity" OverCapacity (Copy.overCapacity l) model.overCapacity (\n -> [ Stat.int n ]) [ Stat.caption (Copy.overCapacityNote l) ]
        ]


{-| A site on a weekend or a public holiday has no bookable hours, so it has no share to show.
-}
openSites : List Site -> List Site
openSites =
    List.filter (\site -> site.bookable > 0)


sitesCard : Context -> Model -> Html Msg
sitesCard ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view []
        [ Chart.barRemote
            [ Chart.id "dashboard-sites"
            , Chart.title (Copy.sites l)
            , Chart.description (Copy.sitesHelp l)
            , Chart.unit "%"
            , Chart.horizontal
            , Chart.yMax 100
            , Chart.emptyText (Copy.sitesClosed l)
            , Chart.settings ctx.settings
            , Chart.onSelect OpenSite
            , Chart.onRetry (Load [ SitesTile ])
            ]
            (Remote.map
                (\sites ->
                    Chart.byCategory (List.map .name (openSites sites))
                        [ Chart.series (Copy.used l) (List.map (\s -> toFloat (round (1000 * toFloat s.booked / toFloat s.bookable)) / 10) (openSites sites)) ]
                )
                model.sites
            )
        ]
