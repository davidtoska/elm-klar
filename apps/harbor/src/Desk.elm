module Desk exposing (Env, Model, Msg, Out(..), created, decided, discuss, discussion, enter, init, isDirty, overlays, queryChanged, recordHref, target, update, view)

{-| The screens of the back office from H20 on, as one nested model: each has its own `Remote`s and
its own replies, and tells Main only what Main owns (`Out`: the address, the session, the open form). A new screen of this group is wired here and in `Route` and `Screen`, not in Main.
-}

import Api exposing (Failure)
import Api.Finance exposing (Invoice)
import Api.Records exposing (Action)
import Catalogue
import Context exposing (Context)
import Html exposing (Html)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Shortcut exposing (Shortcut)
import Page.Audit
import Page.Discussion as Discussion
import Page.Home
import Page.Integrations
import Page.Invoice
import Page.InvoiceParts as Parts
import Page.Matching
import Page.People
import Page.Policies
import Page.Recovery
import Page.Reports
import Page.Schedule
import Page.Search
import Page.Vendor
import Page.Work
import Pricing
import Quality
import Route
import Screen exposing (Screen(..))
import Sourcing


type alias Model =
    { audit : Page.Audit.Model
    , catalogue : Catalogue.Model
    , discussion : Discussion.Model
    , home : Page.Home.Model
    , invoice : Remote Invoice
    , matching : Page.Matching.Model
    , people : Page.People.Model
    , reports : Page.Reports.Model
    , integrations : Page.Integrations.Model
    , policies : Page.Policies.Model
    , schedule : Page.Schedule.Model
    , search : Page.Search.Model
    , quality : Quality.Model
    , pricing : Pricing.Model
    , sourcing : Sourcing.Model
    , vendor : Page.Vendor.Model
    , recovery : Page.Recovery.Model
    , work : Page.Work.Model
    }


type Msg
    = AuditMsg Page.Audit.Msg
    | DiscussionMsg Discussion.Msg
    | HomeMsg Page.Home.Msg
    | InvoiceReply String (Result Failure Invoice)
    | MatchingMsg Page.Matching.Msg
    | PeopleMsg Page.People.Msg
    | CatalogueMsg Catalogue.Msg
    | ReportsMsg Page.Reports.Msg
    | IntegrationsMsg Page.Integrations.Msg
    | PoliciesMsg Page.Policies.Msg
    | ScheduleMsg Page.Schedule.Msg
    | SearchMsg Page.Search.Msg
    | QualityMsg Quality.Msg
    | PricingMsg Pricing.Msg
    | SourcingMsg Sourcing.Msg
    | VendorMsg Page.Vendor.Msg
    | RecoveryMsg Page.Recovery.Msg
    | WorkMsg Page.Work.Msg


type Out
    = Stay
    | CloseForm
    | Open String
    | Act Action
    | Replace String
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
    { audit = Page.Audit.init, discussion = Discussion.init, work = Page.Work.init, people = Page.People.init, home = Page.Home.init, invoice = Remote.NotAsked, matching = Page.Matching.init, catalogue = Catalogue.init, reports = Page.Reports.init, integrations = Page.Integrations.init, policies = Page.Policies.init, schedule = Page.Schedule.init, search = Page.Search.init, sourcing = Sourcing.init, vendor = Page.Vendor.init, recovery = Page.Recovery.init, quality = Quality.init, pricing = Pricing.init }


{-| The discussion belongs to four pages that are not of this group (the workspaces of an order and an
offer, and their portal pages): it follows the address and is drawn by them. It is called after every
load, so a form that was left is dropped here too.
-}
discuss : Env -> Screen -> Model -> ( Model, Cmd Msg )
discuss env screen model =
    let
        path =
            if List.member screen [ ShowOrder, ShowPortalOrder ] then
                Just ("orders/" ++ env.record)

            else if List.member screen [ ShowQuotation, ShowPortalOffer ] then
                Just ("quotations/" ++ env.record)

            else
                Nothing
    in
    Discussion.enter env.scope path model.discussion
        |> Tuple.mapBoth
            (\d ->
                { model
                    | discussion = d
                    , sourcing = Sourcing.leave screen model.sourcing
                    , vendor = Page.Vendor.leave screen model.vendor
                    , recovery =
                        if screen == ShowRecovery then
                            model.recovery

                        else
                            Page.Recovery.leave model.recovery
                    , quality = Quality.leave screen model.quality
                    , pricing = Pricing.leave screen model.pricing
                    , catalogue = Catalogue.leave screen model.catalogue
                }
            )
            (Cmd.map DiscussionMsg)


