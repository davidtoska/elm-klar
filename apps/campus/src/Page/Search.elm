module Page.Search exposing (Model, Msg, enter, groupName, init, items, update, view)

{-| The search page: one box over `/api/search`, the hits grouped by kind. What a person may find is
the server's decision (a teacher gets no guardians). The text is kept in the address
(`/search?q=sol`); the server needs 2 to 100 characters.
-}

import Api
import Api.Catalogue exposing (SearchGroup, SearchHit)
import Context exposing (Context)
import Html exposing (Html)
import Html.Attributes
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings
import Klar.Text as Text
import Klar.TextInput as TextInput
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))
import Url
import Url.Builder


type alias Model =
    { input : String
    , asked : String
    , groups : Remote (List SearchGroup)
    }


type Msg
    = Typed String
    | Submit
    | Got String (Result Api.Failure (List SearchGroup))
    | Retry


init : Model
init =
    { input = "", asked = "", groups = Remote.NotAsked }


{-| The query of the address was entered or changed: put the page where it says.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg )
enter context query model =
    let
        wanted =
            queryText query
    in
    if wanted == model.asked && model.groups /= Remote.NotAsked then
        ( { model | input = wanted }, Cmd.none )

    else
        ask context wanted { model | input = wanted }


queryText : String -> String
queryText query =
    query
        |> String.split "&"
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    "q" :: rest ->
                        Url.percentDecode (String.replace "+" " " (String.join "=" rest))

                    _ ->
                        Nothing
            )
        |> List.head
        |> Maybe.withDefault ""


valid : String -> Bool
valid q =
    let
        n =
            String.length (String.trim q)
    in
    n >= 2 && n <= 100


ask : Context -> String -> Model -> ( Model, Cmd Msg )
ask context q model =
    if valid q then
        ( { model | asked = q, groups = Remote.refresh model.groups |> loadingIfEmpty }
        , Ui.get context.settings (Url.Builder.absolute [ "api", "search" ] [ Url.Builder.string "q" (String.trim q) ]) Api.Catalogue.searchDecoder (Got q)
        )

    else
        ( { model | asked = q, groups = Remote.NotAsked }, Cmd.none )


loadingIfEmpty : Remote a -> Remote a
loadingIfEmpty remote =
    case remote of
        Remote.NotAsked ->
            Remote.Loading

        other ->
            other


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Typed typed ->
            ( { model | input = typed }, Cmd.none, NoEffect )

        Submit ->
            if model.input == model.asked && model.groups /= Remote.NotAsked then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( next, cmd ) =
                        ask context model.input model
                in
                ( next, cmd, ReplaceUrl (Route.href Route.Search ++ Url.Builder.toQuery [ Url.Builder.string "q" (String.trim model.input) ]) )

        Retry ->
            let
                ( next, cmd ) =
                    ask context model.asked model
            in
            ( next, cmd, NoEffect )

        Got asked result ->
            if asked /= model.asked then
                ( model, Cmd.none, NoEffect )

            else
                let
                    ( groups, effect ) =
                        Ui.settle model.groups (Result.map (List.map known) result)
                in
                ( { model | groups = groups }, Cmd.none, effect )


{-| Only the hits whose page exists in this application.
-}
known : SearchGroup -> SearchGroup
known g =
    { g | items = List.filter (\h -> Route.exists h.path) g.items }


{-| The hits of the kinds that have pages, as `(kind, hits)`; used by the palette as well.
-}
items : List SearchGroup -> List SearchGroup
items =
    List.map known >> List.filter (\g -> not (List.isEmpty g.items))


groupName : Locale -> String -> String
groupName locale kind =
    case kind of
        "students" ->
            Locale.pick locale { nb = "Elever", en = "Students" }

        "guardians" ->
            Locale.pick locale { nb = "Foresatte", en = "Guardians" }

        "invoices" ->
            Locale.pick locale { nb = "Fakturaer", en = "Invoices" }

        "staff" ->
            Locale.pick locale { nb = "Ansatte", en = "Staff" }

        "courses" ->
            Locale.pick locale { nb = "Fag", en = "Courses" }

        "sections" ->
            Locale.pick locale { nb = "Grupper", en = "Sections" }

        other ->
            other


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = text locale "Søk" "Search"
        , intro = text locale "Finn elever, ansatte og fag. Skriv minst to tegn." "Find students, staff and courses. Type at least two characters."
        , actions = []
        }
        (Layout.stack [ Layout.gap 4 ]
            [ Layout.row [ Layout.gap 3, Layout.wrap ]
                [ TextInput.view
                    [ TextInput.id "search-input"
                    , TextInput.label (text locale "Søk" "Search")
                    , TextInput.labelHidden
                    , TextInput.value model.input
                    , TextInput.onInput Typed
                    , TextInput.onEnter Submit
                    , TextInput.search
                    , TextInput.maxLength 100
                    , TextInput.placeholder (text locale "Navn, nummer, kode ..." "Name, number, code ...")
                    , TextInput.settings settings
                    ]
                , Button.view [ Button.primary, Button.icon Icon.search, Button.id "search-submit", Button.onClick Submit, Button.settings settings ] (text locale "Søk" "Search")
                ]
            , results context model
            ]
        )


results : Context -> Model -> Html Msg
results context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    case model.groups of
        Remote.NotAsked ->
            Html.p [ Html.Attributes.id "search-hint" ]
                [ Html.text
                    (if String.isEmpty (String.trim model.asked) then
                        text locale "Skriv i feltet og trykk Enter." "Type in the box and press Enter."

                     else
                        text locale "Skriv minst to tegn." "Type at least two characters."
                    )
                ]

        _ ->
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.onRetry Retry, RemoteView.id "search-results", RemoteView.settings settings ]
                    model.groups
                    (\groups ->
                        case items groups of
                            [] ->
                                [ EmptyState.view [ EmptyState.title (text locale "Ingen treff" "No results"), EmptyState.settings settings ] ]

                            shown ->
                                List.map (group settings locale) shown
                    )
                )


group : Settings.Settings -> Locale -> SearchGroup -> Html Msg
group settings locale g =
    Card.view [ Card.title (groupName locale g.kind), Card.headingLevel 2 ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Html.ul [ Html.Attributes.id ("search-" ++ g.kind) ] (List.map (hit settings) g.items)
            , if g.more then
                Text.secondary (moreText locale (List.length g.items))

              else
                Html.text ""
            ]
        ]


{-| The server cuts a long list: without this the first hits look like all of them.
-}
moreText : Locale -> Int -> String
moreText locale shown =
    text locale
        ("Bare de " ++ String.fromInt shown ++ " første vises. Skriv mer for å finne resten.")
        ("Only the first " ++ String.fromInt shown ++ " are shown. Type more to find the rest.")


hit : Settings.Settings -> SearchHit -> Html Msg
hit settings h =
    Html.li []
        [ Link.view [ Link.settings settings ] (Link.internal h.path) h.label
        , Html.text (" - " ++ h.detail)
        ]
