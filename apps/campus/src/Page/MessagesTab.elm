module Page.MessagesTab exposing (Model, Msg, activate, init, update, view)

{-| The Messages tab of a student and of a guardian (S25): the messages that reached the guardians
of the record, newest first, with who sent them, when, how many read them and whether this
record's guardians did. Asked once, when the tab is first opened.
-}

import Api
import Api.Messages as Messages exposing (TabItem)
import Context exposing (Context)
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { path : String
    , id : String
    , items : Remote (List TabItem)
    , table : Table.State Int
    }


type Msg
    = Got (Result Api.Failure (List TabItem))
    | Reload
    | TableMsg Table.Msg


init : String -> String -> Model
init path id =
    { path = path, id = id, items = Remote.NotAsked, table = Table.init id }


{-| The tab was opened: ask once.
-}
activate : Context -> Model -> ( Model, Cmd Msg )
activate context model =
    if Remote.isNotAsked model.items then
        ( { model | items = Remote.Loading }, load context model )

    else
        ( model, Cmd.none )


load : Context -> Model -> Cmd Msg
load context model =
    Ui.get context.settings model.path Messages.tabDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( items, effect ) =
                    Ui.settle model.items result
            in
            ( { model | items = items }, Cmd.none, effect )

        Reload ->
            ( { model | items = Remote.refresh model.items }, load context model, NoEffect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )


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
    in
    Table.view TableMsg
        [ Table.ariaLabel (text locale "Meldinger til de foresatte" "Messages to the guardians")
        , Table.settings settings
        , Table.columns
            [ Table.text (Table.columnId "subject")
                (text locale "Emne" "Subject")
                .subject
                [ Table.minWidth 240, Table.cell (\m -> ListKit.link settings (Route.MessageDetail m.id) m.subject) ]
            , Table.text (Table.columnId "sender") (text locale "Avsender" "Sender") .sender [ Table.minWidth 160 ]
            , Table.text (Table.columnId "sentAt") (text locale "Sendt" "Sent") (\m -> Ui.date settings (Messages.day m.sentAt)) [ Table.width 140 ]
            , Table.text (Table.columnId "read")
                (text locale "Lest" "Read")
                (\m ->
                    if m.read then
                        text locale "Lest av disse foresatte" "Read by these guardians"

                    else
                        text locale "Ikke lest" "Not read"
                )
                [ Table.minWidth 200 ]
            ]
        , Table.rowId Ids.int .id
        , Table.remote model.items
        , Table.onRetry Reload
        , Table.emptyState [ EmptyState.title (text locale "Ingen meldinger er sendt til disse foresatte" "No messages have reached these guardians") ]
        ]
        model.table
