module Page.Roles exposing (Model, Msg, init, isDirty, update, view)

{-| The roles (screen 27, S22): the `PermissionMatrix` of the permissions by the five roles. The
administrator's column is locked. Save sends the whole matrix; the server reloads its cache in the
same request, so a change takes effect on the next request.
-}

import Api
import Api.Admin exposing (Grants)
import Copy
import Copy.Admin as A
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings exposing (Settings)
import Klar.Theme as Theme
import Set exposing (Set)
import Ui exposing (Effect(..))


type alias Cells =
    Set ( String, String )


type alias Model =
    { grants : Remote Grants
    , saved : Cells
    , draft : Cells
    , access : PermissionMatrix.State
    , saving : Bool
    , notice : Maybe (Result Api.Failure ())
    , keys : Api.Keys
    }


type Msg
    = GotGrants (Result Api.Failure Grants)
    | Reload
    | MatrixMsg PermissionMatrix.Msg
    | CellsChanged (List (PermissionMatrix.Change String String))
    | Save
    | Saved (Result Api.Failure Grants)


init : String -> ( Model, Cmd Msg )
init seed =
    ( { grants = Remote.NotAsked |> Remote.refresh
      , saved = Set.empty
      , draft = Set.empty
      , access = PermissionMatrix.init "role-matrix"
      , saving = False
      , notice = Nothing
      , keys = Api.initKeys (seed ++ "-roles")
      }
    , load
    )


{-| Changes that are not saved: leaving the page asks first.
-}
isDirty : Model -> Bool
isDirty model =
    model.draft /= model.saved


load : Cmd Msg
load =
    Ui.get "/api/roles" Api.Admin.grantsDecoder GotGrants


cellsOf : Grants -> Cells
cellsOf grants =
    grants.permissions
        |> List.concatMap (\g -> List.map (\r -> ( r, g.permission )) g.roles)
        |> Set.fromList


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    case msg of
        GotGrants result ->
            let
                ( grants, effect ) =
                    Ui.settle model.grants result

                cells =
                    result |> Result.map cellsOf |> Result.withDefault model.saved
            in
            ( { model | grants = grants, saved = cells, draft = cells }, Cmd.none, effect )

        Reload ->
            ( { model | grants = Remote.refresh model.grants }, load, NoEffect )

        MatrixMsg inner ->
            let
                ( access, cmd ) =
                    PermissionMatrix.update inner model.access
            in
            ( { model | access = access }, Cmd.map MatrixMsg cmd, NoEffect )

        CellsChanged changes ->
            ( { model | draft = List.foldl store model.draft changes, notice = Nothing }, Cmd.none, NoEffect )

        Save ->
            case Remote.toMaybe model.grants of
                Just grants ->
                    let
                        ( key, keys ) =
                            Api.takeKey model.keys

                        body =
                            Encode.object
                                [ ( "permissions"
                                  , Encode.list
                                        (\g ->
                                            Encode.object
                                                [ ( "permission", Encode.string g.permission )
                                                , ( "roles"
                                                  , Encode.list Encode.string (List.filter (\r -> Set.member ( r, g.permission ) model.draft) grants.roles)
                                                  )
                                                ]
                                        )
                                        grants.permissions
                                  )
                                ]
                    in
                    ( { model | saving = True, keys = keys, notice = Nothing }
                    , Api.requestIn (Settings.locale settings)
                        { method = "PUT"
                        , path = "/api/roles"
                        , key = key
                        , body = Just body
                        , decoder = Api.Admin.grantsDecoder
                        , toMsg = Saved
                        }
                    , NoEffect
                    )

                Nothing ->
                    ( model, Cmd.none, NoEffect )

        Saved (Ok grants) ->
            let
                cells =
                    cellsOf grants
            in
            ( { model | saving = False, grants = Remote.Loaded grants, saved = cells, draft = cells, notice = Just (Ok ()), keys = Api.settleKey (Ok ()) model.keys }
            , Cmd.none
            , NoEffect
            )

        Saved (Err failure) ->
            ( { model | saving = False, notice = Just (Err failure), keys = Api.settleKey (Err failure) model.keys }
            , Cmd.none
            , if failure.status == 401 then
                Unauthorized

              else
                NoEffect
            )


store : PermissionMatrix.Change String String -> Cells -> Cells
store change cells =
    let
        key =
            ( PermissionMatrix.changedRole change, PermissionMatrix.changedPermission change )
    in
    case PermissionMatrix.newAccess change of
        Just access ->
            if PermissionMatrix.isGranted access then
                Set.insert key cells

            else
                Set.remove key cells

        Nothing ->
            Set.remove key cells


cellOf : Cells -> String -> String -> PermissionMatrix.Cell
cellOf cells role permission =
    PermissionMatrix.direct (PermissionMatrix.fromBool (Set.member ( role, permission ) cells))


toMatrix : Settings -> Cells -> Grants -> PermissionMatrix.Matrix String String
toMatrix settings cells grants =
    let
        locale =
            Settings.locale settings

        roleColumn r =
            if r == "admin" then
                PermissionMatrix.role r (Copy.roleName locale r) |> PermissionMatrix.locked (A.lockedAdmin locale)

            else
                PermissionMatrix.role r (Copy.roleName locale r)

        group key =
            String.split "." key |> List.head |> Maybe.withDefault key
    in
    PermissionMatrix.matrix
        { roles = List.map roleColumn grants.roles
        , roleKey = identity
        , permissions =
            List.map
                (\g -> PermissionMatrix.permission g.permission (A.permissionName locale g.permission) |> PermissionMatrix.inGroup (group g.permission))
                grants.permissions
        , permissionKey = identity
        , cell = cellOf cells
        }


view : Settings -> Model -> Html Msg
view settings model =
    let
        locale =
            Settings.locale settings

        dirty =
            isDirty model
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings
            { title = A.rolesTitle locale, subtitle = A.rolesIntro locale, back = Nothing, actions = [], badges = [] }
        , case model.notice of
            Just (Ok ()) ->
                Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "roles-saved", Alert.settings settings ] (A.rolesSaved locale)

            Just (Err failure) ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (A.rolesSaveFailed locale), Alert.id "roles-failed", Alert.settings settings ] (Api.explain locale failure)

            Nothing ->
                Html.text ""
        , PermissionMatrix.viewRemote MatrixMsg
            [ PermissionMatrix.ariaLabel (A.matrixLabel locale)
            , PermissionMatrix.onChange CellsChanged
            , PermissionMatrix.saved (cellOf model.saved)
            , PermissionMatrix.toolbarActions
                [ Button.view
                    [ Button.primary
                    , Button.small
                    , Button.id "roles-save"
                    , Button.onClick Save
                    , Button.disabled (not dirty || model.saving)
                    , Button.settings settings
                    ]
                    (A.save locale)
                ]
            , PermissionMatrix.onRetry Reload
            , PermissionMatrix.settings settings
            ]
            model.access
            (Remote.map (toMatrix settings model.draft) model.grants)
        ]
