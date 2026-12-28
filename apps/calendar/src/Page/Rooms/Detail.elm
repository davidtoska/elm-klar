module Page.Rooms.Detail exposing (Model, Msg, enter, init, update, view)

{-| A room (screen 21, N11b): what it holds, today's bookings as the reader may see them, how much it has
been used, and for those who run the rooms or read the log what has been changed.
-}

import Api
import Api.Occurrences exposing (Mask(..))
import Api.Reports as Reports exposing (RoomUse)
import Api.RoomRecords as Records exposing (Booking, Detail, Room)
import Context exposing (Context, Out(..))
import Copy.Admin
import Copy.Dashboard
import Copy.Door
import Copy.RoomRecords as Copy
import Copy.Rooms
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Links
import Page.Reports.HeatMap as HeatMap
import Page.Status as Status
import Time


type alias Model =
    { id : String, detail : Remote Detail, use : Remote RoomUse, table : Table.State String, keys : KlarApi.Keys }


type Msg
    = GotDetail (Result Problem Detail)
    | GotUse (Result Problem RoomUse)
    | ReadDetail
    | ReadUse
    | TableMsg Table.Msg
    | SetActive Room
    | Changed (KlarApi.Reply Room)


init : String -> Model
init seed =
    { id = "", detail = Remote.NotAsked, use = Remote.NotAsked, table = Table.init "room-bookings", keys = KlarApi.keys (seed ++ "-room") }


enter : String -> Model -> ( Model, Cmd Msg )
enter id model =
    let
        fresh =
            init ""

        known =
            if model.id == id then
                model

            else
                { fresh | id = id, keys = model.keys }
    in
    ( { known | detail = Remote.refresh known.detail, use = Remote.refresh known.use }
    , Cmd.batch [ Records.detail id Nothing GotDetail, Reports.roomUse id GotUse ]
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail result }, Cmd.none, [] )

        GotUse result ->
            ( { model | use = Remote.settle model.use result }, Cmd.none, [] )

        ReadDetail ->
            ( { model | detail = Remote.refresh model.detail }, Records.detail model.id Nothing GotDetail, [] )

        ReadUse ->
            ( { model | use = Remote.refresh model.use }, Reports.roomUse model.id GotUse, [] )

        TableMsg inner ->
            Table.update inner model.table |> (\( table, cmd ) -> ( { model | table = table }, Cmd.map TableMsg cmd, [] ))

        SetActive room ->
            Api.write (Records.setActive (not room.active) room) Changed model.keys
                |> (\( keys, cmd ) -> ( { model | keys = keys }, cmd, [] ))

        Changed reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                -- The history has a new row, or somebody else changed the room first.
                ( next, cmd ) =
                    enter model.id { model | keys = keys }
            in
            ( next
            , cmd
            , case result of
                Ok room ->
                    [ Notify Theme.Success
                        (if room.active then
                            Copy.reactivated (Context.locale ctx) room.name

                         else
                            Copy.takenOut (Context.locale ctx) 1
                        )
                    ]

                Err failure ->
                    if KlarApi.sessionEnded failure then
                        [ SessionLost ]

                    else
                        [ Notify Theme.Danger (Api.message (Context.locale ctx) failure) ]
            )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    Status.ofRecord ctx { href = "#/rooms/list", label = Copy.back (Context.locale ctx) } model.detail (\_ -> viewRecord ctx model)


viewRecord : Context -> Model -> Html Msg
viewRecord ctx model =
    Layout.stack [ Layout.gap 4 ]
        (header ctx model
            :: RemoteView.view [ RemoteView.id "room-detail", RemoteView.onRetry ReadDetail, RemoteView.settings ctx.settings ]
                model.detail
                (\detail ->
                    [ Layout.grid [ Layout.minColumn 320, Layout.gap 4 ] [ facts ctx detail.room, bookings ctx model detail ]
                    , useOf ctx model.use
                    , history ctx detail
                    ]
                )
        )


{-| The page's heading is there before the room is, and also when it cannot be read.
-}
header : Context -> Model -> Html Msg
header ctx model =
    let
        l =
            Context.locale ctx

        back =
            PageHeader.backLink { href = "#/rooms/list", label = Copy.back l }
    in
    case Remote.toMaybe model.detail of
        Nothing ->
            PageHeader.view [ back, PageHeader.title (Copy.Admin.entity l "room") ]

        Just { room } ->
            PageHeader.view (back :: about ctx room)


about : Context -> Room -> List (PageHeader.Attribute Msg)
about ctx room =
    let
        l =
            Context.locale ctx
    in
    [ PageHeader.title room.name
    , PageHeader.subtitle (room.site ++ " · " ++ Copy.Rooms.floorName l room.floor)
    , PageHeader.badges
        (if room.active then
            []

         else
            [ Badge.view [ Badge.settings ctx.settings, Badge.tone Theme.Warning ] (Copy.outOfUse l) ]
        )
    , PageHeader.actions
        (Button.view [ Button.id "room-display", Button.href (Link.internal (Links.roomDisplay room.id)), Button.newTab, Button.settings ctx.settings ] (Copy.Door.open l)
            :: Button.view [ Button.id "room-sign", Button.icon Icon.print, Button.href (Link.internal (Links.roomSign room.id ctx.today)), Button.newTab, Button.settings ctx.settings ] (Copy.doorSign l)
            :: (if List.member "room.manage" ctx.permissions then
                    [ Button.view [ Button.id "room-active", Button.onClick (SetActive room), Button.settings ctx.settings ]
                        (if room.active then
                            Copy.takeOut l

                         else
                            Copy.reactivate l
                        )
                    , Button.view [ Button.primary, Button.id "room-edit", Button.icon Icon.edit, Button.href (Link.internal (Links.roomEdit room.id)), Button.settings ctx.settings ] (Copy.edit l)
                    ]

                else
                    []
               )
        )
    ]


