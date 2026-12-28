module Sourcing exposing (Env, Model, Msg, Out(..), created, enter, init, isDirty, leave, queryChanged, target, update, view)

{-| The screens of suppliers and requests for offers (H30) as one nested model of `Desk`: two lists,
two record pages and two forms.
-}

import Api
import Api.Records exposing (Action)
import Api.Sourcing as Source exposing (Rfq, RfqRow, Supplier, SupplierRow)
import Command
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Klar.Remote as Remote exposing (Remote)
import Klar.Table as Table
import Listing
import Page.Rfq
import Page.RfqForm
import Page.Rfqs
import Page.Supplier
import Page.SupplierForm
import Page.Suppliers
import Route
import Screen exposing (Screen(..))


type alias Model =
    { suppliers : Listing.Model SupplierRow
    , supplier : Remote Supplier
    , supplierTabs : Page.Supplier.Model
    , supplierForm : Maybe Page.SupplierForm.Model
    , rfqs : Listing.Model RfqRow
    , rfq : Remote Rfq
    , rfqPage : Page.Rfq.Model
    , rfqForm : Maybe Page.RfqForm.Model
    , visits : Int
    }


type Msg
    = SuppliersMsg (Listing.Msg SupplierRow)
    | SupplierReply String (Result Remote.Problem Supplier)
    | SupplierMsg Page.Supplier.Msg
    | SupplierFormMsg Page.SupplierForm.Msg
    | RfqsMsg (Listing.Msg RfqRow)
    | RfqReply String (Result Remote.Problem Rfq)
    | RfqMsg Page.Rfq.Msg
    | RfqFormMsg Page.RfqForm.Msg


type Out
    = Stay
    | Open String
    | Replace String
    | SignedOut Remote.Problem


type alias Env =
    { ctx : Context, scope : String -> String, record : String, query : String, locked : Bool }


init : Model
init =
    { suppliers = Listing.init "suppliers" ( "title", Table.Ascending )
    , supplier = Remote.NotAsked
    , supplierTabs = Page.Supplier.init
    , supplierForm = Nothing
    , rfqs = Listing.init "rfqs" ( "date", Table.Descending )
    , rfq = Remote.NotAsked
    , rfqPage = Page.Rfq.init
    , rfqForm = Nothing
    , visits = 0
    }


{-| The server's form for a new record of the list on the screen, when the person may add one.
-}
created : Screen -> Model -> Maybe Action
created screen model =
    case screen of
        ShowSuppliers ->
            model.suppliers.create

        ShowRfqs ->
            model.rfqs.create

        _ ->
            Nothing


isDirty : Model -> Bool
isDirty model =
    (Maybe.map Page.SupplierForm.isDirty model.supplierForm |> Maybe.withDefault False)
        || (Maybe.map Page.RfqForm.isDirty model.rfqForm |> Maybe.withDefault False)


{-| A form that was left is dropped.
-}
leave : Screen -> Model -> Model
leave screen model =
    { model
        | supplierForm =
            if screen == ShowSupplierForm then
                model.supplierForm

            else
                Nothing
        , rfqForm =
            if screen == ShowRfqForm then
                model.rfqForm

            else
                Nothing
    }


enter : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enter env screen model =
    let
        again list =
            { list | asked = False }

        key name =
            String.join "-" [ env.ctx.keySeed, name, String.fromInt model.visits ]
    in
    case screen of
        ShowSuppliers ->
            Listing.enter Source.supplierRow env.scope env.query (again model.suppliers) |> suppliersDid model |> Just

        ShowRfqs ->
            Listing.enter Source.rfqRow env.scope env.query (again model.rfqs) |> rfqsDid model |> Just

        ShowSupplier ->
            Just
                ( { model
                    | supplier = fresh .id env.record model.supplier
                    , supplierTabs =
                        if holds .id env.record model.supplier then
                            model.supplierTabs

                        else
                            Page.Supplier.init
                  }
                , Api.get (env.scope ("suppliers/" ++ env.record)) Source.supplierDecoder (SupplierReply env.record)
                , Stay
                )

        ShowRfq ->
            Just ( { model | rfq = fresh .id env.record model.rfq }, Api.get (env.scope ("rfqs/" ++ env.record)) Source.rfqDecoder (RfqReply env.record), Stay )

        ShowSupplierForm ->
            let
                id =
                    if env.record == "new" then
                        ""

                    else
                        env.record
            in
            -- A form is made once per visit of its address; the timer leaves it alone.
            if Maybe.map .id model.supplierForm == Just id then
                Just ( model, Cmd.none, Stay )

            else
                Page.SupplierForm.init env.scope (key "supplier") id
                    |> (\( form, cmd ) -> Just ( { model | supplierForm = Just form, visits = model.visits + 1 }, Cmd.map SupplierFormMsg cmd, Stay ))

        ShowRfqForm ->
            if model.rfqForm /= Nothing then
                Just ( model, Cmd.none, Stay )

            else
                Page.RfqForm.init env.ctx env.scope (key "rfq") env.query
                    |> (\( form, cmd ) -> Just ( { model | rfqForm = Just form, visits = model.visits + 1 }, Cmd.map RfqFormMsg cmd, Stay ))

        _ ->
            Nothing


