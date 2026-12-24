module Desk exposing (Env, Model, Msg, Out(..), decided, enter, init, recordHref, target, update, view)

{-| The screens of the back office from H20 on, as one nested model: each has its own `Remote`s and
its own replies, and tells Main only what Main owns (`Out`: the address, the session, the open form). A new screen of this group is wired here and in `Route` and `Screen`, not in Main.
-}

import Api exposing (Failure)
import Api.Finance exposing (Invoice)
import Context exposing (Context)
import Html exposing (Html)
import Klar.Remote as Remote exposing (Remote)
import Page.Home
import Page.Invoice
import Page.InvoiceParts as Parts
import Page.Matching
import Page.Reports
import Page.Search
import Route
import Screen exposing (Screen(..))


type alias Model =
    { home : Page.Home.Model
    , invoice : Remote Invoice
    , matching : Page.Matching.Model
    , reports : Page.Reports.Model
    , search : Page.Search.Model
    }


type Msg
    = HomeMsg Page.Home.Msg
    | InvoiceReply String (Result Failure Invoice)
    | MatchingMsg Page.Matching.Msg
    | ReportsMsg Page.Reports.Msg
    | SearchMsg Page.Search.Msg


type Out
    = Stay
    | CloseForm
    | Open String
    | SignedOut Failure


{-| `record`: the record of the address. `locked`: a form with input is open.
-}
type alias Env =
    { ctx : Context
    , scope : String -> String
    , record : String
    , query : String
    , locked : Bool
    }


init : Model
init =
    { home = Page.Home.init, invoice = Remote.NotAsked, matching = Page.Matching.init, reports = Page.Reports.init, search = Page.Search.init }


{-| What a visit and the timer load; `Nothing` for a screen that is not one of these.
-}
enter : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enter env screen model =
    case screen of
        ShowHome ->
            Page.Home.enter env.scope model.home
                |> (\( home, cmd ) -> Just ( { model | home = home }, Cmd.map HomeMsg cmd, Stay ))

        ShowReport name ->
            Page.Reports.enter env.scope name env.query model.reports
                |> (\( reports, cmd ) -> Just ( { model | reports = reports }, Cmd.map ReportsMsg cmd, Stay ))

        ShowSearch ->
            Page.Search.enter env.scope env.query model.search
                |> (\( search, cmd ) -> Just ( { model | search = search }, Cmd.map SearchMsg cmd, Stay ))

        ShowInvoice ->
            Just
                ( { model | invoice = fresh .id env.record model.invoice }
                , Api.get (env.scope ("invoices/" ++ env.record)) Api.Finance.invoiceDecoder (InvoiceReply env.record)
                , Stay
                )

        ShowMatching ->
            Page.Matching.enter env.scope model.matching
                |> (\( matching, cmd ) -> Just ( { model | matching = matching }, Cmd.map MatchingMsg cmd, Stay ))

        _ ->
            Nothing


{-| A page of another record than the one the address names shows its loading state, not the old one.
-}
fresh : (a -> String) -> String -> Remote a -> Remote a
fresh idOf id current =
    if (Remote.toMaybe current |> Maybe.map idOf) == Just id then
        Remote.refresh current

    else
        Remote.Loading


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        HomeMsg inner ->
            let
                ( home, cmd, out ) =
                    Page.Home.update env.scope inner model.home
            in
            ( { model | home = home }
            , Cmd.map HomeMsg cmd
            , case out of
                Page.Home.Stay ->
                    Stay

                Page.Home.Open kind query ->
                    Open (Route.listHref env.ctx.user.actor.org kind query)

                Page.Home.SignedOut failure ->
                    SignedOut failure
            )

        ReportsMsg inner ->
            let
                ( reports, cmd, out ) =
                    Page.Reports.update env.scope inner model.reports
            in
            ( { model | reports = reports }
            , Cmd.map ReportsMsg cmd
            , case out of
                Page.Reports.Stay ->
                    Stay

                Page.Reports.Query query ->
                    Open (Route.listHref env.ctx.user.actor.org ("report-" ++ reports.report) query)

                Page.Reports.Open kind query ->
                    Open (Route.listHref env.ctx.user.actor.org kind query)

                Page.Reports.SignedOut failure ->
                    SignedOut failure
            )

        SearchMsg inner ->
            let
                ( search, cmd, out ) =
                    Page.Search.update env.scope inner model.search
            in
            ( { model | search = search }
            , Cmd.map SearchMsg cmd
            , case out of
                Page.Search.Stay ->
                    Stay

                Page.Search.Query query ->
                    Open (Route.listHref env.ctx.user.actor.org "search" query)

                Page.Search.SignedOut failure ->
                    SignedOut failure
            )

        InvoiceReply id result ->
            if id /= env.record then
                ( model, Cmd.none, Stay )

            else
                settled (\remote -> { model | invoice = remote }) model model.invoice result

        MatchingMsg inner ->
            let
                ( matching, cmd, out ) =
                    Page.Matching.update env.locked env.scope inner model.matching
            in
            ( { model | matching = matching }
            , Cmd.map MatchingMsg cmd
            , case out of
                Page.Matching.Stay ->
                    Stay

                Page.Matching.CloseForm ->
                    CloseForm

                Page.Matching.SignedOut failure ->
                    SignedOut failure
            )


settled : (Remote a -> Model) -> Model -> Remote a -> Result Failure a -> ( Model, Cmd Msg, Out )
settled put model current result =
    case result of
        Err failure ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( put (Remote.settle current (Err (Api.failureProblem failure))), Cmd.none, Stay )

        Ok value ->
            ( put (Remote.Loaded value), Cmd.none, Stay )


{-| The record a business action is about on this screen: kind, id and revision.
-}
target : Screen -> Model -> Maybe { kind : String, record : String, revision : Int }
target screen model =
    case screen of
        ShowInvoice ->
            Remote.toMaybe model.invoice |> Maybe.map (\invoice -> { kind = "invoices", record = invoice.id, revision = invoice.revision })

        ShowMatching ->
            Page.Matching.target model.matching |> Maybe.map (\( id, revision ) -> { kind = "invoices", record = id, revision = revision })

        _ ->
            Nothing


{-| A saved action on a screen that stays open (a queue goes on to its next item); `Nothing` lets
Main open the record.
-}
decided : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg )
decided env screen model =
    case screen of
        ShowMatching ->
            Page.Matching.decided env.scope model.matching
                |> Tuple.mapBoth (\matching -> { model | matching = matching }) (Cmd.map MatchingMsg)
                |> Just

        _ ->
            Nothing


{-| The page of a record for this person: a customer has offers and orders in the portal.
-}
recordHref : Context -> String -> String -> String
recordHref ctx kind id =
    Route.href (Route.forPerson ctx.user.actor.role ctx.user.actor.org kind id)


view : Context -> (Msg -> msg) -> Parts.Config msg -> (String -> String) -> Screen -> Model -> Html msg
view ctx toMsg config scope screen model =
    case screen of
        ShowHome ->
            Page.Home.view ctx model.home |> Html.map (HomeMsg >> toMsg)

        ShowReport _ ->
            Page.Reports.view ctx scope model.reports |> Html.map (ReportsMsg >> toMsg)

        ShowSearch ->
            Page.Search.view ctx (recordHref ctx) model.search |> Html.map (SearchMsg >> toMsg)

        ShowInvoice ->
            Page.Invoice.view ctx config model.invoice

        ShowMatching ->
            Page.Matching.view ctx (MatchingMsg >> toMsg) config model.matching

        _ ->
            Html.text ""
