module Event.Details exposing (Model, Msg, close, init, open, refresh, update, view)

{-| The dialog that shows an event, and the state it needs: which occurrence is shown and
whether the dialog is open. Editing, deleting and answering an invitation are asked of the
shell as an `Out`; the dialog itself is drawn by `EventDetails`.
-}

import Context exposing (Out(..))
import Editor
import EventDetails
import Gcal exposing (Event, ResponseStatus)
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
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


view : Model -> Overlay Msg
view model =
    EventDetails.view { modal = model.modal, onModal = ModalMsg, onDelete = Delete, onEdit = Edit, onOpenPage = OpenPage, onRespond = Respond } model.shown
