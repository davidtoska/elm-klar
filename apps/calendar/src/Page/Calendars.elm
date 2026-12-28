module Page.Calendars exposing (Model, Msg, enter, init, overlays, quietly, update, view)

{-| The person's calendars (screen 26, N19b): their own and those shared with them, on or off the
list in the side bar; and the page of one calendar, with the form the dialog of the side bar has.
-}

import Api
import Api.Calendars as Calendars exposing (Item)
import CalendarSettings
import Context exposing (Context, Out(..))
import Copy.Calendars
import Copy.Settings as Copy
import Gcal exposing (AccessRole(..))
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.RemoteView as RemoteView
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Calendars.Feeds as Feeds
import Route
import Ui


type Tab
    = Mine
    | Subscribed


type alias Model =
    { items : Remote (List Item)
    , open : Maybe String
    , tabs : Tabs.State Tab
    , form : CalendarSettings.Model
    , feeds : Feeds.Model
    , busy : Maybe String
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Problem (List Item))
    | TabsMsg (Tabs.Msg Tab)
    | FormMsg CalendarSettings.Msg
    | FeedsMsg Feeds.Msg
    | Subscribe Item Bool
    | Subscribed_ Bool (KlarApi.Reply Item)
    | New
    | Retry


init : String -> Model
init seed =
    { items = Remote.NotAsked
    , open = Nothing
    , tabs = Tabs.init "calendars-tabs" Mine
    , form = CalendarSettings.initPage seed
    , feeds = Feeds.init seed
    , busy = Nothing
    , keys = KlarApi.keys (seed ++ "-calendars")
    }


enter : Maybe String -> Model -> ( Model, Cmd Msg )
enter open model =
    ( { model | open = open, form = CalendarSettings.again model.form, feeds = Feeds.again model.feeds, items = Remote.refresh model.items }, Calendars.fetch Got )


{-| The lists are read again after a change made elsewhere on the page; an open form keeps its text.
-}
quietly : Model -> ( Model, Cmd Msg )
quietly model =
    ( model, Calendars.fetch Got )


opened : Model -> Maybe Item
opened model =
    Remote.toMaybe model.items
        |> Maybe.withDefault []
        |> List.filter (\item -> Just item.id == model.open)
        |> List.head


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        Got result ->
            let
                next =
                    { model | items = Remote.settle model.items result }
            in
            case ( result, opened next ) of
                ( Ok _, Just item ) ->
                    if CalendarSettings.shows item.id model.form then
                        ( next, Cmd.none, [] )

                    else
                        let
                            ( form, cmd ) =
                                CalendarSettings.openPage (Calendars.entry item) model.form

                            ( feeds, feedsCmd ) =
                                if hasFeeds item then
                                    Feeds.enter item.id model.feeds

                                else
                                    ( Feeds.again model.feeds, Cmd.none )
                        in
                        ( { next | form = form, feeds = feeds }, Cmd.batch [ Cmd.map FormMsg cmd, Cmd.map FeedsMsg feedsCmd ], [] )

                ( Err failure, _ ) ->
                    ( next
                    , Cmd.none
                    , if KlarApi.sessionEnded failure then
                        [ SessionLost ]

                      else
                        []
                    )

                _ ->
                    ( next, Cmd.none, [] )

        TabsMsg inner ->
            Tabs.update inner model.tabs |> (\( tabs, cmd ) -> ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, [] ))

        FormMsg inner ->
            CalendarSettings.update ctx inner model.form |> (\( form, cmd, outs ) -> ( { model | form = form }, Cmd.map FormMsg cmd, outs ))

        FeedsMsg inner ->
            Feeds.update ctx inner model.feeds |> (\( feeds, cmd, outs ) -> ( { model | feeds = feeds }, Cmd.map FeedsMsg cmd, outs ))

        Subscribe item listed ->
            let
                ( keys, cmd ) =
                    Api.writeAnew (Calendars.subscribe item.id listed) (Subscribed_ listed) model.keys
            in
            ( { model | busy = Just item.id, keys = keys }, cmd, [] )

        Subscribed_ listed reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok item ) ->
                    ( { model
                        | busy = Nothing
                        , keys = keys
                        , items =
                            Remote.map
                                (List.map
                                    (\old ->
                                        if old.id == item.id then
                                            item

                                        else
                                            old
                                    )
                                )
                                model.items
                      }
                    , Cmd.none
                    , [ Notify Theme.Success
                            (if listed then
                                Copy.added l item.name

                             else
                                Copy.removed l item.name
                            )
                      , Reload
                      ]
                    )

                ( keys, Err failure ) ->
                    ( { model | busy = Nothing, keys = keys }, Cmd.none, [ Notify Theme.Danger (Api.message l failure) ] )

        New ->
            ( model, Cmd.none, [ NewCalendar "calendars-new" ] )

        Retry ->
            ( { model | items = Remote.refresh model.items }, Calendars.fetch Got, [] )


{-| Only the owner gives a calendar an address; a copy of a Google calendar has Google's.
The view asks for the permission as well; the read does not, because the list may be here before the
permissions are.
-}
hasFeeds : Item -> Bool
hasFeeds item =
    item.role == Owner && not item.external


