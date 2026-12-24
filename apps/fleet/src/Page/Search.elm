module Page.Search exposing (Model, Msg, enter, failure, init, retry, update, view)

{-| The search page (`/search?q=`): what `/api/search` finds, by kind, each hit a link. The text is
in the address, so a reload and the Back button keep it.
-}

import Api exposing (Failure)
import Api.Search as Search exposing (Hit)
import Context exposing (Context)
import Copy.Palette as Words
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SearchInput as SearchInput
import Klar.Text as Text
import Route


type alias Model =
    { input : SearchInput.State, asked : String, hits : Remote (List Hit) }


type Msg
    = InputMsg SearchInput.Msg
    | Got String (Result Failure (List Hit))
    | Retry


init : Model
init =
    { input = SearchInput.init "search-text", asked = "", hits = Remote.NotAsked }


{-| The page's address says what to look for.
-}
enter : Maybe String -> Model -> ( Model, Cmd Msg )
enter query model =
    let
        text =
            Maybe.withDefault "" query |> String.trim

        input =
            if String.trim (SearchInput.value model.input) == text then
                model.input

            else
                SearchInput.setValue text model.input
    in
    if String.length text < 2 then
        ( { model | input = input, asked = text, hits = Remote.NotAsked }, Cmd.none )

    else
        ask { model | input = input, asked = text }


ask : Model -> ( Model, Cmd Msg )
ask model =
    ( { model | hits = Remote.Loading }, Search.find model.asked (Got model.asked) )


retry : Msg
retry =
    Retry


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        Got _ (Err f) ->
            Just f

        _ ->
            Nothing


{-| The third part is the address to write when the text has settled on something new.
-}
update : Msg -> Model -> ( Model, Cmd Msg, Maybe String )
update msg model =
    case msg of
        InputMsg inner ->
            let
                ( input, cmd ) =
                    SearchInput.update inner model.input

                text =
                    String.trim (SearchInput.committed input)
            in
            ( { model | input = input }
            , Cmd.map InputMsg cmd
            , if text == model.asked || SearchInput.committed input == SearchInput.committed model.input then
                Nothing

              else
                Just (Route.toPath (Route.Search (Just text)))
            )

        Got asked result ->
            if asked == model.asked then
                ( { model | hits = Remote.settle model.hits (Result.mapError Api.failureProblem result) }, Cmd.none, Nothing )

            else
                ( model, Cmd.none, Nothing )

        Retry ->
            ask model |> (\( next, cmd ) -> ( next, cmd, Nothing ))


view : Context -> Model -> Html Msg
view ctx model =
    let
        word =
            Words.word ctx.locale
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view [ PageHeader.title (word "searchTitle") ]
        , SearchInput.view InputMsg [ SearchInput.label (word "searchLabel"), SearchInput.hint (word "searchHint"), SearchInput.settings ctx.settings ] model.input
        , if String.length model.asked < 2 then
            Html.text ""

          else
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.id "search-hits", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ] model.hits (results ctx))
        ]


results : Context -> List Hit -> List (Html Msg)
results ctx hits =
    if List.isEmpty hits then
        [ EmptyState.view [ EmptyState.title (Words.word ctx.locale "noHits"), EmptyState.settings ctx.settings ] ]

    else
        Text.muted (Words.found ctx.locale (List.length hits))
            :: List.filterMap
                (\( kind, title ) ->
                    case List.filter (\hit -> hit.kind == kind) hits of
                        [] ->
                            Nothing

                        some ->
                            Just
                                (ListItem.list [ ListItem.ariaLabel title, ListItem.settings ctx.settings ]
                                    (ListItem.heading title
                                        :: List.map
                                            (\hit ->
                                                ListItem.view
                                                    [ ListItem.href (Route.toPath (Search.path hit))
                                                    , ListItem.secondary (Words.describe ctx.locale hit)
                                                    ]
                                                    hit.title
                                            )
                                            some
                                    )
                                )
                )
                (Words.kinds ctx.locale)