discussion : Context -> (Msg -> msg) -> Model -> { view : Html msg, count : Int }
discussion ctx toMsg model =
    { view = Discussion.view ctx model.discussion |> Html.map (DiscussionMsg >> toMsg), count = Discussion.count model.discussion }


{-| The server's form for a new record of the list on the screen, when the person may add one.
-}
created : Screen -> Model -> Maybe Action
created screen model =
    if Catalogue.created screen model.catalogue /= Nothing then
        Catalogue.created screen model.catalogue

    else if Quality.created screen model.quality /= Nothing then
        Quality.created screen model.quality

    else
        Sourcing.created screen model.sourcing


isDirty : Model -> Bool
isDirty model =
    Discussion.isDirty model.discussion || Sourcing.isDirty model.sourcing || Quality.isDirty model.quality || Pricing.isDirty model.pricing || Page.Schedule.isDirty model.schedule || Page.Policies.isDirty model.policies || Page.Integrations.isDirty model.integrations || Catalogue.isDirty model.catalogue || Page.Vendor.isDirty model.vendor || Page.Recovery.isDirty model.recovery


{-| What a visit and the timer load; `Nothing` for a screen that is not one of these.
-}
enter : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enter env screen model =
    case screen of
        ShowHome ->
            Page.Home.enter env.scope model.home
                |> (\( home, cmd ) -> Just ( { model | home = home }, Cmd.map HomeMsg cmd, Stay ))

        ShowWork ->
            Page.Work.enter env.scope model.work
                |> (\( work, cmd ) -> Just ( { model | work = work }, Cmd.map WorkMsg cmd, Stay ))

        ShowAudit ->
            Page.Audit.enter env.scope env.query (again model.audit) |> auditDid model |> Just

        ShowPeople ->
            Page.People.enter env.scope env.query (again model.people) |> peopleDid model |> Just

        ShowReport name ->
            Page.Reports.enter env.scope name env.query model.reports
                |> (\( reports, cmd ) -> Just ( { model | reports = reports }, Cmd.map ReportsMsg cmd, Stay ))

        ShowPolicies ->
            Page.Policies.enter env.scope model.policies
                |> (\( policies, cmd ) -> Just ( { model | policies = policies }, Cmd.map PoliciesMsg cmd, Stay ))

        ShowIntegrations ->
            Page.Integrations.enter env.scope env.query (again model.integrations) |> integrationsDid model |> Just

        ShowSchedule ->
            Page.Schedule.enter env.ctx env.scope env.query model.schedule |> scheduleDid model |> Just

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
            case ( Pricing.enter env screen model.pricing, Catalogue.enter env screen model.catalogue ) of
                ( Just done, _ ) ->
                    Just (pricingDid model done)

                ( _, Just done ) ->
                    Just (catalogueDid model done)

                _ ->
                    enterOther env screen model


enterOther : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enterOther env screen model =
    case Quality.enter env screen model.quality of
        Just done ->
            Just (qualityDid model done)

        Nothing ->
            if List.member screen [ ShowPortalRequest, ShowPortalPurchase ] then
                Page.Vendor.enter (vendorEnv env) screen model.vendor |> Maybe.map (vendorDid model)

            else if screen == ShowRecovery then
                Page.Recovery.enter (vendorEnv env) model.recovery |> recoveryDid model |> Just

            else
                Sourcing.enter env screen model.sourcing |> Maybe.map (sourcingDid model)


{-| The query of the address changed on the page that shows: a list asks only when it is not the one
it already has.
-}
queryChanged : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
queryChanged env screen model =
    case screen of
        ShowAudit ->
            Page.Audit.enter env.scope env.query model.audit |> auditDid model |> Just

        ShowPeople ->
            Page.People.enter env.scope env.query model.people |> peopleDid model |> Just

        ShowIntegrations ->
            Page.Integrations.enter env.scope env.query model.integrations |> integrationsDid model |> Just

        ShowSchedule ->
            Page.Schedule.queryChanged env.ctx env.scope env.query model.schedule |> scheduleDid model |> Just

        _ ->
            case ( Quality.queryChanged env screen model.quality, Catalogue.queryChanged env screen model.catalogue ) of
                ( Just done, _ ) ->
                    Just (qualityDid model done)

                ( _, Just done ) ->
                    Just (catalogueDid model done)

                _ ->
                    Sourcing.queryChanged env screen model.sourcing |> Maybe.map (sourcingDid model)


