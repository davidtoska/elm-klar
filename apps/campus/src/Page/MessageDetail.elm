module Page.MessageDetail exposing (Model, Msg, init, update, view, viewMessage)

{-| A sent message (screen 31): the text as the guardians read it, how many have opened it and
the recipients with the time they read it. Nothing on this page changes the message.
-}

import Api
import Api.Messages as Messages exposing (Message, Recipient)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Progress as Progress
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Route
import RouteTitle
import Time
import Ui exposing (Effect(..))


type alias Model =
    { message : Message
    , recipients : Remote (List Recipient)
    , table : Table.State Int
    }


type Msg
    = GotRecipients (Result Api.Failure (List Recipient))
    | Reload
    | TableMsg Table.Msg


init : Context -> Message -> ( Model, Cmd Msg )
init context message =
    ( { message = message, recipients = Remote.Loading, table = Table.init "message-recipients" }, load context message )


load : Context -> Message -> Cmd Msg
load context message =
    Ui.get context.settings ("/api/messages/" ++ String.fromInt message.row.id ++ "/recipients") Messages.recipientsDecoder GotRecipients


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotRecipients result ->
            let
                ( recipients, effect ) =
                    Ui.settle model.recipients result
            in
            ( { model | recipients = recipients }, Cmd.none, effect )

        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd, NoEffect )

        Reload ->
            ( { model | recipients = Remote.refresh model.recipients }, load context model.message, NoEffect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


moment : Settings.Settings -> Int -> String
moment settings millis =
    Ui.date settings (Messages.day millis)
        ++ " "
        ++ twoDigits (Time.toHour Time.utc (Time.millisToPosix millis))
        ++ ":"
        ++ twoDigits (Time.toMinute Time.utc (Time.millisToPosix millis))
        ++ " UTC"


twoDigits : Int -> String
twoDigits n =
    if n < 10 then
        "0" ++ String.fromInt n

    else
        String.fromInt n


{-| The message itself, in the language the reader chose (the staff see both when there are two).
-}
viewMessage : Settings.Settings -> Message -> Html msg
viewMessage settings message =
    let
        locale =
            Settings.locale settings

        block heading subject body =
            Layout.stack [ Layout.gap 2 ]
                [ Text.heading heading
                , Text.strong subject
                , Markdown.view [ Markdown.settings settings ] body
                ]
    in
    Layout.stack [ Layout.gap 4 ]
        [ block (text locale "Engelsk" "English") message.row.subject message.body
        , if String.isEmpty message.bodyNb then
            Html.text ""

          else
            block (text locale "Norsk" "Norwegian")
                (if String.isEmpty message.subjectNb then
                    message.row.subject

                 else
                    message.subjectNb
                )
                message.bodyNb
        ]


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        row =
            model.message.row

        share =
            if row.recipientCount == 0 then
                0

            else
                toFloat row.readCount * 100 / toFloat row.recipientCount
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = RouteTitle.title locale (Route.MessageDetail row.id)
            , subtitle = row.subject
            , back = Just ( Route.href Route.Messages, RouteTitle.title locale Route.Messages )
            , actions = []
            , badges = [ Badge.view [ Badge.tone Theme.Success, Badge.settings settings ] (text locale "Sendt" "Sent") ]
            }
        , Text.secondary
            (text locale "Fra " "From "
                ++ row.sender
                ++ (row.sentAt |> Maybe.map (\at -> ", " ++ moment settings at) |> Maybe.withDefault "")
                ++ " – "
                ++ Messages.nodeText row.audience
            )
        , viewMessage settings model.message
        , Layout.stack [ Layout.gap 2 ]
            [ Text.heading (text locale "Lest av mottakerne" "Read by recipients")
            , Progress.view
                [ Progress.value share
                , Progress.ariaLabel (text locale "Andel som har lest meldingen" "Share that has read the message")
                , Progress.valueText (String.fromInt row.readCount ++ " / " ++ String.fromInt row.recipientCount)
                , Progress.showValue
                , Progress.settings settings
                ]
            ]
        , Table.view TableMsg
            [ Table.ariaLabel (text locale "Mottakere" "Recipients")
            , Table.settings settings
            , Table.columns (columns settings locale)
            , Table.rowId Ids.int .guardianId
            , Table.remote model.recipients
            , Table.onRetry Reload
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.searchable
            ]
            model.table
        ]


columns : Settings.Settings -> Locale -> List (Table.Column Recipient Msg)
columns settings locale =
    [ Table.text (Table.columnId "guardian") (text locale "Foresatt" "Guardian") .guardian [ Table.minWidth 200 ]
    , Table.text (Table.columnId "student") (text locale "Via elev" "Through student") .student [ Table.minWidth 200 ]
    , Table.text (Table.columnId "language")
        (text locale "Språk" "Language")
        (\r ->
            if r.language == "nb" then
                text locale "Norsk" "Norwegian"

            else
                text locale "Engelsk" "English"
        )
        [ Table.width 120 ]
    , Table.text (Table.columnId "readAt")
        (text locale "Lest" "Read")
        (\r -> r.readAt |> Maybe.map (moment settings) |> Maybe.withDefault (text locale "Ikke lest" "Not read"))
        [ Table.minWidth 200 ]
    ]
