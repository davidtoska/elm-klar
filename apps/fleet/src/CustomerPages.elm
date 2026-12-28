module CustomerPages exposing (Env, Model, Msg, Step, dirty, enter, init, isOfRoute, overlays, refreshList, reloadDetail, update, view)

{-| The customer screens as Main sees them (plan screens 7-9): the list, one customer and the
form. Main holds one `Model`, hands it an `Env` and takes back a `Step`: the new model, what a
list asks of Main (`Lists.Out`), and an address to go to after a save.
-}

import Api.Customers as Customers
import Context exposing (Context)
import Copy.Customers as Words
import Html exposing (Html)
import Kinds
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Lists
import Page.Customer as Customer
import Page.CustomerForm as CustomerForm
import Page.Customers as Customers_
import Page.NotFound as NotFound
import Route exposing (Route)


type alias Model =
    { list : Lists.Page Customers.Row
    , detail : Maybe Customer.Model
    , form : Maybe CustomerForm.Model
    , flash : Maybe String
    }


type Msg
    = ListMsg (Lists.Msg Customers.Row)
    | DetailMsg Customer.Msg
    | FormMsg CustomerForm.Msg


{-| The live feed named customers: the list asks again and keeps its rows on screen.
-}
refreshList : Msg
refreshList =
    ListMsg Lists.Refresh


{-| The live feed named this customer or its orders.
-}
reloadDetail : Msg
reloadDetail =
    DetailMsg Customer.reload


{-| The seed of the idempotency keys and where the list's address stands.
-}
type alias Env =
    { seed : String, place : Lists.Place }


type alias Step =
    { model : Model, cmd : Cmd Msg, out : Lists.Out, go : Maybe String, expired : Maybe Remote.Problem }


init : Model
init =
    { list = Lists.init Kinds.customers, detail = Nothing, form = Nothing, flash = Nothing }


idle : Env -> Model -> Cmd Msg -> Step
idle env model cmd =
    { model = model, cmd = cmd, out = { query = env.place.query, address = Nothing, expired = Nothing }, go = Nothing, expired = Nothing }


{-| Whether the form on the open address, or in a drawer of it, has unsaved changes.
-}
dirty : Route -> Model -> Bool
dirty route model =
    let
        of_ isDirty =
            Maybe.map isDirty >> Maybe.withDefault False
    in
    case route of
        Route.CustomerShow _ ->
            of_ Customer.dirty model.detail

        Route.CustomerNew ->
            of_ CustomerForm.dirty model.form

        Route.CustomerEdit _ ->
            of_ CustomerForm.dirty model.form

        _ ->
            False


enter : Env -> Route -> Model -> Step
enter env route model =
    case route of
        Route.Customers ->
            let
                ( list, cmd, out ) =
                    Lists.enter Kinds.customers env.place model.list
            in
            { model = { model | list = list }, cmd = Cmd.map ListMsg cmd, out = out, go = Nothing, expired = Nothing }

        Route.CustomerShow id ->
            let
                ( page, cmd ) =
                    Customer.open env.seed model.flash id
            in
            idle env { model | detail = Just page, flash = Nothing } (Cmd.map DetailMsg cmd)

        Route.CustomerNew ->
            openForm env CustomerForm.Create model

        Route.CustomerEdit id ->
            openForm env (CustomerForm.Edit id) model

        _ ->
            idle env model Cmd.none


openForm : Env -> CustomerForm.Mode -> Model -> Step
openForm env mode model =
    let
        ( page, cmd ) =
            CustomerForm.init env.seed mode
    in
    idle env { model | form = Just page } (Cmd.map FormMsg cmd)


update : Env -> Context -> Msg -> Model -> Step
update env ctx msg model =
    case msg of
        ListMsg inner ->
            let
                ( list, cmd, out ) =
                    Lists.update Kinds.customers env.place inner model.list
            in
            { model = { model | list = list }, cmd = Cmd.map ListMsg cmd, out = out, go = Nothing, expired = Nothing }

        DetailMsg inner ->
            case model.detail of
                Just page ->
                    let
                        ( next, cmd ) =
                            Customer.update ctx inner page

                        step =
                            idle env { model | detail = Just next } (Cmd.map DetailMsg cmd)
                    in
                    { step | expired = Customer.failure inner, go = Customer.goTo inner page }

                Nothing ->
                    idle env model Cmd.none

        FormMsg inner ->
            case model.form of
                Just page ->
                    let
                        ( next, cmd ) =
                            CustomerForm.update ctx inner page

                        step =
                            idle env { model | form = Just next } (Cmd.map FormMsg cmd)

                        saved =
                            CustomerForm.saved inner
                    in
                    { step
                        | expired = CustomerForm.failure inner
                        , go = Maybe.map (\d -> "/customers/" ++ String.fromInt d.row.id) saved
                        , model =
                            case saved of
                                Just d ->
                                    { model
                                        | form = Just next
                                        , flash =
                                            Just
                                                (if d.row.version == 1 then
                                                    Words.created ctx.locale d.row.name

                                                 else
                                                    Words.saved ctx.locale d.row.name
                                                )
                                    }

                                Nothing ->
                                    step.model
                    }

                Nothing ->
                    idle env model Cmd.none


{-| Whether a message belongs to the page of one route: every visit opens a new one.
-}
isOfRoute : Msg -> Bool
isOfRoute msg =
    case msg of
        ListMsg _ ->
            False

        _ ->
            True


overlays : Context -> Route -> Model -> List (Overlay.Overlay Msg)
overlays ctx route model =
    case ( route, model.detail ) of
        ( Route.CustomerShow _, Just page ) ->
            List.map (Overlay.map DetailMsg) (Customer.overlays ctx page)

        _ ->
            []


view : Context -> List String -> Route -> Model -> Html Msg
view ctx permissions route model =
    case ( route, model.detail, model.form ) of
        ( Route.CustomerShow _, Just page, _ ) ->
            Customer.view ctx permissions page |> Html.map DetailMsg

        ( Route.CustomerNew, _, Just page ) ->
            CustomerForm.view ctx page |> Html.map FormMsg

        ( Route.CustomerEdit _, _, Just page ) ->
            CustomerForm.view ctx page |> Html.map FormMsg

        ( Route.Customers, _, _ ) ->
            Customers_.view { context = ctx, page = model.list, toMsg = ListMsg, canWrite = List.member "customer.write" permissions }

        _ ->
            NotFound.view ctx
