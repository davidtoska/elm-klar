module Page.Event exposing (Model, Msg, Target, enter, init, update, view)

{-| The page of one event (`#/event/<calendar>/<event>?at=<start>`): when, where, the rule in
words, the room, the guests with their replies and the time at their own place, and the history.

This is the pattern for the app's detail pages, and the part to copy is small:

  - `Model` holds the `Remote` of the one record and the state of the parts that scroll or
    switch (the tabs, the guest list). A page with no record yet asks for nothing.
  - `enter` is called when the page opens, for every address of it: it asks the server again,
    and the answer is dropped when the person has gone to another event meanwhile.
  - `view` is a page header outside the `RemoteView` (so there is one `h1` in every state) and
    the body inside it. A record the server does not know is the Not found page, not an error.
  - What the person may not read arrives masked from the server, so the page draws less and never
    has to decide what is secret.

-}

import Api
import Api.EventDetail as EventDetail exposing (Detail, Guest)
import Api.Occurrences exposing (Mask(..), Occurrence)
import Array exposing (Array)
import Context exposing (Context, Out(..))
import Copy.Event as Copy
import Copy.Replies as ReplyCopy
import Html exposing (Html)
import Klar.AuditLog as AuditLog
import Klar.Badge as Badge
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Button as Button
import Klar.Date as Date
import Klar.DescriptionList as DescriptionList
import Klar.Diff as Diff
import Klar.EmptyState as EmptyState
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Recurrence as Recurrence
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.VirtualList as VirtualList
import Occurrence
import Page.Event.Reply as Reply
import Page.Status as Status
import Route
import Time
import When


{-| Which occurrence of which event: `at` is its start in milliseconds, none means the next one.
-}
type alias Target =
    { calendarId : String
    , eventId : String
    , at : Maybe Int
    }


type Tab
    = DetailsTab
    | HistoryTab


type alias Model =
    { target : Maybe Target
    , detail : Remote Detail
    , tabs : Tabs.State Tab
    , guests : VirtualList.State
    , guestRows : Array Guest
    , reply : Reply.Model
    }


type Msg
    = Got Target (Result Api.Failure Detail)
    | TabsMsg (Tabs.Msg Tab)
    | GuestsMsg VirtualList.Msg
    | ReplyMsg Reply.Msg
    | Retry


init : Model
init =
    { target = Nothing
    , detail = Remote.NotAsked
    , tabs = Tabs.init "event-tabs" DetailsTab
    , guests = VirtualList.init "event-guests"
    , guestRows = Array.empty
    , reply = Reply.init ""
    }


{-| The page opened on an address (or the person signed in on it): ask for the event.
-}
enter : Target -> Model -> ( Model, Cmd Msg )
enter target model =
    ( { model
        | target = Just target
        , detail = Remote.Loading
        , tabs = Tabs.setActive DetailsTab model.tabs
        , guests = VirtualList.reset model.guests
        , guestRows = Array.empty
        , reply = Reply.init ""
      }
    , EventDetail.get target (Got target)
    )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Got target result ->
            if model.target == Just target then
                ( { model
                    | detail = Remote.settle model.detail (Result.mapError Api.toProblem result)
                    , reply =
                        -- Read again after an answer: what is typed or chosen stays.
                        case Remote.toMaybe model.detail of
                            Nothing ->
                                Reply.init (result |> Result.map .comment |> Result.withDefault "")

                            Just _ ->
                                model.reply
                    , guestRows = result |> Result.map (.guests >> Array.fromList) |> Result.withDefault Array.empty
                  }
                , Cmd.none
                , []
                )

            else
                ( model, Cmd.none, [] )

        TabsMsg inner ->
            Tabs.update inner model.tabs
                |> Tuple.mapBoth (\tabs -> { model | tabs = tabs }) (Cmd.map TabsMsg)
                |> quiet

        GuestsMsg inner ->
            VirtualList.update inner model.guests
                |> Tuple.mapBoth (\guests -> { model | guests = guests }) (Cmd.map GuestsMsg)
                |> quiet

        ReplyMsg inner ->
            let
                ( reply, cmd, result ) =
                    Reply.update ctx inner model.reply

                next =
                    { model | reply = reply }
            in
            case result of
                Reply.Quiet ->
                    ( next, Cmd.map ReplyMsg cmd, [] )

                Reply.Answered response ->
                    ( { next | detail = Remote.refresh model.detail }
                    , ask model
                    , [ Notify Theme.Success (ReplyCopy.answered (Context.locale ctx) Nothing response (Remote.toMaybe model.detail |> Maybe.map (.occurrence >> .title) |> Maybe.withDefault "")), Reload ]
                    )

                Reply.Refused failure ->
                    ( next
                    , Cmd.none
                    , [ Notify Theme.Danger
                            (if failure.message == "" then
                                ReplyCopy.answerFailed (Context.locale ctx)

                             else
                                failure.message
                            )
                      ]
                    )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, ask model, [] )