overlays : Context -> Model -> List (Overlay Msg)
overlays ctx model =
    List.map (Overlay.map FeedsMsg) (Feeds.overlays ctx model.feeds) ++ List.map (Overlay.map FormMsg) (CalendarSettings.overlaysPage ctx model.form)


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    case model.open of
        Nothing ->
            Layout.stack [ Layout.gap 5 ]
                [ PageHeader.view
                    [ PageHeader.title (Copy.calendars l)
                    , PageHeader.subtitle (Copy.calendarsSubtitle l)
                    , PageHeader.actions
                        (if Context.mayWrite ctx then
                            [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "calendars-new", Button.onClick New, Button.settings ctx.settings ] (Copy.Calendars.newCalendar l) ]

                         else
                            []
                        )
                    ]
                , Layout.stack [ Layout.gap 3 ]
                    (RemoteView.view (remote ctx) model.items (\items -> [ lists ctx l model items ]))
                ]

        Just _ ->
            Layout.stack [ Layout.gap 5 ]
                (PageHeader.view
                    ([ PageHeader.backLink { href = Route.href (Route.Calendars Nothing), label = Copy.calendarFrom l } ]
                        ++ (case opened model of
                                Just item ->
                                    [ PageHeader.title item.name, PageHeader.subtitle (facts l item) ]

                                Nothing ->
                                    [ PageHeader.title (Copy.calendars l) ]
                           )
                    )
                    :: RemoteView.view (remote ctx)
                        model.items
                        (\_ ->
                            case opened model of
                                Just item ->
                                    [ Layout.stack [ Layout.gap 5 ]
                                        [ CalendarSettings.viewPage ctx model.form |> Html.map FormMsg
                                        , if hasFeeds item && Context.mayWrite ctx then
                                            Feeds.view ctx model.feeds |> Html.map FeedsMsg

                                          else
                                            Html.text ""
                                        ]
                                    ]

                                Nothing ->
                                    [ EmptyState.view
                                        [ EmptyState.settings ctx.settings
                                        , EmptyState.title (Copy.calendarGone l)
                                        , EmptyState.description (Copy.calendarGoneHelp l)
                                        , EmptyState.actions [ Button.view [ Button.href (Link.internal (Route.href (Route.Calendars Nothing))), Button.settings ctx.settings ] (Copy.calendarFrom l) ]
                                        ]
                                    ]
                        )
                )


remote : Context -> List (RemoteView.Attribute Msg)
remote ctx =
    [ RemoteView.onRetry Retry, RemoteView.settings ctx.settings, RemoteView.id "calendars-read" ]


facts : Locale -> Item -> String
facts l item =
    if item.role == Owner then
        Copy.people l item.people ++ " · " ++ item.zone

    else
        Copy.ownerIs l item.owner ++ " · " ++ Copy.Calendars.roleText l item.role ++ " · " ++ item.zone


lists : Context -> Locale -> Model -> List Item -> Html Msg
lists ctx l model items =
    let
        ( mine, others ) =
            List.partition (\item -> item.role == Owner) items

        ( listed, available ) =
            List.partition .listed others

        list name rows =
            ListItem.list [ ListItem.ariaLabel name, ListItem.bordered, ListItem.settings ctx.settings ] (List.map (row ctx l model) rows)
    in
    Tabs.view TabsMsg
        [ Tabs.ariaLabel (Copy.calendars l)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab Mine (Copy.mine l) |> Tabs.withCount (List.length mine) |> Tabs.withPanel (\_ -> list (Copy.mine l) mine)
            , Tabs.tab Subscribed (Copy.subscribed l)
                |> Tabs.withCount (List.length listed)
                |> Tabs.withPanel
                    (\_ ->
                        if List.isEmpty others then
                            EmptyState.view [ EmptyState.settings ctx.settings, EmptyState.title (Copy.noShared l), EmptyState.description (Copy.noSharedHelp l), EmptyState.icon Icon.calendar ]

                        else
                            Layout.stack [ Layout.gap 4 ]
                                ((if List.isEmpty listed then
                                    []

                                  else
                                    [ list (Copy.subscribed l) listed ]
                                 )
                                    ++ (if List.isEmpty available then
                                            []

                                        else
                                            [ Text.heading (Copy.available l), list (Copy.available l) available ]
                                       )
                                )
                    )
            ]
        ]
        model.tabs


row : Context -> Locale -> Model -> Item -> Html Msg
row ctx l model item =
    ListItem.view
        [ ListItem.leading (Ui.swatch item.color)
        , ListItem.secondary (facts l item)
        , ListItem.id ("calendar-row-" ++ Ui.domId item.id)
        , ListItem.href (Route.href (Route.Calendars (Just item.id)))
        , ListItem.trailing
            (if item.role == Owner || not (Context.mayWrite ctx) then
                if item.primary then
                    [ Badge.view [ Badge.settings ctx.settings ] (Copy.Calendars.ownerYou l) ]

                else
                    []

             else
                [ Button.view
                    [ Button.small
                    , Button.id ("calendar-list-" ++ Ui.domId item.id)
                    , Button.onClick (Subscribe item (not item.listed))
                    , Button.loading (model.busy == Just item.id)
                    , Button.settings ctx.settings
                    ]
                    (if item.listed then
                        Copy.remove l

                     else
                        Copy.addToList l
                    )
                ]
            )
        ]
        item.name
