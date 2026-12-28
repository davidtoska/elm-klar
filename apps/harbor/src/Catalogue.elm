module Catalogue exposing (Env, Model, Msg, Out(..), created, enter, init, isDirty, leave, overlays, queryChanged, target, update, view)

{-| The screens of the catalogue as one nested model of `Desk`: the list of products, a product and its
form (H28), with the dialogs of transfers and reservations on the product (H39).
-}

import Api
import Api.Catalog exposing (Product)
import Api.Records exposing (Action)
import Context exposing (Context)
import Dict
import Html exposing (Html)
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Page.InvoiceParts as Parts
import Page.Product
import Page.ProductForm
import Page.Products
import Route
import Screen exposing (Screen(..))


{-| `visits` counts the product forms opened, for command ids that are never used twice.
-}
type alias Model =
    { products : Page.Products.Model
    , product : Remote Product
    , page : Page.Product.Model
    , form : Maybe Page.ProductForm.Model
    , visits : Int
    }


type Msg
    = ProductsMsg Page.Products.Msg
    | ProductReply String (Result Remote.Problem Product)
    | ProductMsg Page.Product.Msg
    | FormMsg Page.ProductForm.Msg


type Out
    = Stay
    | Open String
    | Replace String
    | SignedOut Remote.Problem


type alias Env =
    { ctx : Context, scope : String -> String, record : String, query : String, locked : Bool }


init : Model
init =
    { products = Page.Products.init, product = Remote.NotAsked, page = Page.Product.init, form = Nothing, visits = 0 }


created : Screen -> Model -> Maybe Action
created screen model =
    if screen == ShowProducts then
        model.products.create

    else
        Nothing


isDirty : Model -> Bool
isDirty model =
    Page.Product.isDirty model.page || (Maybe.map Page.ProductForm.isDirty model.form |> Maybe.withDefault False)


{-| A form that is left is dropped (the guard has asked).
-}
leave : Screen -> Model -> Model
leave screen model =
    { model
        | form =
            if screen == ShowProductForm then
                model.form

            else
                Nothing
        , page =
            if screen == ShowProduct then
                model.page

            else
                Page.Product.reset model.page
    }


enter : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enter env screen model =
    case screen of
        ShowProducts ->
            let
                products =
                    model.products
            in
            -- A visit asks again also when the address is the one the list already shows.
            Page.Products.enter env.scope env.query { products | asked = False } |> productsDid model |> Just

        ShowProduct ->
            let
                same =
                    (Remote.toMaybe model.product |> Maybe.map .id) == Just env.record
            in
            Just
                ( if same then
                    { model | product = Remote.refresh model.product }

                  else
                    { model | product = Remote.Loading, page = Page.Product.reset model.page }
                , load env
                , Stay
                )

        ShowProductForm ->
            let
                id =
                    if env.record == "new" then
                        ""

                    else
                        env.record
            in
            -- The form is made once per visit of its address; the timer leaves it alone.
            if Maybe.map .id model.form == Just id then
                Just ( model, Cmd.none, Stay )

            else
                Page.ProductForm.init env.scope (String.join "-" [ env.ctx.keySeed, "product", String.fromInt model.visits ]) id
                    |> (\( form, cmd ) -> Just ( { model | form = Just form, visits = model.visits + 1 }, Cmd.map FormMsg cmd, Stay ))

        _ ->
            Nothing


load : Env -> Cmd Msg
load env =
    Api.get (env.scope ("products/" ++ env.record)) Api.Catalog.productDecoder (ProductReply env.record)


queryChanged : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
queryChanged env screen model =
    if screen == ShowProducts then
        Page.Products.enter env.scope env.query model.products |> productsDid model |> Just

    else
        Nothing


productsDid : Model -> ( Page.Products.Model, Cmd Page.Products.Msg, Page.Products.Out ) -> ( Model, Cmd Msg, Out )
productsDid model ( products, cmd, out ) =
    ( { model | products = products }
    , Cmd.map ProductsMsg cmd
    , case out of
        Ok (Just query) ->
            Replace query

        Ok Nothing ->
            Stay

        Err () ->
            SignedOut (Api.problem Remote.unauthorized { code = "unauthenticated", message = "", fields = Dict.empty })
    )


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        ProductsMsg inner ->
            Page.Products.update env.scope inner model.products |> productsDid model

        ProductMsg inner ->
            let
                ( page, cmd, out ) =
                    Page.Product.update { scope = env.scope, locale = env.ctx.locale, seed = env.ctx.keySeed } inner model.page

                next =
                    { model | page = page }
            in
            case out of
                Page.Product.Stay ->
                    ( next, Cmd.map ProductMsg cmd, Stay )

                Page.Product.Reload ->
                    ( { next | product = Remote.refresh model.product }, Cmd.batch [ Cmd.map ProductMsg cmd, load env ], Stay )

                Page.Product.SignedOut failure ->
                    ( next, Cmd.map ProductMsg cmd, SignedOut failure )

        ProductReply id result ->
            if id /= env.record then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, SignedOut failure )

                        else
                            ( { model | product = Remote.settle model.product (Err failure) }, Cmd.none, Stay )

                    Ok product ->
                        ( { model | product = Remote.Loaded product }, Cmd.none, Stay )

        FormMsg inner ->
            case model.form of
                Just form ->
                    let
                        ( next, cmd, exit ) =
                            Page.ProductForm.update env.ctx env.scope inner form
                    in
                    ( { model | form = Just next }
                    , Cmd.map FormMsg cmd
                    , case exit of
                        Just (Page.ProductForm.SavedProduct id) ->
                            Open (Route.href (Route.forRecord env.ctx.user.actor.org "products" id))

                        Just (Page.ProductForm.Unauthenticated failure) ->
                            SignedOut failure

                        Nothing ->
                            Stay
                    )

                Nothing ->
                    ( model, Cmd.none, Stay )


{-| The record a business action is about on this screen.
-}
target : Screen -> Model -> Maybe { kind : String, record : String, revision : Int }
target screen model =
    if screen == ShowProduct then
        Remote.toMaybe model.product |> Maybe.map (\product -> { kind = "products", record = product.id, revision = product.revision })

    else
        Nothing


overlays : Context -> Screen -> Model -> List (Overlay.Overlay Msg)
overlays ctx screen model =
    if screen == ShowProduct then
        Page.Product.overlays ctx model.page |> List.map (Overlay.map ProductMsg)

    else
        []


view : Context -> (Msg -> msg) -> Parts.Config msg -> (String -> String) -> Screen -> Model -> Html msg
view ctx toMsg config scope screen model =
    case screen of
        ShowProducts ->
            Page.Products.view ctx (ProductsMsg >> toMsg) scope model.products

        ShowProduct ->
            Page.Product.view ctx { toMsg = ProductMsg >> toMsg, command = config.command, refresh = config.refresh, editor = config.editor, blocked = config.blocked } model.page model.product

        ShowProductForm ->
            Maybe.map (Page.ProductForm.view ctx (FormMsg >> toMsg)) model.form |> Maybe.withDefault (Html.text "")

        _ ->
            Html.text ""
