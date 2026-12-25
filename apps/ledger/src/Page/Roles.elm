module Page.Roles exposing (Cells, Model, Msg, init, isDirty, rebase, update, view)

{-| The roles (screen 27, S22): the `PermissionMatrix` of the permissions by the five roles. The
administrator's column is locked. Save sends the whole matrix with the version it was read at; the
server reloads its cache in the same request, so a change takes effect on the next request. When
someone else saved in between, the server refuses: their changes go into the table, this person's stay
on top as unsaved, and a second Save sends both.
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
import Klar.Text as Text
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
    , notice : Notice
    , keys : Api.Keys
    }


type Notice
    = Quiet
    | SavedNow
    | Refused Api.Failure
    | ChangedMeanwhile { given : Cells, taken : Cells }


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
      , notice = Quiet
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
            ( { model
                | draft = List.foldl store model.draft changes
                , notice =
                    case model.notice of
                        -- what the other person changed stays in view until the next save
                        ChangedMeanwhile _ ->
                            model.notice

                        _ ->
                            Quiet
              }
            , Cmd.none
            , NoEffect
            )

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
                                , ( "version", Encode.string grants.version )
                                ]
                    in
                    ( { model | saving = True, keys = keys, notice = Quiet }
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
            ( { model | saving = False, grants = Remote.Loaded grants, saved = cells, draft = cells, notice = SavedNow, keys = Api.settleKey (Ok ()) model.keys }
            , Cmd.none
            , NoEffect
            )

        Saved (Err failure) ->
            let
                settled =
                    { model | saving = False, keys = Api.settleKey (Err failure) model.keys }
            in
            case ( failure.status, Api.current Api.Admin.grantsDecoder failure ) of
                ( 409, Just theirs ) ->
                    let
                        cells =
                            cellsOf theirs
                    in
                    ( { settled
                        | grants = Remote.Loaded theirs
                        , saved = cells
                        , draft = rebase { from = model.saved, onto = cells } model.draft
                        , notice = ChangedMeanwhile { given = Set.diff cells model.saved, taken = Set.diff model.saved cells }
                      }
                    , Cmd.none
                    , NoEffect
                    )

                _ ->
                    ( { settled | notice = Refused failure }, Cmd.none, Ui.unauthorized failure )


{-| The changes a draft makes to the matrix it was read `from`, made to another one. Two people can
never want different things of one cell: both saw the same, and a cell is only on or off.
-}
rebase : { from : Cells, onto : Cells } -> Cells -> Cells
rebase { from, onto } draft =
    Set.diff (Set.union onto (Set.diff draft from)) (Set.diff from draft)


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
            SavedNow ->
                Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.id "roles-saved", Alert.settings settings ] (A.rolesSaved locale)

            Refused failure ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (A.rolesSaveFailed locale), Alert.id "roles-failed", Alert.settings settings ] (Api.explain locale failure)

            ChangedMeanwhile changes ->
                changedAlert settings dirty changes

            Quiet ->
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


changedAlert : Settings -> Bool -> { given : Cells, taken : Cells } -> Html Msg
changedAlert settings dirty { given, taken } =
    let
        locale =
            Settings.locale settings

        lines say cells =
            Set.toList cells
                |> List.map (\( role, permission ) -> Text.caption (say locale { role = Copy.roleName locale role, permission = A.permissionName locale permission }))
    in
    Alert.viewWith
        [ Alert.tone Theme.Warning, Alert.title (A.rolesChanged locale), Alert.id "roles-changed", Alert.settings settings ]
        [ Text.paragraph (A.rolesChangedText locale dirty)
        , Layout.stack [ Layout.gap 1 ] (lines A.rolesGiven given ++ lines A.rolesTaken taken)
        ]
