module Page.EmployeeLeave exposing (Model, Msg, init, load, update, view)

{-| The Time off tab of a record: the balances of one person for the current leave year
(`GET /employees/{id}/leave-balances`; the server refuses people the viewer may not see
the leave of, and the tab then fails alone). One's own record gets a link to My time off.
-}

import Api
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
    , balances : Remote ( List Card, Leave.TabFacts )
    }


type Msg
    = GotTypes (Result Remote.Problem (List LeaveType))
    | GotBalances (Result Remote.Problem ( List Card, Leave.TabFacts ))
    | Retry


init : Model
init =
    { types = Remote.NotAsked, balances = Remote.NotAsked }


load : Context -> Int -> Model -> ( Model, Cmd Msg )
load ctx employeeId model =
    if model.balances == Remote.NotAsked then
        ( { types = Remote.Loading, balances = Remote.Loading }
        , Cmd.batch
            [ Api.get (Ui.lang ctx) "/api/leave/types" Leave.typesDecoder GotTypes
            , Api.get (Ui.lang ctx) (Leave.balancesPath (Just employeeId) Nothing) Leave.tabDecoder GotBalances
            ]
        )

    else
        ( model, Cmd.none )


update : Msg -> Model -> ( Model, Bool )
update msg model =
    case msg of
        GotTypes result ->
            ( { model | types = Remote.settle model.types result }, Ui.expired result )

        GotBalances result ->
            ( { model | balances = Remote.settle model.balances result }, Ui.expired result )

        Retry ->
            ( init, False )


view : Context -> Int -> Model -> Html Msg
view ctx employeeId model =
    Layout.stack [ Layout.gap 4 ]
        (Layout.row [ Layout.gap 3 ] (actions ctx employeeId (Remote.toMaybe model.balances |> Maybe.map Tuple.second))
            :: RemoteView.view [ RemoteView.id "employee-leave", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                (Remote.map2 Tuple.pair model.types model.balances)
                (\( types, ( cards, _ ) ) -> [ Layout.grid [ Layout.minColumn 300, Layout.gap 4 ] (List.map (Ui.Leave.card ctx types) cards) ])
        )


actions : Context -> Int -> Maybe Leave.TabFacts -> List (Html Msg)
actions ctx employeeId facts =
    let
        button id route label =
            Button.view [ Button.secondary, Button.id id, Button.href (Link.internal (Route.href route)), Button.settings ctx.settings ] label
    in
    if ctx.user.employeeId == employeeId then
        [ button "open-my-leave" Route.Leave (Ui.pick ctx "Åpne mitt fravær" "Open my time off") ]

    else
        case facts of
            Nothing ->
                []

            Just f ->
                (f.openSpell |> Maybe.map (\id -> [ button "open-spell" (Route.LeaveRequest id) (Ui.pick ctx "Åpne pågående sykefravær" "Open the current sick leave") ]) |> Maybe.withDefault [])
                    ++ (if f.canRegister then
                            [ button "register-absence" (Route.AbsenceNew (Just employeeId)) (Ui.pick ctx "Meld fravær" "Report absence") ]

                        else
                            []
                       )
