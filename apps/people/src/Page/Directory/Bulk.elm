module Page.Directory.Bulk exposing (Kind(..), Msg, State, Submit, close, init, isOpen, open, overlays, update)

{-| The dialog of the Directory's bulk actions: "Change manager" and "Move to department". It
asks for the new value and for the day the change starts, and hands the page a `Submit`; the
page sends it. A manager is searched on the server (there are hundreds); a department is chosen
from the list the page already has.
-}

import Api exposing (Department)
import Api.Employee as Employee
import Context exposing (Context)
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Modal as Modal
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Theme as Theme
import Ui
import Url.Builder


type Kind
    = Manager
    | Department


type alias State =
    { kind : Kind
    , modal : Modal.State
    , manager : Select.State Int
    , options : Remote (List (Select.Option Int))
    , department : Select.State Int
    , date : DatePicker.State
    , problem : Maybe String
    }


type Msg
    = ModalMsg Modal.Msg
    | ManagerMsg (Select.Msg Int)
    | DepartmentMsg (Select.Msg Int)
    | DateMsg DatePicker.Msg
    | GotOptions String (Result Remote.Problem (List Employee.EmployeeOption))
    | Retry
    | Cancel
    | Confirm


{-| What the person asked for: the kind, the id chosen and the day.
-}
type alias Submit =
    { kind : Kind, value : Int, day : String }


init : State
init =
    { kind = Manager
    , modal = Modal.init "directory-bulk-dialog"
    , manager = Select.init "directory-bulk-manager"
    , options = Remote.NotAsked
    , department = Select.init "directory-bulk-department"
    , date = DatePicker.init "directory-bulk-date"
    , problem = Nothing
    }


{-| Open for one kind, opened by the button with that id. The day starts empty.
-}
open : Context -> Kind -> String -> State -> ( State, Cmd Msg )
open ctx kind opener state =
    let
        ( modal, modalCmd ) =
            Modal.open opener state.modal
    in
    ( { state
        | kind = kind
        , modal = modal
        , manager = Select.clear state.manager
        , department = Select.clear state.department
        , date = DatePicker.clear state.date
        , options = Remote.Loading
        , problem = Nothing
      }
    , Cmd.batch [ Cmd.map ModalMsg modalCmd, search ctx "" ]
    )


isOpen : State -> Bool
isOpen state =
    Modal.isOpen state.modal


{-| Close the dialog (the change was made).
-}
close : State -> ( State, Cmd Msg )
close state =
    let
        ( modal, cmd ) =
            Modal.close state.modal
    in
    ( { state | modal = modal }, Cmd.map ModalMsg cmd )


search : Context -> String -> Cmd Msg
search ctx text =
    Api.get (Ui.lang ctx)
        (Url.Builder.absolute [ "api", "employee-options" ] [ Url.Builder.string "q" text ])
        Employee.employeeOptionsDecoder
        (GotOptions text)


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Submit )
update ctx msg state =
    case msg of
        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, Nothing )

        ManagerMsg inner ->
            let
                ( manager, cmd ) =
                    Select.update inner state.manager

                fetch =
                    if Select.query manager /= Select.query state.manager then
                        search ctx (Select.query manager)

                    else
                        Cmd.none
            in
            ( { state | manager = manager, problem = Nothing }, Cmd.batch [ Cmd.map ManagerMsg cmd, fetch ], Nothing )

        DepartmentMsg inner ->
            let
                ( department, cmd ) =
                    Select.update inner state.department
            in
            ( { state | department = department, problem = Nothing }, Cmd.map DepartmentMsg cmd, Nothing )

        DateMsg inner ->
            let
                ( date, cmd ) =
                    DatePicker.update inner state.date
            in
            ( { state | date = date, problem = Nothing }, Cmd.map DateMsg cmd, Nothing )

        GotOptions text result ->
            if text /= Select.query state.manager then
                ( state, Cmd.none, Nothing )

            else
                ( { state | options = Remote.settle state.options (Result.map (List.map (\o -> Select.option o.id (o.name ++ " · " ++ o.number))) result) }, Cmd.none, Nothing )

        Retry ->
            ( { state | options = Remote.Loading }, search ctx (Select.query state.manager), Nothing )

        Cancel ->
            let
                ( modal, cmd ) =
                    Modal.close state.modal
            in
            ( { state | modal = modal }, Cmd.map ModalMsg cmd, Nothing )

        Confirm ->
            let
                chosen =
                    case state.kind of
                        Manager ->
                            Select.value state.manager

                        Department ->
                            Select.value state.department
            in
            case ( chosen, DatePicker.value state.date ) of
                ( Just value, Just day ) ->
                    ( { state | problem = Nothing }, Cmd.none, Just { kind = state.kind, value = value, day = Date.toIso day } )

                ( Nothing, _ ) ->
                    ( { state | problem = Just (Ui.pick ctx "Velg hvem eller hva som er nytt." "Choose the new value.") }, Cmd.none, Nothing )

                ( _, Nothing ) ->
                    ( { state | problem = Just (Ui.pick ctx "Velg dagen endringen starter." "Choose the day the change starts.") }, Cmd.none, Nothing )


