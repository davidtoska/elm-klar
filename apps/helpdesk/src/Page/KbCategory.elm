module Page.KbCategory exposing (Msg, Out(..), State, Values, fillValues, form, init, isOpen, open, overlays, update)

{-| The dialog that creates or changes a category of the knowledge base (`kb.publish`): its
name in both languages and the main category it belongs under. The tree has two levels.
-}

import Api
import Api.Kb as Kb
import Context exposing (Context)
import Copy
import Json.Decode as D
import Json.Encode as E
import Klar.Button as Button
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Klar.Validate as Validate


type alias Fields =
    { nameNb : Form.Field String
    , name : Form.Field String
    , parent : Form.Field (Maybe Int)
    }


type alias Values =
    { nameNb : String, name : String, parent : Maybe Int }


type Out
    = Stay
    | Expired
    | Saved


type alias State =
    { modal : Modal.State
    , form : Form.State ()
    , editing : Maybe Kb.Category
    , writes : Int
    }


type Msg
    = ModalMsg Modal.Msg
    | FormMsg Form.Msg
    | Save
    | Cancel
    | Answered Submission.Ticket (Result Api.Failure Int)


form : Locale -> Form.Form () Fields Values
form l =
    let
        named =
            Spec.required >> Spec.rules [ Validate.maxLength 80 ]
    in
    Spec.define "category" Fields Values
        |> Spec.with (Spec.text (Copy.p l "Norsk navn" "Norwegian name") |> named |> Spec.serverKey "nameNb")
        |> Spec.with (Spec.text (Copy.p l "Engelsk navn" "English name") |> named |> Spec.serverKey "name")
        |> Spec.with (Spec.choice Ids.int (Copy.p l "Under hovedkategori" "Under main category") |> Spec.serverKey "parentId")
        |> Spec.build


fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues l values state =
    let
        f =
            Form.fields (form l)
    in
    state
        |> Form.set f.nameNb values.nameNb
        |> Form.set f.name values.name
        |> Form.set f.parent values.parent


init : Locale -> State
init l =
    { modal = Modal.init "category-dialog", form = Form.init (form l), editing = Nothing, writes = 0 }


isOpen : State -> Bool
isOpen state =
    Modal.isOpen state.modal


{-| Open for a new category or for an existing one.
`opener` is the id of the button that gets the focus back.
-}
open : Locale -> String -> Maybe Kb.Category -> State -> ( State, Cmd Msg )
open l opener editing state =
    let
        ( modal, cmd ) =
            Modal.open opener state.modal

        values =
            case editing of
                Just c ->
                    { nameNb = c.nameNb, name = c.name, parent = c.parentId }

                Nothing ->
                    { nameNb = "", name = "", parent = Nothing }
    in
    ( { state | modal = modal, editing = editing, form = Form.init (form l) |> fillValues l values |> Form.markClean }, Cmd.map ModalMsg cmd )


update : Context -> Msg -> State -> ( State, Cmd Msg, Out )
update context msg state =
    let
        l =
            Context.locale context

        close next =
            let
                ( modal, cmd ) =
                    Modal.close next.modal
            in
            ( { next | modal = modal }, Cmd.map ModalMsg cmd )
    in
    case msg of
        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, Stay )

        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
            ( { state | form = next }, Cmd.map FormMsg cmd, Stay )

        Cancel ->
            let
                ( next, cmd ) =
                    close state
            in
            ( next, cmd, Stay )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

                Just request ->
                    let
                        ( method, path, version ) =
                            case state.editing of
                                Just c ->
                                    ( "PUT", "/api/kb/categories/" ++ String.fromInt c.id, c.version )

                                Nothing ->
                                    ( "POST", "/api/kb/categories", 0 )
                    in
                    ( { state | form = attempt.state, writes = state.writes + 1 }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l
                            method
                            (context.keySeed ++ "-cat-" ++ String.fromInt (state.writes + 1))
                            path
                            (E.object
                                [ ( "name", E.string request.values.name )
                                , ( "nameNb", E.string request.values.nameNb )
                                , ( "parentId", Maybe.map E.int request.values.parent |> Maybe.withDefault E.null )
                                , ( "version", E.int version )
                                ]
                            )
                            (D.field "id" D.int)
                            (Answered request.ticket)
                        ]
                    , Stay
                    )

        Answered ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> "") |> Result.mapError Api.toSubmission) (form l) state.form
            in
            case result of
                Ok _ ->
                    let
                        ( closed, closing ) =
                            close { state | form = next }
                    in
                    ( closed, Cmd.batch [ Cmd.map FormMsg cmd, closing ], Saved )

                Err error ->
                    ( { state | form = next }
                    , Cmd.map FormMsg cmd
                    , if Api.expired error then
                        Expired

                      else
                        Stay
                    )


overlays : Settings.Settings -> List Kb.Category -> State -> List (Overlay.Overlay Msg)
overlays settings categories state =
    let
        l =
            Settings.locale settings

        f =
            Form.fields (form l)

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        own =
            Maybe.map .id state.editing

        parents =
            List.filter (\c -> c.parentId == Nothing && Just c.id /= own) categories
                |> List.map (\c -> Select.option c.id (Copy.p l c.nameNb c.name))

        title =
            if state.editing == Nothing then
                Copy.p l "Ny kategori" "New category"

            else
                Copy.p l "Endre kategori" "Edit category"
    in
    [ Modal.view ModalMsg
        [ Modal.small, Modal.busy busy, Modal.settings settings ]
        state.modal
        title
        [ FormLayout.view [ FormLayout.id "category-form", FormLayout.onSubmit Save, FormLayout.ariaLabel title, FormLayout.settings settings ]
            [ Form.summary bound
            , Form.textInput bound f.nameNb [ TextInput.settings settings ]
            , Form.textInput bound f.name [ TextInput.settings settings ]
            , Form.select bound f.parent (Remote.Loaded parents) [ Select.clearable, Select.hint (Copy.p l "La stå tom for en hovedkategori." "Leave empty for a main category."), Select.settings settings ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                , Button.view [ Button.id "category-cancel", Button.onClick Cancel, Button.settings settings ] (Copy.p l "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.submit, Button.id "category-submit", Button.loading busy, Button.settings settings ] (Copy.p l "Lagre kategori" "Save category")
                ]
            ]
        ]
    ]
