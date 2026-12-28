module Page.Article exposing (Msg, State, init, open, update, view)

{-| One knowledge-base article (screen 14): the text as Markdown, a contents list built
from `Markdown.headings` whose links scroll the content to the heading, the status, the
language and the author, the tickets it was linked in, and the way to publishing: the
author asks a named editor for a review, and the editor approves or returns it with a
comment (`ApprovalFlow`). What the reader may do comes from the server (`allowed`).
-}

import Api
import Api.Kb as Kb
import Context exposing (Context, Out(..))
import Copy
import Copy.Names as Names
import Dict
import Fmt
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Breadcrumbs as Breadcrumbs
import Klar.Button as Button
import Klar.Card as Card
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Route


type alias State =
    { id : Int
    , answer : Remote ( Kb.Detail, Markdown.Document )
    , reviewer : Select.State Int
    , reviewerError : Maybe String
    , comment : String
    , commentError : Maybe String
    , problem : Maybe String
    , busy : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = Got Int (Result Remote.Problem Kb.Detail)
    | Retry
    | ReviewerMsg (Select.Msg Int)
    | Comment String
    | Submit
    | Move String
    | Moved String (KlarApi.Reply Kb.Detail)
    | Focused


init : KlarApi.Keys -> State
init keys =
    { id = 0
    , answer = Remote.NotAsked
    , reviewer = Select.init "article-reviewer"
    , reviewerError = Nothing
    , comment = ""
    , commentError = Nothing
    , problem = Nothing
    , busy = False
    , keys = keys
    }


{-| Opening asks again each time: a review or an edit may have changed the article.
-}
open : Locale -> Int -> State -> ( State, Cmd Msg )
open l id state =
    if id == state.id then
        ( { state | answer = Remote.refresh state.answer, problem = Nothing }, fetch l id )

    else
        let
            fresh =
                init state.keys
        in
        ( { fresh | id = id, answer = Remote.Loading }, fetch l id )


fetch : Locale -> Int -> Cmd Msg
fetch l id =
    Api.get l ("/api/kb/articles/" ++ String.fromInt id) Kb.detail (Got id)


update : Context -> Msg -> State -> ( State, Cmd Msg, Maybe Out )
update context msg state =
    let
        l =
            Context.locale context

        send status reviewer =
            case ( state.busy, Remote.toMaybe state.answer ) of
                ( False, Just ( detail, _ ) ) ->
                    let
                        body =
                            E.object
                                [ ( "status", E.string status )
                                , ( "reviewerId", Maybe.map E.int reviewer |> Maybe.withDefault E.null )
                                , ( "comment", E.string state.comment )
                                , ( "version", E.int detail.article.version )
                                ]

                        ( next, cmd ) =
                            Api.write l { method = "POST", url = "/api/kb/articles/" ++ String.fromInt state.id ++ "/status", body = Just body } Kb.detail (Moved status) state
                    in
                    ( { next | busy = True, problem = Nothing, reviewerError = Nothing, commentError = Nothing }, cmd, Nothing )

                _ ->
                    ( state, Cmd.none, Nothing )
    in
    case msg of
        Retry ->
            ( { state | answer = Remote.Loading }, fetch l state.id, Nothing )

        Got id result ->
            if id /= state.id then
                ( state, Cmd.none, Nothing )

            else
                case result of
                    Ok detail ->
                        ( loaded detail state, Cmd.none, Nothing )

                    Err error ->
                        ( { state | answer = Remote.settle state.answer (Err error) }, Cmd.none, ended error )

        ReviewerMsg inner ->
            let
                ( reviewer, cmd ) =
                    Select.update inner state.reviewer
            in
            ( { state | reviewer = reviewer, reviewerError = Nothing }, Cmd.map ReviewerMsg cmd, Nothing )

        Comment text ->
            ( { state | comment = text, commentError = Nothing }, Cmd.none, Nothing )

        Submit ->
            case Select.value state.reviewer of
                Just reviewer ->
                    send "review" (Just reviewer)

                Nothing ->
                    ( { state | reviewerError = Just (Copy.p l "Velg hvem som skal vurdere artikkelen." "Choose who reviews the article.") }, Cmd.none, Nothing )

        Move status ->
            if status == "draft" && reviewing state && String.trim state.comment == "" then
                ( { state | commentError = Just (Copy.p l "Skriv hva som må endres." "Say what must change.") }, Cmd.none, Nothing )

            else
                send status Nothing

        Moved status reply ->
            case Api.settle reply state of
                ( next, Ok detail ) ->
                    ( loaded detail { next | busy = False, comment = "", reviewer = Select.clear next.reviewer }
                    , Klar.focus (wayOn detail) Focused
                    , Just (Notify Theme.Success (movedText l status))
                    )

                ( next, Err error ) ->
                    let
                        field name =
                            Dict.get name (KlarApi.fields error)
                    in
                    if field "reviewerId" /= Nothing || field "comment" /= Nothing then
                        ( { next | busy = False, reviewerError = field "reviewerId", commentError = field "comment" }, Cmd.none, Nothing )

                    else
                        -- The article changed meanwhile, or someone else decided: show it as it is now.
                        ( { next | busy = False, problem = Just (Api.message l error) }, fetch l next.id, ended error )

        Focused ->
            ( state, Cmd.none, Nothing )


{-| The button that moved the article went away with the old status: the focus goes to what can be
done with it now.
-}
wayOn : Kb.Detail -> String
wayOn detail =
    if Kb.may "reopen" detail then
        "article-reopen"

    else if Kb.may "edit" detail then
        "article-edit"

    else
        "article-history"


reviewing : State -> Bool
reviewing state =
    Remote.toMaybe state.answer |> Maybe.map (\( detail, _ ) -> detail.article.status == "review") |> Maybe.withDefault False


loaded : Kb.Detail -> State -> State
loaded detail state =
    { state | answer = Remote.Loaded ( detail, Markdown.parse detail.article.body ) }


ended : Remote.Problem -> Maybe Out
ended error =
    if KlarApi.sessionEnded error then
        Just SessionEnded

    else
        Nothing


movedText : Locale -> String -> String
movedText l status =
    case status of
        "review" ->
            Copy.p l "Artikkelen er sendt til vurdering." "The article was sent for review."

        "published" ->
            Copy.p l "Artikkelen er publisert." "The article is published."

        "archived" ->
            Copy.p l "Artikkelen er arkivert." "The article is archived."

        _ ->
            Copy.p l "Artikkelen er et utkast igjen." "The article is a draft again."


view : Context -> List Kb.Category -> State -> Html Msg
view context categories state =
    let
        l =
            Context.locale context
    in
    Layout.stack [ Layout.gap 4 ]
        (header context categories state
            :: RemoteView.view
                [ RemoteView.onRetry Retry
                , RemoteView.loadingLabel (Copy.p l "Henter artikkel" "Loading the article")
                , RemoteView.settings context.settings
                ]
                state.answer
                (\( detail, document ) -> [ articleView context state detail document ])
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


{-| The page's heading is there before the article is, and also when it cannot be read.
-}
header : Context -> List Kb.Category -> State -> Html Msg
header context categories state =
    case Remote.toMaybe state.answer of
        Just ( detail, _ ) ->
            articleHeader context categories state detail

        Nothing ->
            PageHeader.view [ PageHeader.title (Copy.p (Context.locale context) "Artikkel" "Article") ]


articleHeader : Context -> List Kb.Category -> State -> Kb.Detail -> Html Msg
articleHeader context categories state detail =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        article =
            detail.article

        when action html =
            if Kb.may action detail then
                [ html ]

            else
                []

        toLink id icon route text =
            Button.view [ Button.id id, Button.icon icon, Button.href (Link.internal (Route.href route)), Button.settings settings ] text

        move id status text =
            Button.view [ Button.id id, Button.onClick (Move status), Button.loading state.busy, Button.settings settings ] text
    in
    PageHeader.view
        [ PageHeader.title article.title
        , PageHeader.breadcrumbs (Breadcrumbs.viewStatic [ Breadcrumbs.items (crumbs l categories article), Breadcrumbs.ariaLabel (Copy.p l "Brødsmulesti" "Breadcrumb"), Breadcrumbs.settings settings ])
        , PageHeader.badges [ Badge.status (Kb.statusTone article.status) (Names.articleStatus l article.status) ]
        , PageHeader.meta
            [ PageHeader.metaItem (Copy.p l "Innholdsspråk" "Content language")
                (if article.locale == "nb" then
                    Copy.p l "Norsk" "Norwegian"

                 else
                    Copy.p l "Engelsk" "English"
                )
            , PageHeader.metaItem (Copy.p l "Skrevet av" "Written by") article.authorName
            , PageHeader.metaItem (Copy.p l "Oppdatert" "Updated") (Fmt.dateTime settings article.updatedAt)
            ]
        , PageHeader.actions
            (toLink "article-history" Icon.history (Route.KbHistory article.id) (Copy.p l "Historikk" "History")
                :: when "edit" (toLink "article-edit" Icon.edit (Route.KbEdit article.id) (Copy.p l "Rediger" "Edit"))
                ++ when "archive" (move "article-archive" "archived" (Copy.p l "Arkiver" "Archive"))
                ++ when "reopen" (move "article-reopen" "draft" (Copy.p l "Gjenåpne som utkast" "Reopen as a draft"))
            )
        ]


articleView : Context -> State -> Kb.Detail -> Markdown.Document -> Html Msg
articleView context state detail document =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        article =
            detail.article
    in
    Layout.stack [ Layout.gap 4 ]
        [ case state.problem of
            Just text ->
                Alert.view [ Alert.tone Theme.Danger, Alert.title (Copy.p l "Artikkelen ble ikke endret" "The article was not changed"), Alert.settings settings ] text

            Nothing ->
                Html.text ""
        , review context state detail
        , Layout.grid [ Layout.columns 3, Layout.minColumn 260, Layout.gap 6, Layout.alignStart ]
            [ Layout.stack [ Layout.columnSpan 2, Layout.gap 4, Layout.id "article-body" ]
                [ Markdown.viewDocument [ Markdown.settings settings ] document ]
            , Layout.stack [ Layout.gap 4 ]
                [ contents l article document
                , use l detail
                ]
            ]
        ]


contents : Locale -> Kb.Article -> Markdown.Document -> Html msg
contents l article document =
    let
        headings =
            Markdown.headings [] document
    in
    Card.view [ Card.title (Copy.p l "Innhold" "Contents"), Card.headingLevel 2, Card.id "article-contents" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ if List.isEmpty headings then
                Text.muted (Copy.p l "Artikkelen har ingen overskrifter." "The article has no headings.")

              else
                Html.nav [ Attr.attribute "aria-label" (Copy.p l "Innhold" "Contents") ]
                    [ Layout.stack [ Layout.gap 2 ]
                        (List.map (\heading -> Html.a [ Attr.href ("#" ++ Markdown.headingId heading) ] [ Html.text (Markdown.headingText heading) ]) headings)
                    ]
            , if String.isEmpty article.keywords then
                Html.text ""

              else
                Text.caption (Copy.p l "Nøkkelord: " "Keywords: " ++ article.keywords)
            ]
        ]


{-| Where the article was used: the count, how many of those tickets stayed solved, and the
newest ones.
-}
use : Locale -> Kb.Detail -> Html msg
use l detail =
    let
        n =
            detail.article.linkedTickets

        line =
            if n == 0 then
                Copy.p l "Ikke lenket i noe svar ennå." "Not linked in any reply yet."

            else
                Copy.p l
                    ("Lenket i "
                        ++ String.fromInt n
                        ++ (if n == 1 then
                                " sak, "

                            else
                                " saker, "
                           )
                        ++ String.fromInt detail.solved
                        ++ " løst uten gjenåpning."
                    )
                    ("Linked in "
                        ++ String.fromInt n
                        ++ (if n == 1 then
                                " ticket, "

                            else
                                " tickets, "
                           )
                        ++ String.fromInt detail.solved
                        ++ " solved without a reopen."
                    )
    in
    Card.view [ Card.title (Copy.p l "Bruk" "Use"), Card.headingLevel 2, Card.id "article-use" ]
        [ Layout.stack [ Layout.gap 2 ]
            (Text.paragraph line
                :: List.map
                    (\t -> Html.a [ Attr.href (Route.href (Route.Ticket t.id)) ] [ Html.text ("#" ++ String.fromInt t.id ++ " " ++ t.subject) ])
                    detail.tickets
            )
        ]


{-| The way to publishing: what a returned article must change, the choice of a reviewer for
a draft, and the review itself. A published article shows none of it.
-}
review : Context -> State -> Kb.Detail -> Html Msg
review context state detail =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        article =
            detail.article

        returned =
            if article.status == "draft" && article.reviewComment /= "" then
                [ Alert.view
                    [ Alert.tone Theme.Warning
                    , Alert.title (Copy.p l ("Returnert av " ++ Maybe.withDefault "" article.reviewerName) ("Returned by " ++ Maybe.withDefault "" article.reviewerName))
                    , Alert.settings settings
                    ]
                    article.reviewComment
                ]

            else
                []

        ask =
            if Kb.may "submit" detail then
                [ Card.view [ Card.title (Copy.p l "Send til vurdering" "Submit for review"), Card.headingLevel 2, Card.id "article-submit-card" ]
                    [ Layout.stack [ Layout.gap 3, Layout.maxWidth 480 ]
                        [ Text.paragraph (Copy.p l "En annen redaktør leser artikkelen før den publiseres." "Another editor reads the article before it is published.")
                        , Select.view ReviewerMsg
                            [ Select.label (Copy.p l "Vurderes av" "Reviewer")
                            , Select.placeholder (Copy.p l "Velg en redaktør" "Choose an editor")
                            , Select.options (List.map (\p -> Select.option p.id p.name) detail.reviewers)
                            , Select.errorMaybe state.reviewerError
                            , Select.required
                            , Select.settings settings
                            ]
                            state.reviewer
                        , Layout.row []
                            [ Button.view [ Button.id "article-send-review", Button.primary, Button.onClick Submit, Button.loading state.busy, Button.settings settings ]
                                (Copy.p l "Send til vurdering" "Submit for review")
                            ]
                        ]
                    ]
                ]

            else
                []

        decide =
            if article.status /= "review" then
                []

            else
                [ Card.view [ Card.title (Copy.p l "Vurdering" "Review"), Card.headingLevel 2, Card.id "article-review" ]
                    [ Layout.stack [ Layout.gap 4 ]
                        ((if Kb.may "decide" detail then
                            [ TextArea.view
                                [ TextArea.id "review-comment"
                                , TextArea.label (Copy.p l "Kommentar" "Comment")
                                , TextArea.hint (Copy.p l "Forfatteren ser den. Du må skrive en når artikkelen returneres." "The author sees it. It is required when you return the article.")
                                , TextArea.value state.comment
                                , TextArea.onInput Comment
                                , TextArea.errorMaybe state.commentError
                                , TextArea.maxLength 1000
                                , TextArea.settings settings
                                ]
                            ]

                          else
                            []
                         )
                            ++ [ flow context state detail ]
                        )
                    ]
                ]
    in
    case returned ++ ask ++ decide of
        [] ->
            Html.text ""

        cards ->
            Layout.stack [ Layout.gap 4 ] cards


{-| The review as a flow of one step. A lead may decide in the named reviewer's place, and is
then shown as a second approver of whom one is enough.
-}
flow : Context -> State -> Kb.Detail -> Html Msg
flow context state detail =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        article =
            detail.article

        reviewer =
            Maybe.withDefault 0 article.reviewerId

        me =
            context.user.id

        name id =
            if id == me then
                context.user.name

            else
                Maybe.withDefault "" article.reviewerName

        deputy =
            if Kb.may "decide" detail && reviewer /= me then
                [ ApprovalFlow.approver me ApprovalFlow.pending ]

            else
                []
    in
    ApprovalFlow.view (name >> Avatar.entry)
        [ ApprovalFlow.id "article-flow"
        , ApprovalFlow.headingLevel 3
        , ApprovalFlow.viewer
            (if Kb.may "decide" detail then
                Just me

             else
                Nothing
            )
        , ApprovalFlow.onApprove (Move "published")
        , ApprovalFlow.onReturn (Move "draft")
        , ApprovalFlow.deciding state.busy
        , ApprovalFlow.ariaLabel (Copy.p l "Vurdering av artikkelen" "Review of the article")
        , ApprovalFlow.settings settings
        ]
        (ApprovalFlow.flow
            [ ApprovalFlow.step (Copy.p l "Redaktørens vurdering" "Editor's review") ApprovalFlow.any (ApprovalFlow.approver reviewer ApprovalFlow.pending) deputy ]
        )
