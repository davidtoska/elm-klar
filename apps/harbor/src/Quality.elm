module Quality exposing (Env, Model, Msg, Out(..), created, enter, init, isDirty, leave, queryChanged, target, update, view)

{-| The screens of returns, incidents (H31) and cycle counts (H38) as one nested model of `Desk`: two lists, two record
pages and the form for a new return.
-}

import Api
import Api.Counts as Counts exposing (Count, CountRow)
import Api.Quality as Source exposing (Incident, IncidentRow, Return, ReturnRow)
import Api.Records exposing (Action)
import Command
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Klar.Remote as Remote exposing (Remote)
import Klar.Table as Table
import Listing
import Page.Count
import Page.Counts
import Page.Incident
import Page.Incidents
import Page.Return
import Page.ReturnForm
import Page.Returns
import Route
import Screen exposing (Screen(..))


type alias Model =
    { returns : Listing.Model ReturnRow
    , return : Remote Return
    , returnPage : Page.Return.Model
    , returnForm : Maybe Page.ReturnForm.Model
    , incidents : Listing.Model IncidentRow
    , incident : Remote Incident
    , counts : Listing.Model CountRow
    , count : Remote Count
    , countPage : Page.Count.Model
    , visits : Int
    }


type Msg
    = ReturnsMsg (Listing.Msg ReturnRow)
    | ReturnReply String (Result Remote.Problem Return)
    | ReturnMsg Page.Return.Msg
    | ReturnFormMsg Page.ReturnForm.Msg
    | IncidentsMsg (Listing.Msg IncidentRow)
    | IncidentReply String (Result Remote.Problem Incident)
    | CountsMsg (Listing.Msg CountRow)
    | CountReply String (Result Remote.Problem Count)
    | CountMsg Page.Count.Msg


type Out
    = Stay
    | Open String
    | Replace String
    | SignedOut Remote.Problem


type alias Env =
    { ctx : Context, scope : String -> String, record : String, query : String, locked : Bool }


init : Model
init =
    { returns = Listing.init "returns" ( "date", Table.Descending )
    , return = Remote.NotAsked
    , returnPage = Page.Return.init
    , returnForm = Nothing
    , incidents = Listing.init "incidents" ( "date", Table.Descending )
    , incident = Remote.NotAsked
    , counts = Listing.init "counts" ( "date", Table.Descending )
    , count = Remote.NotAsked
    , countPage = Page.Count.init
    , visits = 0
    }


created : Screen -> Model -> Maybe Action
created screen model =
    case screen of
        ShowReturns ->
            model.returns.create

        ShowIncidents ->
            model.incidents.create

        ShowCounts ->
            model.counts.create

        _ ->
            Nothing


isDirty : Model -> Bool
isDirty model =
    Page.Return.isDirty model.returnPage || Page.Count.isDirty model.countPage || (Maybe.map Page.ReturnForm.isDirty model.returnForm |> Maybe.withDefault False)


{-| A form that was left is dropped.
-}
leave : Screen -> Model -> Model
leave screen model =
    { model
        | returnPage =
            if screen == ShowReturn then
                model.returnPage

            else
                Page.Return.init
        , countPage =
            if screen == ShowCount then
                model.countPage

            else
                Page.Count.leave model.countPage
        , returnForm =
            if screen == ShowReturnForm then
                model.returnForm

            else
                Nothing
    }


