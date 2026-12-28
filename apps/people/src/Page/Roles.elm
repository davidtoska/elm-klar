module Page.Roles exposing (Model, Msg, init, isDirty, update, view)

{-| Roles and permissions (administrator): a `PermissionMatrix` of the six roles, the
administrator column locked, unsaved cells marked, Save and Discard in its toolbar. Below
it "Preview access": pick an employee and a `Compare` shows what each demo user would see
of that record, one column per user. The unsaved cells of the matrix are part of the
preview (`?viewAs=&grants=`), so the effect shows before Save.
-}

import Api exposing (Page)
import Api.Admin as Admin exposing (Account, Roles)
import Api.Employee as Employee exposing (Detail, EmployeeOption)
import Context exposing (Context)
import Copy.Admin as A
import Copy.Permission as Permission
import Dict exposing (Dict)
import Html exposing (Html)
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Card as Card
import Klar.Compare as Compare
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.PageHeader as PageHeader
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.Theme as Theme
import Ui
import Url.Builder


type alias Viewer =
    { userId : Int
    , employeeId : Int
    , name : String
    , role : String
    }


type alias Seen =
    { viewer : Viewer, detail : Detail }


type alias Model =
    { access : PermissionMatrix.State
    , roles : Remote Roles
    , saved : Maybe Roles
    , saving : Bool
    , problem : Maybe String
    , message : Maybe String
    , keys : KlarApi.Keys
    , picker : Select.State Int
    , options : Remote (List (Select.Option Int))
    , chosen : Maybe Int
    , viewers : List Viewer
    , previews : Dict Int (Remote Detail)
    , generation : Int
    , onlyDifferences : Bool
    }


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | CellsChanged (List (PermissionMatrix.Change String String))
    | GotRoles (Result Remote.Problem Roles)
    | GotViewers (Result Remote.Problem (Page Account))
    | Reload
    | Save
    | Discard
    | Saved (KlarApi.Reply Roles)
    | PickerMsg (Select.Msg Int)
    | GotOptions String (Result Remote.Problem (List EmployeeOption))
    | GotChosen Int (Result Remote.Problem Detail)
    | GotPreview Int Int (Result Remote.Problem Detail)
    | OnlyDifferences Bool
    | NoOp


init : Context -> Maybe Int -> ( Model, Cmd Msg )
init ctx employee =
    ( { access = PermissionMatrix.init "role-matrix"
      , roles = Remote.Loading
      , saved = Nothing
      , saving = False
      , problem = Nothing
      , message = Nothing
      , keys = Context.keys ctx "roles"
      , picker = Select.init "preview-employee"
      , options = Remote.NotAsked
      , chosen = Nothing
      , viewers = []
      , previews = Dict.empty
      , generation = 0
      , onlyDifferences = False
      }
    , Cmd.batch
        [ Api.get (Ui.lang ctx) "/api/roles" Admin.rolesDecoder GotRoles
        , Api.get (Ui.lang ctx) "/api/users?pageSize=100&active=1&sort=role" Admin.accountPageDecoder GotViewers
        , case employee of
            Just id ->
                Api.get (Ui.lang ctx) ("/api/employees/" ++ String.fromInt id) Employee.detailDecoder (GotChosen id)

            Nothing ->
                Cmd.none
        ]
    )



-- The matrix


cellOf : Roles -> String -> String -> PermissionMatrix.Cell
cellOf roles role permission =
    PermissionMatrix.direct (PermissionMatrix.fromBool (Admin.has role permission roles))


toMatrix : Context -> Roles -> PermissionMatrix.Matrix String String
toMatrix ctx roles =
    let
        pickText en no =
            Locale.pick (Ui.lang ctx) { nb = no, en = en }
    in
    PermissionMatrix.matrix
        { roles =
            List.map
                (\r ->
                    PermissionMatrix.role r.id (pickText r.label r.labelNb)
                        |> (if r.locked then
                                PermissionMatrix.locked (Ui.t ctx A.lockedAdmin)

                            else
                                identity
                           )
                )
                roles.roles
        , roleKey = identity
        , permissions =
            List.map (\p -> PermissionMatrix.permission p.key (pickText p.label p.labelNb) |> PermissionMatrix.inGroup (groupName pickText p.group)) roles.permissions
        , permissionKey = identity
        , cell = cellOf roles
        }


