module Page.Blocks.ErrorPages exposing (Model, Msg, init, update, view)

{-| The pages for an address that leads nowhere (404), a failure on the server
(500) and planned maintenance (503), each with a way on. The texts and icons are
built in and follow the language of the settings.
-}

import Html exposing (Html)
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.SegmentedControl as SegmentedControl
import Klar.Settings exposing (Settings)
import Klar.StatusPage as StatusPage
import Process
import Task


type Page
    = NotFound
    | ServerError
    | Maintenance


type alias Model =
    { page : Page
    , retrying : Bool
    }


init : Model
init =
    { page = NotFound, retrying = False }


type Msg
    = Show Page
    | Retry
    | RetryFailed


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Show page ->
            ( { model | page = page, retrying = False }, Cmd.none )

        Retry ->
            ( { model | retrying = True }, retry )

        RetryFailed ->
            ( { model | retrying = False }, Cmd.none )


{-| Stands in for asking the server again. Here it is still down.
-}
retry : Cmd Msg
retry =
    Process.sleep 1200 |> Task.perform (\_ -> RetryFailed)


view : Settings -> Model -> Html Msg
view settings model =
    Layout.stack [ Layout.gap 4 ]
        [ SegmentedControl.view
            [ SegmentedControl.label "Error page"
            , SegmentedControl.options
                [ SegmentedControl.option NotFound "404 Not found"
                , SegmentedControl.option ServerError "500 Server error"
                , SegmentedControl.option Maintenance "503 Maintenance"
                ]
            , SegmentedControl.selected model.page
            , SegmentedControl.onChange Show
            ]
        , viewPage settings model
        ]


viewPage : Settings -> Model -> Html Msg
viewPage settings model =
    case model.page of
        NotFound ->
            StatusPage.view
                [ StatusPage.headingLevel 3
                , StatusPage.actions
                    [ Button.view [ Button.primary, Button.href (Link.internal "#/") ] "Go to the dashboard"
                    , Button.view [ Button.href (Link.internal "#/blocks/faq-contact") ] "Contact support"
                    ]
                , StatusPage.settings settings
                ]
                StatusPage.pageNotFound

        ServerError ->
            StatusPage.view
                [ StatusPage.headingLevel 3
                , StatusPage.onRetry Retry
                , StatusPage.retrying model.retrying
                , StatusPage.reference "req-7f3a-91c2"
                , StatusPage.actions [ Button.view [ Button.href (Link.internal "#/") ] "Go to the dashboard" ]
                , StatusPage.settings settings
                ]
                StatusPage.server

        Maintenance ->
            StatusPage.view
                [ StatusPage.headingLevel 3
                , StatusPage.onRetry Retry
                , StatusPage.retrying model.retrying
                , StatusPage.settings settings
                ]
                StatusPage.maintenance
