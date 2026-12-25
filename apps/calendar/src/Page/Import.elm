module Page.Import exposing (Model, Msg, init, update, view, viewPage)

{-| The file half of the import page: a calendar file (`.ics`), a Google Calendar
events list (`.json`) or an invitation that came by email. The Google connection
beside it is `Connections`, drawn by `Main`.
-}

import Api exposing (User)
import Context exposing (Context, Out(..))
import Copy
import Copy.Calendar
import File
import Gcal exposing (AccessRole(..), CalendarEntry, Event, ResponseStatus(..))
import Html exposing (Html)
import Ics
import Json.Decode as Decode
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.FileDrop as FileDrop
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.PageHeader as PageHeader
import Klar.Remote exposing (Problem)
import Klar.Select as Select
import Klar.Spinner as Spinner
import Klar.Text as Text
import Klar.Theme as Theme
import Task
import Ui


type ImportContent
    = IcsFile Ics.Calendar
    | GoogleFile CalendarEntry (List Encode.Value)


type Progress
    = Idle
    | Working
    | Done String
    | ImportFailed String


type alias Model =
    { fileDrop : FileDrop.State
    , file : Maybe ( String, Result String ImportContent )
    , target : Select.State String
    , progress : Progress
    , reply : Maybe ( String, String )
    }


type Msg
    = FileDropMsg FileDrop.Msg
    | GotFileText String String
    | TargetMsg (Select.Msg String)
    | ImportFile
    | GotImportCalendar (List Event) (Result Problem String)
    | GotFileImport (Result Problem Int)
    | Answer Event ResponseStatus
    | GotInvitationImport Event ResponseStatus (Result Problem Int)


init : Model
init =
    { fileDrop = FileDrop.init "import-file"
    , file = Nothing
    , target = Select.init "import-target" |> Select.setValue (Just "primary")
    , progress = Idle
    , reply = Nothing
    }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx
    in
    case msg of
        FileDropMsg m ->
            let
                ( fileDrop, cmd ) =
                    FileDrop.update m model.fileDrop

                read =
                    case FileDrop.rawFiles fileDrop of
                        file :: _ ->
                            if FileDrop.rawFiles model.fileDrop /= FileDrop.rawFiles fileDrop then
                                Task.perform (GotFileText (File.name file)) (File.toString file)

                            else
                                Cmd.none

                        [] ->
                            Cmd.none
            in
            ( { model
                | fileDrop = fileDrop
                , file =
                    if List.isEmpty (FileDrop.rawFiles fileDrop) then
                        Nothing

                    else
                        model.file
              }
            , Cmd.batch [ Cmd.map FileDropMsg cmd, read ]
            , []
            )

        GotFileText name text ->
            ( { model | file = Just ( name, readImport l name text ), progress = Idle, reply = Nothing }, Cmd.none, [] )

        TargetMsg m ->
            let
                ( target, cmd ) =
                    Select.update m model.target
            in
            ( { model | target = target }, Cmd.map TargetMsg cmd, [] )

        ImportFile ->
            case model.file of
                Just ( name, Ok (IcsFile calendar) ) ->
                    let
                        target =
                            Select.value model.target |> Maybe.withDefault "primary"
                    in
                    if target == "new" then
                        ( { model | progress = Working }
                        , Api.createCalendar
                            { summary =
                                if calendar.name == "" then
                                    String.replace ".ics" "" name

                                else
                                    calendar.name
                            , description = ""
                            , timeZone =
                                if calendar.timeZone == "" then
                                    ctx.zoneName

                                else
                                    calendar.timeZone
                            }
                            (GotImportCalendar calendar.events)
                        , []
                        )

                    else
                        ( { model | progress = Working }, importEvents target calendar.events GotFileImport, [] )

                Just ( _, Ok (GoogleFile entry items) ) ->
                    ( { model | progress = Working }
                    , Api.googleImport entry items
                        |> Task.map .imported
                        |> Task.attempt GotFileImport
                    , []
                    )

                _ ->
                    ( model, Cmd.none, [] )

        GotImportCalendar events (Ok calendarId) ->
            ( model, importEvents calendarId events GotFileImport, [] )

        GotImportCalendar _ (Err problem) ->
            ( { model | progress = ImportFailed (Api.message l problem) }, Cmd.none, [] )

        GotFileImport (Ok count) ->
            ( { model | progress = Done (Copy.eventsImported l count) }, Cmd.none, [ Reload ] )

        GotFileImport (Err problem) ->
            ( { model | progress = ImportFailed (Api.message l problem) }, Cmd.none, [] )

        Answer event status ->
            ( { model | progress = Working }
            , importEvents "primary" [ withAnswer ctx.user status event ] (GotInvitationImport event status)
            , []
            )

        GotInvitationImport event status (Ok _) ->
            ( { model
                | progress = Done (Copy.invitationAnswered l event.summary (Copy.answerText l status))
                , reply =
                    Just
                        ( "reply.ics"
                        , Ics.reply { zoneName = ctx.zoneName, now = ctx.now, email = ctx.user.email, name = ctx.user.name, status = status } event
                        )
              }
            , Cmd.none
            , [ Reload ]
            )

        GotInvitationImport _ _ (Err problem) ->
            ( { model | progress = ImportFailed (Api.message l problem) }, Cmd.none, [] )