applyChanges : List (PermissionMatrix.Change String String) -> Roles -> Roles
applyChanges changes roles =
    List.foldl
        (\change acc ->
            case PermissionMatrix.newAccess change of
                Just access ->
                    Admin.setGrant (PermissionMatrix.changedRole change) (PermissionMatrix.changedPermission change) (PermissionMatrix.isGranted access) acc

                Nothing ->
                    acc
        )
        roles
        changes


{-| The cells that differ from what the server has: role, permission, granted.
-}
unsavedCells : { a | saved : Maybe Roles, roles : Remote Roles } -> List ( String, String, Bool )
unsavedCells model =
    case ( model.saved, Remote.toMaybe model.roles ) of
        ( Just saved, Just shown ) ->
            shown.permissions
                |> List.concatMap (\permission -> List.map (\role -> ( role.id, permission.key, Admin.has role.id permission.key shown )) shown.roles)
                |> List.filter (\( role, permission, granted ) -> granted /= Admin.has role permission saved)

        _ ->
            []


{-| Cells that are not saved yet, for the leave guard.
-}
isDirty : { a | saved : Maybe Roles, roles : Remote Roles } -> Bool
isDirty model =
    not (List.isEmpty (unsavedCells model))



-- The preview


viewerFor : List Account -> List Viewer
viewerFor accounts =
    let
        keyOf account =
            account.email |> String.split "@" |> List.head |> Maybe.withDefault ""

        named =
            [ "employee", "newhire", "manager", "director", "hr", "payroll", "auditor" ]
                |> List.filterMap (\key -> List.filter (\a -> keyOf a == key) accounts |> List.head)

        -- without the demo accounts: the first account of each role
        perRole =
            [ "employee", "manager", "hr", "payroll", "auditor" ]
                |> List.filterMap (\r -> List.filter (\a -> a.role == r) accounts |> List.head)
    in
    (if List.isEmpty named then
        perRole

     else
        named
    )
        |> List.map (\a -> { userId = a.id, employeeId = a.employeeId, name = a.name, role = a.role })


{-| Asks again what every viewer would see of the chosen employee, with the unsaved cells.
-}
refreshPreviews : Context -> Model -> ( Model, Cmd Msg )
refreshPreviews ctx model =
    case model.chosen of
        Nothing ->
            ( model, Cmd.none )

        Just employee ->
            let
                generation =
                    model.generation + 1

                cells =
                    unsavedCells model
                        |> List.map (\( role, permission, granted ) -> role ++ ":" ++ permission ++ ":" ++ boolDigit granted)
                        |> String.join ","

                path viewer =
                    Url.Builder.absolute [ "api", "employees", String.fromInt employee ]
                        (Url.Builder.int "viewAs" viewer.userId
                            :: (if cells == "" then
                                    []

                                else
                                    [ Url.Builder.string "grants" cells ]
                               )
                        )
            in
            ( { model
                | generation = generation
                , previews = List.foldl (\v -> Dict.update v.userId (\old -> Just (Remote.refresh (Maybe.withDefault Remote.Loading old)))) model.previews model.viewers
              }
            , Cmd.batch (List.map (\v -> Api.get (Ui.lang ctx) (path v) Employee.detailDecoder (GotPreview generation v.userId)) model.viewers)
            )


