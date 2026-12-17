module Page.Article exposing (Msg, State, init, open, statusLabel, update, view)

{-| One knowledge-base article (screen 14): the text as Markdown, a contents list built
from `Markdown.headings` whose links scroll the content to the heading, the status, the
language and the author. Editing, review and history are S34.
-}

import Api
import Api.Kb as Kb
import Copy
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Badge as Badge
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Route


type alias State =
    { id : Int
    , article : Remote ( Kb.Article, Markdown.Document )
    }


type Msg
    = Got Int (Result Api.Failure Kb.Article)
    | Retry


init : State
init =
    { id = 0, article = Remote.NotAsked }


open : Locale -> Int -> State -> ( State, Cmd Msg )
open l id state =
    if id == state.id && Remote.isLoaded state.article then
        ( state, Cmd.none )

    else
        ( { id = id, article = Remote.Loading }, fetch l id )


fetch : Locale -> Int -> Cmd Msg
fetch l id =
    Api.get l ("/api/kb/articles/" ++ String.fromInt id) Kb.article (Got id)


{-| The second part is true when the session has ended.
-}
update : Locale -> Msg -> State -> ( State, Cmd Msg, Bool )
update l msg state =
    case msg of
        Retry ->
            ( { state | article = Remote.Loading }, fetch l state.id, False )

        Got id result ->
            if id /= state.id then
                ( state, Cmd.none, False )

            else
                case result of
                    Ok article ->
                        ( { state | article = Remote.settle state.article (Ok ( article, Markdown.parse article.body )) }, Cmd.none, False )

                    Err error ->
                        ( { state | article = Remote.settle state.article (Err error.problem) }
                        , Cmd.none
                        , Remote.kind error.problem == Remote.unauthorized
                        )


view : Settings -> List Kb.Category -> State -> Html Msg
view settings categories state =
    let
        l =
            Settings.locale settings
    in
    Layout.stack []
        (RemoteView.view
            [ RemoteView.onRetry Retry
            , RemoteView.loadingLabel (Copy.p l "Henter artikkel" "Loading the article")
            , RemoteView.settings settings
            ]
            state.article
            (\( article, document ) -> [ articleView settings categories article document ])
        )


crumbs : Locale -> List Kb.Category -> Kb.Article -> List (Breadcrumbs.Crumb msg)
crumbs l categories article =
    let
        name c =
            Copy.p l c.nameNb c.name

        own =
            List.filter (\c -> c.id == article.categoryId) categories |> List.head

        parent =
            own |> Maybe.andThen .parentId |> Maybe.andThen (\id -> List.filter (\c -> c.id == id) categories |> List.head)

        crumb c =
            Breadcrumbs.link { label = name c, href = Route.href (Route.Kb (Just c.id)) }
    in
    Breadcrumbs.link { label = Copy.p l "Kunnskapsbase" "Knowledge base", href = Route.href (Route.Kb Nothing) }
        :: List.filterMap (Maybe.map crumb) [ parent, own ]
        ++ [ Breadcrumbs.text article.title ]


articleView : Settings -> List Kb.Category -> Kb.Article -> Markdown.Document -> Html Msg
articleView settings categories article document =
    let
        l =
            Settings.locale settings

        headings =
            Markdown.headings [] document
    in
    Layout.stack [ Layout.gap 16 ]
        [ Breadcrumbs.viewStatic [ Breadcrumbs.items (crumbs l categories article), Breadcrumbs.ariaLabel (Copy.p l "Brødsmulesti" "Breadcrumb"), Breadcrumbs.settings settings ]
        , PageHeader.view
            [ PageHeader.title article.title
            , PageHeader.subtitle
                (Copy.p l "Innholdsspråk: " "Content language: "
                    ++ (if article.locale == "nb" then
                            Copy.p l "norsk" "Norwegian"

                        else
                            Copy.p l "engelsk" "English"
                       )
                    ++ " · "
                    ++ Copy.p l "Skrevet av " "Written by "
                    ++ article.authorName
                    ++ " · "
                    ++ Copy.p l "Oppdatert " "Updated "
                    ++ Fmt.dateTime settings article.updatedAt
                )
            , PageHeader.actions [ Badge.status (Kb.statusTone article.status) (statusLabel l article.status) ]
            ]
        , Layout.row [ Layout.gap 24, Layout.wrap ]
            [ Html.div [ Attr.style "flex" "1 1 420px", Attr.style "min-width" "0", Attr.id "article-body" ]
                [ Markdown.viewDocument [ Markdown.settings settings ] document ]
            , Html.div [ Attr.style "flex" "0 1 260px" ]
                [ Card.view [ Card.title (Copy.p l "Innhold" "Contents"), Card.id "article-contents" ]
                    [ Html.nav [ Attr.attribute "aria-label" (Copy.p l "Innhold" "Contents") ]
                        [ Html.ul [ Attr.style "list-style" "none", Attr.style "padding" "0", Attr.style "margin" "0" ]
                            (List.map (contentsItem headings) headings)
                        ]
                    , Text.paragraph (Copy.p l "Nøkkelord: " "Keywords: " ++ article.keywords)
                    ]
                ]
            ]
        ]


contentsItem : List Markdown.Heading -> Markdown.Heading -> Html msg
contentsItem _ heading =
    Html.li [ Attr.style "padding" "4px 0" ]
        [ Html.a [ Attr.href ("#" ++ Markdown.headingId heading) ] [ Html.text (Markdown.headingText heading) ] ]


statusLabel : Locale -> String -> String
statusLabel l status =
    case status of
        "published" ->
            Copy.p l "Publisert" "Published"

        "review" ->
            Copy.p l "Til vurdering" "In review"

        "archived" ->
            Copy.p l "Arkivert" "Archived"

        _ ->
            Copy.p l "Utkast" "Draft"
