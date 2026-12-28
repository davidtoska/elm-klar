module Page.Blocks.UsersTable exposing (Model, Msg, init, update, view)

{-| The members of a workspace: who they are, a role you can change in the row,
their status and when they were last active, with a menu of row actions.
-}

import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Avatar as Avatar
import Klar.Date as Date exposing (Date)
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Remote exposing (Remote(..))
import Klar.Select as Select
import Klar.Settings exposing (Settings)
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme exposing (Size(..), Tone(..))


type Role
    = Owner
    | Admin
    | Member
    | Viewer


roleLabel : Role -> String
roleLabel role =
    case role of
        Owner ->
            "Owner"

        Admin ->
            "Admin"

        Member ->
            "Member"

        Viewer ->
            "Viewer"


type Status
    = Active
    | Invited
    | Suspended


type alias User =
    { id : String
    , name : String
    , email : String
    , status : Status
    , lastActive : Maybe Date
    }


type alias Model =
    { users : List User
    , roles : Dict String (Select.State Role)
    , table : Table.State String
    }


init : Model
init =
    let
        users =
            [ ( User "u1" "Ada Lovelace" "ada@northwind.example" Active (Date.fromIso "2026-12-12"), Owner )
            , ( User "u2" "Grace Hopper" "grace@northwind.example" Active (Date.fromIso "2026-12-11"), Admin )
            , ( User "u3" "Alan Turing" "alan@northwind.example" Active (Date.fromIso "2026-12-09"), Member )
            , ( User "u4" "Katherine Johnson" "katherine@northwind.example" Suspended (Date.fromIso "2026-10-30"), Member )
            , ( User "u5" "Linus Pauling" "linus@northwind.example" Invited Nothing, Viewer )
            , ( User "u6" "Margaret Hamilton" "margaret@northwind.example" Active (Date.fromIso "2026-12-12"), Admin )
            ]
    in
    { users = List.map Tuple.first users
    , roles = Dict.fromList (List.map (\( user, role ) -> ( user.id, Select.init ("role-" ++ user.id) |> Select.setValue (Just role) )) users)
    , table = Table.init "workspace-users"
    }


type Msg
    = TableMsg Table.Msg
    | RoleMsg String (Select.Msg Role)
    | SetStatus String Status
    | Remove String


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        TableMsg inner ->
            let
                ( table, cmd ) =
                    Table.update inner model.table
            in
            ( { model | table = table }, Cmd.map TableMsg cmd )

        RoleMsg id inner ->
            case Dict.get id model.roles of
                Just before ->
                    let
                        ( after, cmd ) =
                            Select.update inner before
                    in
                    -- When Select.value after /= Select.value before, save the new role here.
                    ( { model | roles = Dict.insert id after model.roles }, Cmd.map (RoleMsg id) cmd )

                Nothing ->
                    ( model, Cmd.none )

        SetStatus id status ->
            ( { model
                | users =
                    List.map
                        (\user ->
                            if user.id == id then
                                { user | status = status }

                            else
                                user
                        )
                        model.users
              }
            , Cmd.none
            )

        Remove id ->
            ( { model | users = List.filter (\user -> user.id /= id) model.users, roles = Dict.remove id model.roles }, Cmd.none )


view : Settings -> Model -> Html Msg
view settings model =
    Table.view TableMsg
        [ Table.columns
            [ Table.text (Table.columnId "user") "User" (\user -> user.name ++ " " ++ user.email) [ Table.cell viewUser, Table.minWidth 240 ]
            , Table.custom (Table.columnId "role") "Role" (viewRole settings model) [ Table.width 160 ]
            , Table.badge (Table.columnId "status") "Status" statusBadge [ Table.filterSelect ]
            , Table.maybeDate (Table.columnId "active") "Last active" .lastActive []
            ]
        , Table.remote (Loaded model.users)
        , Table.rowId Ids.string .id
        , Table.rowLabel .name
        , Table.rowActions rowActions
        , Table.ariaLabel "Workspace members"
        , Table.searchable
        , Table.unpaged
        , Table.settings settings
        ]
        model.table


viewUser : User -> Html msg
viewUser user =
    Layout.row [ Layout.gap 3, Layout.alignCenter ]
        [ Avatar.view [ Avatar.decorative ] user.name
        , Layout.stack [ Layout.gap 0 ] [ Text.strong user.name, Text.muted user.email ]
        ]


viewRole : Settings -> Model -> User -> Html Msg
viewRole settings model user =
    case Dict.get user.id model.roles of
        Just state ->
            Select.view (RoleMsg user.id)
                [ Select.label ("Role of " ++ user.name)
                , Select.labelHidden
                , Select.options (List.map (\role -> Select.option role (roleLabel role)) [ Owner, Admin, Member, Viewer ])
                , Select.size Small
                , Select.disabled (user.status == Suspended)
                , Select.settings settings
                ]
                state

        Nothing ->
            Html.text ""


statusBadge : User -> ( Tone, String )
statusBadge user =
    case user.status of
        Active ->
            ( Success, "Active" )

        Invited ->
            ( Info, "Invited" )

        Suspended ->
            ( Warning, "Suspended" )


rowActions : User -> List (Menu.Item Msg)
rowActions user =
    [ case user.status of
        Suspended ->
            Menu.item "Reactivate" (SetStatus user.id Active)

        _ ->
            Menu.item "Suspend" (SetStatus user.id Suspended)
    , Menu.separator
    , Menu.item "Remove from workspace" (Remove user.id) |> Menu.danger
    ]
