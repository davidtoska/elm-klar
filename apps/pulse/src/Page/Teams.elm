module Page.Teams exposing (Model, Msg, init, update, view)

{-| Administration: one team's members seen from the team, chosen with `Transfer`. A person who is
already in the team keeps their lead mark; a person added is not a lead (the user form sets leads).
-}

import Api
import Api.Admin as Admin exposing (TeamRow)
import Context exposing (Context, Out(..))
import Copy.Admin as Copy
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme
import Klar.Transfer as Transfer


type alias Person =
    { id : Int, name : String }


type alias Model =
    { teams : Remote (List TeamRow)
    , people : Remote (List Person)
    , selected : Maybe Int
    , transfer : Transfer.State Int
    , saving : Bool
    , counter : Int
    , problem : Maybe String
    }


type Msg
    = GotTeams (Result Api.Failure (List TeamRow))
    | GotPeople (Result Api.Failure (List Person))
    | Retry
    | Choose Int
    | TransferMsg (Transfer.Msg Int)
    | Save
    | Saved (Result Api.Failure TeamRow)


init : Context -> ( Model, Cmd Msg, List Out )
init ctx =
    ( { teams = Remote.Loading
      , people = Remote.Loading
      , selected = Nothing
      , transfer = Transfer.init "team-members"
      , saving = False
      , counter = 0
      , problem = Nothing
      }
    , loadAll ctx
    , []
    )


loadAll : Context -> Cmd Msg
loadAll ctx =
    let
        l =
            Settings.locale ctx.settings
    in
    Cmd.batch
        [ Api.get l "/teams" Admin.teamsDecoder GotTeams
        , Api.get l "/users?active=1&pageSize=200&sort=name&dir=asc" (D.field "items" (D.list (D.map2 Person (D.field "id" D.int) (D.field "name" D.string)))) GotPeople
        ]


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
            ( case ( model.selected, teams ) of
                ( Nothing, Remote.Loaded (first :: _) ) ->
                    choose first.id next

                ( Just id, Remote.Loaded _ ) ->
                    choose id next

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
            ( choose id { model | problem = Nothing }, Cmd.none, [] )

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
                    in
                    ( { model | saving = True, problem = Nothing, counter = model.counter + 1 }
                    , Api.send l "PUT" ("/teams/" ++ String.fromInt team.id ++ "/members") (ctx.keySeed ++ "-members-" ++ String.fromInt model.counter) (Just body) Admin.teamDecoder Saved
                    , []
                    )

                Nothing ->
                    ( model, Cmd.none, [] )

        Saved (Ok team) ->
            let
                replace t =
                    if t.id == team.id then
                        team

                    else
                        t
            in
            ( choose team.id { model | saving = False, teams = Remote.map (List.map replace) model.teams }
            , Cmd.none
            , [ Notify Theme.Success (Copy.savedMembers l team.name) ]
            )

        Saved (Err failure) ->
            if Api.endsSession failure then
                ( model, Cmd.none, [ SessionEnded ] )

            else
                ( { model | saving = False, problem = Just (problemText failure) }
                , if failure.code == "conflict" then
                    loadAll ctx

                  else
                    Cmd.none
                , []
                )


problemText : Api.Failure -> String
problemText failure =
    case List.head (List.sort (List.map Tuple.second (Dict.toList failure.fields))) of
        Just first ->
            first

        Nothing ->
            failure.message


selectedTeam : Model -> Maybe TeamRow
selectedTeam model =
    case ( model.selected, model.teams ) of
        ( Just id, Remote.Loaded teams ) ->
            List.filter (\t -> t.id == id) teams |> List.head

        _ ->
            Nothing


{-| Selects a team and puts its members into the chooser.
-}
choose : Int -> Model -> Model
choose id model =
    let
        members =
            case model.teams of
                Remote.Loaded teams ->
                    List.filter (\t -> t.id == id) teams |> List.head |> Maybe.map (.members >> List.map .userId) |> Maybe.withDefault []

                _ ->
                    []
    in
    { model | selected = Just id, transfer = Transfer.setValues Ids.int members model.transfer }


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
                        Just text ->
                            Alert.view [ Alert.tone Theme.Danger, Alert.id "team-problem", Alert.settings ctx.settings ] text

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
    , overlays = []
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
