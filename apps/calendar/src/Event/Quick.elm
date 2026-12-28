module Event.Quick exposing (Model, Msg, init, open, update, view)

{-| The event editor: the dialog in which an event is made or changed, with the form of
`Editor` and the save. What follows a save (the toast, the reload, the focus back on the
grid) is asked of the shell as an `Out`.
-}

import Api
import Api.EventEdit as EventEdit
import Context exposing (Context, Out(..))
import Copy.Calendar as Copy
import Discard
import Editor exposing (Editor, fromWall, newEditor, toWall)
import Event.Carried as Carried
import Event.Options as Options
import Gcal
import Html
import Html.Attributes as Attr
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay exposing (Overlay)
import Klar.RecurrencePicker as RecurrencePicker
import Klar.Remote as Remote exposing (Problem, Remote)
import Klar.Select as Select
import Klar.Switch as Switch
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.EventEdit.Guests as Guests
import Ui exposing (onSubmit)


type alias Model =
    { modal : Modal.State
    , editor : Editor
    , opened : Editor
    , discard : Discard.Model
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    , found : Remote (List (Select.Option String))
    , names : Guests.Names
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
    | GuestsMsg (MultiSelect.Msg String)
    | GotGuests String (Result Problem (List (Select.Option String)))
    | RetryGuests
    | Save
    | MoreOptions
    | Created (KlarApi.Reply Gcal.Event)
    | Saved (Result Problem Gcal.Event)


init : String -> Model
init seed =
    { modal = Modal.init "event-editor"
    , editor = newEditor 60 (Date.fromEpochDay 0) 540 ""
    , opened = newEditor 60 (Date.fromEpochDay 0) 540 ""
    , discard = Discard.init "event-discard"
    , keys = KlarApi.keys (seed ++ "-quick")
    , openings = KlarApi.keys (seed ++ "-quick-dialog")
    , found = Remote.NotAsked
    , names = Guests.none
    }


{-| Shows the dialog with a form, the focus going back to `opener` when it closes.
-}
open : Editor -> String -> Model -> ( Model, Cmd Msg )
open editor opener model =
    let
        ( modal, cmd ) =
            Modal.open opener (Modal.setInitialFocus [ "event-title" ] model.modal)

        known =
            editor.original |> Maybe.map (.event >> Editor.guestsOf) |> Maybe.withDefault []

        ( openings, keys ) =
            KlarApi.newKeys model.openings
    in
    ( Guests.learn (Ok known) { model | openings = openings, keys = keys, editor = editor, opened = editor, modal = modal, found = Remote.NotAsked }, Cmd.map ModalMsg cmd )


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
                    MultiSelect.update m editor.guests

                next =
                    { model | editor = { editor | guests = settled model.names editor.guests guests } }
            in
            if MultiSelect.query guests == MultiSelect.query editor.guests then
                ( next, Cmd.map GuestsMsg cmd, [] )

            else
                searchGuests next |> (\( searching, search ) -> ( searching, Cmd.batch [ Cmd.map GuestsMsg cmd, search ], [] ))

        GotGuests text result ->
            if text == MultiSelect.query editor.guests then
                ( Guests.learn result { model | found = Remote.settle model.found result }, Cmd.none, [] )

            else
                ( model, Cmd.none, [] )

        RetryGuests ->
            searchGuests model |> (\( next, cmd ) -> ( next, cmd, [] ))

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
                                ( keys, cmd ) =
                                    Api.insertEvent calendarId ctx.zoneName event Created model.keys
                            in
                            ( { next | keys = keys }, cmd, [] )

        MoreOptions ->
            -- What cannot be carried over is said here, as Save says it: the editor would show something else.
            case Editor.buildEvent { locale = l, zoneName = ctx.zoneName, primaryId = primaryId ctx } editor of
                Err problem ->
                    ( { model | editor = { editor | problem = Just problem } }, Cmd.none, [] )

                Ok _ ->
                    let
                        ( modal, cmd ) =
                            Modal.close model.modal
                    in
                    ( { model | modal = modal }, Cmd.map ModalMsg cmd, [ Go ("#/event/new?" ++ Carried.query editor) ] )

        Created reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            update ctx (Saved result) { model | keys = keys }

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
            ( { model | editor = { editor | busy = False }, modal = modal }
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
                        , Select.options (Options.calendars writable)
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
                        , Select.options (Options.colors l)
                        ]
                        editor.color
                    ]
                , TextInput.view [ TextInput.settings ctx.settings, TextInput.label (Copy.location l), TextInput.id "event-location", TextInput.value editor.location, TextInput.onInput Location, TextInput.prefixIcon Icon.mapPin ]
                , MultiSelect.view GuestsMsg
                    [ MultiSelect.settings ctx.settings
                    , MultiSelect.label (Copy.guests l)
                    , MultiSelect.hint (Copy.guestHint l)
                    , MultiSelect.remote model.found
                    , MultiSelect.serverSearch
                    , MultiSelect.onRetry RetryGuests
                    , MultiSelect.creatable identity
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


{-| The person's name or address is looked up; the answer for an older text is dropped.
-}
searchGuests : Model -> ( Model, Cmd Msg )
searchGuests model =
    let
        text =
            MultiSelect.query model.editor.guests
    in
    if String.length text < 2 then
        ( { model | found = Remote.NotAsked }, Cmd.none )

    else
        ( { model | found = Remote.refresh model.found }, EventEdit.colleagues text (GotGuests text) )


{-| The guests after a message. Several addresses written at once are several guests, and an address that
was typed and not chosen is a guest when the list closes: a press on Save right after it must not leave
the guest out.
-}
settled : Guests.Names -> MultiSelect.State String -> MultiSelect.State String -> MultiSelect.State String
settled names before after =
    let
        pieces text =
            String.split "," text |> List.concatMap (String.split ";") |> List.concatMap String.words

        split value =
            if String.contains "@" value then
                pieces value

            else
                [ value ]

        chosen =
            MultiSelect.values after

        typed =
            if MultiSelect.isOpen before && not (MultiSelect.isOpen after) then
                pieces (MultiSelect.query before)
                    |> List.filter (\text -> Editor.isAddress text && not (List.member (String.toLower text) (List.map String.toLower chosen)))

            else
                []

        guests =
            List.concatMap split chosen ++ typed
    in
    if guests == chosen then
        after

    else
        MultiSelect.setOptions (List.map (Guests.option names) guests) after
