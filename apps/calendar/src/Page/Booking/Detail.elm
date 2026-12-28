module Page.Booking.Detail exposing (Model, Msg, enter, init, overlays, quietly, update, view)

{-| One booking page for its owner (E1): the link to send, how much it is used, who has booked, what it
offers and what has happened on it.
-}

import Api
import Api.Booking as Booking exposing (Booking, Change, Detail, Page)
import Context exposing (Context, Out(..))
import Copy.Admin
import Copy.Booking as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Timeline as Timeline
import Links
import Page.Booking.Offer as Offer
import Page.Status as Status
import Time


type alias Model =
    { id : String
    , detail : Remote Detail
    , bookings : ServerList.State String Booking
    , turning : Maybe Bool
    , dialog : ConfirmDialog.State
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = GotDetail (Result Problem Detail)
    | Read
    | ListMsg (ServerList.Msg Booking)
    | GotRows String ServerList.Request (Result Problem (ServerList.Answer Booking))
    | RefreshRows
    | Turn Page Bool
    | Turned (KlarApi.Reply Page)
    | AskDelete
    | DialogMsg ConfirmDialog.Msg
    | Delete
    | Deleted (KlarApi.Reply ())
    | NoOp


init : String -> Model
init seed =
    { id = ""
    , detail = Remote.NotAsked
    , bookings = (ServerList.init "bookings" []).state
    , turning = Nothing
    , dialog = ConfirmDialog.init "booking-delete-dialog"
    , keys = KlarApi.keys (seed ++ "-booking-page")
    , openings = KlarApi.keys (seed ++ "-booking-page-dialog")
    }


enter : Context -> String -> Model -> ( Model, Cmd Msg )
enter ctx id model =
    let
        known =
            if model.id == id then
                model

            else
                again { model | id = id }
    in
    read ctx known


{-| The page as it opens, for the id it has now; the keys of its writes go on.
-}
again : Model -> Model
again model =
    let
        fresh =
            init ""
    in
    { fresh | id = model.id, keys = model.keys, openings = model.openings }


{-| Somebody booked, moved or cancelled while the page was open.
-}
quietly : Context -> Model -> ( Model, Cmd Msg )
quietly =
    read


read : Context -> Model -> ( Model, Cmd Msg )
read ctx model =
    let
        ( next, cmd ) =
            follow ctx model (ServerList.refresh model.bookings)
    in
    ( { next | detail = Remote.refresh model.detail }, Cmd.batch [ Booking.detail model.id GotDetail, cmd ] )


follow : Context -> Model -> ServerList.Step String Booking -> ( Model, Cmd Msg )
follow ctx model step =
    ( { model | bookings = step.state }
    , Cmd.batch (Cmd.map ListMsg step.cmd :: List.map (\request -> Booking.bookings model.id (fieldsOf ctx) request (GotRows model.id request)) step.requests)
    )


fieldsOf : Context -> List (Rule.Field Booking)
fieldsOf ctx =
    let
        l =
            Context.locale ctx
    in
    [ Rule.choiceField "status"
        (Copy.status l)
        [ { value = "booked", label = Copy.isBooked l }, { value = "past", label = Copy.isPast l }, { value = "cancelled", label = Copy.isCancelled l } ]
        .status
        |> Rule.withOperators [ Rule.Is ]
    ]


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx

        quiet ( next, cmd ) =
            ( next, cmd, [] )

        lost failure otherwise =
            if KlarApi.sessionEnded failure then
                [ SessionLost ]

            else
                otherwise
    in
    case msg of
        GotDetail result ->
            ( { model | detail = Remote.settle model.detail result }, Cmd.none, [] )

        Read ->
            read ctx model |> quiet

        ListMsg inner ->
            follow ctx model (ServerList.update inner model.bookings) |> quiet

        GotRows id request result ->
            if id == model.id then
                follow ctx model (ServerList.update (ServerList.got request result) model.bookings) |> quiet

            else
                ( model, Cmd.none, [] )

        RefreshRows ->
            follow ctx model (ServerList.refresh model.bookings) |> quiet

        Turn page on ->
            Api.write (Booking.setActive on page) Turned model.keys
                |> (\( keys, cmd ) -> ( { model | keys = keys, turning = Just on }, cmd, [] ))

        Turned reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( next, cmd ) =
                    -- The history has a new line, or another window changed the page first.
                    read ctx { model | keys = keys, turning = Nothing }
            in
            case result of
                Ok page ->
                    ( { next | detail = Remote.map (\detail -> { detail | page = page }) next.detail }, cmd, [ Notify Theme.Success (Copy.turned l page.active page.title) ] )

                Err failure ->
                    ( next, cmd, lost failure [ Notify Theme.Danger (Api.message l failure) ] )

        AskDelete ->
            let
                ( openings, keys ) =
                    KlarApi.newKeys model.openings
            in
            ConfirmDialog.open "booking-delete" model.dialog |> Tuple.mapBoth (\dialog -> { model | dialog = dialog, openings = openings, keys = keys }) (Cmd.map DialogMsg) |> quiet

        DialogMsg inner ->
            ConfirmDialog.update inner model.dialog |> Tuple.mapBoth (\dialog -> { model | dialog = dialog }) (Cmd.map DialogMsg) |> quiet

        Delete ->
            Api.write (Booking.remove model.id) Deleted model.keys
                |> (\( keys, cmd ) -> ( { model | keys = keys, dialog = ConfirmDialog.setBusy model.dialog }, cmd, [] ))

        Deleted reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok () ) ->
                    let
                        ( _, closing ) =
                            ConfirmDialog.close model.dialog
                    in
                    ( again { model | id = "", keys = keys }
                    , Cmd.map DialogMsg closing
                    , [ Notify Theme.Success (Copy.deleted l (titleOf model)), Go Links.bookingPages ]
                    )

                ( keys, Err failure ) ->
                    ( { model | keys = keys, dialog = ConfirmDialog.setFailed failure model.dialog }, Cmd.none, lost failure [] )

        NoOp ->
            ( model, Cmd.none, [] )


