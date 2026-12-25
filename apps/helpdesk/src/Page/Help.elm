module Page.Help exposing (Msg, State, init, open, title, update, view)

{-| The public page of a published article (`/help/<token>`): what the link in a reply opens for
the customer. Like the survey it has no shell and no session, and it is in the article's own
language.
-}

import Api
import Api.Kb as Kb
import Copy
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Klar.Text as Text
import Route


type alias State =
    { token : String, article : Remote Kb.Public }


type Msg
    = Got String (Result Api.Failure Kb.Public)
    | Retry


init : State
init =
    { token = "", article = Remote.NotAsked }


open : Locale -> String -> State -> ( State, Cmd Msg )
open l token state =
    if token == state.token then
        ( state, Cmd.none )

    else
        ( { token = token, article = Remote.Loading }, fetch l token )


fetch : Locale -> String -> Cmd Msg
fetch l token =
    Api.get l (Kb.publicUrl token) Kb.public (Got token)


update : Locale -> Msg -> State -> ( State, Cmd Msg )
update l msg state =
    case msg of
        Got token result ->
            if token == state.token then
                ( { state | article = Remote.settle state.article (Result.mapError .problem result) }, Cmd.none )

            else
                ( state, Cmd.none )

        Retry ->
            ( { state | article = Remote.refresh state.article }, fetch l state.token )


{-| The language of the page: the article's, or the browser's while it is not here.
-}
language : Settings -> State -> Locale
language settings state =
    Remote.toMaybe state.article |> Maybe.map .language |> Maybe.withDefault (Settings.locale settings)


{-| The title of the document: the article's, when it is here.
-}
title : Settings -> State -> String
title settings state =
    Remote.toMaybe state.article |> Maybe.map .title |> Maybe.withDefault (Route.title (language settings state) (Route.Help ""))


view : Settings -> State -> Html Msg
view outer state =
    let
        l =
            language outer state

        settings =
            Settings.withLocale l outer

        loaded article =
            [ Text.headingAt 1 article.title
            , Markdown.view [ Markdown.settings settings ] article.body
            ]
    in
    Layout.container [ Layout.maxWidth 720, Layout.padding 6 ]
        [ Layout.stack [ Layout.gap 5, Layout.id "help-article" ]
            (Text.muted (Copy.p l "Hjelpeartikkel" "Help article")
                :: (case state.article of
                        Remote.Failed problem ->
                            [ StatusPage.view [ StatusPage.onRetry Retry, StatusPage.settings settings ] (StatusPage.fromProblem problem) ]

                        Remote.Loaded article ->
                            loaded article

                        _ ->
                            Text.headingAt 1 (Route.title l (Route.Help ""))
                                :: RemoteView.view [ RemoteView.id "help-region", RemoteView.settings settings ] state.article loaded
                   )
            )
        ]
