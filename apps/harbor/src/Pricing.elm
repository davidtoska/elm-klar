module Pricing exposing (Env, Model, Msg, Out(..), enter, init, isDirty, leave, overlays, target, update, view)

{-| The screens of the price lists (H37) as one nested model of `Desk`: a list, a price
change and the price import (H42).
-}

import Api exposing (Failure)
import Api.Pricing as Source exposing (PriceChange, PriceList)
import Command
import Context exposing (Context)
import Html exposing (Html)
import Klar.Locale as Locale
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Page.ImportPrices
import Page.PriceChange
import Page.PriceList
import Route
import Screen exposing (Screen(..))


type alias Model =
    { list : Remote PriceList, listPage : Page.PriceList.Model, change : Remote PriceChange, changePage : Page.PriceChange.Model, imports : Maybe Page.ImportPrices.Model, visits : Int }


type Msg
    = ListReply String (Result Failure PriceList)
    | ListMsg Page.PriceList.Msg
    | ChangeReply String (Result Failure PriceChange)
    | ChangeMsg Page.PriceChange.Msg
    | ImportMsg Page.ImportPrices.Msg


type Out
    = Stay
    | Open String
    | SignedOut Failure


type alias Env =
    { ctx : Context, scope : String -> String, record : String, query : String, locked : Bool }


init : Model
init =
    { list = Remote.NotAsked, listPage = Page.PriceList.init, change = Remote.NotAsked, changePage = Page.PriceChange.init, imports = Nothing, visits = 0 }


{-| Typed prices, whatever the language: a text the English rules refuse is typed too.
-}
isDirty : Model -> Bool
isDirty model =
    (Maybe.map Page.ImportPrices.isDirty model.imports |> Maybe.withDefault False)
        || (Remote.toMaybe model.change |> Maybe.map (\change -> Page.PriceChange.isDirty change Locale.en model.changePage) |> Maybe.withDefault False)


{-| Typed prices are dropped when the page is left (the guard has asked).
-}
leave : Screen -> Model -> Model
leave screen model =
    { model
        | changePage =
            if screen == ShowPriceChange then
                model.changePage

            else
                Page.PriceChange.leave model.changePage
        , imports =
            if screen == ShowImportPrices then
                model.imports

            else
                Nothing
    }


enter : Env -> Screen -> Model -> Maybe ( Model, Cmd Msg, Out )
enter env screen model =
    case screen of
        ShowPriceList ->
            Just
                ( { model | list = fresh env.record model.list, listPage = Page.PriceList.enter env.record model.listPage }
                , Source.answer env.scope "price-lists" env.record Source.listDecoder (ListReply env.record)
                , Stay
                )

        ShowPriceChange ->
            Just ( { model | change = fresh env.record model.change }, askChange env, Stay )

        ShowImportPrices ->
            -- A form is made once per visit of its address; the timer leaves it alone.
            Just
                (if model.imports /= Nothing then
                    ( model, Cmd.none, Stay )

                 else
                    ( { model | imports = Just (Page.ImportPrices.init (String.join "-" [ env.ctx.keySeed, "import", String.fromInt model.visits ])), visits = model.visits + 1 }, Cmd.none, Stay )
                )

        _ ->
            Nothing


askChange : Env -> Cmd Msg
askChange env =
    Source.answer env.scope "price-changes" env.record Source.changeDecoder (ChangeReply env.record)


fresh : String -> Remote { a | id : String } -> Remote { a | id : String }
fresh id current =
    if (Remote.toMaybe current |> Maybe.map .id) == Just id then
        Remote.refresh current

    else
        Remote.Loading


pageEnv : Env -> Page.PriceChange.Env
pageEnv env =
    { scope = env.scope, keySeed = env.ctx.keySeed ++ "-" ++ env.record }


signedOut : Failure -> Out
signedOut failure =
    if failure.status == 401 then
        SignedOut failure

    else
        Stay


