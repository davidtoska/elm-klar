module Page.Service.Actions exposing (Model, Msg, init, overlay, update, view)

{-| What a person may do with a service from its page: edit it, open to the owning team and an administrator, and
archive it, for an administrator. Archiving asks first; the server refuses while an incident is open.
-}

import Api
import Api.Catalogue exposing (ServiceDetail)
import Context exposing (Context, Out(..))
import Copy.Catalogue as Copy
import Html exposing (Html)
import Json.Decode as D
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Link as Link
import Klar.Overlay exposing (Overlay)
import Klar.Settings as Settings
import Klar.Theme as Theme
import Route
import Teams


type alias Model =
    { confirm : ConfirmDialog.State, counter : Int }


type Msg
    = Ask
    | ConfirmMsg ConfirmDialog.Msg
    | Confirmed String
    | Archived (Result Api.Failure ())


init : Model
init =
    { confirm = ConfirmDialog.init "archive-dialog", counter = 0 }


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Ask ->
            ConfirmDialog.open "archive-service" model.confirm |> (\( c, cmd ) -> ( { model | confirm = c }, Cmd.map ConfirmMsg cmd, [] ))

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> (\( c, cmd ) -> ( { model | confirm = c }, Cmd.map ConfirmMsg cmd, [] ))

        Confirmed key ->
            ( { model | confirm = ConfirmDialog.setBusy model.confirm, counter = model.counter + 1 }
            , Api.send l "DELETE" ("/services/" ++ key) (ctx.keySeed ++ "-archive-" ++ String.fromInt model.counter) Nothing (D.succeed ()) Archived
            , []
            )

        Archived (Ok ()) ->
            ( { model | confirm = ConfirmDialog.close model.confirm |> Tuple.first }, Cmd.none, [ Notify Theme.Success (Copy.archivedToast l), NamesWanted, Go Route.Services ] )

        Archived (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | confirm = ConfirmDialog.setFailed (Api.toProblem failure) model.confirm }, Cmd.none, [] )


view : Context -> ServiceDetail -> List (Html Msg)
view ctx d =
    let
        l =
            Settings.locale ctx.settings
    in
    (if d.archived then
        []

     else if ctx.can "service.archive" then
        [ Button.view [ Button.id "archive-service", Button.onClick Ask, Button.settings ctx.settings ] (Copy.archive l) ]

     else
        []
    )
        ++ (if ctx.can "service.edit" && not d.archived then
                Teams.ownedActions ctx
                    d.row.team
                    (\owned ->
                        [ Button.view
                            [ Button.id "edit-service"
                            , Button.href (Link.internal (Route.href (Route.ServiceEdit d.row.key)))
                            , Button.disabled (not owned)
                            , Button.settings ctx.settings
                            ]
                            (Copy.editService l)
                        ]
                    )

            else
                []
           )


overlay : Context -> ServiceDetail -> Model -> Overlay Msg
overlay ctx d model =
    let
        l =
            Settings.locale ctx.settings
    in
    ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.message (Copy.archiveBody l)
        , ConfirmDialog.confirmLabel (Copy.archive l)
        , ConfirmDialog.tone Theme.Danger
        , ConfirmDialog.onConfirm (Confirmed d.row.key)
        , ConfirmDialog.settings ctx.settings
        ]
        model.confirm
        (Copy.archiveTitle l d.row.name)