importEvents : String -> List Event -> (Result Problem Int -> msg) -> Cmd msg
importEvents calendarId events toMsg =
    events
        |> List.map (Api.importEvent calendarId)
        |> Task.sequence
        |> Task.map List.length
        |> Task.attempt toMsg


withAnswer : User -> ResponseStatus -> Event -> Event
withAnswer user status event =
    let
        mine a =
            a.email == String.toLower user.email
    in
    if List.any mine event.attendees then
        { event
            | attendees =
                List.map
                    (\a ->
                        if mine a then
                            { a | responseStatus = status }

                        else
                            a
                    )
                    event.attendees
        }

    else
        { event | attendees = event.attendees ++ [ { email = user.email, displayName = user.name, self = True, organizer = False, optional = False, responseStatus = status, resource = False } ] }


readImport : Locale -> String -> String -> Result String ImportContent
readImport l name text =
    if String.endsWith ".json" (String.toLower name) then
        Decode.decodeString
            (Decode.map3
                (\summary zone items ->
                    GoogleFile
                        { id = ""
                        , summary =
                            if summary == "" then
                                String.replace ".json" "" name

                            else
                                summary
                        , description = ""
                        , timeZone = zone
                        , backgroundColor = "#4986e7"
                        , foregroundColor = "#000000"
                        , accessRole = Owner
                        , primary = False
                        , selected = True
                        }
                        items
                )
                (Decode.oneOf [ Decode.field "summary" Decode.string, Decode.succeed "" ])
                (Decode.oneOf [ Decode.field "timeZone" Decode.string, Decode.succeed "UTC" ])
                (Decode.field "items" (Decode.list Decode.value))
            )
            text
            |> Result.mapError (\_ -> Copy.notAnEventsList l)

    else
        Ics.parse text |> Result.mapError (Copy.Calendar.fileProblem l) |> Result.map IcsFile



-- VIEW


{-| The whole page: the Google connection (drawn by `Connections`) beside the file half.
-}
viewPage : Context -> { google : Html msg, import_ : Model, toMsg : Msg -> msg } -> Html msg
viewPage ctx config =
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title (Copy.Calendar.importTitle (Context.locale ctx))
            , PageHeader.subtitle (Copy.Calendar.importHelp (Context.locale ctx))
            ]
        , Layout.grid [ Layout.minColumn 420, Layout.gap 4 ]
            [ config.google
            , view ctx config.import_ |> Html.map config.toMsg
            ]
        ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title (Copy.fileOrInvitation l), Card.subtitle (Copy.fileOrInvitationHelp l) ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FileDrop.view FileDropMsg [ FileDrop.settings ctx.settings, FileDrop.label (Copy.file l), FileDrop.labelHidden, FileDrop.accept [ ".ics", ".ical", ".json", "text/calendar", "application/json" ], FileDrop.compact ] model.fileDrop
            , case model.file of
                Nothing ->
                    Html.text ""

                Just ( _, Err problem ) ->
                    Alert.view [ Alert.settings ctx.settings, Alert.tone Theme.Danger, Alert.title (Copy.fileUnreadable l) ] problem

                Just ( name, Ok content ) ->
                    viewContent ctx model name content
            , viewProgress ctx model.progress
            , case model.reply of
                Just ( fileName, content ) ->
                    Alert.viewWith [ Alert.tone Theme.Info, Alert.title (Copy.tellOrganizer l) ]
                        [ Text.paragraph (Copy.tellOrganizerHelp l)
                        , Button.view [ Button.settings ctx.settings, Button.href (Link.download { fileName = fileName, mimeType = "text/calendar", content = content }), Button.icon Icon.download ] (Copy.downloadReply l)
                        ]

                Nothing ->
                    Html.text ""
            ]
        ]