boolDigit : Bool -> String
boolDigit granted =
    if granted then
        "1"

    else
        "0"


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Bool )
update ctx msg model =
    case msg of
        MatrixMsg inner ->
            let
                ( access, cmd ) =
                    PermissionMatrix.update inner model.access
            in
            ( { model | access = access }, Cmd.map MatrixMsg cmd, False )

        CellsChanged changes ->
            let
                ( next, cmd ) =
                    refreshPreviews ctx { model | roles = Remote.map (applyChanges changes) model.roles, message = Nothing, problem = Nothing }
            in
            ( next, cmd, False )

        GotRoles result ->
            case result of
                Ok roles ->
                    -- "Reload" brings what others saved; one's own unsaved cells stay
                    ( { model
                        | roles = Remote.Loaded (List.foldl (\( role, permission, granted ) -> Admin.setGrant role permission granted) roles (unsavedCells model))
                        , saved = Just roles
                      }
                    , Cmd.none
                    , False
                    )

                Err _ ->
                    ( { model | roles = Remote.settle model.roles result }, Cmd.none, Ui.expired result )

        GotViewers result ->
            case result of
                Ok page ->
                    let
                        ( next, cmd ) =
                            refreshPreviews ctx { model | viewers = viewerFor page.items }
                    in
                    ( next, cmd, False )

                Err _ ->
                    ( model, Cmd.none, Ui.expired result )

        Reload ->
            ( { model | roles = Remote.refresh model.roles }, Api.get (Ui.lang ctx) "/api/roles" Admin.rolesDecoder GotRoles, False )

        Save ->
            case unsavedCells model of
                [] ->
                    ( model, Cmd.none, False )

                cells ->
                    if model.saving then
                        ( model, Cmd.none, False )

                    else
                        let
                            -- each cell is set to what it is to be, so a second press really runs
                            ( keys, cmd ) =
                                Api.writeAnew (Ui.lang ctx)
                                    { method = "PUT", url = "/api/roles/grants", body = Just (Admin.grantBody cells) }
                                    Admin.rolesDecoder
                                    Saved
                                    model.keys
                        in
                        ( { model | saving = True, keys = keys, problem = Nothing, message = Nothing }, cmd, False )

        Saved reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok roles ->
                    let
                        ( next, cmd ) =
                            refreshPreviews ctx { model | roles = Remote.Loaded roles, saved = Just roles, saving = False, keys = keys, message = Just (Ui.t ctx A.saved) }
                    in
                    -- nothing is left to save, so the button is disabled
                    ( next, Cmd.batch [ cmd, Klar.focus "roles-said" NoOp ], False )

                Err failure ->
                    ( { model | saving = False, keys = keys, problem = Just (Ui.t ctx A.saveFailed ++ " " ++ Ui.explain (Ui.lang ctx) failure) }, Cmd.none, Ui.expired result )

        Discard ->
            let
                ( next, cmd ) =
                    refreshPreviews ctx { model | roles = model.saved |> Maybe.map Remote.Loaded |> Maybe.withDefault model.roles, message = Nothing, problem = Nothing }
            in
            ( next, Cmd.batch [ cmd, Klar.focus "role-matrix" NoOp ], False )

        NoOp ->
            ( model, Cmd.none, False )

        PickerMsg inner ->
            let
                ( picker, cmd ) =
                    Select.update inner model.picker

                text =
                    Select.query picker

                search =
                    if text /= Select.query model.picker then
                        Api.get (Ui.lang ctx) (Url.Builder.absolute [ "api", "employee-options" ] [ Url.Builder.string "q" text ]) Employee.employeeOptionsDecoder (GotOptions text)

                    else
                        Cmd.none

                moved =
                    { model | picker = picker }

                ( next, load ) =
                    if Select.value picker /= model.chosen then
                        refreshPreviews ctx { moved | chosen = Select.value picker, previews = Dict.empty }

                    else
                        ( moved, Cmd.none )
            in
            ( next, Cmd.batch [ Cmd.map PickerMsg cmd, search, load ], False )

        GotOptions text result ->
            if text /= Select.query model.picker then
                ( model, Cmd.none, False )

            else
                ( { model | options = Remote.settle model.options (Result.map (List.map (\o -> Select.option o.id (o.name ++ " · " ++ o.number))) result) }, Cmd.none, Ui.expired result )

        GotChosen id result ->
            case result of
                Ok detail ->
                    let
                        picker =
                            Select.setOption (Select.option id (detail.employee.firstName ++ " " ++ detail.employee.lastName)) model.picker

                        ( next, cmd ) =
                            refreshPreviews ctx { model | picker = picker, chosen = Just id }
                    in
                    ( next, cmd, False )

                Err _ ->
                    ( model, Cmd.none, Ui.expired result )

        GotPreview generation userId result ->
            if generation /= model.generation then
                ( model, Cmd.none, False )

            else
                ( { model | previews = Dict.update userId (\old -> Just (Remote.settle (Maybe.withDefault Remote.Loading old) result)) model.previews }
                , Cmd.none
                , Ui.expired result
                )

        OnlyDifferences on ->
            ( { model | onlyDifferences = on }, Cmd.none, False )



