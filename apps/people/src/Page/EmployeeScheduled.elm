module Page.EmployeeScheduled exposing (Model, Msg, Out(..), alerts, askUndo, card, init, overlay, update)

{-| The changes of a person that have a date ahead: the card on the record and the alerts on
the change form. Each job or pay change has its own button, which says what it cancels, and a
question comes first. Two records are not changes that can be cancelled:

  - the hire of a person who has not started is what makes them an employee at all;
  - a last day is undone as a whole ("Undo the last day"), which also takes back what the
    termination changed for others: reports that were moved, leave and the offboarding.

The server refuses both too. A job change needs `employment.change`, a pay change
`compensation.change`.

-}

import Api exposing (Failure)
import Api.Employee exposing (Detail, Records)
import Context exposing (Context)
import Copy.Employee as C
import Copy.Labels as Labels
import Copy.Leave as L
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConfirmDialog as ConfirmDialog
import Klar.DescriptionList as DescriptionList
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Text as Text
import Klar.Theme as Theme
import Ui


type alias Model =
    { dialog : ConfirmDialog.State, target : Maybe Target, writes : Api.Writes }


{-| What the open question is about.
-}
type Target
    = Change Scheduled
    | LastDay String


type alias Scheduled =
    { kind : String, id : Int, from : String, reason : String, what : String }


type Msg
    = Ask String Target
    | DialogMsg ConfirmDialog.Msg
    | Confirm Int
    | Close
    | Done (Result Failure ())


{-| `Changed` carries the text that says what happened.
-}
type Out
    = Stay
    | Changed String
    | Expired


init : Model
init =
    { dialog = ConfirmDialog.init "scheduled-dialog", target = Nothing, writes = Api.noWrites }


{-| "Undo the last day" from another button or menu, which gets the focus back.
-}
askUndo : String -> String -> Msg
askUndo opener lastDay =
    Ask opener (LastDay lastDay)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx msg model =
    case msg of
        Ask opener target ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.open opener model.dialog
            in
            ( { model | dialog = dialog, target = Just target }, Cmd.map DialogMsg cmd, Stay )

        DialogMsg inner ->
            let
                ( dialog, cmd ) =
                    ConfirmDialog.update inner model.dialog
            in
            ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay )

        Close ->
            if ConfirmDialog.isBusy model.dialog then
                ( model, Cmd.none, Stay )

            else
                close model

        Confirm employeeId ->
            case model.target of
                Just target ->
                    let
                        path =
                            "/api/employees/"
                                ++ String.fromInt employeeId
                                ++ (case target of
                                        Change r ->
                                            "/changes/" ++ String.fromInt r.id ++ "?kind=" ++ r.kind

                                        LastDay _ ->
                                            "/termination"
                                   )

                        ( key, writes ) =
                            Api.keyFor ctx.keySeed ("scheduled" ++ path) (E.object []) model.writes
                    in
                    ( { model | writes = writes, dialog = ConfirmDialog.setBusy model.dialog }
                    , Api.send (Ui.lang ctx) "DELETE" path key (E.object []) (D.succeed ()) Done
                    , Stay
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )

        Done result ->
            let
                settled =
                    { model | writes = Api.settleWrite result model.writes }
            in
            case result of
                Ok () ->
                    close settled
                        |> (\( next, cmd, _ ) ->
                                ( next
                                , cmd
                                , Changed
                                    (case model.target of
                                        Just (LastDay _) ->
                                            Ui.t ctx C.lastDayUndone

                                        _ ->
                                            Ui.t ctx C.scheduledCancelled
                                    )
                                )
                           )

                Err failure ->
                    ( { settled | dialog = ConfirmDialog.setFailed (Api.toProblem failure) model.dialog }
                    , Cmd.none
                    , if Ui.expired result then
                        Expired

                      else
                        Stay
                    )


close : Model -> ( Model, Cmd Msg, Out )
close model =
    let
        ( dialog, cmd ) =
            ConfirmDialog.close model.dialog
    in
    ( { model | dialog = dialog }, Cmd.map DialogMsg cmd, Stay )


{-| The scheduled changes of the records, jobs first.
-}
scheduled : Context -> Records -> List Scheduled
scheduled ctx records =
    let
        money r =
            Money.currency r.currency
                |> Maybe.andThen (\currency -> Money.fromMinor currency r.salaryMinor)
                |> Maybe.map (Money.toString (Ui.lang ctx))
                |> Maybe.withDefault ""

        ahead =
            List.filter (\r -> r.state == "scheduled")
    in
    (records.job |> Maybe.withDefault [] |> ahead |> List.map (\r -> { kind = "job", id = r.id, from = r.effectiveFrom, reason = r.reason, what = r.title ++ " · " ++ r.departmentName }))
        ++ (records.pay |> Maybe.withDefault [] |> ahead |> List.map (\r -> { kind = "pay", id = r.id, from = r.effectiveFrom, reason = r.reason, what = money r }))


cancellable : Context -> Scheduled -> Bool
cancellable ctx r =
    (r.reason /= "hire")
        && (r.reason /= "termination")
        && ctx.can
            (if r.kind == "job" then
                "employment.change"

             else
                "compensation.change"
            )