pricingDid : Model -> ( Pricing.Model, Cmd Pricing.Msg, Pricing.Out ) -> ( Model, Cmd Msg, Out )
pricingDid model ( pricing, cmd, out ) =
    ( { model | pricing = pricing }
    , Cmd.map PricingMsg cmd
    , case out of
        Pricing.Stay ->
            Stay

        Pricing.Open address ->
            Open address

        Pricing.SignedOut failure ->
            SignedOut failure
    )


qualityDid : Model -> ( Quality.Model, Cmd Quality.Msg, Quality.Out ) -> ( Model, Cmd Msg, Out )
qualityDid model ( quality, cmd, out ) =
    ( { model | quality = quality }
    , Cmd.map QualityMsg cmd
    , case out of
        Quality.Stay ->
            Stay

        Quality.Open address ->
            Open address

        Quality.Replace query ->
            Replace query

        Quality.SignedOut failure ->
            SignedOut failure
    )


vendorEnv : Env -> Page.Vendor.Env
vendorEnv env =
    { scope = env.scope, record = env.record, locale = env.ctx.locale, seed = env.ctx.keySeed }


vendorDid : Model -> ( Page.Vendor.Model, Cmd Page.Vendor.Msg, Page.Vendor.Out ) -> ( Model, Cmd Msg, Out )
vendorDid model ( vendor, cmd, out ) =
    ( { model | vendor = vendor }
    , Cmd.map VendorMsg cmd
    , case out of
        Page.Vendor.Stay ->
            Stay

        Page.Vendor.SignedOut failure ->
            SignedOut failure
    )


recoveryDid : Model -> ( Page.Recovery.Model, Cmd Page.Recovery.Msg, Page.Recovery.Out ) -> ( Model, Cmd Msg, Out )
recoveryDid model ( recovery, cmd, out ) =
    ( { model | recovery = recovery }
    , Cmd.map RecoveryMsg cmd
    , case out of
        Page.Recovery.Stay ->
            Stay

        Page.Recovery.SignedOut failure ->
            SignedOut failure
    )


sourcingDid : Model -> ( Sourcing.Model, Cmd Sourcing.Msg, Sourcing.Out ) -> ( Model, Cmd Msg, Out )
sourcingDid model ( sourcing, cmd, out ) =
    ( { model | sourcing = sourcing }
    , Cmd.map SourcingMsg cmd
    , case out of
        Sourcing.Stay ->
            Stay

        Sourcing.Open address ->
            Open address

        Sourcing.Replace query ->
            Replace query

        Sourcing.SignedOut failure ->
            SignedOut failure
    )


{-| A visit asks again also when the address is the one the list already shows.
-}
again : { list | asked : Bool } -> { list | asked : Bool }
again list =
    { list | asked = False }


auditDid : Model -> ( Page.Audit.Model, Cmd Page.Audit.Msg, Page.Audit.Out ) -> ( Model, Cmd Msg, Out )
auditDid model ( audit, cmd, out ) =
    ( { model | audit = audit }
    , Cmd.map AuditMsg cmd
    , case out of
        Page.Audit.Stay ->
            Stay

        Page.Audit.Replace query ->
            Replace query

        Page.Audit.SignedOut failure ->
            SignedOut failure
    )


peopleDid : Model -> ( Page.People.Model, Cmd Page.People.Msg, Page.People.Out ) -> ( Model, Cmd Msg, Out )
peopleDid model ( people, cmd, out ) =
    ( { model | people = people }
    , Cmd.map PeopleMsg cmd
    , case out of
        Page.People.Stay ->
            Stay

        Page.People.Replace query ->
            Replace query

        Page.People.SignedOut failure ->
            SignedOut failure
    )


integrationsDid : Model -> ( Page.Integrations.Model, Cmd Page.Integrations.Msg, Page.Integrations.Out ) -> ( Model, Cmd Msg, Out )
integrationsDid model ( integrations, cmd, out ) =
    ( { model | integrations = integrations }
    , Cmd.map IntegrationsMsg cmd
    , case out of
        Page.Integrations.Stay ->
            Stay

        Page.Integrations.Replace query ->
            Replace query

        Page.Integrations.SignedOut failure ->
            SignedOut failure
    )