queryChanged : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
queryChanged env screen model =
    case screen of
        ShowSuppliers ->
            Listing.enter Source.supplierRow env.scope env.query model.suppliers |> suppliersDid model |> Just

        ShowRfqs ->
            Listing.enter Source.rfqRow env.scope env.query model.rfqs |> rfqsDid model |> Just

        _ ->
            Nothing


suppliersDid : Model -> ( Listing.Model SupplierRow, Cmd (Listing.Msg SupplierRow), Listing.Out ) -> ( Model, Cmd Msg, Out )
suppliersDid model ( list, cmd, out ) =
    ( { model | suppliers = list }, Cmd.map SuppliersMsg cmd, listed out )


rfqsDid : Model -> ( Listing.Model RfqRow, Cmd (Listing.Msg RfqRow), Listing.Out ) -> ( Model, Cmd Msg, Out )
rfqsDid model ( list, cmd, out ) =
    ( { model | rfqs = list }, Cmd.map RfqsMsg cmd, listed out )


listed : Listing.Out -> Out
listed out =
    case out of
        Ok (Just query) ->
            Replace query

        Ok Nothing ->
            Stay

        Err () ->
            SignedOut (Api.problem Remote.unauthorized { code = "unauthenticated", message = "", fields = Dict.empty })


holds : (a -> String) -> String -> Remote a -> Bool
holds idOf id current =
    (Remote.toMaybe current |> Maybe.map idOf) == Just id


fresh : (a -> String) -> String -> Remote a -> Remote a
fresh idOf id current =
    if holds idOf id current then
        Remote.refresh current

    else
        Remote.Loading


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    let
        open kind id =
            Open (Route.href (Route.forRecord env.ctx.user.actor.org kind id))
    in
    case msg of
        SuppliersMsg inner ->
            Listing.update Source.supplierRow env.scope inner model.suppliers |> suppliersDid model

        RfqsMsg inner ->
            Listing.update Source.rfqRow env.scope inner model.rfqs |> rfqsDid model

        SupplierReply id result ->
            answered env id (\remote -> { model | supplier = remote }) model model.supplier result

        RfqReply id result ->
            answered env id (\remote -> { model | rfq = remote }) model model.rfq result

        SupplierMsg inner ->
            Page.Supplier.update inner model.supplierTabs |> (\( tabs, cmd ) -> ( { model | supplierTabs = tabs }, Cmd.map SupplierMsg cmd, Stay ))

        RfqMsg inner ->
            ( { model | rfqPage = Page.Rfq.update inner model.rfqPage }, Cmd.none, Stay )

        SupplierFormMsg inner ->
            case model.supplierForm of
                Just form ->
                    let
                        ( next, cmd, exit ) =
                            Page.SupplierForm.update env.ctx env.scope inner form
                    in
                    ( { model | supplierForm = Just next }
                    , Cmd.map SupplierFormMsg cmd
                    , case exit of
                        Just (Page.SupplierForm.SavedSupplier id) ->
                            open "suppliers" id

                        Just (Page.SupplierForm.Unauthenticated failure) ->
                            SignedOut failure

                        Nothing ->
                            Stay
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )

        RfqFormMsg inner ->
            case model.rfqForm of
                Just form ->
                    let
                        ( next, cmd, exit ) =
                            Page.RfqForm.update env.ctx env.scope inner form
                    in
                    ( { model | rfqForm = Just next }
                    , Cmd.map RfqFormMsg cmd
                    , case exit of
                        Just (Page.RfqForm.SavedRfq id) ->
                            open "rfqs" id

                        Just (Page.RfqForm.Unauthenticated failure) ->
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
    if screen == ShowRfq then
        Remote.toMaybe model.rfq |> Maybe.map (\rfq -> { kind = "rfqs", record = rfq.id, revision = rfq.revision })

    else if screen == ShowSupplier then
        Remote.toMaybe model.supplier |> Maybe.map (\supplier -> { kind = "suppliers", record = supplier.id, revision = supplier.revision })

    else
        Nothing


view : Context -> (Msg -> msg) -> { a | command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool } -> Screen -> Model -> Html msg
view ctx toMsg config screen model =
    case screen of
        ShowSuppliers ->
            Page.Suppliers.view ctx (SuppliersMsg >> toMsg) model.suppliers

        ShowRfqs ->
            Page.Rfqs.view ctx (RfqsMsg >> toMsg) model.rfqs

        ShowSupplier ->
            Page.Supplier.view ctx { toMsg = SupplierMsg >> toMsg, refresh = config.refresh, editor = config.editor } model.supplierTabs model.supplier

        ShowRfq ->
            Page.Rfq.view ctx { toMsg = RfqMsg >> toMsg, command = config.command, refresh = config.refresh, editor = config.editor, blocked = config.blocked } model.rfqPage model.rfq

        ShowSupplierForm ->
            Maybe.map (Page.SupplierForm.view ctx (SupplierFormMsg >> toMsg)) model.supplierForm |> Maybe.withDefault (Html.text "")

        ShowRfqForm ->
            Maybe.map (Page.RfqForm.view ctx (RfqFormMsg >> toMsg)) model.rfqForm |> Maybe.withDefault (Html.text "")

        _ ->
            Html.text ""