-- View


seenList : Model -> List Seen
seenList model =
    model.viewers
        |> List.filterMap
            (\viewer ->
                Dict.get viewer.userId model.previews
                    |> Maybe.andThen Remote.toMaybe
                    |> Maybe.map (\detail -> { viewer = viewer, detail = detail })
            )


hidden : Context -> String -> String
hidden ctx permission =
    Ui.t ctx (A.restricted (Permission.name (Ui.lang ctx) permission))


{-| The area of a permission as the server names it, in the language of the page.
-}
groupName : (String -> String -> String) -> String -> String
groupName pickText group =
    case group of
        "Directory" ->
            pickText "Directory" "Katalog"

        "Personal data" ->
            pickText "Personal data" "Personopplysninger"

        "Employment" ->
            pickText "Employment" "Ansettelse"

        "Compensation" ->
            pickText "Compensation" "Lønn"

        "Organisation" ->
            pickText "Organisation" "Organisasjon"

        "Leave" ->
            pickText "Leave" "Fravær"

        "Reviews" ->
            pickText "Reviews" "Vurderinger"

        "Checklists" ->
            pickText "Checklists" "Sjekklister"

        "Documents" ->
            pickText "Documents" "Dokumenter"

        "Reports" ->
            pickText "Reports" "Rapporter"

        "Administration" ->
            pickText "Administration" "Administrasjon"

        other ->
            other


{-| The permission that would open a group for this viewer: the team permission when the
viewer is above the employee in the chain, the one for everybody otherwise.
-}
permissionFor : Seen -> String -> String -> String
permissionFor seen team everyone =
    if List.any (\link -> link.id == seen.viewer.employeeId) seen.detail.chain then
        team

    else
        everyone


field : Context -> String -> String -> (Seen -> Maybe String) -> Compare.Field Seen msg
field ctx label permission read =
    Compare.text label (\seen -> read seen |> Maybe.withDefault (hidden ctx permission))