quiet : ( Model, Cmd Msg ) -> ( Model, Cmd Msg, List Out )
quiet ( model, cmd ) =
    ( model, cmd, [] )


ask : Model -> Cmd Msg
ask model =
    case model.target of
        Just target ->
            EventDetail.get target (Got target)

        Nothing ->
            Cmd.none



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    case model.detail of
        Remote.Failed problem ->
            if Remote.kind problem == Remote.notFound then
                Status.notFound ctx

            else
                page ctx model

        _ ->
            page ctx model


page : Context -> Model -> Html Msg
page ctx model =
    Layout.stack [ Layout.gap 4 ]
        [ header ctx model
        , Layout.stack []
            (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.settings ctx.settings ] model.detail (body ctx model))
        ]


header : Context -> Model -> Html Msg
header ctx model =
    let
        l =
            Context.locale ctx

        loaded =
            Remote.toMaybe model.detail

        heading =
            loaded |> Maybe.map (.occurrence >> .title) |> Maybe.withDefault ""
    in
    PageHeader.view
        ([ PageHeader.title (Copy.pageTitle l)
         , PageHeader.breadcrumbs
            (Breadcrumbs.viewStatic
                [ Breadcrumbs.items
                    [ Breadcrumbs.link { label = Copy.calendarCrumb l, href = "#/" }
                    , Breadcrumbs.link { label = Copy.eventsCrumb l, href = "#/events" }
                    , Breadcrumbs.text (Copy.pageTitle l)
                    ]
                , Breadcrumbs.settings ctx.settings
                ]
            )
         ]
            ++ (if heading == "" then
                    []

                else
                    [ PageHeader.subtitle heading ]
               )
            ++ (case loaded of
                    Just detail ->
                        [ PageHeader.badges (badges ctx detail.occurrence)
                        , PageHeader.actions (inCalendar ctx detail.occurrence :: editButton ctx detail)
                        ]

                    Nothing ->
                        []
               )
        )


badges : Context -> Occurrence -> List (Html msg)
badges ctx o =
    let
        l =
            Context.locale ctx
    in
    List.filterMap identity
        [ if o.status == "confirmed" || o.masked /= Unmasked then
            Nothing

          else
            Just (Badge.view [ Badge.tone (statusTone o.status), Badge.settings ctx.settings ] (Copy.statusName l o.status))
        , if o.eventType == "default" || o.masked /= Unmasked then
            Nothing

          else
            Just (Badge.view [ Badge.tone Theme.Info, Badge.settings ctx.settings ] (Copy.eventType l o.eventType))
        , if o.masked == Unmasked then
            Nothing

          else
            Just (Badge.view [ Badge.tone Theme.Neutral, Badge.settings ctx.settings ] o.title)
        ]


statusTone : String -> Theme.Tone
statusTone state =
    case state of
        "cancelled" ->
            Theme.Danger

        "tentative" ->
            Theme.Warning

        _ ->
            Theme.Success


