module Page.Search exposing (Model, Msg, address, enter, eventAddress, init, personAddress, roomAddress, update, view)

{-| The search page (`#/search?q=`): events, people and rooms, ten of each, the matched words
marked. The address follows the field, so a search can be sent to a colleague and Back returns
to it. An answer to an older text is dropped.
-}

import Api exposing (Failure)
import Api.Occurrences exposing (Occurrence)
import Api.Search as Search exposing (Hits)
import Browser.Navigation as Nav
import Context exposing (Context)
import Copy.Search as Copy
import Html exposing (Html)
import Klar
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SearchInput as SearchInput
import Klar.Shortcut as Shortcut
import Page.EventEdit.Wall exposing (queryPairs)
import Process
import Route
import Task
import Url
import When


type alias Model =
    { field : SearchInput.State
    , hits : Remote Hits
    , asked : String
    }


type Msg
    = FieldMsg SearchInput.Msg
    | Got String (Result Failure Hits)
    | Retry
    | Focused
    | FocusAgain


init : Model
init =
    { field = SearchInput.init "search-field", hits = Remote.NotAsked, asked = "" }


address : String -> String
address text =
    if text == "" then
        "#/search"

    else
        "#/search?q=" ++ Url.percentEncode text


{-| The page was opened, or its address changed: the field shows the text of the address.
-}
enter : Bool -> String -> Model -> ( Model, Cmd Msg )
enter alreadyThere query model =
    let
        text =
            queryPairs query |> List.filter (\( key, _ ) -> key == "q") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        ( next, cmd ) =
            if alreadyThere && text == model.asked then
                ( model, Cmd.none )

            else
                ask text { model | field = SearchInput.setValue text model.field }
    in
    ( next
    , if alreadyThere then
        cmd

      else
        -- KLAR GAP: when nothing had the focus, AppShell moves it to the content a frame after the new page
        -- is drawn, also when the page has just focused a field of its own; so the page asks once more.
        Cmd.batch
            [ cmd
            , Klar.focus "search-field" Focused
            , Process.sleep 120 |> Task.perform (\_ -> FocusAgain)
            ]
    )


ask : String -> Model -> ( Model, Cmd Msg )
ask text model =
    if String.length text < Search.minimum then
        ( { model | asked = text, hits = Remote.NotAsked }, Cmd.none )

    else
        ( { model | asked = text, hits = Remote.refresh model.hits }, Search.fetch text (Got text) )


update : Nav.Key -> Msg -> Model -> ( Model, Cmd Msg )
update key msg model =
    case msg of
        FieldMsg inner ->
            let
                ( field, cmd ) =
                    SearchInput.update inner model.field

                text =
                    String.trim (SearchInput.committed field)

                next =
                    { model | field = field }
            in
            if text == model.asked then
                ( next, Cmd.map FieldMsg cmd )

            else
                ask text next
                    |> Tuple.mapSecond (\asked -> Cmd.batch [ Cmd.map FieldMsg cmd, asked, Nav.replaceUrl key (address text) ])

        Got text result ->
            if text == model.asked then
                ( { model | hits = Remote.settle model.hits (Result.mapError Api.toProblem result) }, Cmd.none )

            else
                ( model, Cmd.none )

        Retry ->
            ask model.asked model

        Focused ->
            ( model, Cmd.none )

        FocusAgain ->
            ( model, Klar.focus "search-field" Focused )



-- VIEW


eventAddress : Occurrence -> String
eventAddress event =
    Route.href (Route.EventDetail { calendarId = event.calendarId, eventId = event.eventId, at = Just event.startMs })


{-| A person: a meeting with them.
-}
personAddress : String -> String
personAddress email =
    Route.href (Route.EventEdit Nothing) ++ "?guest=" ++ Url.percentEncode email


{-| A room: the board of its site.
-}
roomAddress : Context -> String -> String
roomAddress ctx siteId =
    Route.href (Route.RoomsBoard (Just { site = siteId, date = ctx.today }))


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Layout.stack [ Layout.gap 4 ]
        (PageHeader.view [ PageHeader.title (Copy.title l), PageHeader.subtitle (Copy.subtitle l) ]
            :: SearchInput.view FieldMsg
                [ SearchInput.label (Copy.fieldLabel l)
                , SearchInput.labelHidden
                , SearchInput.placeholder (Copy.placeholder l)
                , SearchInput.shortcut (Shortcut.char '/')
                , SearchInput.busy (Remote.isRefreshing model.hits)
                , SearchInput.settings ctx.settings
                ]
                model.field
            :: (if String.length model.asked < Search.minimum then
                    [ EmptyState.view
                        [ EmptyState.icon Icon.search
                        , EmptyState.title (Copy.startTitle l)
                        , EmptyState.description (Copy.startHelp l Search.minimum)
                        ]
                    ]

                else
                    RemoteView.view
                        [ RemoteView.onRetry Retry
                        , RemoteView.id "search-results"
                        , RemoteView.settings ctx.settings
                        ]
                        model.hits
                        (viewHits ctx model.asked)
               )
        )


viewHits : Context -> String -> Hits -> List (Html Msg)
viewHits ctx text hits =
    let
        l =
            Context.locale ctx

        group title rows =
            if List.isEmpty rows then
                []

            else
                [ Card.view [ Card.title title, Card.flush ] [ ListItem.list [ ListItem.ariaLabel title ] rows ] ]

        row target title attributes =
            ListItem.view (ListItem.href target :: ListItem.highlight text :: attributes) title

        event item =
            row (eventAddress item)
                item.title
                [ ListItem.icon Icon.calendar
                , ListItem.secondary (String.join " · " (List.filter ((/=) "") [ When.range ctx item, item.location ]))
                , ListItem.trailing
                    (if item.recurring then
                        [ Badge.view [] (Copy.repeats l) ]

                     else
                        []
                    )
                ]

        person item =
            row (personAddress item.email)
                item.name
                [ ListItem.avatar item.name
                , ListItem.secondary (String.join " · " (List.filter ((/=) "") [ item.title, item.email ]))
                ]

        room item =
            row (roomAddress ctx item.siteId)
                item.name
                [ ListItem.icon Icon.building
                , ListItem.secondary (Copy.roomFacts l item.site item.floor item.capacity)
                ]
    in
    if Search.isEmpty hits then
        [ EmptyState.view
            [ EmptyState.icon Icon.search
            , EmptyState.title (Copy.emptyTitle l)
            , EmptyState.description (Copy.emptyHelp l text)
            ]
        ]

    else
        [ Layout.stack [ Layout.gap 4 ]
            (group (Copy.events l) (List.map event hits.events)
                ++ group (Copy.people l) (List.map person hits.people)
                ++ group (Copy.rooms l) (List.map room hits.rooms)
            )
        ]
