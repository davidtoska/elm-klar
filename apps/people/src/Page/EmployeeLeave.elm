module Page.EmployeeLeave exposing (Model, Msg, init, load, shows, update, view)

{-| The Time off tab of a record: the balances of one person for the current leave year
(`GET /employees/{id}/leave-balances`; the server refuses people the viewer may not see
the leave of, and the tab then fails alone). One's own record gets a link to My time off.
-}

import Api exposing (Failure)
import Api.Leave as Leave exposing (Card, LeaveType)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Route
import Ui
import Ui.Leave


type alias Model =
    { types : Remote (List LeaveType)
    , balances : Remote ( Int, List Card )
    }


type Msg
    = GotTypes (Result Failure (List LeaveType))
    | GotBalances (Result Failure ( Int, List Card ))
    | Retry


init : Model
init =
    { types = Remote.NotAsked, balances = Remote.NotAsked }


{-| Whether the viewer is offered the tab: their own record, or leave of a team or of all.
-}
shows : Context -> Int -> Bool
shows ctx employeeId =
    ctx.user.employeeId == employeeId || ctx.can "leave.viewTeam" || ctx.can "leave.viewAll"


load : Context -> Int -> Model -> ( Model, Cmd Msg )
load ctx employeeId model =
    if model.balances == Remote.NotAsked then
        ( { types = Remote.Loading, balances = Remote.Loading }
        , Cmd.batch
            [ Api.get (Ui.lang ctx) "/api/leave/types" Leave.typesDecoder GotTypes
            , Api.get (Ui.lang ctx) (Leave.balancesPath (Just employeeId) Nothing) Leave.balancesDecoder GotBalances
            ]
        )

    else
        ( model, Cmd.none )


update : Msg -> Model -> ( Model, Bool )
update msg model =
    case msg of
        GotTypes result ->
            ( { model | types = Ui.settle model.types result }, Ui.expired result )

        GotBalances result ->
            ( { model | balances = Ui.settle model.balances result }, Ui.expired result )

        Retry ->
            ( init, False )


view : Context -> Int -> Model -> Html Msg
view ctx employeeId model =
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "employee-leave", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
            (Remote.map2 Tuple.pair model.types model.balances)
            (\( types, ( _, cards ) ) -> [ Layout.grid [ Layout.minColumn 300, Layout.gap 4 ] (List.map (Ui.Leave.card ctx types) cards) ])
            ++ (if ctx.user.employeeId == employeeId then
                    [ Button.view [ Button.secondary, Button.id "open-my-leave", Button.href (Link.internal (Route.href Route.Leave)), Button.settings ctx.settings ] (Ui.pick ctx "Åpne mitt fravær" "Open my time off") ]

                else
                    []
               )
        )
