module Event.Quick exposing (Model, Msg, init, open, start, update, view)

{-| The event editor: the dialog in which an event is made or changed, with the form of
`Editor` and the save. What follows a save (the toast, the reload, the focus back on the
grid) is asked of the shell as an `Out`.
-}

import Api
import Context exposing (Context, Out(..))
import Copy.Calendar as Copy
import Discard
import Editor exposing (Editor, fromWall, newEditor, toWall)
import Gcal
import Html
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Color as Color
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote exposing (Problem)
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.TagInput as TagInput
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Time
import Ui exposing (onSubmit)
import Url
import WriteKey


type alias Model =
    { modal : Modal.State
    , editor : Editor
    , opened : Editor
    , discard : Discard.Model
    , writeKey : WriteKey.State
    }


type Msg
    = ModalMsg Modal.Msg
    | CloseAsked
    | DiscardMsg Discard.Msg
    | Summary String
    | AllDay Bool
    | StartMsg DateTimePicker.Msg
    | EndMsg DateTimePicker.Msg
    | StartDayMsg DatePicker.Msg
    | EndDayMsg DatePicker.Msg
    | RepeatMsg RecurrencePicker.Msg
    | CalendarMsg (Select.Msg String)
    | ColorMsg (Select.Msg String)
    | Location String
    | Description String
    | GuestsMsg TagInput.Msg
    | Save
    | MoreOptions
    | Saved (Result Problem Gcal.Event)


init : Model
init =
    { modal = Modal.init "event-editor"
    , editor = newEditor 60 (Date.fromEpochDay 0) 540 ""
    , opened = newEditor 60 (Date.fromEpochDay 0) 540 ""
    , discard = Discard.init "event-discard"
    , writeKey = WriteKey.init "calendar"
    }


{-| The clock has been read: keys for writes are made from it.
-}
start : Time.Posix -> Model -> Model
start now model =
    { model | writeKey = WriteKey.start (Time.posixToMillis now) model.writeKey }


{-| Shows the dialog with a form, the focus going back to `opener` when it closes.
-}
open : Editor -> String -> Model -> ( Model, Cmd Msg )
open editor opener model =
    let
        ( modal, cmd ) =
            Modal.open opener (Modal.setInitialFocus [ "event-title" ] model.modal)
    in
    ( { model | editor = editor, opened = editor, modal = modal }, Cmd.map ModalMsg cmd )


{-| Has the form other values than it opened with?
-}
isChanged : Model -> Bool
isChanged model =
    Editor.written model.editor /= Editor.written model.opened


close : Model -> ( Model, Cmd Msg, List Out )
close model =
    Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, [ ModalClosed ] ))