compareFields : Context -> List (Compare.Field Seen msg)
compareFields ctx =
    let
        t =
            Ui.pick ctx

        pay seen =
            seen.detail.salaryMinor |> Maybe.map (\minor -> Ui.formatAmount (Ui.lang ctx) (minor // 100) ++ " " ++ Maybe.withDefault "" seen.detail.currency)

        payPermission seen =
            permissionFor seen "compensation.viewTeam" "compensation.viewAll"
    in
    [ Compare.text (t "Stilling" "Title") (\seen -> seen.detail.employee.title)
    , Compare.heading (t "Personopplysninger" "Personal details")
    , Compare.text (t "Privat telefon" "Private phone")
        (\seen -> seen.detail.privatePhone |> Maybe.withDefault (hidden ctx (permissionFor seen "personal.viewTeam" "personal.viewAll")))
    , field ctx (t "Fødselsdato" "Birth date") "personal.viewAll" (.detail >> .birthDate >> Maybe.map (Ui.day ctx))
    , field ctx (t "Adresse" "Address") "personal.viewAll" (.detail >> .address)
    , field ctx (t "Fødselsnummer" "National ID") "personal.viewAll" (.detail >> .nationalId)
    , field ctx (t "Bankkonto" "Bank account") "personal.viewAll" (.detail >> .bankAccount)
    , Compare.heading (t "Ansettelse" "Employment")
    , field ctx (t "Stillingsprosent" "FTE") "employment.viewAll" (.detail >> .ftePercent >> Maybe.map (\n -> String.fromInt n ++ " %"))
    , field ctx (t "Oppsigelsestid" "Notice period") "employment.viewAll" (.detail >> .noticeMonths >> Maybe.map String.fromInt)
    , Compare.heading (t "Lønn" "Pay")
    , Compare.text (t "Lønn" "Salary") (\seen -> pay seen |> Maybe.withDefault (hidden ctx (payPermission seen)))
    , Compare.text (t "Bonus" "Bonus") (\seen -> seen.detail.bonusPercent |> Maybe.map (\n -> String.fromInt n ++ " %") |> Maybe.withDefault (hidden ctx (payPermission seen)))
    ]


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.t ctx

        saved =
            Maybe.withDefault { roles = [], permissions = [], grants = Dict.empty } model.saved

        unsaved =
            List.length (unsavedCells model)

        seen =
            seenList model
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title (t A.roleTitle)
            , PageHeader.actions [ Button.view [ Button.secondary, Button.icon Icon.refresh, Button.onClick Reload, Button.settings ctx.settings ] (t A.reload) ]
            ]
        , notice ctx model
        , PermissionMatrix.viewRemote MatrixMsg
            [ PermissionMatrix.onChange CellsChanged
            , PermissionMatrix.saved (cellOf saved)
            , PermissionMatrix.ariaLabel (t A.matrixLabel)
            , PermissionMatrix.onRetry Reload
            , PermissionMatrix.toolbarActions
                [ Button.view [ Button.ghost, Button.small, Button.id "roles-discard", Button.disabled (unsaved == 0), Button.onClick Discard, Button.settings ctx.settings ] (t A.discard)
                , Button.view [ Button.primary, Button.small, Button.id "roles-save", Button.disabled (unsaved == 0), Button.loading model.saving, Button.onClick Save, Button.settings ctx.settings ] (t A.save)
                ]
            , PermissionMatrix.settings ctx.settings
            ]
            model.access
            (Remote.map (toMatrix ctx) model.roles)
        , Card.view [ Card.title (t A.previewTitle) ]
            [ Layout.stack [ Layout.gap 4 ]
                [ Text.muted (t A.previewHelp)
                , Select.view PickerMsg
                    [ Select.remote model.options
                    , Select.serverSearch
                    , Select.label (t A.pickEmployee)
                    , Select.searchPlaceholder (t A.searchEmployee)
                    , Select.clearable
                    , Select.settings ctx.settings
                    ]
                    model.picker
                , case model.chosen of
                    Nothing ->
                        EmptyState.view [ EmptyState.icon Icon.users, EmptyState.title (t A.noPreview), EmptyState.settings ctx.settings ]

                    Just _ ->
                        Compare.view
                            [ Compare.id "access-compare"
                            , Compare.onlyDifferences model.onlyDifferences
                            , Compare.onOnlyDifferences OnlyDifferences
                            , Compare.emptyState [ EmptyState.title (t A.nothingToCompare) ]
                            , Compare.settings ctx.settings
                            ]
                            { ariaLabel = t A.compareLabel
                            , ids = Ids.int
                            , id = \s -> s.viewer.userId
                            , header = \s -> Html.text (Ui.roleLabel (Ui.lang ctx) s.viewer.role ++ " · " ++ s.viewer.name)
                            , fields = compareFields ctx
                            }
                            seen
                ]
            ]
        ]


notice : Context -> Model -> Html Msg
notice ctx model =
    case ( model.problem, model.message ) of
        ( Just text, _ ) ->
            Alert.view [ Alert.tone Theme.Danger, Alert.settings ctx.settings ] text

        ( Nothing, Just text ) ->
            Ui.landing "roles-said" [ Alert.view [ Alert.tone Theme.Success, Alert.polite, Alert.settings ctx.settings ] text ]

        _ ->
            Html.text ""
