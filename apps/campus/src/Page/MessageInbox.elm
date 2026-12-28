module Page.MessageInbox exposing (Model, Msg, init, update, view)

{-| The guardian's inbox (screen 31, portal): messages in the guardian's own language when the
school wrote one, unread first in the eye with a "New" badge. Opening a message shows it and marks
it read on the server, once.
-}

import Api
import Api.Messages as Messages exposing (InboxItem)
import Context exposing (Context)
import Html exposing (Html)
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Plural
import Route
import RouteTitle
import Ui exposing (Effect(..))


type alias Model =
    { items : Remote (List InboxItem)
    , unread : Int
    , opened : Maybe Int
    , keys : KlarApi.Keys
    }


type Msg
    = Got (Result Remote.Problem ( List InboxItem, Int ))
    | Reload
    | Open InboxItem
    | MarkedRead Int (KlarApi.Reply ())


init : Context -> String -> ( Model, Cmd Msg )
init context nonce =
    ( { items = Remote.Loading, unread = 0, opened = Nothing, keys = KlarApi.keys nonce }, load context )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/portal/messages" Messages.inboxDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( items, effect ) =
                    Ui.settle model.items (Result.map Tuple.first result)
            in
            ( { model | items = items, unread = result |> Result.map Tuple.second |> Result.withDefault model.unread }, Cmd.none, effect )

        Reload ->
            ( { model | items = Remote.refresh model.items }, load context, NoEffect )

        Open item ->
            if item.readAt == Nothing then
                let
                    -- it says that the message is read, however often it is said
                    ( keys, sending ) =
                        Api.writeAnew
                            { language = Context.language context.settings
                            , method = "POST"
                            , path = "/api/portal/messages/" ++ String.fromInt item.id ++ "/read"
                            , body = Just (Encode.object [])
                            , decoder = Decode.succeed ()
                            , toMsg = MarkedRead item.id
                            }
                            model.keys
                in
                ( { model | opened = Just item.id, keys = keys }
                , sending
                , NoEffect
                )

            else
                ( { model | opened = Just item.id }, Cmd.none, NoEffect )

        MarkedRead id reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok () ->
                    let
                        mark item =
                            if item.id == id && item.readAt == Nothing then
                                { item | readAt = Just 1 }

                            else
                                item
                    in
                    ( { model
                        | items = Remote.map (List.map mark) model.items
                        , unread = max 0 (model.unread - 1)
                        , keys = keys
                      }
                    , Cmd.none
                    , NoEffect
                    )

                Err _ ->
                    ( { model | keys = keys }, Cmd.none, Ui.ended result )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        row item =
            ( String.fromInt item.id
            , ListItem.view
                [ ListItem.id ("message-" ++ String.fromInt item.id)
                , ListItem.secondary (item.sender ++ " – " ++ Ui.day settings item.sentAt ++ " – " ++ item.student)
                , ListItem.onClick (Open item)
                , ListItem.selected (model.opened == Just item.id)
                , ListItem.trailing
                    (if item.readAt == Nothing then
                        [ Badge.view [ Badge.tone Theme.Info, Badge.settings settings ] (text locale "Ny" "New") ]

                     else
                        []
                    )
                ]
                item.subject
            )

        opened =
            model.opened
                |> Maybe.andThen (\id -> model.items |> Remote.toMaybe |> Maybe.andThen (List.filter (\i -> i.id == id) >> List.head))
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale Route.PortalMessages
            , subtitle =
                if model.unread == 0 then
                    text locale "Ingen uleste meldinger." "No unread messages."

                else
                    Plural.count locale model.unread { nb = ( "ulest", "uleste" ), en = ( "unread", "unread" ) }
            , back = Nothing
            , actions = []
            , badges = []
            }
        , ListItem.viewRemote
            [ ListItem.ariaLabel (text locale "Meldinger fra skolen" "Messages from the school")
            , ListItem.listId "message-inbox"
            , ListItem.onRetry Reload
            , ListItem.emptyState [ EmptyState.title (text locale "Ingen meldinger ennå. Meldinger fra skolen vises her." "No messages yet. Messages from the school appear here.") ]
            , ListItem.settings settings
            ]
            (Remote.map (List.map row) model.items)
        , case opened of
            Just item ->
                Card.view [ Card.title item.subject, Card.id "message-open" ]
                    [ Markdown.view [ Markdown.settings settings ] item.body ]

            Nothing ->
                Html.text ""
        ]
