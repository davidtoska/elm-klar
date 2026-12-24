module Page.MessageList exposing (Model, Msg, enter, init, update, view)

{-| Screen 31, the list: messages sent and drafts (subject, audience, sent, read share). A teacher
sees only their own. The list's query is kept in the address (`/messages?sort=subject`).
-}

import Api
import Api.Messages as Messages exposing (MessageRow)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Theme as Theme
import Page.ListKit as ListKit
import Route
import RouteTitle
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int MessageRow
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg MessageRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer MessageRow))


init : Model
init =
    { list = (ServerList.init "messages" []).state, asked = False }


enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow context
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh model.list

         else
            step
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )


follow : Context -> Model -> ServerList.Step Int MessageRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "messages"
                , route = Route.Messages
                , params = []
                , decoder = Messages.messageRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


readShare : MessageRow -> String
readShare row =
    if row.status == "draft" || row.recipientCount == 0 then
        ""

    else
        String.fromInt (row.readCount * 100 // row.recipientCount) ++ " %"


columns : Settings.Settings -> List (Table.Column MessageRow Msg)
columns settings =
    let
        locale =
            Settings.locale settings
    in
    [ Table.text (Table.columnId "subject")
        (text locale "Emne" "Subject")
        .subject
        [ Table.minWidth 260, Table.cell (\m -> ListKit.link settings (Route.MessageDetail m.id) m.subject) ]
    , Table.text (Table.columnId "audience") (text locale "Mottakere" "Audience") (.audience >> Messages.nodeText) [ Table.minWidth 180, Table.unsortable ]
    , Table.badge (Table.columnId "status")
        (text locale "Status" "Status")
        (\m ->
            if m.status == "sent" then
                ( Theme.Success, text locale "Sendt" "Sent" )

            else
                ( Theme.Neutral, text locale "Utkast" "Draft" )
        )
        [ Table.width 110, Table.unsortable ]
    , Table.text (Table.columnId "date")
        (text locale "Sendt" "Sent")
        (\m -> Ui.date settings (Messages.day (Maybe.withDefault m.createdAt m.sentAt)))
        [ Table.width 140 ]
    , Table.text (Table.columnId "sender") (text locale "Avsender" "Sender") .sender [ Table.minWidth 150, Table.unsortable ]
    , Table.text (Table.columnId "read")
        (text locale "Lest" "Read")
        (\m ->
            readShare m
                ++ (if m.status == "sent" then
                        " (" ++ String.fromInt m.readCount ++ "/" ++ String.fromInt m.recipientCount ++ ")"

                    else
                        ""
                   )
        )
        [ Table.width 130, Table.alignRight, Table.unsortable ]
    ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = RouteTitle.title locale Route.Messages
        , intro = text locale "Meldinger til de foresatte. Meldingene blir i skolens database; de foresatte leser dem i portalen." "Messages to the guardians. They stay in the school's database; the guardians read them in the portal."
        , actions =
            if Context.can context "message.send" then
                [ Button.view
                    [ Button.primary
                    , Button.icon Icon.plus
                    , Button.id "message-new"
                    , Button.href (Link.internal (Route.href Route.MessageNew))
                    , Button.settings settings
                    ]
                    (text locale "Ny melding" "New message")
                ]

            else
                []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Meldinger" "Messages")
            , Table.settings settings
            , Table.columns (columns settings)
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk i emner" "Search subjects")
            , Table.pageSizes [ 25, 50 ]
            , Table.sortableColumns (List.map Table.columnId [ "subject", "date" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen meldinger ennå" "No messages yet") ]
            ]
            model.list
        )
