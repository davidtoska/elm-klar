module Klar.Form.Dialog exposing
    ( State, Msg, Ticket, Surface(..), Outcome(..), init, initDrawer, open, close, reset, isOpen, isDirty, isBusy, formState
    , update, finish, view
    , Attribute, size, drawerSize, title, intro, submitLabel, cancelLabel, discardTitle, discardMessage, settings
    )

{-| A form presented inside a `Modal` or `Drawer` with built-in unsaved-changes
confirmation, submission ticketing, and stale-response protection.

Use when: a user creates or edits a record in a dialog or drawer and submits it to a
server while protecting against accidental closes and out-of-order answers.
Do not use when: the form is a full page (use `Klar.Form` with `Klar.Form.Layout`) or a
simple yes/no question (use `Klar.ConfirmDialog`).
Quick path: `init`, `open`, `update`, `finish`, `view`


# State

@docs State, Msg, Ticket, Surface, Outcome, init, initDrawer, open, close, reset, isOpen, isDirty, isBusy, formState


# Updating and rendering

@docs update, finish, view


# Attributes

@docs Attribute, size, drawerSize, title, intro, submitLabel, cancelLabel, discardTitle, discardMessage, settings

-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Drawer as Drawer
import Klar.Form as Form exposing (Form)
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.Theme exposing (Size(..), Tone(..))


{-| Where the form is rendered: a centered `Modal` or a side `Drawer`.
-}
type Surface
    = ModalSurface
    | DrawerSurface


{-| Identifies a single submission attempt and the dialog visit it belongs to. Stale
tickets (from an earlier open or reset) are ignored by `finish`.
-}
type Ticket
    = Ticket { visit : Int, form : Submission.Ticket }


{-| What the caller should do after `update`.
-}
type Outcome values
    = Stay
    | Submit Ticket values
    | Closed


{-| Internal state of the form dialog (no functions stored).
-}
type State step
    = State
        { id : String
        , surface : Surface
        , modal : Modal.State
        , drawer : Drawer.State
        , discard : ConfirmDialog.State
        , form : Form.State step
        , pending : Maybe Ticket
        , visit : Int
        }


{-| Internal messages for the dialog, form, and unsaved-changes confirmation.
-}
type Msg
    = FormMsg Form.Msg
    | ModalMsg Modal.Msg
    | DrawerMsg Drawer.Msg
    | DiscardMsg ConfirmDialog.Msg
    | SubmitClicked
    | RequestClose
    | ConfirmDiscard
    | CancelDiscard


{-| Creates a form dialog backed by a `Klar.Modal`.
-}
init : String -> Form step fields values -> State step
init id form =
    initWith ModalSurface id form


{-| Creates a form dialog backed by a `Klar.Drawer`.
-}
initDrawer : String -> Form step fields values -> State step
initDrawer id form =
    initWith DrawerSurface id form


initWith : Surface -> String -> Form step fields values -> State step
initWith surface id form =
    State
        { id = id
        , surface = surface
        , modal = Modal.init id
        , drawer = Drawer.init id
        , discard = ConfirmDialog.init (id ++ "-discard")
        , form = Form.init form
        , pending = Nothing
        , visit = 0
        }


{-| Opens the dialog with the given opener element id and initial form state. Increments
the visit counter so any in-flight response from a previous visit is ignored.
-}
open : String -> Form.State step -> State step -> ( State step, Cmd Msg )
open opener initialForm (State s) =
    let
        nextVisit =
            s.visit + 1

        cleanForm =
            Form.markClean initialForm
    in
    case s.surface of
        ModalSurface ->
            let
                ( modal, cmd ) =
                    Modal.open opener s.modal
            in
            ( State { s | modal = modal, discard = ConfirmDialog.init (s.id ++ "-discard"), form = cleanForm, pending = Nothing, visit = nextVisit }
            , Cmd.map ModalMsg cmd
            )

        DrawerSurface ->
            let
                ( drawer, cmd ) =
                    Drawer.open opener s.drawer
            in
            ( State { s | drawer = drawer, discard = ConfirmDialog.init (s.id ++ "-discard"), form = cleanForm, pending = Nothing, visit = nextVisit }
            , Cmd.map DrawerMsg cmd
            )


{-| Closes the dialog immediately (and closes any open discard confirmation).
-}
close : State step -> ( State step, Cmd Msg )
close (State s) =
    let
        ( discard, _ ) =
            ConfirmDialog.close s.discard
    in
    case s.surface of
        ModalSurface ->
            let
                ( modal, cmd ) =
                    Modal.close s.modal
            in
            ( State { s | modal = modal, discard = discard, pending = Nothing }
            , Cmd.map ModalMsg cmd
            )

        DrawerSurface ->
            let
                ( drawer, cmd ) =
                    Drawer.close s.drawer
            in
            ( State { s | drawer = drawer, discard = discard, pending = Nothing }
            , Cmd.map DrawerMsg cmd
            )


{-| Resets the dialog to a closed, clean state and advances the visit counter so late
responses are ignored.
-}
reset : Form step fields values -> State step -> State step
reset form (State s) =
    State
        { s
            | modal = Modal.init s.id
            , drawer = Drawer.init s.id
            , discard = ConfirmDialog.init (s.id ++ "-discard")
            , form = Form.init form
            , pending = Nothing
            , visit = s.visit + 1
        }


{-| Reports whether the modal or drawer is currently open.
-}
isOpen : State step -> Bool
isOpen (State s) =
    case s.surface of
        ModalSurface ->
            Modal.isOpen s.modal

        DrawerSurface ->
            Drawer.isOpen s.drawer


{-| Reports whether the dialog is open and its form has unsaved changes.
-}
isDirty : State step -> Bool
isDirty ((State s) as state) =
    isOpen state && Form.isDirty s.form


{-| Reports whether a submission request is currently in flight.
-}
isBusy : State step -> Bool
isBusy (State s) =
    s.pending /= Nothing


{-| Returns the underlying `Form.State`.
-}
formState : State step -> Form.State step
formState (State s) =
    s.form


{-| Handles internal dialog, form, and confirmation messages. Returns `Submit ticket
values` when the form validates and is ready to send, or `Closed` after closing.
-}
update :
    Settings
    -> Form step fields values
    -> Msg
    -> State step
    -> ( State step, Cmd Msg, Outcome values )
update appSettings form msg (State s) =
    case msg of
        FormMsg inner ->
            let
                ( nextForm, cmd ) =
                    Form.update form inner s.form
            in
            ( State { s | form = nextForm }, Cmd.map FormMsg cmd, Stay )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner s.modal
            in
            ( State { s | modal = modal }, Cmd.map ModalMsg cmd, Stay )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner s.drawer
            in
            ( State { s | drawer = drawer }, Cmd.map DrawerMsg cmd, Stay )

        DiscardMsg inner ->
            let
                ( discard, cmd ) =
                    ConfirmDialog.update inner s.discard
            in
            ( State { s | discard = discard }, Cmd.map DiscardMsg cmd, Stay )

        SubmitClicked ->
            if s.pending /= Nothing then
                ( State s, Cmd.none, Stay )

            else
                let
                    attempt =
                        Form.submit (Settings.locale appSettings) form s.form
                in
                case attempt.request of
                    Just req ->
                        let
                            ticket =
                                Ticket { visit = s.visit, form = req.ticket }
                        in
                        ( State { s | form = attempt.state, pending = Just ticket }
                        , Cmd.map FormMsg attempt.cmd
                        , Submit ticket req.values
                        )

                    Nothing ->
                        ( State { s | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

        RequestClose ->
            if s.pending /= Nothing then
                ( State s, Cmd.none, Stay )

            else if Form.isDirty s.form then
                let
                    openerId =
                        case s.surface of
                            ModalSurface ->
                                Modal.closeButtonId s.modal

                            DrawerSurface ->
                                Drawer.closeButtonId s.drawer

                    ( discard, cmd ) =
                        ConfirmDialog.open openerId s.discard
                in
                ( State { s | discard = discard }, Cmd.map DiscardMsg cmd, Stay )

            else
                let
                    ( closedState, cmd ) =
                        close (State s)
                in
                ( closedState, cmd, Closed )

        ConfirmDiscard ->
            let
                ( closedState, cmd ) =
                    close (State s)
            in
            ( closedState, cmd, Closed )

        CancelDiscard ->
            let
                ( discard, cmd ) =
                    ConfirmDialog.close s.discard
            in
            ( State { s | discard = discard }, Cmd.map DiscardMsg cmd, Stay )


{-| Settles a submission reply matching `ticket`. Stale tickets (from an earlier visit or
already finished submission) are silently ignored. On `Ok _`, the dialog closes.
-}
finish :
    Ticket
    -> Result Submission.Error String
    -> Form step fields values
    -> State step
    -> ( State step, Cmd Msg )
finish ((Ticket req) as ticket) outcome form (State s) =
    if s.pending /= Just ticket || req.visit /= s.visit then
        ( State s, Cmd.none )

    else
        let
            ( nextForm, formCmd ) =
                Form.finish req.form outcome form s.form

            settled =
                State { s | form = nextForm, pending = Nothing }
        in
        case outcome of
            Ok _ ->
                let
                    ( closedState, closeCmd ) =
                        close settled
                in
                ( closedState, Cmd.batch [ Cmd.map FormMsg formCmd, closeCmd ] )

            Err _ ->
                ( settled, Cmd.map FormMsg formCmd )


{-| Configuration for `view`.
-}
type Attribute
    = Attribute (Config -> Config)


type alias Config =
    { size : Size
    , drawerSize : Size
    , title : String
    , intro : String
    , submitLabel : Maybe String
    , cancelLabel : Maybe String
    , discardTitle : Maybe String
    , discardMessage : Maybe String
    , settings : Settings
    }


configure : List Attribute -> Config
configure attributes =
    List.foldl (\(Attribute fn) cfg -> fn cfg)
        { size = Medium
        , drawerSize = Medium
        , title = ""
        , intro = ""
        , submitLabel = Nothing
        , cancelLabel = Nothing
        , discardTitle = Nothing
        , discardMessage = Nothing
        , settings = Settings.default
        }
        attributes


{-| Sets the width of the `Modal` surface.
-}
size : Size -> Attribute
size value =
    Attribute (\cfg -> { cfg | size = value })


{-| Sets the width of the `Drawer` surface.
-}
drawerSize : Size -> Attribute
drawerSize value =
    Attribute (\cfg -> { cfg | drawerSize = value })


{-| Sets the dialog or drawer title.
-}
title : String -> Attribute
title value =
    Attribute (\cfg -> { cfg | title = value })


{-| Optional introductory sentence displayed above the form fields.
-}
intro : String -> Attribute
intro value =
    Attribute (\cfg -> { cfg | intro = value })


{-| Overrides the primary submit button label (default: "Save" / "Lagre").
-}
submitLabel : String -> Attribute
submitLabel value =
    Attribute (\cfg -> { cfg | submitLabel = Just value })


{-| Overrides the cancel button label (default: "Cancel" / "Avbryt").
-}
cancelLabel : String -> Attribute
cancelLabel value =
    Attribute (\cfg -> { cfg | cancelLabel = Just value })


{-| Overrides the unsaved-changes confirmation title.
-}
discardTitle : String -> Attribute
discardTitle value =
    Attribute (\cfg -> { cfg | discardTitle = Just value })


{-| Overrides the unsaved-changes confirmation message.
-}
discardMessage : String -> Attribute
discardMessage value =
    Attribute (\cfg -> { cfg | discardMessage = Just value })


{-| Supplies the application `Settings`.
-}
settings : Settings -> Attribute
settings value =
    Attribute (\cfg -> { cfg | settings = value })


{-| Renders the dialog (or drawer) overlay together with its unsaved-changes confirmation
overlay. Pass the returned list into `Overlay.host` / `AppShell.overlays`.
-}
view :
    (Msg -> msg)
    -> List Attribute
    -> Form step fields values
    -> (Form.View Form.Msg -> List (Html Form.Msg))
    -> State step
    -> List (Overlay msg)
view toMsg attributes form renderFields (State s) =
    let
        cfg =
            configure attributes

        lang =
            Settings.locale cfg.settings

        busy =
            s.pending /= Nothing

        saveText =
            cfg.submitLabel |> Maybe.withDefault (Locale.pick lang { nb = "Lagre", en = "Save" })

        cancelText =
            cfg.cancelLabel |> Maybe.withDefault (Locale.pick lang { nb = "Avbryt", en = "Cancel" })

        askTitle =
            cfg.discardTitle |> Maybe.withDefault (Locale.pick lang { nb = "Forkaste endringer?", en = "Discard changes?" })

        askBody =
            cfg.discardMessage |> Maybe.withDefault (Locale.pick lang { nb = "Du har ulagrede endringer som går tapt hvis du lukker dialogen.", en = "You have unsaved changes that will be lost if you close this dialog." })

        bound =
            Form.bind lang identity form s.form

        body =
            [ FormLayout.view
                [ FormLayout.onSubmit (toMsg SubmitClicked), FormLayout.settings cfg.settings ]
                (List.map (Html.map (FormMsg >> toMsg))
                    ((if cfg.intro /= "" then
                        [ Text.paragraph cfg.intro ]

                      else
                        []
                     )
                        ++ Form.summary bound
                        :: renderFields bound
                    )
                )
            ]

        footerButtons =
            [ Button.view
                [ Button.id (s.id ++ "-cancel")
                , Button.disabled busy
                , Button.onClick (toMsg RequestClose)
                , Button.settings cfg.settings
                ]
                cancelText
            , Button.view
                [ Button.primary
                , Button.id (s.id ++ "-send")
                , Button.loading busy
                , Button.onClick (toMsg SubmitClicked)
                , Button.settings cfg.settings
                ]
                saveText
            ]

        mainOverlay =
            case s.surface of
                ModalSurface ->
                    Modal.view (ModalMsg >> toMsg)
                        [ Modal.size cfg.size
                        , Modal.busy busy
                        , Modal.onRequestClose (toMsg RequestClose)
                        , Modal.footer footerButtons
                        , Modal.settings cfg.settings
                        ]
                        s.modal
                        cfg.title
                        body

                DrawerSurface ->
                    let
                        widthAttr =
                            case cfg.drawerSize of
                                Small ->
                                    Drawer.small

                                Large ->
                                    Drawer.large

                                Medium ->
                                    Drawer.medium
                    in
                    Drawer.view (DrawerMsg >> toMsg)
                        [ widthAttr
                        , Drawer.busy busy
                        , Drawer.onRequestClose (toMsg RequestClose)
                        , Drawer.footer footerButtons
                        , Drawer.settings cfg.settings
                        ]
                        s.drawer
                        cfg.title
                        body

        discardOverlay =
            ConfirmDialog.view (DiscardMsg >> toMsg)
                [ ConfirmDialog.tone Warning
                , ConfirmDialog.message askBody
                , ConfirmDialog.confirmLabel (Locale.pick lang { nb = "Forkast", en = "Discard" })
                , ConfirmDialog.cancelLabel (Locale.pick lang { nb = "Fortsett redigering", en = "Keep editing" })
                , ConfirmDialog.onConfirm (toMsg ConfirmDiscard)
                , ConfirmDialog.onCancel (toMsg CancelDiscard)
                , ConfirmDialog.settings cfg.settings
                ]
                s.discard
                askTitle
    in
    [ mainOverlay, discardOverlay ]