{-| The dialog. `count` is how many people it will change; `failure` is what the server said
the last time.
-}
overlays : Context -> List Department -> Int -> Bool -> Maybe String -> State -> List (Overlay Msg)
overlays ctx departments count busy failure state =
    let
        pick =
            Ui.pick ctx

        people =
            Ui.count ctx count ( "person", "personer" ) ( "person", "people" )

        title =
            case state.kind of
                Manager ->
                    pick "Bytt leder for " "Change the manager of " ++ people

                Department ->
                    pick "Flytt " "Move " ++ people ++ pick " til avdeling" " to a department"

        shown =
            case ( failure, state.problem ) of
                ( Just text, _ ) ->
                    Just text

                ( Nothing, other ) ->
                    other

        choice =
            case state.kind of
                Manager ->
                    Select.view ManagerMsg
                        [ Select.label (pick "Ny leder" "New manager")
                        , Select.remote state.options
                        , Select.serverSearch
                        , Select.searchPlaceholder (pick "Søk etter ansatt" "Search employees")
                        , Select.onRetry Retry
                        , Select.required
                        , Select.settings ctx.settings
                        ]
                        state.manager

                Department ->
                    Select.view DepartmentMsg
                        [ Select.label (pick "Ny avdeling" "New department")
                        , Select.options (List.map (\d -> Select.option d.id (String.repeat d.depth "  " ++ d.name)) departments)
                        , Select.searchPlaceholder (pick "Søk etter avdeling" "Search departments")
                        , Select.required
                        , Select.settings ctx.settings
                        ]
                        state.department
    in
    [ Modal.view ModalMsg
        [ Modal.medium, Modal.busy busy, Modal.settings ctx.settings ]
        state.modal
        title
        [ Layout.stack [ Layout.gap 4 ]
            [ case shown of
                Just text ->
                    Alert.view [ Alert.tone Theme.Danger, Alert.id "bulk-problem", Alert.settings ctx.settings ] text

                Nothing ->
                    Html.text ""
            , choice
            , DatePicker.view DateMsg
                [ DatePicker.label (pick "Gjelder fra" "Effective from")
                , DatePicker.hint (pick "Skriv dagen eller velg i kalenderen. En dag frem i tid planlegger endringen." "Type the day or pick it. A day ahead schedules the change.")
                , DatePicker.required
                , DatePicker.settings ctx.settings
                ]
                state.date
            , Layout.row [ Layout.gap 2, Layout.justifyEnd ]
                [ Button.view [ Button.secondary, Button.id "bulk-cancel", Button.onClick Cancel, Button.settings ctx.settings ] (pick "Avbryt" "Cancel")
                , Button.view [ Button.primary, Button.icon Icon.check, Button.id "bulk-apply", Button.loading busy, Button.onClick Confirm, Button.settings ctx.settings ] (pick "Bruk" "Apply")
                ]
            ]
        ]
    ]
