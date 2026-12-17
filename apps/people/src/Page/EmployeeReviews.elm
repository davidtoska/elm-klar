module Page.EmployeeReviews exposing (Model, Msg, init, load, shows, update, view)

{-| The Reviews tab of a record: the cycles of one person with the forms the viewer may
open and, once shared, the final rating
(`GET /employees/{id}/reviews`; the server refuses people the viewer may not see, and the
tab then fails alone).
-}

import Api exposing (Failure)
import Api.Review as Review exposing (EmployeeReview)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Route
import Ui
import Ui.Review as Texts


type alias Model =
    Remote (List EmployeeReview)


type Msg
    = Got (Result Failure (List EmployeeReview))
    | Retry


init : Model
init =
    Remote.NotAsked


{-| Whether the viewer is offered the tab: their own record, a team, or all reviews.
-}
shows : Context -> Int -> Bool
shows ctx employeeId =
    ctx.user.employeeId == employeeId || ctx.can "reviews.manage" || ctx.can "leave.viewTeam"


load : Context -> Int -> Model -> ( Model, Cmd Msg )
load ctx employeeId model =
    if model == Remote.NotAsked then
        ( Remote.Loading, Api.get (Ui.lang ctx) ("/api/employees/" ++ String.fromInt employeeId ++ "/reviews") Review.employeeReviewsDecoder Got )

    else
        ( model, Cmd.none )


update : Msg -> Model -> ( Model, Bool )
update msg model =
    case msg of
        Got result ->
            ( Ui.settle model result, Ui.expired result )

        Retry ->
            ( Remote.NotAsked, False )


view : Context -> Model -> Html Msg
view ctx model =
    Layout.stack [ Layout.gap 4 ]
        (RemoteView.view [ RemoteView.id "employee-reviews", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
            model
            (\list ->
                if List.isEmpty list then
                    [ EmptyState.view
                        [ EmptyState.icon Icon.layers
                        , EmptyState.title (Ui.pick ctx "Ingen vurderinger" "No reviews yet")
                        , EmptyState.settings ctx.settings
                        ]
                    ]

                else
                    [ ListItem.list [ ListItem.ariaLabel (Ui.pick ctx "Vurderinger" "Reviews"), ListItem.listId "employee-review-list" ] (List.map (line ctx) list) ]
            )
        )


line : Context -> EmployeeReview -> Html Msg
line ctx r =
    let
        t =
            Ui.pick ctx

        target =
            if r.selfFormId /= 0 then
                r.selfFormId

            else
                r.managerFormId

        forms =
            [ ( r.selfFormId, r.selfStatus, Texts.kindLabel ctx "self" ), ( r.managerFormId, r.managerStatus, Texts.kindLabel ctx "manager" ) ]
                |> List.filter (\( id, _, _ ) -> id /= 0)
                |> List.map (\( _, status, label ) -> label ++ ": " ++ Texts.formStatus ctx status)
                |> String.join " · "
    in
    ListItem.view
        ((if target /= 0 then
            [ ListItem.href (Route.href (Route.ReviewForm target)) ]

          else
            []
         )
            ++ [ ListItem.id ("employee-review-" ++ String.fromInt r.cycleId)
               , ListItem.secondary forms
               , ListItem.trailing
                    (Badge.status (Texts.phaseTone r.cycleStatus) (Texts.phaseLabel ctx r.cycleStatus)
                        :: (if r.final > 0 then
                                [ Badge.status (Texts.phaseTone "shared") (t "Sluttvurdering " "Final " ++ String.fromInt r.final ++ " / 5") ]

                            else
                                []
                           )
                    )
               ]
        )
        r.cycleName