viewProgress : Context -> Progress -> Html msg
viewProgress ctx progress =
    case progress of
        Idle ->
            Html.text ""

        Working ->
            Spinner.view [ Spinner.label (Copy.importing (Context.locale ctx)) ]

        Done text ->
            Alert.view [ Alert.settings ctx.settings, Alert.tone Theme.Success, Alert.polite ] text

        ImportFailed text ->
            Alert.view [ Alert.settings ctx.settings, Alert.tone Theme.Danger ] text


viewContent : Context -> Model -> String -> ImportContent -> Html Msg
viewContent ctx model name content =
    let
        l =
            Context.locale ctx

        working =
            model.progress == Working

        count n =
            Format.plural l n (Copy.eventCount l n)
    in
    case content of
        GoogleFile entry items ->
            Layout.stack [ Layout.gap 3 ]
                [ Text.paragraph (Copy.fromCalendar l (count (List.length items)) entry.summary)
                , Layout.row [] [ Button.view [ Button.settings ctx.settings, Button.primary, Button.onClick ImportFile, Button.loading working ] (Copy.importNow l) ]
                ]

        IcsFile calendar ->
            if calendar.method == "REQUEST" then
                Layout.stack [ Layout.gap 3 ] (List.map (viewInvitationFile ctx working) (List.take 3 calendar.events))

            else if calendar.method == "CANCEL" then
                Layout.stack [ Layout.gap 3 ]
                    [ Alert.view [ Alert.settings ctx.settings, Alert.tone Theme.Warning, Alert.title (Copy.cancellation l) ]
                        (Copy.organizerCancelled l (List.map .summary calendar.events))
                    , Layout.row [] [ Button.view [ Button.settings ctx.settings, Button.onClick ImportFile, Button.loading working ] (Copy.removeFromMyCalendar l) ]
                    ]

            else
                let
                    writable =
                        List.filter Gcal.canEdit ctx.calendars
                in
                Layout.stack [ Layout.gap 3 ]
                    [ Text.paragraph
                        (Copy.eventsIn l
                            (count (List.length calendar.events))
                            (if calendar.name == "" then
                                name

                             else
                                "“" ++ calendar.name ++ "”"
                            )
                        )
                    , ListItem.list [ ListItem.ariaLabel (Copy.firstEvents l), ListItem.density Theme.Compact, ListItem.bordered ]
                        (List.map (\e -> ListItem.view [ ListItem.secondary (Ui.describeTime l ctx e.start) ] e.summary) (List.take 5 calendar.events))
                    , Select.view TargetMsg
                        [ Select.settings ctx.settings
                        , Select.label (Copy.into l)
                        , Select.options
                            (Select.option "new" (Copy.aNewCalendar l)
                                :: List.map
                                    (\c ->
                                        Select.option
                                            (if c.primary then
                                                "primary"

                                             else
                                                c.id
                                            )
                                            c.summary
                                    )
                                    writable
                            )
                        ]
                        model.target
                    , Layout.row [] [ Button.view [ Button.settings ctx.settings, Button.primary, Button.onClick ImportFile, Button.loading working ] (Copy.importNow l) ]
                    ]


viewInvitationFile : Context -> Bool -> Event -> Html Msg
viewInvitationFile ctx working event =
    let
        l =
            Context.locale ctx
    in
    Card.view [ Card.title event.summary, Card.subtitle (Ui.describeTime l ctx event.start), Card.headingLevel 3, Card.sunken ]
        [ Layout.stack [ Layout.gap 2 ]
            [ case event.organizer of
                Just o ->
                    Text.secondary (Copy.invitationFrom l (Ui.nameOf o.displayName o.email))

                Nothing ->
                    Html.text ""
            , if event.location == "" then
                Html.text ""

              else
                Text.secondary event.location
            , if List.isEmpty event.attendees then
                Html.text ""

              else
                Text.muted (Copy.guests l (List.map (\a -> Ui.nameOf a.displayName a.email) event.attendees))
            , Layout.row [ Layout.gap 2, Layout.wrap ]
                [ Button.view [ Button.settings ctx.settings, Button.primary, Button.icon Icon.check, Button.onClick (Answer event Accepted), Button.loading working ] (Copy.yesAddToCalendar l)
                , Button.view [ Button.settings ctx.settings, Button.onClick (Answer event Tentative) ] (Copy.maybe l)
                , Button.view [ Button.settings ctx.settings, Button.onClick (Answer event Declined) ] (Copy.no l)
                ]
            ]
        ]
