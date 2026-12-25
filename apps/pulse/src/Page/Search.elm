module Page.Search exposing (Model, Msg, init, update, urlChanged, view)

{-| `/search?q=`: the page behind the palette. Services, incidents and alert rules, ten each, only what the role may read.
-}

import Api exposing (Failure)
import Api.Search as Search exposing (Answer, Hit)
import Context exposing (Context, Out(..))
import Copy.Search as Copy
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Route
import Url
import Url.Builder


type alias Model =
    { query : String
    , answer : Remote Answer
    }


type Msg
    = Typed String
    | Got String (Result Failure Answer)
    | Clear
    | Retry


init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    ask ctx (fromQuery query) [] { query = "", answer = Remote.NotAsked }


urlChanged : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
urlChanged ctx query model =
    if fromQuery query == model.query then
        ( model, Cmd.none, [] )

    else
        ask ctx (fromQuery query) [] model


fromQuery : String -> String
fromQuery query =
    String.split "&" query
        |> List.filterMap
            (\part ->
                case String.split "=" part of
                    [ "q", value ] ->
                        Url.percentDecode (String.replace "+" " " value)

                    _ ->
                        Nothing
            )
        |> List.head
        |> Maybe.withDefault ""


ask : Context -> String -> List Out -> Model -> ( Model, Cmd Msg, List Out )
ask ctx text outs model =
    if String.isEmpty (String.trim text) then
        ( { model | query = text, answer = Remote.NotAsked }, Cmd.none, outs )

    else
        ( { model | query = text, answer = Remote.refresh model.answer }, Search.request (Settings.locale ctx.settings) text (Got text), outs )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        Typed text ->
            ask ctx text [ Replace (Route.href Route.Search ++ Url.Builder.toQuery [ Url.Builder.string "q" text ]) ] model

        Clear ->
            ask ctx "" [ Replace (Route.href Route.Search) ] model

        Retry ->
            ask ctx model.query [] model

        Got asked result ->
            if asked /= model.query then
                ( model, Cmd.none, [] )

            else
                case result of
                    Err failure ->
                        if Api.endsSession failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            -- the old hits stay on screen with the failure (plan section 7: offline keeps old data)
                            ( { model | answer = Remote.settle model.answer (Err (Api.toProblem failure)) }, Cmd.none, [] )

                    Ok answer ->
                        ( { model | answer = Remote.settle model.answer (Ok answer) }, Cmd.none, [] )


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List a }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header = PageHeader.view [ PageHeader.title (Copy.title l) ]
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ TextInput.view
                [ TextInput.id "search-query"
                , TextInput.label (Copy.field l)
                , TextInput.hint (Copy.hint l)
                , TextInput.search
                , TextInput.clearable
                , TextInput.prefixIcon Icon.search
                , TextInput.value model.query
                , TextInput.onInput Typed
                , TextInput.settings ctx.settings
                ]
            , Alert.stale [ Alert.settings ctx.settings ] Retry (Remote.staleIn (Copy.title l) model.answer)
            , results ctx model
            ]
    , overlays = []
    }


results : Context -> Model -> Html Msg
results ctx model =
    let
        l =
            Settings.locale ctx.settings

        sections answer =
            [ ( Copy.services l, "search-services", answer.services )
            , ( Copy.incidents l, "search-incidents", answer.incidents )
            , ( Route.title l Route.Postmortems, "search-postmortems", answer.postmortems )
            , ( Copy.rules l, "search-rules", answer.rules )
            ]
                |> List.filterMap (\( title, id, hits ) -> Maybe.map (\list -> ( title, id, list )) hits)
                |> List.filter (\( _, _, hits ) -> not (List.isEmpty hits))

        empty =
            EmptyState.view
                [ EmptyState.title (Copy.emptyTitle l model.query)
                , EmptyState.description (Copy.emptyBody l)
                , EmptyState.actions [ Button.view [ Button.id "search-clear", Button.onClick Clear, Button.settings ctx.settings ] (Copy.clear l) ]
                , EmptyState.settings ctx.settings
                ]
    in
    case Remote.toMaybe model.answer of
        Just answer ->
            case sections answer of
                [] ->
                    empty

                shown ->
                    Layout.stack [ Layout.gap 4 ] (List.map (section ctx model.query) shown)

        Nothing ->
            if Remote.isNotAsked model.answer then
                Html.text ""

            else
                ListItem.viewRemote [ ListItem.ariaLabel (Copy.title l), ListItem.onRetry Retry, ListItem.settings ctx.settings ] (Remote.map (\_ -> []) model.answer)


section : Context -> String -> ( String, String, List Hit ) -> Html Msg
section ctx query ( title, id, hits ) =
    Card.view [ Card.title title, Card.headingLevel 2 ]
        [ ListItem.list [ ListItem.ariaLabel title, ListItem.listId id, ListItem.settings ctx.settings ]
            (List.map
                (\hit ->
                    ListItem.view [ ListItem.secondary (Search.hitDetail (Settings.locale ctx.settings) hit), ListItem.highlight query, ListItem.href (Route.href (Search.hitRoute hit)) ] hit.title
                )
                hits
            )
        ]