inCalendar : Context -> Occurrence -> Html msg
inCalendar ctx o =
    let
        day =
            Date.fromPosix ctx.zone (Time.millisToPosix o.startMs)
    in
    Button.view
        [ Button.settings ctx.settings
        , Button.id "event-in-calendar"
        , Button.icon Icon.calendar
        , Button.href (Link.internal (Route.href (Route.Dated Route.DayMode day)))
        ]
        (Copy.goToCalendar (Context.locale ctx))


{-| Edit, for a writer of the event, timed or all-day. For one date of a timed series the
address names that occurrence (`at`, its wall clock in the event's zone), and the editor asks
which events change (N10). A series whose rule the app does not read is read-only.
-}
editButton : Context -> Detail -> List (Html msg)
editButton ctx detail =
    let
        o =
            detail.occurrence

        occurrence =
            if o.recurring && o.seriesId == "" && detail.wallStart /= "" then
                "?at=" ++ String.fromInt o.startMs ++ "&start=" ++ detail.wallStart ++ "&end=" ++ detail.wallEnd

            else
                ""
    in
    if Context.mayWrite ctx && (o.role == "writer" || o.role == "owner") && not o.unsupported then
        [ Button.view
            [ Button.settings ctx.settings
            , Button.id "event-edit"
            , Button.icon Icon.edit
            , Button.href (Link.internal (Route.href (Route.EventEdit (Just { calendarId = o.calendarId, eventId = o.eventId })) ++ occurrence))
            ]
            (Copy.edit (Context.locale ctx))
        ]

    else
        []


body : Context -> Model -> Detail -> List (Html Msg)
body ctx model detail =
    let
        l =
            Context.locale ctx
    in
    if detail.occurrence.masked /= Unmasked then
        [ Layout.stack [ Layout.gap 4 ]
            [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
                [ DescriptionList.html (Copy.when l) (whenView ctx detail)
                , DescriptionList.text (Copy.calendar l) detail.calendarName
                ]
            , Text.muted (Copy.maskedHelp l detail.occurrence.title)
            ]
        ]

    else
        [ Tabs.view TabsMsg
            [ Tabs.ariaLabel (Copy.pageTitle l)
            , Tabs.settings ctx.settings
            , Tabs.tabs
                [ Tabs.tab DetailsTab (Copy.detailsTab l) |> Tabs.withPanel (\_ -> detailsPanel ctx model detail)
                , Tabs.tab HistoryTab (Copy.historyTab l) |> Tabs.withPanel (\_ -> historyPanel ctx detail)
                ]
            ]
            model.tabs
        ]



-- THE DETAILS


detailsPanel : Context -> Model -> Detail -> Html Msg
detailsPanel ctx model detail =
    let
        l =
            Context.locale ctx

        o =
            detail.occurrence

        organiser =
            detail.guests
                |> List.filter .organizer
                |> List.head
                |> Maybe.map (\g -> nameOf g)
                |> Maybe.withDefault o.organizerName
    in
    Layout.stack [ Layout.gap 6 ]
        [ DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings ctx.settings ]
            [ DescriptionList.html (Copy.when l) (whenView ctx detail)
            , DescriptionList.text (Copy.repeats l) (ruleText l detail)
            , DescriptionList.text (Copy.calendar l) detail.calendarName
            , DescriptionList.text (Copy.organiser l) organiser
            , DescriptionList.values (Copy.room l)
                (if List.isEmpty detail.rooms then
                    [ Text.muted (Copy.noRoom l) ]

                 else
                    List.map (roomView l o.recurring) detail.rooms
                )
            , DescriptionList.maybe (Copy.place l) (nonEmpty o.location)
            , DescriptionList.text (Copy.visibility l) (Copy.visibilityName l detail.visibility)
            , DescriptionList.html (Copy.myReply l) (myReply l o)
            , DescriptionList.html (Copy.status l) (Badge.status (statusTone o.status) (Copy.statusName l o.status))
            , DescriptionList.html (Copy.description l)
                (if detail.description == "" then
                    Text.muted "-"

                 else
                    Markdown.view [ Markdown.settings ctx.settings ] detail.description
                )
                |> DescriptionList.fullWidth
            ]
        , if detail.canReply then
            Layout.stack [ Layout.gap 2 ]
                [ Text.heading (ReplyCopy.yourReply l Nothing)
                , Reply.view ctx detail model.reply |> Html.map ReplyMsg
                ]

          else
            Html.text ""
        , guestsView ctx model detail
        ]