enter : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enter env screen model =
    let
        again list =
            { list | asked = False }
    in
    case screen of
        ShowReturns ->
            Listing.enter Source.returnRow env.scope env.query (again model.returns) |> returnsDid model |> Just

        ShowIncidents ->
            Listing.enter Source.incidentRow env.scope env.query (again model.incidents) |> incidentsDid model |> Just

        ShowCounts ->
            Listing.enter Counts.row env.scope env.query (again model.counts) |> countsDid model |> Just

        ShowReturn ->
            Just
                ( { model
                    | return = fresh .id env.record model.return
                    , returnPage =
                        if (Remote.toMaybe model.return |> Maybe.map .id) == Just env.record then
                            model.returnPage

                        else
                            Page.Return.init
                  }
                , Source.answer env.scope "returns" env.record Source.returnDecoder (ReturnReply env.record)
                , Stay
                )

        ShowIncident ->
            Just ( { model | incident = fresh .id env.record model.incident }, Source.answer env.scope "incidents" env.record Source.incidentDecoder (IncidentReply env.record), Stay )

        ShowCount ->
            Just ( { model | count = fresh .id env.record model.count, countPage = Page.Count.enter env.record model.countPage }, askCount env, Stay )

        ShowReturnForm ->
            -- A form is made once per visit of its address; the timer leaves it alone.
            if model.returnForm /= Nothing then
                Just ( model, Cmd.none, Stay )

            else
                Page.ReturnForm.init env.ctx.locale env.scope (String.join "-" [ env.ctx.keySeed, "return", String.fromInt model.visits ]) env.query
                    |> (\( form, cmd ) -> Just ( { model | returnForm = Just form, visits = model.visits + 1 }, Cmd.map ReturnFormMsg cmd, Stay ))

        _ ->
            Nothing


askCount : Env -> Cmd Msg
askCount env =
    Source.answer env.scope "counts" env.record Counts.decoder (CountReply env.record)


queryChanged : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
queryChanged env screen model =
    case screen of
        ShowReturns ->
            Listing.enter Source.returnRow env.scope env.query model.returns |> returnsDid model |> Just

        ShowIncidents ->
            Listing.enter Source.incidentRow env.scope env.query model.incidents |> incidentsDid model |> Just

        ShowCounts ->
            Listing.enter Counts.row env.scope env.query model.counts |> countsDid model |> Just

        _ ->
            Nothing


returnsDid : Model -> ( Listing.Model ReturnRow, Cmd (Listing.Msg ReturnRow), Listing.Out ) -> ( Model, Cmd Msg, Out )
returnsDid model ( list, cmd, out ) =
    ( { model | returns = list }, Cmd.map ReturnsMsg cmd, listed out )


incidentsDid : Model -> ( Listing.Model IncidentRow, Cmd (Listing.Msg IncidentRow), Listing.Out ) -> ( Model, Cmd Msg, Out )
incidentsDid model ( list, cmd, out ) =
    ( { model | incidents = list }, Cmd.map IncidentsMsg cmd, listed out )


countsDid : Model -> ( Listing.Model CountRow, Cmd (Listing.Msg CountRow), Listing.Out ) -> ( Model, Cmd Msg, Out )
countsDid model ( list, cmd, out ) =
    ( { model | counts = list }, Cmd.map CountsMsg cmd, listed out )


listed : Listing.Out -> Out
listed out =
    case out of
        Ok (Just query) ->
            Replace query

        Ok Nothing ->
            Stay

        Err () ->
            SignedOut (Api.problem Remote.unauthorized { code = "unauthenticated", message = "", fields = Dict.empty })


