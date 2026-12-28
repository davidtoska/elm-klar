module Page.Teams exposing (Model, Msg, init, isDirty, update, view)

{-| Administration: one team's members seen from the team, chosen with `Transfer`. A person who is
already in the team keeps their lead mark; a person added is not a lead (the user form sets leads).
Moves that are not saved are asked about before another team is shown; the shell asks before another page.
When somebody else saved the team first, the moves are done again on the members it has now (`Membership`), and the
notice says what the other person did: a second Save keeps both.
-}

import Api
import Api.Admin as Admin exposing (TeamRow)
import Context exposing (Context, Out(..))
import Copy.Admin as Copy
import Copy.Membership
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Transfer as Transfer
import Membership


type alias Person =
    { id : Int, name : String }


type alias Model =
    { teams : Remote (List TeamRow)
    , people : Remote (List Person)
    , selected : Maybe Int
    , transfer : Transfer.State Int
    , saving : Bool
    , keys : KlarApi.Keys
    , problem : Maybe Problem
    , leave : ConfirmDialog.State
    , next : Maybe Int
    }


{-| Why the moves are not saved: the server's sentence, or what somebody else did to the team meanwhile.
-}
type Problem
    = Refused String
    | Changed Membership.Change


type Msg
    = GotTeams (Result Remote.Problem (List TeamRow))
    | GotPeople (Result Remote.Problem (List Person))
    | Retry
    | Choose Int
    | LeaveMsg ConfirmDialog.Msg
    | Leave
    | TransferMsg (Transfer.Msg Int)
    | Save
    | Saved (KlarApi.Reply TeamRow)
    | Focused


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    ( { teams = Remote.Loading
      , people = Remote.Loading
      , selected = Nothing
      , transfer = Transfer.init "team-members"
      , saving = False
      , keys = KlarApi.keys ctx.keySeed
      , problem = Nothing
      , leave = ConfirmDialog.init "team-leave"
      , next = Nothing
      }
    , loadAll ctx
    , []
    )


{-| The chosen members are not those the team has.
-}
isDirty : Model -> Bool
isDirty model =
    case selectedTeam model of
        Just team ->
            List.sort (Transfer.values model.transfer) /= List.sort (List.map .userId team.members)

        Nothing ->
            False


loadAll : Context -> Cmd Msg
loadAll ctx =
    Cmd.batch [ Api.get (Settings.locale ctx.settings) "/teams" Admin.teamsDecoder GotTeams, loadPeople ctx ]


loadPeople : Context -> Cmd Msg
loadPeople ctx =
    Api.get (Settings.locale ctx.settings)
        "/users?active=1&pageSize=200&sort=name&dir=asc"
        (D.field "items" (D.list (D.map2 Person (D.field "id" D.int) (D.field "name" D.string))))
        GotPeople


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        GotTeams result ->
            let
                ( teams, ended ) =
                    Api.settle model.teams result

                next =
                    { model | teams = teams }
            in
            ( case ( selectedTeam model, model.selected, Remote.toMaybe teams ) of
                ( Just before, Just _, Just _ ) ->
                    rebase before next

                ( Nothing, Just id, Just _ ) ->
                    choose id next

                ( _, Nothing, Just (first :: _) ) ->
                    choose first.id next

                _ ->
                    next
            , Cmd.none
            , if ended then
                [ SessionEnded ]

              else
                []
            )

        GotPeople result ->
            let
                ( people, ended ) =
                    Api.settle model.people result
            in
            ( { model | people = people }
            , Cmd.none
            , if ended then
                [ SessionEnded ]

              else
                []
            )

        Retry ->
            ( { model | teams = Remote.refresh model.teams, people = Remote.refresh model.people, problem = Nothing }, loadAll ctx, [] )

        Choose id ->
            if model.selected == Just id then
                ( model, Cmd.none, [] )

            else if isDirty model then
                let
                    ( leave, cmd ) =
                        ConfirmDialog.open (buttonId model id) model.leave
                in
                ( { model | leave = leave, next = Just id }, Cmd.map LeaveMsg cmd, [] )

            else
                ( choose id { model | problem = Nothing }, Cmd.none, [] )

        LeaveMsg inner ->
            let
                ( leave, cmd ) =
                    ConfirmDialog.update inner model.leave
            in
            ( { model | leave = leave }, Cmd.map LeaveMsg cmd, [] )

        Leave ->
            let
                ( leave, cmd ) =
                    ConfirmDialog.close model.leave

                closed =
                    { model | leave = leave, next = Nothing, problem = Nothing }
            in
            ( Maybe.map (\id -> choose id closed) model.next |> Maybe.withDefault closed, Cmd.map LeaveMsg cmd, [] )

        TransferMsg inner ->
            let
                ( transfer, cmd ) =
                    Transfer.update inner model.transfer
            in
            ( { model | transfer = transfer }, Cmd.map TransferMsg cmd, [] )

        Save ->
            case selectedTeam model of
                Just team ->
                    let
                        lead id =
                            List.any (\m -> m.userId == id && m.isLead) team.members

                        body =
                            E.object
                                [ ( "members", E.list (\id -> E.object [ ( "userId", E.int id ), ( "isLead", E.bool (lead id) ) ]) (Transfer.values model.transfer) )
                                , ( "version", E.int team.version )
                                ]

                        ( keys, cmd ) =
                            Api.send l "PUT" ("/teams/" ++ String.fromInt team.id ++ "/members") (Just body) Admin.teamDecoder Saved model.keys
                    in
                    ( { model | saving = True, problem = Nothing, keys = keys }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Saved reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> wasSaved ctx l result { model | keys = keys })

        Focused ->
            ( model, Cmd.none, [] )