{-| A room and what became of the request for it. One date of a series can lose the room alone.
-}
roomView : Locale -> Bool -> EventDetail.Room -> Html msg
roomView l recurring room =
    let
        lost =
            List.filter ((/=) "")
                [ if recurring then
                    Copy.noRoomOnDate l

                  else
                    ""
                , room.comment
                ]
                |> String.join ". "
    in
    Layout.row [ Layout.gap 2, Layout.alignCenter, Layout.wrap ]
        (Html.text (Copy.roomWith l room.name room.capacity)
            :: (case room.response of
                    "declined" ->
                        [ Badge.status Theme.Danger (Copy.roomAnswer l room.response), Text.muted lost ]

                    "needsAction" ->
                        [ Badge.status Theme.Warning (Copy.roomAnswer l room.response) ]

                    _ ->
                        []
               )
        )


nonEmpty : String -> Maybe String
nonEmpty text =
    if String.isEmpty (String.trim text) then
        Nothing

    else
        Just text


myReply : Locale -> Occurrence -> Html msg
myReply l o =
    if o.response == "" then
        Text.muted "-"

    else
        Badge.status (replyTone o.response) (Copy.replyLabel l o.response)


whenView : Context -> Detail -> Html msg
whenView ctx detail =
    let
        l =
            Context.locale ctx

        o =
            detail.occurrence

        mine =
            When.range ctx o

        there =
            case detail.when of
                Just local ->
                    if local.zone /= ctx.zoneName then
                        [ Text.muted (Copy.localAt l local.zone (local.start ++ "–" ++ local.end)) ]

                    else
                        []

                Nothing ->
                    []
    in
    Layout.stack [ Layout.gap 1 ]
        (Html.div [] [ Html.text mine ]
            :: (case ( o.moved, o.originalStartMs ) of
                    ( True, Just ms ) ->
                        [ Text.muted (Copy.movedFrom l (Format.dateTime l ctx.zone (Time.millisToPosix ms))) ]

                    ( True, Nothing ) ->
                        [ Text.muted (Copy.changedOccurrence l) ]

                    _ ->
                        []
               )
            ++ there
        )


{-| The rule in words, in the language of the page. A rule `Klar.Recurrence` cannot read is
said so, and the raw lines are not shown as if they were understood.
-}
ruleText : Locale -> Detail -> String
ruleText l detail =
    if detail.occurrence.unsupported then
        Copy.unsupportedRule l ++ ": " ++ detail.occurrence.rule

    else if detail.occurrence.seriesId /= "" then
        Copy.oneOfSeries l (detail.series |> Maybe.andThen (\series -> ruleInWords l series.start (List.filter (String.startsWith "RRULE") series.recurrence)))

    else if List.isEmpty detail.recurrence && not detail.occurrence.recurring then
        Copy.doesNotRepeat l

    else
        ruleInWords l detail.seriesStart detail.recurrence |> Maybe.withDefault (Copy.unsupportedRule l)


ruleInWords : Locale -> String -> List String -> Maybe String
ruleInWords l start lines =
    Date.fromIso start
        |> Maybe.andThen (\date -> Occurrence.ruleFrom date lines)
        |> Maybe.map (Recurrence.describe l)



-- THE GUESTS


{-| A list this long is drawn through `VirtualList`: only the rows in view are on the page.
-}
virtualFrom : Int
virtualFrom =
    50