fresh : (a -> String) -> String -> Remote a -> Remote a
fresh idOf id current =
    if (Remote.toMaybe current |> Maybe.map idOf) == Just id then
        Remote.refresh current

    else
        Remote.Loading


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        ReturnsMsg inner ->
            Listing.update Source.returnRow env.scope inner model.returns |> returnsDid model

        IncidentsMsg inner ->
            Listing.update Source.incidentRow env.scope inner model.incidents |> incidentsDid model

        CountsMsg inner ->
            Listing.update Counts.row env.scope inner model.counts |> countsDid model

        ReturnReply id result ->
            answered env id (\remote -> { model | return = remote }) model model.return result

        IncidentReply id result ->
            answered env id (\remote -> { model | incident = remote }) model model.incident result

        CountReply id result ->
            answered env id (\remote -> { model | count = remote, countPage = Maybe.map (\count -> Page.Count.loaded count model.countPage) (Result.toMaybe result) |> Maybe.withDefault model.countPage }) model model.count result

        CountMsg inner ->
            case Remote.toMaybe model.count of
                Nothing ->
                    ( model, Cmd.none, Stay )

                Just count ->
                    let
                        ( page, cmd, out ) =
                            Page.Count.update env.ctx env.scope count inner model.countPage

                        next =
                            { model | countPage = page }
                    in
                    case out of
                        Page.Count.Stay ->
                            ( next, Cmd.map CountMsg cmd, Stay )

                        Page.Count.Reload ->
                            ( { next | count = Remote.refresh next.count }, Cmd.batch [ Cmd.map CountMsg cmd, askCount env ], Stay )

                        Page.Count.SignedOut failure ->
                            ( next, Cmd.map CountMsg cmd, SignedOut failure )

        ReturnMsg inner ->
            let
                ( page, cmd, out ) =
                    Page.Return.update env.ctx env.scope inner model.returnPage

                next =
                    { model | returnPage = page }
            in
            case out of
                Page.Return.Stay ->
                    ( next, Cmd.map ReturnMsg cmd, Stay )

                Page.Return.Reload ->
                    ( { next | return = Remote.refresh next.return }
                    , Cmd.batch [ Cmd.map ReturnMsg cmd, Source.answer env.scope "returns" env.record Source.returnDecoder (ReturnReply env.record) ]
                    , Stay
                    )

                Page.Return.SignedOut failure ->
                    ( next, Cmd.map ReturnMsg cmd, SignedOut failure )

        ReturnFormMsg inner ->
            case model.returnForm of
                Just form ->
                    let
                        ( next, cmd, exit ) =
                            Page.ReturnForm.update env.ctx env.scope inner form
                    in
                    ( { model | returnForm = Just next }
                    , Cmd.map ReturnFormMsg cmd
                    , case exit of
                        Just (Page.ReturnForm.SavedReturn id) ->
                            Open (Route.href (Route.forRecord env.ctx.user.actor.org "returns" id))

                        Just (Page.ReturnForm.Unauthenticated failure) ->
                            SignedOut failure

                        Nothing ->
                            Stay
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )


{-| A reply for the record of the address; one for another record is dropped.
-}
answered : Env -> String -> (Remote a -> Model) -> Model -> Remote a -> Result Remote.Problem a -> ( Model, Cmd Msg, Out )
answered env id put model current result =
    if id /= env.record then
        ( model, Cmd.none, Stay )

    else
        case result of
            Err failure ->
                if Api.endsSession failure then
                    ( model, Cmd.none, SignedOut failure )

                else
                    ( put (Remote.settle current (Err failure)), Cmd.none, Stay )

            Ok value ->
                ( put (Remote.Loaded value), Cmd.none, Stay )


{-| The record a business action is about on this screen.
-}
target : Screen -> Model -> Maybe { kind : String, record : String, revision : Int }
target screen model =
    if screen == ShowReturn then
        Remote.toMaybe model.return |> Maybe.map (\r -> { kind = "returns", record = r.id, revision = r.revision })

    else if screen == ShowIncident then
        Remote.toMaybe model.incident |> Maybe.map (\i -> { kind = "incidents", record = i.id, revision = i.revision })

    else if screen == ShowCount then
        Remote.toMaybe model.count |> Maybe.map (\c -> { kind = "counts", record = c.id, revision = c.revision })

    else
        Nothing


view : Context -> (Msg -> msg) -> { a | command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool } -> Screen -> Model -> Html msg
view ctx toMsg config screen model =
    case screen of
        ShowReturns ->
            Page.Returns.view ctx (ReturnsMsg >> toMsg) model.returns

        ShowIncidents ->
            Page.Incidents.view ctx (IncidentsMsg >> toMsg) config model.incidents

        ShowReturn ->
            Page.Return.view ctx { toMsg = ReturnMsg >> toMsg, command = config.command, refresh = config.refresh, editor = config.editor, blocked = config.blocked } model.returnPage model.return

        ShowIncident ->
            Page.Incident.view ctx config model.incident

        ShowCounts ->
            Page.Counts.view ctx (CountsMsg >> toMsg) config model.counts

        ShowCount ->
            Page.Count.view ctx { toMsg = CountMsg >> toMsg, command = config.command, refresh = config.refresh, editor = config.editor, blocked = config.blocked } model.countPage model.count

        ShowReturnForm ->
            Maybe.map (Page.ReturnForm.view ctx (ReturnFormMsg >> toMsg)) model.returnForm |> Maybe.withDefault (Html.text "")

        _ ->
            Html.text ""