{-| The card "Scheduled changes" of the record.
-}
card : Context -> { onRetry : msg, toMsg : Msg -> msg } -> Detail -> Remote Records -> Html msg
card ctx { onRetry, toMsg } detail remote =
    Card.view [ Card.title (Ui.t ctx C.scheduledChanges) ]
        (RemoteView.view [ RemoteView.id "scheduled", RemoteView.onRetry onRetry, RemoteView.settings ctx.settings ]
            remote
            (\records ->
                case scheduled ctx records of
                    [] ->
                        [ Text.muted (Ui.t ctx C.noScheduled) ]

                    list ->
                        [ Layout.stack [ Layout.gap 4 ]
                            (List.map (\r -> Layout.stack [ Layout.gap 2 ] (row ctx r :: button ctx toMsg detail r)) list)
                        ]
            )
        )


row : Context -> Scheduled -> Html msg
row ctx r =
    DescriptionList.view [ DescriptionList.columns 1, DescriptionList.settings ctx.settings ]
        [ DescriptionList.text (Ui.t ctx C.recordFrom ++ " " ++ L.date (Ui.lang ctx) r.from)
            (r.what ++ " (" ++ Labels.reasonLabel (Ui.lang ctx) r.reason ++ ")")
        ]


button : Context -> (Msg -> msg) -> Detail -> Scheduled -> List (Html msg)
button ctx toMsg detail r =
    let
        id =
            "cancel-scheduled-" ++ r.kind ++ "-" ++ String.fromInt r.id

        view target label =
            [ Layout.row []
                [ Button.view [ Button.secondary, Button.small, Button.id id, Button.onClick (toMsg (Ask id target)), Button.settings ctx.settings ] label ]
            ]
    in
    if cancellable ctx r then
        view (Change r) (Ui.t ctx (cancelText ctx r))

    else if r.reason == "termination" && ctx.can "employment.change" && detail.employee.state == "leaving" then
        view (LastDay detail.terminationDate) (Ui.t ctx C.undoLastDay)

    else
        []


cancelText : Context -> Scheduled -> (Locale -> String)
cancelText ctx r =
    if r.kind == "job" then
        C.cancelJobChangeFrom (Ui.day ctx r.from)

    else
        C.cancelPayChangeFrom (Ui.day ctx r.from)


{-| The same changes as alerts above the change form: a new one has to wait for them.
-}
alerts : Context -> (Msg -> msg) -> Records -> Html msg
alerts ctx toMsg records =
    let
        alert r =
            Alert.view
                ([ Alert.tone Theme.Warning, Alert.polite, Alert.settings ctx.settings ]
                    ++ (if cancellable ctx r then
                            [ Alert.actions
                                [ Button.view [ Button.secondary, Button.small, Button.id ("cancel-scheduled-" ++ r.kind), Button.onClick (toMsg (Ask ("cancel-scheduled-" ++ r.kind) (Change r))), Button.settings ctx.settings ]
                                    (Ui.t ctx C.cancelAndContinue)
                                ]
                            ]

                        else
                            []
                       )
                )
                (Ui.t ctx
                    (if r.kind == "job" then
                        C.jobChangeScheduled (Ui.day ctx r.from) r.what

                     else
                        C.payChangeScheduled (Ui.day ctx r.from)
                    )
                )
    in
    Layout.stack [ Layout.gap 3 ] (List.map alert (scheduled ctx records))


overlay : Context -> Int -> Model -> Overlay Msg
overlay ctx employeeId model =
    let
        t =
            Ui.pick ctx

        ( title, content, label ) =
            case model.target of
                Just (LastDay day) ->
                    ( t "Angre siste arbeidsdag?" "Undo the last day?"
                    , [ ConfirmDialog.message (t ("Siste arbeidsdag er " ++ Ui.day ctx day ++ ". Ansettelsen fortsetter uten sluttdato.") ("The last day is " ++ Ui.day ctx day ++ ". The employment goes on without an end date."))
                      , ConfirmDialog.consequences
                            [ t "Medarbeidere som ble flyttet til en ny leder, flyttes tilbake." "Reports who were moved to a new manager move back."
                            , t "Avslutningssjekklisten avbrytes." "The offboarding checklist is cancelled."
                            , t "Planlagte endringer som ble avlyst da, kommer ikke tilbake." "Scheduled changes that were cancelled then do not come back."
                            , t "Fravær som ble avlyst eller kortet ned, må søkes om på nytt." "Leave that was cancelled or shortened has to be requested again."
                            ]
                      ]
                    , Ui.t ctx C.undoLastDay
                    )

                Just (Change r) ->
                    ( if r.kind == "job" then
                        t "Avlyse stillingsendringen?" "Cancel the job change?"

                      else
                        t "Avlyse lønnsendringen?" "Cancel the pay change?"
                    , [ ConfirmDialog.message (t "Fra " "From " ++ Ui.day ctx r.from ++ ": " ++ r.what ++ " (" ++ Labels.reasonLabel (Ui.lang ctx) r.reason ++ ")")
                      , ConfirmDialog.consequences [ t "Det som gjelder i dag, fortsetter å gjelde." "What holds today goes on." ]
                      ]
                    , t "Ja, avlys den" "Yes, cancel it"
                    )

                Nothing ->
                    ( "", [], "" )
    in
    ConfirmDialog.view DialogMsg
        (content
            ++ [ ConfirmDialog.tone Theme.Danger
               , ConfirmDialog.confirmLabel label
               , ConfirmDialog.onConfirm (Confirm employeeId)
               , ConfirmDialog.onCancel Close
               , ConfirmDialog.settings ctx.settings
               ]
        )
        model.dialog
        title