scheduleDid : Model -> ( Page.Schedule.Model, Cmd Page.Schedule.Msg, Page.Schedule.Out ) -> ( Model, Cmd Msg, Out )
scheduleDid model ( schedule, cmd, out ) =
    ( { model | schedule = schedule }
    , Cmd.map ScheduleMsg cmd
    , case out of
        Page.Schedule.Stay ->
            Stay

        Page.Schedule.Replace query ->
            Replace query

        Page.Schedule.Open address ->
            Open address

        Page.Schedule.SignedOut failure ->
            SignedOut failure
    )


catalogueDid : Model -> ( Catalogue.Model, Cmd Catalogue.Msg, Catalogue.Out ) -> ( Model, Cmd Msg, Out )
catalogueDid model ( catalogue, cmd, out ) =
    ( { model | catalogue = catalogue }
    , Cmd.map CatalogueMsg cmd
    , case out of
        Catalogue.Stay ->
            Stay

        Catalogue.Open address ->
            Open address

        Catalogue.Replace query ->
            Replace query

        Catalogue.SignedOut failure ->
            SignedOut failure
    )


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
        AuditMsg inner ->
            Page.Audit.update env.scope inner model.audit |> auditDid model

        PeopleMsg inner ->
            Page.People.update env.ctx env.scope inner model.people |> peopleDid model

        DiscussionMsg inner ->
            let
                ( next, cmd, failure ) =
                    Discussion.update env.ctx env.scope inner model.discussion
            in
            ( { model | discussion = next }, Cmd.map DiscussionMsg cmd, failure |> Maybe.map SignedOut |> Maybe.withDefault Stay )

        WorkMsg inner ->
            let
                ( work, cmd, out ) =
                    Page.Work.update env.locked env.ctx env.scope inner model.work
            in
            ( { model | work = work }
            , Cmd.map WorkMsg cmd
            , case out of
                Page.Work.Stay ->
                    Stay

                Page.Work.CloseForm ->
                    CloseForm

                Page.Work.Open address ->
                    Open address

                Page.Work.Act action ->
                    Act action

                Page.Work.SignedOut failure ->
                    SignedOut failure
            )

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

        IntegrationsMsg inner ->
            Page.Integrations.update env.ctx env.scope inner model.integrations |> integrationsDid model

        PoliciesMsg inner ->
            let
                ( policies, cmd, out ) =
                    Page.Policies.update env.ctx env.scope inner model.policies
            in
            ( { model | policies = policies }
            , Cmd.map PoliciesMsg cmd
            , case out of
                Page.Policies.Stay ->
                    Stay

                Page.Policies.SignedOut failure ->
                    SignedOut failure
            )

        ScheduleMsg inner ->
            Page.Schedule.update env.ctx env.scope inner model.schedule |> scheduleDid model

        PricingMsg inner ->
            Pricing.update env inner model.pricing |> pricingDid model

        QualityMsg inner ->
            Quality.update env inner model.quality |> qualityDid model

        SourcingMsg inner ->
            Sourcing.update env inner model.sourcing |> sourcingDid model

        VendorMsg inner ->
            Page.Vendor.update (vendorEnv env) inner model.vendor |> vendorDid model

        RecoveryMsg inner ->
            Page.Recovery.update (vendorEnv env) inner model.recovery |> recoveryDid model

        CatalogueMsg inner ->
            Catalogue.update env inner model.catalogue |> catalogueDid model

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

        ShowWork ->
            Page.Work.target model.work

        ShowMatching ->
            Page.Matching.target model.matching |> Maybe.map (\( id, revision ) -> { kind = "invoices", record = id, revision = revision })

        _ ->
            if Catalogue.target screen model.catalogue /= Nothing then
                Catalogue.target screen model.catalogue

            else if Pricing.target screen model.pricing /= Nothing then
                Pricing.target screen model.pricing

            else if Quality.target screen model.quality /= Nothing then
                Quality.target screen model.quality

            else
                Sourcing.target screen model.sourcing


{-| A saved action on a screen that stays open (a queue goes on to its next item); `Nothing` lets
Main open the record.
-}
decided : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg )
decided env screen model =
    case screen of
        ShowWork ->
            Page.Work.decided env.scope model.work
                |> Tuple.mapBoth (\work -> { model | work = work }) (Cmd.map WorkMsg)
                |> Just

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