facts : Context -> Room -> Html Msg
facts ctx room =
    let
        l =
            Context.locale ctx
    in
    Card.view []
        [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
            ([ DescriptionList.text (Copy.capacity l) (Format.int l room.capacity)
             , DescriptionList.maybe (Copy.equipment l) (filled (List.map (Copy.Rooms.feature l) room.features))
             , DescriptionList.text (Copy.policyHelp l) (Copy.policy l room.policy)
             ]
                ++ (if room.policy == "restricted" then
                        [ DescriptionList.maybe (Copy.departments l) (filled room.departments) ]

                    else
                        []
                   )
                ++ [ DescriptionList.text (Copy.longest l) (Copy.minutes l room.maxMinutes)
                   , DescriptionList.text (Copy.notice l) (Copy.minutes l room.minNotice)
                   , DescriptionList.text (Copy.coming l) (Format.int l room.coming)
                   ]
            )
        ]


filled : List String -> Maybe String
filled texts =
    if List.isEmpty texts then
        Nothing

    else
        Just (String.join ", " texts)


bookings : Context -> Model -> Detail -> Html Msg
bookings ctx model detail =
    let
        l =
            Context.locale ctx
    in
    Card.view
        [ Card.title (Copy.bookings l)
        , Card.actions [ Link.view [ Link.settings ctx.settings ] (Link.internal (Links.room ctx detail.room.siteId)) (Copy.board l) ]
        ]
        [ if List.isEmpty detail.bookings then
            Text.muted (Copy.noBookings l)

          else
            Table.view TableMsg
                [ Table.columns
                    [ Table.text (Table.columnId "time") (Copy.Admin.time l) (\booking -> booking.from ++ "–" ++ booking.to) [ Table.unsortable ]
                    , Table.text (Table.columnId "title") (Copy.Admin.field l "title") (titleOf ctx) [ Table.unsortable ]
                    ]
                , Table.remote (Remote.Loaded detail.bookings)
                , Table.rowId Ids.string (\booking -> booking.occurrence.eventId ++ "/" ++ String.fromInt booking.occurrence.startMs)
                , Table.ariaLabel (Copy.bookings l)
                , Table.unpaged
                , Table.settings ctx.settings
                ]
                model.table
        ]


{-| A booking the reader may not open is only "Busy".
-}
titleOf : Context -> Booking -> String
titleOf ctx booking =
    if booking.occurrence.masked == Unmasked && booking.occurrence.title /= "" then
        booking.occurrence.title

    else
        Copy.booked (Context.locale ctx)


useOf : Context -> Remote RoomUse -> Html Msg
useOf ctx use =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "room-use", RemoteView.onRetry ReadUse, RemoteView.settings ctx.settings ]
            use
            (\found ->
                [ Stat.row
                    [ Stat.view [ Stat.id "room-week", Stat.label (Copy.thisWeek l), Stat.decimal 1 (toFloat found.thisWeekMinutes / 60), Stat.unit (Copy.Dashboard.hourUnit l), Stat.settings ctx.settings ]
                    , Stat.view [ Stat.id "room-used", Stat.label (Copy.used l found.weeks), Stat.value (Format.percent l 0 found.room.utilisation), Stat.settings ctx.settings ]
                    , Stat.view [ Stat.id "room-people", Stat.label (Copy.people l), Stat.decimal 1 found.room.attendees, Stat.caption (Copy.seats l found.room.capacity), Stat.settings ctx.settings ]
                    , Stat.view [ Stat.id "room-declined", Stat.label (Copy.declined l), Stat.int found.room.declined, Stat.settings ctx.settings ]
                    ]
                , Card.view [] [ HeatMap.view ctx "room-heat" found.heat ]
                ]
            )
        )


history : Context -> Detail -> Html Msg
history ctx detail =
    let
        l =
            Context.locale ctx

        side text =
            if text == "" then
                Nothing

            else
                Just text

        entry change =
            AuditLog.entry { id = change.id, actor = change.userName, action = Copy.Admin.action l change.action, at = Time.millisToPosix change.atMs }
                |> (if List.isEmpty change.changes then
                        identity

                    else
                        AuditLog.withDiff
                            (Diff.fields
                                (List.map
                                    (\c ->
                                        { label = Copy.Admin.field l c.field
                                        , before = side c.before |> Maybe.map (Copy.Admin.value l c.field)
                                        , after = side c.after |> Maybe.map (Copy.Admin.value l c.field)
                                        }
                                    )
                                    change.changes
                                )
                            )
                   )
    in
    if List.member "room.manage" ctx.permissions || List.member "audit.read" ctx.permissions then
        Card.view [ Card.title (Copy.history l) ]
            [ if List.isEmpty detail.history then
                Text.muted (Copy.noHistory l)

              else
                AuditLog.view [ AuditLog.id "room-history", AuditLog.settings ctx.settings ]
                    { label = Copy.history l, ids = Ids.int, entries = Remote.Loaded (List.map entry detail.history) }
            ]

    else
        Html.text ""