guestsView : Context -> Model -> Detail -> Html Msg
guestsView ctx model detail =
    let
        l =
            Context.locale ctx

        count response n =
            if n == 0 then
                Nothing

            else
                Just (Badge.view [ Badge.tone (replyTone response), Badge.settings ctx.settings ] (Copy.tallyLabel l response n))

        tally =
            detail.tally
    in
    if List.isEmpty detail.guests then
        Layout.stack [ Layout.gap 2 ] [ Text.heading (Copy.guestsLabel l), Text.muted (Copy.guestCount l 0) ]

    else
        Layout.stack [ Layout.gap 2 ]
            [ Text.heading (Copy.guestsLabel l ++ " · " ++ Copy.guestCount l (List.length detail.guests))
            , Layout.row [ Layout.gap 2, Layout.wrap ]
                (List.filterMap identity
                    [ count "accepted" tally.accepted
                    , count "tentative" tally.tentative
                    , count "declined" tally.declined
                    , count "needsAction" tally.needsAction
                    ]
                )
            , if List.length detail.guests >= virtualFrom then
                VirtualList.list GuestsMsg
                    [ VirtualList.height 360, VirtualList.density Theme.Compact ]
                    { label = Copy.guestsLabel l, items = model.guestRows, viewRow = guestContent ctx }
                    model.guests

              else
                ListItem.list [ ListItem.ariaLabel (Copy.guestsLabel l), ListItem.density Theme.Compact, ListItem.bordered ]
                    (List.map (\guest -> ListItem.view (guestAttributes ctx guest) (nameOf guest)) detail.guests)
            ]


nameOf : Guest -> String
nameOf guest =
    if String.isEmpty guest.name then
        guest.email

    else
        guest.name


guestContent : Context -> Guest -> Html msg
guestContent ctx guest =
    ListItem.content (guestAttributes ctx guest) (nameOf guest)


guestAttributes : Context -> Guest -> List (ListItem.Attribute msg)
guestAttributes ctx guest =
    let
        l =
            Context.locale ctx

        local =
            case guest.local of
                Just there ->
                    Copy.localAt l there.zone (there.start ++ "–" ++ there.end)
                        ++ (if there.dayShift /= 0 then
                                ", " ++ Copy.dayShift l there.dayShift

                            else
                                ""
                           )

                Nothing ->
                    ""

        notes =
            List.filter ((/=) "")
                [ if String.isEmpty guest.name then
                    ""

                  else
                    guest.email
                , local
                , guest.comment
                , if guest.optional then
                    Copy.optional l

                  else
                    ""
                ]
    in
    [ ListItem.avatar (nameOf guest)
    , ListItem.secondary (String.join " · " notes)
    , ListItem.meta
        (Copy.replyLabel l guest.response
            ++ (if guest.external then
                    " · " ++ Copy.external l

                else
                    ""
               )
        )
    , ListItem.accent (replyTone guest.response)
    ]


replyTone : String -> Theme.Tone
replyTone response =
    case response of
        "accepted" ->
            Theme.Success

        "tentative" ->
            Theme.Warning

        "declined" ->
            Theme.Danger

        _ ->
            Theme.Neutral



-- THE HISTORY


historyPanel : Context -> Detail -> Html Msg
historyPanel ctx detail =
    let
        l =
            Context.locale ctx

        entry row =
            AuditLog.entry { id = row.id, actor = row.actor, action = Copy.trailAction l row, at = Time.millisToPosix row.atMs }
                |> (if List.isEmpty row.changes then
                        identity

                    else
                        AuditLog.withDiff
                            (Diff.fields
                                (List.map (\change -> { label = change.field, before = nonEmpty change.before, after = nonEmpty change.after }) row.changes)
                            )
                   )
    in
    if List.isEmpty detail.trail then
        EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.icon Icon.clock, EmptyState.title (Copy.historyTab l), EmptyState.description (Copy.historyEmpty l) ]

    else
        AuditLog.view [ AuditLog.id "event-history", AuditLog.settings ctx.settings ]
            { label = Copy.historyLabel l
            , ids = Ids.int
            , entries = Remote.Loaded (List.map entry detail.trail)
            }