{-| The dialogs and drawers of these screens.
-}
overlays : Context -> Screen -> Model -> List (Overlay.Overlay Msg)
overlays ctx screen model =
    case screen of
        ShowAudit ->
            Page.Audit.overlays ctx (recordHref ctx) model.audit |> List.map (Overlay.map AuditMsg)

        ShowPeople ->
            Page.People.overlays ctx model.people |> List.map (Overlay.map PeopleMsg)

        ShowPolicies ->
            Page.Policies.overlays ctx model.policies |> List.map (Overlay.map PoliciesMsg)

        ShowIntegrations ->
            Page.Integrations.overlays ctx model.integrations |> List.map (Overlay.map IntegrationsMsg)

        ShowSchedule ->
            Page.Schedule.overlays ctx model.schedule |> List.map (Overlay.map ScheduleMsg)

        ShowProduct ->
            Catalogue.overlays ctx screen model.catalogue |> List.map (Overlay.map CatalogueMsg)

        ShowPriceChange ->
            Pricing.overlays ctx model.pricing |> List.map (Overlay.map PricingMsg)

        ShowWork ->
            Page.Work.overlays ctx model.work |> List.map (Overlay.map WorkMsg)

        _ ->
            if List.member screen [ ShowOrder, ShowQuotation, ShowPortalOffer, ShowPortalOrder ] then
                Discussion.overlays ctx model.discussion |> List.map (Overlay.map DiscussionMsg)

            else if List.member screen [ ShowPortalRequest, ShowPortalPurchase ] then
                Page.Vendor.overlays ctx screen model.vendor |> List.map (Overlay.map VendorMsg)

            else if screen == ShowRecovery then
                Page.Recovery.overlays ctx model.recovery |> List.map (Overlay.map RecoveryMsg)

            else
                []


view : Context -> (Msg -> msg) -> Parts.Config msg -> List (Shortcut msg) -> (String -> String) -> Screen -> Model -> Html msg
view ctx toMsg config shortcuts scope screen model =
    case screen of
        ShowHome ->
            Page.Home.view ctx model.home |> Html.map (HomeMsg >> toMsg)

        ShowWork ->
            Page.Work.view ctx (WorkMsg >> toMsg) config shortcuts model.work

        ShowAudit ->
            Page.Audit.view ctx scope model.audit |> Html.map (AuditMsg >> toMsg)

        ShowPeople ->
            Page.People.view ctx model.people |> Html.map (PeopleMsg >> toMsg)

        ShowReport _ ->
            Page.Reports.view ctx scope model.reports |> Html.map (ReportsMsg >> toMsg)

        ShowPolicies ->
            Page.Policies.view ctx model.policies |> Html.map (PoliciesMsg >> toMsg)

        ShowIntegrations ->
            Page.Integrations.view ctx model.integrations |> Html.map (IntegrationsMsg >> toMsg)

        ShowSchedule ->
            Page.Schedule.view ctx model.schedule |> Html.map (ScheduleMsg >> toMsg)

        ShowSearch ->
            Page.Search.view ctx (recordHref ctx) model.search |> Html.map (SearchMsg >> toMsg)

        ShowInvoice ->
            Page.Invoice.view ctx config model.invoice

        ShowMatching ->
            Page.Matching.view ctx (MatchingMsg >> toMsg) config model.matching

        _ ->
            if List.member screen [ ShowProducts, ShowProduct, ShowProductForm ] then
                Catalogue.view ctx (CatalogueMsg >> toMsg) config scope screen model.catalogue

            else if List.member screen [ ShowPriceList, ShowPriceChange, ShowImportPrices ] then
                Pricing.view ctx (PricingMsg >> toMsg) config screen model.pricing

            else if List.member screen [ ShowReturns, ShowReturn, ShowReturnForm, ShowIncidents, ShowIncident, ShowCounts, ShowCount ] then
                Quality.view ctx (QualityMsg >> toMsg) config screen model.quality

            else if List.member screen [ ShowPortalRequest, ShowPortalPurchase ] then
                Page.Vendor.view ctx screen model.vendor |> Html.map (VendorMsg >> toMsg)

            else if screen == ShowRecovery then
                Page.Recovery.view ctx model.recovery |> Html.map (RecoveryMsg >> toMsg)

            else
                Sourcing.view ctx (SourcingMsg >> toMsg) config screen model.sourcing
