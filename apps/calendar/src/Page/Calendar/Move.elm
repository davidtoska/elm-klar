module Page.Calendar.Move exposing (Ask, Model, Msg, Step(..), askFor, init, start, undo, update, view)

{-| A move or resize on the grid, written through the event API (N10, plan section 5 A).
When the event repeats or has other guests, one dialog asks first: how many guests will be
asked to reply again, and for a series which events change ("This event", "This and
following", "All events"). The save reads the event's editor shape, changes the time and
sends a PATCH with the scope, the occurrence's original start and the version, under its own
Idempotency-Key. A single event or scope "this" then offers Undo, which is a PATCH with
`undoOf` that key (the server accepts it for 60 seconds).
-}

import Api
import Api.EventEdit as EventEdit
import Context exposing (Context, Out(..), Undoable)
import Copy.Move as Copy
import Json.Encode as Encode
import Klar.Api as KlarApi
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.Radio as Radio
import Klar.Remote exposing (Problem)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Occurrence exposing (Occurrence)
import Zone


{-| The ask for a gesture on an occurrence: the new time as wall clock in the viewer's zone.
-}
askFor : Context -> Occurrence -> TimeGrid.When -> Ask
askFor ctx occ when =
    let
        wall minutes =
            Date.toIso (Date.fromEpochDay (minutes // 1440)) ++ "T" ++ two (modBy 1440 minutes // 60) ++ ":" ++ two (modBy 60 minutes)

        two n =
            String.padLeft 2 '0' (String.fromInt n)

        ( allDay, begin, finish ) =
            case when of
                TimeGrid.Timed t ->
                    ( False, wall (Zone.posixToWall ctx.zone t.start), wall (Zone.posixToWall ctx.zone t.end) )

                TimeGrid.AllDay d ->
                    ( True, Date.toIso d.from, Date.toIso d.to )
    in
    { calendarId = occ.calendar.id
    , eventId = occ.event.id
    , title = Occurrence.title (Context.locale ctx) occ
    , allDay = allDay
    , start = begin
    , end = finish
    , zone = ctx.zoneName
    , originalStartMs = Maybe.map .startMs occ.served |> Maybe.withDefault 0
    , guests = Maybe.map (\s -> max 0 (s.attendeeCount - 1)) occ.served |> Maybe.withDefault 0
    , recurring = Maybe.map .recurring occ.served |> Maybe.withDefault False
    , swap = Nothing
    }


{-| What a gesture asks for: the new time as wall clock in `zone`, the occurrence's start, and
on the rooms board the room it leaves and the one it goes to.
-}
type alias Ask =
    { calendarId : String
    , eventId : String
    , title : String
    , allDay : Bool
    , start : String
    , end : String
    , zone : String
    , originalStartMs : Int
    , guests : Int
    , recurring : Bool
    , swap : Maybe { from : String, to : String }
    }


type alias Model =
    { dialog : ConfirmDialog.State
    , asking : Maybe Ask
    , scope : String
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = DialogMsg ConfirmDialog.Msg
    | SetScope String
    | Confirm
    | Cancel
    | GotEditor Ask String (Result Problem EventEdit.Editor)
    | Saved Ask String String (KlarApi.Reply EventEdit.Saved)
    | Undone String (KlarApi.Reply EventEdit.Saved)


{-| `Working` while a request or the dialog is open; `Finished` when the gesture is over
(the page drops its draft, loads again and passes the outs on), with the id of the event that was saved,
or `Nothing` when nothing was. One date taken out of a series is an event of its own, with a new id.
-}
type Step
    = Working
    | Finished (Maybe String) (List Out)


{-| Three pages hold one of these: each gives a seed of its own, since a key that two of them had made would be
refused as another write with a known key.
-}
init : String -> Model
init seed =
    { dialog = ConfirmDialog.init "move-confirm", asking = Nothing, scope = "this", keys = KlarApi.keys (seed ++ "-grid-move"), openings = KlarApi.keys (seed ++ "-grid-move-dialog") }


{-| A finished gesture: asks first when the event repeats or has guests, else saves.
-}
start : Ask -> Model -> ( Model, Cmd Msg )
start ask model =
    let
        ( openings, keys ) =
            KlarApi.newKeys model.openings

        keyed =
            { model | openings = openings, keys = keys, asking = Just ask, scope = "this" }
    in
    if ask.recurring || ask.guests > 0 then
        ConfirmDialog.open "" keyed.dialog
            |> (\( dialog, cmd ) -> ( { keyed | dialog = dialog }, Cmd.map DialogMsg cmd ))

    else
        ( keyed, EventEdit.get ask.calendarId ask.eventId (GotEditor ask "") )


{-| Undo of a write from its toast: a PATCH with `undoOf` its key, or for a new event made
through the Google-shaped route (no key to name) the cancel of that event.
-}
undo : Undoable -> Model -> ( Model, Cmd Msg )
undo u model =
    let
        target =
            { calendarId = u.calendarId, eventId = u.eventId }

        request =
            if u.undoOf == "" then
                EventEdit.cancel target

            else
                EventEdit.save (Just target) (Encode.object [ ( "undoOf", Encode.string u.undoOf ) ])
    in
    Api.write request (Undone u.title) model.keys |> Tuple.mapFirst (\keys -> { model | keys = keys })


update : Locale -> Msg -> Model -> ( Model, Cmd Msg, Step )
update l msg model =
    case msg of
        DialogMsg m ->
            ConfirmDialog.update m model.dialog
                |> (\( s, cmd ) -> ( { model | dialog = s }, Cmd.map DialogMsg cmd, Working ))

        SetScope scope ->
            ( { model | scope = scope }, Cmd.none, Working )

        Cancel ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.close model.dialog
            in
            ( { model | dialog = dialog, asking = Nothing }, Cmd.map DialogMsg cmd, Finished Nothing [] )

        Confirm ->
            case model.asking of
                Just ask ->
                    ( { model | dialog = ConfirmDialog.setBusy model.dialog }
                    , EventEdit.get ask.calendarId ask.eventId (GotEditor ask (scopeOf ask model))
                    , Working
                    )

                Nothing ->
                    ( model, Cmd.none, Finished Nothing [] )

        GotEditor ask scope (Ok editor) ->
            let
                body =
                    EventEdit.encodeWith
                        ([ ( "originalStartMs", Encode.int ask.originalStartMs ) ]
                            ++ (if scope == "" then
                                    []

                                else
                                    [ ( "scope", Encode.string scope ) ]
                               )
                        )
                        { calendarId = editor.calendarId
                        , title = editor.title
                        , allDay = editor.allDay
                        , start = ask.start
                        , end = ask.end
                        , from = ask.start
                        , to = ask.end
                        , zone = ask.zone
                        , rrule = editor.rrule
                        , guests = editor.guests
                        , rooms =
                            case ask.swap of
                                Just swap ->
                                    List.map
                                        (\room ->
                                            if room == swap.from then
                                                swap.to

                                            else
                                                room
                                        )
                                        editor.rooms

                                Nothing ->
                                    editor.rooms
                        , skipRoomOn = []
                        , location = editor.location
                        , visibility = editor.visibility
                        , color = editor.color
                        , description = editor.description
                        , version = Just editor.version
                        }

                ( keys, cmd ) =
                    Api.writeUndoable (EventEdit.save (Just { calendarId = ask.calendarId, eventId = ask.eventId }) body) (Saved ask scope) model.keys
            in
            ( { model | keys = keys }, cmd, Working )

        GotEditor _ _ (Err failure) ->
            refused l failure model

        Saved ask scope key reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok saved ) ->
                    let
                        ( dialog, cmd ) =
                            ConfirmDialog.close model.dialog

                        done =
                            { model | dialog = dialog, asking = Nothing, keys = keys }
                    in
                    if (scope == "" || scope == "this") && ask.swap == Nothing then
                        ( done
                        , Cmd.map DialogMsg cmd
                        , Finished (Just saved.event.id) [ OfferUndo (Copy.moved l ask.title) { calendarId = ask.calendarId, eventId = ask.eventId, undoOf = key, title = ask.title } ]
                        )

                    else
                        ( done, Cmd.map DialogMsg cmd, Finished (Just saved.event.id) [ Notify Theme.Success (Copy.changed l ask.title) ] )

                ( keys, Err failure ) ->
                    refused l failure { model | keys = keys }

        Undone title reply ->
            case KlarApi.settle reply model.keys of
                ( keys, Ok _ ) ->
                    ( { model | keys = keys }, Cmd.none, Finished Nothing [ Notify Theme.Success (Copy.undone l title) ] )

                ( keys, Err failure ) ->
                    ( { model | keys = keys }, Cmd.none, Finished Nothing [ Notify Theme.Danger (Copy.notUndone l (Api.message l failure)) ] )


{-| The server said no: the draft goes, the event springs back and the toast says why.
-}
refused : Locale -> Problem -> Model -> ( Model, Cmd Msg, Step )
refused l failure model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog, asking = Nothing }
    , Cmd.map DialogMsg cmd
    , Finished Nothing [ Notify Theme.Danger (Copy.notMoved l (Api.message l failure)) ]
    )


scopeOf : Ask -> Model -> String
scopeOf ask model =
    if ask.recurring then
        model.scope

    else
        ""


view : Settings -> Model -> Overlay Msg
view settings model =
    let
        l =
            Settings.locale settings

        ask =
            model.asking

        guests =
            Maybe.map .guests ask |> Maybe.withDefault 0

        recurring =
            Maybe.map .recurring ask |> Maybe.withDefault False

        scopes =
            if recurring then
                [ Radio.view
                    [ Radio.label (Copy.which l)
                    , Radio.options [ Radio.option "this" (Copy.this l), Radio.option "following" (Copy.following l), Radio.option "all" (Copy.all l) ]
                    , Radio.selected (Just model.scope)
                    , Radio.onChange SetScope
                    , Radio.id "move-scope"
                    ]
                ]

            else
                []

        text =
            if guests > 0 then
                [ ConfirmDialog.message (Copy.guests l guests) ]

            else
                []
    in
    ConfirmDialog.view DialogMsg
        ([ ConfirmDialog.onConfirm Confirm
         , ConfirmDialog.onCancel Cancel
         , ConfirmDialog.confirmLabel (Copy.move l)
         , ConfirmDialog.settings settings
         , ConfirmDialog.body scopes
         ]
            ++ text
        )
        model.dialog
        (if recurring then
            Copy.repeating l

         else
            Copy.question l
        )
