module Page.Search exposing (Model, Msg, enter, init, update, view)

{-| The search results (screen 29): `/search?q=text`. One list of what `GET /api/search` finds, a
row opens its record. The text lives in the address, so a reload and the palette's "all results"
item land here with the same answer.
-}

import Api
import Api.Shell as Shell exposing (Hit)
import Context exposing (Context)
import Copy
import Copy.Frame as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.TextInput as TextInput
import Route
import Ui exposing (Effect(..))
import Url


type alias Model =
    { asked : String
    , input : String
    , hits : Remote (List Hit)
    }


type Msg
    = Typed String
    | Submit
    | Got String (Result Api.Failure (List Hit))
    | Retry


init : Model
init =
    { asked = "", input = "", hits = Remote.NotAsked }


{-| The page's own query (`q=...`) is read, and the answer asked for.
-}
enter : String -> Model -> ( Model, Cmd Msg )
enter query model =
    let
        text =
            textOf query
    in
    ( { model | asked = text, input = text, hits = askedState text model.hits }, ask text )


askedState : String -> Remote (List Hit) -> Remote (List Hit)
askedState text old =
    if String.length text < 2 then
        Remote.NotAsked

    else
        Remote.refresh old


ask : String -> Cmd Msg
ask text =
    if String.length text < 2 then
        Cmd.none

    else
        Ui.get ("/api/search?q=" ++ Url.percentEncode text) Shell.hitsDecoder (Got text)


textOf : String -> String
textOf query =
    query
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    "q" :: rest ->
                        String.join "=" rest |> String.replace "+" " " |> Url.percentDecode

                    _ ->
                        Nothing
            )
        |> List.head
        |> Maybe.withDefault ""
        |> String.trim


update : Msg -> Model -> ( Model, Cmd Msg, Effect )
update msg model =
    case msg of
        Typed text ->
            ( { model | input = text }, Cmd.none, NoEffect )

        Submit ->
            ( model, Cmd.none, GoTo (Route.href Route.Search ++ "?q=" ++ Url.percentEncode (String.trim model.input)) )

        Retry ->
            ( { model | hits = Remote.refresh model.hits }, ask model.asked, NoEffect )

        Got text result ->
            if text /= model.asked then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( hits, effect ) =
                        Ui.settle model.hits result
                in
                ( { model | hits = hits }, Cmd.none, effect )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader settings { title = T.searchPage locale, subtitle = T.searchIntro locale, back = Nothing, actions = [], badges = [] }
        , Layout.row [ Layout.gap 2 ]
            [ TextInput.view
                [ TextInput.id "search-page-text"
                , TextInput.label (T.searchPage locale)
                , TextInput.value model.input
                , TextInput.onInput Typed
                , TextInput.onEnter Submit
                , TextInput.settings settings
                ]
            , Button.view [ Button.primary, Button.id "search-page-go", Button.onClick Submit, Button.settings settings ] (T.searchPage locale)
            ]
        , if String.length model.asked < 2 then
            EmptyState.view [ EmptyState.icon Icon.search, EmptyState.title (T.searchHint locale), EmptyState.settings settings ]

          else
            Html.div []
                (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.loadingLabel (Copy.loading locale), RemoteView.settings settings ]
                    model.hits
                    (\hits ->
                        if List.isEmpty hits then
                            [ EmptyState.view [ EmptyState.icon Icon.search, EmptyState.title (T.searchEmpty locale model.asked), EmptyState.settings settings ] ]

                        else
                            [ ListItem.list [ ListItem.ariaLabel (T.searchPage locale) ] (List.map (row locale) hits) ]
                    )
                )
        ]


row : Locale -> Hit -> Html msg
row locale hit =
    ListItem.view
        [ ListItem.secondary (Locale.pick locale { nb = hit.subtitleNb, en = hit.subtitle })
        , ListItem.meta (T.kindLabel locale hit.kind)
        , ListItem.href (Route.href (Shell.hitRoute hit))
        ]
        hit.title