update : Env -> Msg -> Model -> ( Model, Cmd Msg, Out )
update env msg model =
    case msg of
        ListReply id result ->
            if id /= env.record then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Ok list ->
                        Page.PriceList.loaded env.scope list model.listPage
                            |> (\( page, cmd ) -> ( { model | list = Remote.Loaded list, listPage = page }, Cmd.map ListMsg cmd, Stay ))

                    Err failure ->
                        ( { model | list = Remote.settle model.list (Err (Api.failureProblem failure)) }, Cmd.none, signedOut failure )

        ListMsg inner ->
            Page.PriceList.update env.scope inner model.listPage
                |> (\( page, cmd, failed ) -> ( { model | listPage = page }, Cmd.map ListMsg cmd, failed |> Maybe.map SignedOut |> Maybe.withDefault Stay ))

        ChangeReply id result ->
            if id /= env.record then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Ok change ->
                        Page.PriceChange.loaded (pageEnv env) change model.changePage
                            |> (\( page, cmd ) -> ( { model | change = Remote.Loaded change, changePage = page }, Cmd.map ChangeMsg cmd, Stay ))

                    Err failure ->
                        ( { model | change = Remote.settle model.change (Err (Api.failureProblem failure)) }, Cmd.none, signedOut failure )

        ImportMsg inner ->
            case model.imports of
                Nothing ->
                    ( model, Cmd.none, Stay )

                Just page ->
                    let
                        ( next, cmd, exit ) =
                            Page.ImportPrices.update env.ctx env.scope inner page
                    in
                    ( { model | imports = Just next }
                    , Cmd.map ImportMsg cmd
                    , case exit of
                        Just (Page.ImportPrices.Done id) ->
                            Open (Route.href (Route.forRecord env.ctx.user.actor.org "imports" id))

                        Just (Page.ImportPrices.Unauthenticated failure) ->
                            SignedOut failure

                        Nothing ->
                            Stay
                    )

        ChangeMsg inner ->
            case Remote.toMaybe model.change of
                Nothing ->
                    ( model, Cmd.none, Stay )

                Just change ->
                    let
                        ( page, cmd, out ) =
                            Page.PriceChange.update env.ctx (pageEnv env) change inner model.changePage

                        next =
                            { model | changePage = page }
                    in
                    case out of
                        Page.PriceChange.Stay ->
                            ( next, Cmd.map ChangeMsg cmd, Stay )

                        Page.PriceChange.Reload ->
                            ( { next | change = Remote.refresh next.change }, Cmd.batch [ Cmd.map ChangeMsg cmd, askChange env ], Stay )

                        Page.PriceChange.SignedOut failure ->
                            ( next, Cmd.map ChangeMsg cmd, SignedOut failure )


{-| The record a business action is about on this screen.
-}
target : Screen -> Model -> Maybe { kind : String, record : String, revision : Int }
target screen model =
    case screen of
        ShowPriceList ->
            Remote.toMaybe model.list |> Maybe.map (\l -> { kind = "price-lists", record = l.id, revision = l.revision })

        ShowPriceChange ->
            Remote.toMaybe model.change |> Maybe.map (\c -> { kind = "price-changes", record = c.id, revision = c.revision })

        _ ->
            Nothing


overlays : Context -> Model -> List (Overlay.Overlay Msg)
overlays ctx model =
    Page.PriceChange.overlays ctx model.change model.changePage |> List.map (Overlay.map ChangeMsg)


view : Context -> (Msg -> msg) -> { a | command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool } -> Screen -> Model -> Html msg
view ctx toMsg config screen model =
    if screen == ShowPriceList then
        Page.PriceList.view ctx { toMsg = ListMsg >> toMsg, command = config.command, refresh = config.refresh, editor = config.editor, blocked = config.blocked } model.listPage model.list

    else if screen == ShowImportPrices then
        model.imports |> Maybe.map (Page.ImportPrices.view ctx (ImportMsg >> toMsg)) |> Maybe.withDefault (Html.text "")

    else
        Page.PriceChange.view ctx { toMsg = ChangeMsg >> toMsg, command = config.command, refresh = config.refresh, editor = config.editor, blocked = config.blocked } model.changePage model.change