wasSaved : Context -> Locale -> Result Remote.Problem TeamRow -> Model -> ( Model, Cmd Msg, List Out )
wasSaved ctx l result model =
    case result of
        Ok team ->
            let
                saved =
                    { model | saving = False, teams = Remote.map (List.map (swap team)) model.teams }
            in
            ( if model.selected == Just team.id then
                choose team.id saved

              else
                saved
            , Cmd.none
            , Notify Theme.Success (Copy.savedMembers l team.name)
                :: (if List.any (\m -> m.userId == ctx.user.id) team.members == List.any (\t -> t.id == team.id) ctx.user.teams then
                        []

                    else
                        -- the own teams decide what the person may write for
                        [ NamesWanted ]
                   )
            )

        Err failure ->
            if KlarApi.sessionEnded failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                let
                    stopped =
                        { model | saving = False }

                    -- Save is below the lists and the notice above them
                    focus =
                        Klar.focus "team-problem" Focused
                in
                case ( selectedTeam model, Remote.extension "current" Admin.teamDecoder failure ) of
                    ( Just before, Just now ) ->
                        let
                            read =
                                { stopped | teams = Remote.map (List.map (swap now)) model.teams }
                        in
                        if before.id == now.id then
                            ( rebase before { read | problem = Just (Changed (Membership.change [] [])) }, Cmd.batch [ focus, loadPeople ctx ], [] )

                        else
                            -- another team is shown by now
                            ( read, Cmd.none, [ Notify Theme.Danger (Api.explain l failure) ] )

                    _ ->
                        ( { stopped | problem = Just (Refused (Api.explain l failure)) }, focus, [] )


{-| The list with this reading of the team in it.
-}
swap : TeamRow -> TeamRow -> TeamRow
swap now team =
    if team.id == now.id then
        now

    else
        team


{-| The chooser after the selected team was read again: what the person moved since `before`, on the members it has now.
-}
rebase : TeamRow -> Model -> Model
rebase before model =
    case selectedTeam model of
        Just team ->
            let
                done =
                    Membership.change before.members team.members

                values =
                    Membership.merge { base = before.members, now = team.members } (Transfer.values model.transfer)
            in
            { model
                | transfer = Transfer.setValues Ids.int values model.transfer
                , problem =
                    if done == Membership.change [] [] then
                        model.problem

                    else
                        Just (Changed done)
            }

        Nothing ->
            model


buttonId : Model -> Int -> String
buttonId model id =
    Remote.toMaybe model.teams
        |> Maybe.withDefault []
        |> List.filter (\t -> t.id == id)
        |> List.head
        |> Maybe.map (\t -> "team-" ++ t.key)
        |> Maybe.withDefault "team-save"


selectedTeam : Model -> Maybe TeamRow
selectedTeam model =
    Maybe.andThen (\id -> Remote.toMaybe model.teams |> Maybe.withDefault [] |> List.filter (\t -> t.id == id) |> List.head) model.selected


{-| Selects a team and puts its members into the chooser.
-}
choose : Int -> Model -> Model
choose id model =
    let
        selected =
            { model | selected = Just id }

        members =
            selectedTeam selected |> Maybe.map (.members >> List.map .userId) |> Maybe.withDefault []
    in
    { selected | transfer = Transfer.setValues Ids.int members model.transfer }


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.teamsTitle l), PageHeader.subtitle (Copy.teamsLead l) ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "teams-load", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                (Remote.map2 Tuple.pair model.teams model.people)
                (\( teams, people ) ->
                    [ Layout.row [ Layout.gap 2, Layout.wrap ]
                        (List.map
                            (\t ->
                                Button.view
                                    [ Button.small
                                    , if model.selected == Just t.id then
                                        Button.primary

                                      else
                                        Button.secondary
                                    , Button.id ("team-" ++ t.key)
                                    , Button.onClick (Choose t.id)
                                    , Button.settings ctx.settings
                                    ]
                                    t.name
                            )
                            teams
                        )
                    , case model.problem of
                        Just (Refused text) ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.id "team-problem", Alert.settings ctx.settings ] text

                        Just (Changed change) ->
                            Alert.view [ Alert.tone Theme.Warning, Alert.id "team-problem", Alert.title (Copy.Membership.changedTitle l), Alert.settings ctx.settings ]
                                (Copy.Membership.changed l (isDirty model) change)

                        Nothing ->
                            Html.text ""
                    , case selectedTeam model of
                        Just team ->
                            chooser ctx model team people

                        Nothing ->
                            Html.text ""
                    ]
                )
            )
    , overlays =
        [ ConfirmDialog.view LeaveMsg
            [ ConfirmDialog.message (Copy.leaveTeamBody l)
            , ConfirmDialog.confirmLabel (Copy.leaveTeam l)
            , ConfirmDialog.cancelLabel (Copy.stay l)
            , ConfirmDialog.tone Theme.Warning
            , ConfirmDialog.onConfirm Leave
            , ConfirmDialog.settings ctx.settings
            ]
            model.leave
            (Copy.leaveTeamTitle l)
        ]
    }


chooser : Context -> Model -> TeamRow -> List Person -> Html Msg
chooser ctx model team people =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 3 ]
        [ Transfer.view TransferMsg
            [ Transfer.label (Copy.teamsMembersLabel l team.name)
            , Transfer.options Ids.int (List.map (\p -> Select.option p.id p.name) people)
            , Transfer.titles { available = Copy.teamsAvailable l, chosen = Copy.teamsChosen l }
            , Transfer.settings ctx.settings
            ]
            model.transfer
        , Layout.row [ Layout.gap 2 ]
            [ Button.view [ Button.primary, Button.id "team-save", Button.loading model.saving, Button.onClick Save, Button.settings ctx.settings ] (Copy.save l) ]
        ]
