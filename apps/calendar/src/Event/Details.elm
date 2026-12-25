module Event.Details exposing (Model, Msg, close, init, open, refresh, shortcuts, update, view)

{-| The dialog that shows an event, and the state it needs: which occurrence is shown and
whether the dialog is open. Editing, deleting and answering an invitation are asked of the
shell as an `Out`; the dialog itself is drawn by `EventDetails`.
-}

import Context exposing (Context, Out(..))
import Copy.Event
import Copy.Replies
import Copy.Search
import Editor
import EventDetails
import Gcal exposing (Event, ResponseStatus(..))
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Shortcut as Shortcut exposing (Shortcut)
import Occurrence exposing (Occurrence)


type alias Model =
    { modal : Modal.State
    , shown : Maybe Occurrence
    }


type Msg
    = ModalMsg Modal.Msg
    | Edit Occurrence
    | Delete Occurrence
    | OpenPage Occurrence
    | Respond Event ResponseStatus


init : Model
init =
    { modal = Modal.init "event-details", shown = Nothing }


{-| Shows an occurrence; the focus goes back to `opener` when the dialog closes.
-}
open : Occurrence -> String -> Model -> ( Model, Cmd Msg )
open occ opener model =
    let
        ( modal, cmd ) =
            Modal.open opener model.modal
    in
    ( { model | shown = Just occ, modal = modal }, Cmd.map ModalMsg cmd )


close : Model -> ( Model, Cmd Msg )
close model =
    let
        ( modal, cmd ) =
            Modal.close model.modal
    in
    ( { model | modal = modal }, Cmd.map ModalMsg cmd )


{-| An answer to an invitation came back: the event shown is the new one.
-}
refresh : Event -> Model -> Model
refresh event model =
    let
        shown occ =
            if occ.event.id == event.id then
                { occ | event = { event | recurrence = occ.event.recurrence } }

            else
                occ
    in
    { model | shown = Maybe.map shown model.shown }


update : Msg -> Model -> ( Model, Cmd Msg, List Out )
update msg model =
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

        Edit occ ->
            let
                ( next, cmd ) =
                    close model
            in
            ( next, cmd, [ OpenEditor (Editor.editorFor occ) "" ] )

        Delete occ ->
            ( model, Cmd.none, [ AskDeleteEvent occ ] )

        OpenPage occ ->
            let
                ( next, cmd ) =
                    close model
            in
            ( next, cmd, [ Go (Occurrence.pageAddress occ) ] )

        Respond event status ->
            ( model, Cmd.none, [ Answer event status ] )


{-| The keys of the dialog while it is open: `e` and Delete for one's own event, `y`, `m` and `n`
for an invitation. The dialog has no text field, so they may fire inside it.
-}
shortcuts : (Msg -> msg) -> { a | locale : Locale, permissions : List String } -> Model -> List (Shortcut msg)
shortcuts toMsg person model =
    let
        l =
            person.locale

        on keys label msg =
            Shortcut.shortcut keys (Copy.Event.pageTitle l) label (toMsg msg) |> Shortcut.inInputs

        reply char key status occ =
            on (Shortcut.char char) (Copy.Replies.answerNames l key) (Respond occ.event status)
    in
    case ( Modal.isOpen model.modal, model.shown ) of
        ( True, Just occ ) ->
            if EventDetails.isEditable person occ then
                [ on (Shortcut.char 'e') (Copy.Event.edit l) (Edit occ), on Shortcut.delete (Copy.Search.deleteEvent l) (Delete occ) ]

            else if EventDetails.answers person occ then
                [ reply 'y' "accepted" Accepted occ, reply 'm' "tentative" Tentative occ, reply 'n' "declined" Declined occ ]

            else
                []

        _ ->
            []


view : Context -> Model -> Overlay Msg
view ctx model =
    EventDetails.view ctx { modal = model.modal, onModal = ModalMsg, onDelete = Delete, onEdit = Edit, onOpenPage = OpenPage, onRespond = Respond } model.shown
