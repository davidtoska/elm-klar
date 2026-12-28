module Page.Search exposing (Model, Msg, enter, init, update, view)

{-| `/search?q=`: the same search as the palette, on a page that can be linked to. Results by
kind; an exact hit (slug, organisation number, email) is marked and first. The address carries
the text, so Back and a shared link work.
-}

import Api.Search as Search
import Context exposing (Context, Out(..))
import Copy.Shell as Texts
import Html exposing (Html)
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Route
import Ui
import Url


type alias Model =
    { text : String
    , asked : String
    , hits : Remote Search.Answer
    }


type Msg
    = Typed String
    | Submit
    | Got String (Result Remote.Problem Search.Answer)
    | Retry


init : Model
init =
    { text = "", asked = "", hits = Remote.NotAsked }


{-| The text of the address (`q=`) is what is searched.
-}
queryText : String -> String
queryText query =
    query
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    [ "q", value ] ->
                        Url.percentDecode (String.replace "+" " " value)

                    _ ->
                        Nothing
            )
        |> List.head
        |> Maybe.withDefault ""


enter : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
enter context query model =
    let
        text =
            queryText query
    in
    if text == model.asked then
        ( model, Cmd.none, [] )

    else
        ask context text { model | text = text }


ask : Context -> String -> Model -> ( Model, Cmd Msg, List Out )
ask context text model =
    if String.length (String.trim text) < 2 then
        ( { model | asked = text, hits = Remote.NotAsked }, Cmd.none, [] )

    else
        ( { model | asked = text, hits = Remote.Loading }
        , Search.request (Settings.locale context.settings) (String.trim text) (Got text)
        , []
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update context msg model =
    case msg of
        Typed text ->
            ( { model | text = text }, Cmd.none, [] )

        Submit ->
            ( model, Cmd.none, [ Go (Route.href Route.Search ++ "?q=" ++ Url.percentEncode (String.trim model.text)) ] )

        Retry ->
            ask context model.asked model

        Got asked result ->
            if asked /= model.asked then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok answer ->
                        ( { model | hits = Remote.Loaded answer }, Cmd.none, [] )

                    Err failure ->
                        if KlarApi.sessionEnded failure then
                            ( model, Cmd.none, [ SessionEnded ] )

                        else
                            ( { model | hits = Remote.fromResult (Err failure) }, Cmd.none, [] )


view : Context -> Model -> { header : Html Msg, body : Html Msg }
view context model =
    let
        locale =
            Settings.locale context.settings

        group answer kind =
            case List.filter (\hit -> hit.kind == kind) answer.hits of
                [] ->
                    []

                shown ->
                    [ Layout.stack [ Layout.gap 2 ]
                        [ ListItem.heading (Texts.hitsOfKind locale kind (List.member kind answer.more) (List.length shown))
                        , ListItem.list [ ListItem.ariaLabel (Texts.hitKind locale kind) ] (List.map row shown)
                        ]
                    ]

        row hit =
            ListItem.view
                [ ListItem.href (Search.hitHref hit)
                , ListItem.secondary hit.description
                , ListItem.icon
                    (if hit.kind == "member" then
                        Icon.user

                     else
                        Icon.building
                    )
                ]
                hit.label

        results answer =
            if List.isEmpty answer.hits then
                []

            else
                List.concatMap (group answer) [ "tenant", "member", "apiKey", "apiRequest", "delivery", "tenantDelivery", "webhookEndpoint", "invoice", "tenantInvoice" ]
    in
    { header = Ui.pageHeader { title = Texts.searchTitle locale, subtitle = Texts.searchIntro locale, actions = [] }
    , body =
        Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 2, Layout.wrap ]
                [ TextInput.view
                    [ TextInput.id "search-text"
                    , TextInput.label (Texts.searchLabel locale)
                    , TextInput.labelHidden
                    , TextInput.search
                    , TextInput.placeholder (Texts.searchPlaceholder locale)
                    , TextInput.prefixIcon Icon.search
                    , TextInput.value model.text
                    , TextInput.onInput Typed
                    , TextInput.onEnter Submit
                    , TextInput.autofocus
                    , TextInput.settings context.settings
                    ]
                , Button.view [ Button.primary, Button.id "search-go", Button.onClick Submit, Button.settings context.settings ] (Texts.searchButton locale)
                ]
            , if String.length (String.trim model.asked) < 2 then
                Text.paragraph (Texts.searchShort locale)

              else
                Layout.stack [ Layout.gap 4 ]
                    (RemoteView.view
                        [ RemoteView.onRetry Retry
                        , RemoteView.id "search-results"
                        , RemoteView.emptyState [ EmptyState.title (Texts.searchEmptyTitle locale), EmptyState.description (Texts.searchEmptyText locale) ]
                        , RemoteView.settings context.settings
                        ]
                        model.hits
                        results
                    )
            ]
    }