titleOf : Model -> String
titleOf model =
    Remote.toMaybe model.detail |> Maybe.map (.page >> .title) |> Maybe.withDefault ""



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    Status.ofRecord ctx { href = Links.bookingPages, label = Copy.back (Context.locale ctx) } model.detail (\_ -> viewRecord ctx model)


viewRecord : Context -> Model -> Html Msg
viewRecord ctx model =
    Layout.stack [ Layout.gap 4 ]
        (header ctx model
            :: RemoteView.view [ RemoteView.id "booking-detail", RemoteView.onRetry Read, RemoteView.settings ctx.settings ]
                model.detail
                (\detail ->
                    [ if detail.page.problem == "" then
                        Html.text ""

                      else
                        Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Copy.roomProblem (Context.locale ctx))
                    , link ctx detail.page
                    , numbers ctx detail
                    , bookings ctx model
                    , Layout.grid [ Layout.minColumn 320, Layout.gap 4 ] [ offer ctx detail.page, history ctx detail.history ]
                    ]
                )
        )


{-| The page's heading is there before the page is read, and also when it cannot be read.
-}
header : Context -> Model -> Html Msg
header ctx model =
    let
        l =
            Context.locale ctx

        back =
            PageHeader.backLink { href = Links.bookingPages, label = Copy.back l }
    in
    case Remote.toMaybe model.detail of
        Nothing ->
            PageHeader.view [ back, PageHeader.title (Copy.Admin.entity l "booking") ]

        Just { page } ->
            PageHeader.view (back :: about ctx model.turning page)


about : Context -> Maybe Bool -> Page -> List (PageHeader.Attribute Msg)
about ctx turning page =
    let
        l =
            Context.locale ctx
    in
    [ PageHeader.title page.title
    , PageHeader.subtitle
        (if page.mine then
            Copy.minutes l page.minutes

         else
            Copy.minutes l page.minutes ++ " · " ++ page.ownerName
        )
    , PageHeader.actions
        [ if not page.ownerActive then
            Badge.view [ Badge.tone Theme.Warning, Badge.settings ctx.settings ] (Copy.ownerLeft l)

          else
            Switch.view
                [ Switch.id "booking-active"
                , Switch.label (Copy.active l)
                , Switch.checked (Maybe.withDefault page.active turning)
                , Switch.loading (turning /= Nothing)
                , Switch.onCheck (Turn page)
                , Switch.settings ctx.settings
                ]
        , Button.view [ Button.id "booking-delete", Button.icon Icon.trash, Button.onClick AskDelete, Button.settings ctx.settings ] (Copy.deletePage l)
        , Button.view [ Button.primary, Button.id "booking-edit", Button.icon Icon.edit, Button.href (Link.internal (Links.bookingPageEdit page.id)), Button.settings ctx.settings ] (Copy.edit l)
        ]
    ]


