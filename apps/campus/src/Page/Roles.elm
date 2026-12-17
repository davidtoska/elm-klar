module Page.Roles exposing (Model, Msg, init, update, view)

{-| Screen 28, the roles: the permission matrix, grouped by area, read only. Roles are code, so the
page has no way to change them and a caption says so.
-}

import Api
import Api.Admin exposing (Roles)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Ui exposing (Effect(..))


type alias Model =
    { roles : Remote Roles
    , matrix : PermissionMatrix.State
    }


type Msg
    = Got (Result Api.Failure Roles)
    | Reload
    | MatrixMsg PermissionMatrix.Msg


init : Context -> ( Model, Cmd Msg )
init context =
    ( { roles = Remote.Loading, matrix = PermissionMatrix.init "role-matrix" }, load context )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/roles" Api.Admin.rolesDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( roles, effect ) =
                    Ui.settle model.roles result
            in
            ( { model | roles = roles }, Cmd.none, effect )

        Reload ->
            ( { model | roles = Remote.refresh model.roles }, load context, NoEffect )

        MatrixMsg inner ->
            let
                ( matrix, cmd ) =
                    PermissionMatrix.update inner model.matrix
            in
            ( { model | matrix = matrix }, Cmd.map MatrixMsg cmd, NoEffect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


roleName : Locale -> String -> String
roleName locale role =
    case role of
        "administrator" ->
            text locale "Administrator" "Administrator"

        "registrar" ->
            text locale "Registrar" "Registrar"

        "teacher" ->
            text locale "Lærer" "Teacher"

        _ ->
            text locale "Verge" "Guardian"


areaName : Locale -> String -> String
areaName locale area =
    case area of
        "student" ->
            text locale "Elever" "Students"

        "guardian" ->
            text locale "Verger" "Guardians"

        "staff" ->
            text locale "Ansatte" "Staff"

        "course" ->
            text locale "Fag" "Courses"

        "section" ->
            text locale "Seksjoner" "Sections"

        "enrolment" ->
            text locale "Påmelding" "Enrolment"

        "timetable" ->
            text locale "Timeplan" "Timetable"

        "calendar" ->
            text locale "Kalender" "Calendar"

        "attendance" ->
            text locale "Fravær" "Attendance"

        "gradebook" ->
            text locale "Vurdering" "Gradebook"

        "grades" ->
            text locale "Karakterer" "Grades"

        "reportcard" ->
            text locale "Vitnemål" "Report cards"

        "report" ->
            text locale "Rapporter" "Reports"

        "portal" ->
            text locale "Foresattportal" "Guardian portal"

        _ ->
            text locale "Administrasjon" "Administration"


toMatrix : Locale -> Roles -> PermissionMatrix.Matrix String String
toMatrix locale roles =
    PermissionMatrix.matrix
        { roles = List.map (\r -> PermissionMatrix.role r (roleName locale r)) roles.roles
        , roleKey = identity
        , permissions =
            List.map
                (\g -> PermissionMatrix.permission g.name g.name |> PermissionMatrix.inGroup (areaName locale g.area))
                roles.permissions
        , permissionKey = identity
        , cell =
            \role permission ->
                PermissionMatrix.direct
                    (PermissionMatrix.fromBool
                        (List.any (\g -> g.name == permission && List.member role g.roles) roles.permissions)
                    )
        }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = text locale "Roller" "Roles"
            , subtitle = text locale "Hvem som kan hva." "Who may do what."
            , back = Nothing
            , actions = []
            , badges = []
            }
        , Alert.viewWith [ Alert.id "roles-caption", Alert.settings settings ]
            [ Html.text (text locale "Roller er kode og kan ikke endres her. Matrisen viser hva hver rolle har." "Roles are code and cannot be changed here. The matrix shows what each role holds.") ]
        , PermissionMatrix.viewRemote MatrixMsg
            [ PermissionMatrix.ariaLabel (text locale "Roller og tillatelser" "Roles and permissions")
            , PermissionMatrix.onRetry Reload
            , PermissionMatrix.settings settings
            ]
            model.matrix
            (Remote.map (toMatrix locale) model.roles)
        ]