primaryId : Context -> String
primaryId ctx =
    ctx.calendars
        |> List.filter .primary
        |> List.head
        |> Maybe.map .id
        |> Maybe.withDefault "primary"


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Context.locale ctx

        editor =
            model.editor

        edited f =
            ( { model | editor = f editor }, Cmd.none, [] )
    in
    case msg of
        ModalMsg m ->
            let
                ( modal, cmd ) =
                    Modal.update m model.modal
            in
            ( { model | modal = modal }
            , Cmd.map ModalMsg cmd
            , if Modal.isOpen model.modal && not (Modal.isOpen modal) then
                [ ModalClosed ]

              else
                []
            )

        CloseAsked ->
            if isChanged model then
                Discard.ask model.modal model.discard |> (\( discard, cmd ) -> ( { model | discard = discard }, Cmd.map DiscardMsg cmd, [] ))

            else
                close model

        DiscardMsg m ->
            case Discard.update m model.discard of
                ( discard, _, True ) ->
                    close { model | discard = discard }

                ( discard, cmd, False ) ->
                    ( { model | discard = discard }, Cmd.map DiscardMsg cmd, [] )

        Summary text ->
            edited (\e -> { e | summary = text })

        AllDay on ->
            edited (\e -> { e | allDay = on })

        StartMsg m ->
            let
                ( start_, cmd ) =
                    DateTimePicker.update m editor.start

                end =
                    case ( DateTimePicker.value editor.start, DateTimePicker.value start_, DateTimePicker.value editor.end ) of
                        ( Just before, Just after, Just oldEnd ) ->
                            if before /= after then
                                DateTimePicker.setValue (Just (fromWall (toWall after + toWall oldEnd - toWall before))) editor.end

                            else
                                editor.end

                        _ ->
                            editor.end

                repeat =
                    case DateTimePicker.value start_ of
                        Just dt ->
                            RecurrencePicker.setStart dt.date editor.repeat

                        Nothing ->
                            editor.repeat
            in
            ( { model | editor = { editor | start = start_, end = end, repeat = repeat, problem = Nothing } }, Cmd.map StartMsg cmd, [] )

        EndMsg m ->
            let
                ( end, cmd ) =
                    DateTimePicker.update m editor.end
            in
            ( { model | editor = { editor | end = end, problem = Nothing } }, Cmd.map EndMsg cmd, [] )

        StartDayMsg m ->
            let
                ( startDay, cmd ) =
                    DatePicker.update m editor.startDay

                endDay =
                    case ( DatePicker.value editor.startDay, DatePicker.value startDay, DatePicker.value editor.endDay ) of
                        ( Just before, Just after, Just oldEnd ) ->
                            if before /= after then
                                DatePicker.setValue (Just (Date.addDays (Date.diffDays before oldEnd) after)) editor.endDay

                            else
                                editor.endDay

                        _ ->
                            editor.endDay

                repeat =
                    case DatePicker.value startDay of
                        Just date ->
                            RecurrencePicker.setStart date editor.repeat

                        Nothing ->
                            editor.repeat
            in
            ( { model | editor = { editor | startDay = startDay, endDay = endDay, repeat = repeat, problem = Nothing } }, Cmd.map StartDayMsg cmd, [] )

        EndDayMsg m ->
            let
                ( endDay, cmd ) =
                    DatePicker.update m editor.endDay
            in
            ( { model | editor = { editor | endDay = endDay, problem = Nothing } }, Cmd.map EndDayMsg cmd, [] )

        RepeatMsg m ->
            let
                ( repeat, cmd ) =
                    RecurrencePicker.update m editor.repeat
            in
            ( { model | editor = { editor | repeat = repeat } }, Cmd.map RepeatMsg cmd, [] )

        CalendarMsg m ->
            let
                ( calendar, cmd ) =
                    Select.update m editor.calendar
            in
            ( { model | editor = { editor | calendar = calendar } }, Cmd.map CalendarMsg cmd, [] )

        ColorMsg m ->
            let
                ( color, cmd ) =
                    Select.update m editor.color
            in
            ( { model | editor = { editor | color = color } }, Cmd.map ColorMsg cmd, [] )

        Location text ->
            edited (\e -> { e | location = text })

        Description text ->
            edited (\e -> { e | description = text })

        GuestsMsg m ->
            let
                ( guests, cmd ) =
                    TagInput.update m editor.guests
            in
            ( { model | editor = { editor | guests = guests } }, Cmd.map GuestsMsg cmd, [] )

        Save ->
            case Editor.buildEvent { locale = l, zoneName = ctx.zoneName, primaryId = primaryId ctx } editor of
                Err problem ->
                    ( { model | editor = { editor | problem = Just problem } }, Cmd.none, [] )

                Ok ( calendarId, event ) ->
                    let
                        next =
                            { model | editor = { editor | busy = True, problem = Nothing } }
                    in
                    case editor.original of
                        Just occ ->
                            ( next, Api.patchEvent occ.calendar.id occ.event.id ctx.zoneName (Gcal.encodeEvent event) Saved, [] )

                        Nothing ->
                            let
                                ( writeKey, key ) =
                                    WriteKey.for calendarId (Gcal.encodeEvent event) model.writeKey
                            in
                            ( { next | writeKey = writeKey }, Api.insertEvent key calendarId ctx.zoneName event Saved, [] )

        MoreOptions ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal

                wall time =
                    case time of
                        Gcal.Timed t ->
                            Just (Date.toIso t.date ++ "T" ++ String.padLeft 2 (Char.fromCode 48) (String.fromInt (t.minute // 60)) ++ ":" ++ String.padLeft 2 (Char.fromCode 48) (String.fromInt (modBy 60 t.minute)))

                        Gcal.AllDay _ ->
                            Nothing

                times =
                    case Editor.buildEvent { locale = l, zoneName = ctx.zoneName, primaryId = primaryId ctx } editor of
                        Ok ( _, event ) ->
                            [ ( "start", wall event.start ), ( "end", wall event.end ) ]

                        Err _ ->
                            []

                query =
                    (( "title", Just editor.summary ) :: times ++ [ ( "location", Just editor.location ), ( "description", Just editor.description ) ])
                        |> List.filterMap
                            (\( k, v ) ->
                                v
                                    |> Maybe.andThen
                                        (\x ->
                                            if String.isEmpty x then
                                                Nothing

                                            else
                                                Just (k ++ "=" ++ Url.percentEncode x)
                                        )
                            )
                        |> String.join "&"
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [ Go ("#/event/new?" ++ query) ] )

        Saved (Ok event) ->
            let
                ( modal, cmd ) =
                    Modal.close model.modal

                said =
                    Copy.wasSaved l event.summary

                -- A new event offers Undo, which cancels it (N10).
                told =
                    case ( editor.original, Editor.buildEvent { locale = l, zoneName = ctx.zoneName, primaryId = primaryId ctx } editor ) of
                        ( Nothing, Ok ( calendarId, _ ) ) ->
                            OfferUndo said { calendarId = calendarId, eventId = event.id, title = event.summary, undoOf = "" }

                        _ ->
                            Notify Theme.Success said
            in
            ( { model | editor = { editor | busy = False }, modal = modal, writeKey = WriteKey.confirm model.writeKey }
            , Cmd.map ModalMsg cmd
            , [ told
              , Reload
              , ModalClosed
              ]
            )

        Saved (Err problem) ->
            ( { model | editor = { editor | busy = False, problem = Just (Api.message l problem) } }, Cmd.none, [] )


view : Context -> Model -> List (Overlay Msg)
view ctx model =
    [ viewEditor ctx model, Discard.view ctx model.discard |> Overlay.map DiscardMsg ]


viewEditor : Context -> Model -> Overlay Msg
viewEditor ctx model =
    let
        l =
            Context.locale ctx

        editor =
            model.editor

        writable =
            List.filter Gcal.canEdit ctx.calendars

        editing =
            editor.original /= Nothing
    in
    Modal.view ModalMsg
        [ Modal.settings ctx.settings
        , Modal.large
        , Modal.busy editor.busy
        , Modal.onRequestClose CloseAsked
        , Modal.footer
            ((if editing then
                []

              else
                [ Button.view [ Button.ghost, Button.onClick MoreOptions, Button.id "event-more-options", Button.settings ctx.settings ] (Copy.moreOptions l) ]
             )
                ++ [ Button.view [ Button.settings ctx.settings, Button.primary, Button.onClick Save, Button.loading editor.busy ] (Copy.save l) ]
            )
        ]
        model.modal
        (if editing then
            Copy.editEvent l

         else
            Copy.newEvent l
        )
        [ Html.form [ Attr.novalidate True, onSubmit Save ]
            [ Layout.stack [ Layout.gap 3 ]
                [ TextInput.view
                    [ TextInput.settings ctx.settings
                    , TextInput.label (Copy.title l)
                    , TextInput.id "event-title"
                    , TextInput.value editor.summary
                    , TextInput.onInput Summary
                    , TextInput.onEnter Save
                    , TextInput.placeholder (Copy.titleHint l)
                    ]
                , Switch.view [ Switch.settings ctx.settings, Switch.label (Copy.allDay l), Switch.checked editor.allDay, Switch.onCheck AllDay, Switch.id "event-all-day" ]
                , if editor.allDay then
                    Layout.grid pair
                        [ DatePicker.view StartDayMsg [ DatePicker.label (Copy.firstDay l), DatePicker.settings ctx.settings ] editor.startDay
                        , DatePicker.view EndDayMsg [ DatePicker.label (Copy.lastDay l), DatePicker.settings ctx.settings ] editor.endDay
                        ]

                  else
                    Layout.grid pair
                        [ DateTimePicker.view StartMsg [ DateTimePicker.label (Copy.starts l), DateTimePicker.settings ctx.settings, DateTimePicker.step 15 ] editor.start
                        , DateTimePicker.view EndMsg [ DateTimePicker.label (Copy.ends l), DateTimePicker.settings ctx.settings, DateTimePicker.step 15 ] editor.end
                        ]
                , RecurrencePicker.view RepeatMsg [ RecurrencePicker.label (Copy.repeat l), RecurrencePicker.settings ctx.settings ] editor.repeat
                , Layout.grid pair
                    [ Select.view CalendarMsg
                        [ Select.settings ctx.settings
                        , Select.label (Copy.calendar l)
                        , Select.options
                            (List.map
                                (\c ->
                                    Select.option c.id c.summary
                                        |> (case Color.hex c.backgroundColor of
                                                Just color ->
                                                    Select.withColor color

                                                Nothing ->
                                                    identity
                                           )
                                )
                                writable
                            )
                        , Select.disabled editing
                        , Select.hint
                            (if editing then
                                Copy.stays l

                             else
                                ""
                            )
                        ]
                        editor.calendar
                    , Select.view ColorMsg
                        [ Select.settings ctx.settings
                        , Select.label (Copy.color l)
                        , Select.options
                            (Select.option "" (Copy.calendarColor l)
                                :: List.map
                                    (\c ->
                                        Select.option c.id (Copy.colorName l c.id c.name)
                                            |> (case Color.hex c.hex of
                                                    Just color ->
                                                        Select.withColor color

                                                    Nothing ->
                                                        identity
                                               )
                                    )
                                    Gcal.eventColors
                            )
                        ]
                        editor.color
                    ]
                , TextInput.view [ TextInput.settings ctx.settings, TextInput.label (Copy.location l), TextInput.id "event-location", TextInput.value editor.location, TextInput.onInput Location, TextInput.prefixIcon Icon.mapPin ]
                , TagInput.view GuestsMsg
                    [ TagInput.settings ctx.settings
                    , TagInput.label (Copy.guests l)
                    , TagInput.placeholder (Copy.guestHint l)
                    , TagInput.hint (guestHint ctx)
                    , TagInput.delimiters [ ',', ';', ' ' ]
                    , TagInput.validate
                        (\text ->
                            if String.contains "@" text && String.contains "." text then
                                Nothing

                            else
                                Just (Copy.guestInvalid l)
                        )
                    ]
                    editor.guests
                , TextArea.view [ TextArea.settings ctx.settings, TextArea.label (Copy.description l), TextArea.id "event-description", TextArea.value editor.description, TextArea.onInput Description, TextArea.rows 3 ]
                , case editor.problem of
                    Just problem ->
                        Alert.view [ Alert.settings ctx.settings, Alert.tone Theme.Danger ] problem

                    Nothing ->
                        Html.text ""
                ]
            ]
        ]


{-| Two fields beside each other where both can be read: on a phone they stand below each other.
-}
pair : List (Layout.Attribute msg)
pair =
    [ Layout.columns 2, Layout.minColumn 260, Layout.gap 3 ]


guestHint : Context -> String
guestHint ctx =
    let
        l =
            Context.locale ctx

        others =
            List.filter (\p -> p.email /= ctx.user.email) ctx.people
    in
    if List.isEmpty others then
        Copy.guestAccounts l

    else
        Copy.peopleHere l (List.map .email (List.take 6 others))