{-| The address is there to be marked and copied: the app has no port for the clipboard.
-}
link : Context -> Page -> Html Msg
link ctx page =
    let
        l =
            Context.locale ctx
    in
    Card.view []
        [ Layout.stack [ Layout.gap 3 ]
            [ TextInput.view
                [ TextInput.id "booking-link"
                , TextInput.label (Copy.link l)
                , TextInput.hint (Copy.linkHelp l)
                , TextInput.value (Links.publicPage ctx page.slug)
                , TextInput.onInput (\_ -> NoOp)
                , TextInput.readOnly True
                , TextInput.verbatim
                , TextInput.settings ctx.settings
                ]
            , if page.active && page.ownerActive then
                Layout.row [] [ Button.view [ Button.id "booking-open", Button.icon Icon.externalLink, Button.href (Link.internal (Links.publicPageHere page.slug)), Button.newTab, Button.settings ctx.settings ] (Copy.openPage l) ]

              else
                Html.text ""
            ]
        ]


numbers : Context -> Detail -> Html Msg
numbers ctx detail =
    let
        l =
            Context.locale ctx

        stat id label n =
            Stat.view [ Stat.id id, Stat.label label, Stat.int n, Stat.settings ctx.settings ]
    in
    Stat.row
        [ stat "booking-upcoming" (Copy.upcoming l) detail.upcoming
        , stat "booking-recent" (Copy.recent l) detail.recent
        , stat "booking-held" (Copy.held l) detail.held
        , stat "booking-cancelled" (Copy.isCancelled l) detail.cancelled
        ]


bookings : Context -> Model -> Html Msg
bookings ctx model =
    let
        l =
            Context.locale ctx

        id =
            Table.columnId
    in
    Card.view [ Card.title (Copy.bookings l) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg
                [ FilterBar.fields (fieldsOf ctx), FilterBar.ariaLabel (Copy.searchBookings l), FilterBar.settings ctx.settings, FilterBar.onRetry RefreshRows ]
                model.bookings
            , ServerList.viewTable ListMsg
                [ Table.columns
                    [ Table.link (id "guest") (Copy.who l) { text = .guest, target = Links.event >> Link.internal } []
                    , Table.dateTime (id "start") (Copy.when l) (.startMs >> Time.millisToPosix) []
                    , Table.status (id "status") (Copy.status l) (statusOf ctx) []
                    , Table.text (id "email") (Copy.email l) .email []
                    , Table.text (id "note") (Copy.note l) .note [ Table.wrap ]
                    ]
                , Table.rowId Ids.string .id
                , Table.ariaLabel (Copy.bookings l)
                , Table.sortableColumns [ id "guest", id "start" ]
                , Table.onRetry RefreshRows
                , Table.emptyState [ EmptyState.icon Icon.calendar, EmptyState.title (Copy.noBookings l) ]
                , Table.settings ctx.settings
                ]
                model.bookings
            ]
        ]


statusOf : Context -> Booking -> ( Theme.Tone, String )
statusOf ctx booking =
    let
        l =
            Context.locale ctx
    in
    case booking.status of
        "cancelled" ->
            ( Theme.Danger, Copy.isCancelled l )

        "past" ->
            ( Theme.Neutral, Copy.isPast l )

        _ ->
            ( Theme.Success, Copy.isBooked l )


offer : Context -> Page -> Html Msg
offer ctx page =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.details l) ]
        [ DescriptionList.view [ DescriptionList.settings ctx.settings ] (Offer.items l page page) ]


history : Context -> List Change -> Html Msg
history ctx changes =
    let
        l =
            Context.locale ctx

        event change =
            Timeline.event (String.fromInt change.id)
                (Time.millisToPosix change.atMs)
                (Copy.historyLine l { action = change.action, guest = change.guest, user = change.userName, at = Settings.dateTime ctx.settings (Time.millisToPosix change.startMs) })
                |> Timeline.withIcon (iconOf change.action)
    in
    Card.view [ Card.title (Copy.history l) ]
        [ Timeline.view
            [ Timeline.id "booking-history", Timeline.compact, Timeline.headingLevel 3, Timeline.maxHeight 420, Timeline.emptyTitle (Copy.noHistory l), Timeline.ariaLabel (Copy.history l), Timeline.settings ctx.settings ]
            (List.map event changes)
        ]


iconOf : String -> Icon.Icon
iconOf action =
    case action of
        "booking.create" ->
            Icon.check

        "booking.cancel" ->
            Icon.ban

        "booking.move" ->
            Icon.clock

        _ ->
            Icon.edit


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    let
        l =
            Context.locale ctx
    in
    [ ConfirmDialog.view DialogMsg
        [ ConfirmDialog.message (Copy.deleteHelp l)
        , ConfirmDialog.confirmLabel (Copy.confirmDelete l)
        , ConfirmDialog.cancelLabel (Copy.keep l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm Delete
        , ConfirmDialog.settings ctx.settings
        ]
        model.dialog
        (Copy.askDelete l (titleOf model))
    ]
