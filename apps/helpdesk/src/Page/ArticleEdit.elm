module Page.ArticleEdit exposing (Msg, Out(..), State, Target(..), Values, fillValues, form, init, isDirty, open, update, view)

{-| The article form (screen 15): title, category, contact reason, language, keywords, the
text as Markdown beside its preview (in tabs on a phone), and a note for the history. Every save is a revision.
A 409 opens the `ConflictResolver` with what was loaded, the draft and the article as it is
now; applying the merge saves again on the new version. The leave guard asks when the form
is dirty, and a session that ended keeps the draft.
-}

import Api
import Api.Kb as Kb
import Api.Tickets
import Context exposing (Context)
import Copy
import Copy.CustomerForm as FormText
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.MarkdownEditor as MarkdownEditor
import Klar.PageHeader as PageHeader
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.TagInput as TagInput
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TreeSelect as TreeSelect
import Klar.Validate as Validate
import Options
import Route


type Target
    = New
    | Edit Int


type Out
    = Stay
    | Expired
    | Done Int


type alias Fields =
    { title : Form.Field String
    , category : Form.Field (Maybe Int)
    , topic : Form.Field (Maybe Int)
    , locale : Form.Field (Maybe String)
    , keywords : Form.Field (List String)
    , body : Form.Field String
    , note : Form.Field String
    }


type alias Values =
    { title : String
    , category : Int
    , topic : Maybe Int
    , locale : String
    , keywords : List String
    , body : String
    , note : Maybe String
    }


titleLabel : Locale -> String
titleLabel l =
    Copy.p l "Tittel" "Title"


categoryLabel : Locale -> String
categoryLabel l =
    Copy.p l "Kategori" "Category"


topicLabel : Locale -> String
topicLabel l =
    Copy.p l "Kontaktårsak" "Contact reason"


localeLabel : Locale -> String
localeLabel l =
    Copy.p l "Innholdsspråk" "Content language"


keywordsLabel : Locale -> String
keywordsLabel l =
    Copy.p l "Nøkkelord" "Keywords"


bodyLabel : Locale -> String
bodyLabel l =
    Copy.p l "Tekst" "Text"


localeName : Locale -> String -> String
localeName l code =
    if code == "nb" then
        Copy.p l "Norsk" "Norwegian"

    else
        Copy.p l "Engelsk" "English"


form : Locale -> Form.Form () Fields Values
form l =
    Spec.define "article" Fields Values
        |> Spec.with (Spec.text (titleLabel l) |> Spec.required |> Spec.rules [ Validate.minLength 3, Validate.maxLength 160 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.int (categoryLabel l) |> Spec.required |> Spec.serverKey "categoryId")
        |> Spec.with (Spec.choice Ids.int (topicLabel l) |> Spec.serverKey "topicId")
        |> Spec.with (Spec.choice Ids.string (localeLabel l) |> Spec.required |> Spec.initial (Just "en") |> Spec.serverKey "locale")
        |> Spec.with (Spec.tags (keywordsLabel l) |> Spec.atMost 20 |> Spec.serverKey "keywords")
        |> Spec.with (Spec.text (bodyLabel l) |> Spec.required |> Spec.rules [ Validate.maxLength 50000 ] |> Spec.serverKey "body")
        |> Spec.with (Spec.text (Copy.p l "Hva er endret?" "What changed?") |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "note")
        |> Spec.build


fields : Locale -> Fields
fields l =
    Form.fields (form l)


{-| Put values into the form: how a loaded article, and a test, fill it.
-}
fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues l values state =
    let
        f =
            fields l
    in
    state
        |> Form.set f.title values.title
        |> Form.set f.category (Just values.category)
        |> Form.set f.topic values.topic
        |> Form.set f.locale (Just values.locale)
        |> Form.set f.keywords values.keywords
        |> Form.set f.body values.body
        |> Form.set f.note (Maybe.withDefault "" values.note)


words : Kb.Article -> List String
words article =
    String.split "," article.keywords |> List.map String.trim |> List.filter ((/=) "")


fillArticle : Locale -> Kb.Article -> Form.State () -> Form.State ()
fillArticle l a state =
    fillValues l
        { title = a.title, category = a.categoryId, topic = a.topicId, locale = a.locale, keywords = words a, body = a.body, note = Nothing }
        state
        |> Form.markClean


type AField
    = ATitle
    | ACategory
    | ATopic
    | ALocale
    | AKeywords
    | ABody


conflictIds : Ids AField
conflictIds =
    Ids.list conflictKey [ ATitle, ACategory, ATopic, ALocale, AKeywords, ABody ]


conflictKey : AField -> String
conflictKey field =
    case field of
        ATitle ->
            "title"

        ACategory ->
            "category"

        ATopic ->
            "topic"

        ALocale ->
            "locale"

        AKeywords ->
            "keywords"

        ABody ->
            "body"


type alias State =
    { form : Form.State ()
    , target : Maybe Target
    , loaded : Remote Kb.Article
    , topics : Remote (List Api.Tickets.Topic)
    , conflict : Maybe Kb.Article
    , resolver : ConflictResolver.State
    , key : Maybe String
    , writes : Int
    }


type Msg
    = FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (Result Api.Failure Kb.Article)
    | GotArticle Int (Result Api.Failure Kb.Article)
    | GotTopics (Result Api.Failure (List Api.Tickets.Topic))
    | ConflictMsg ConflictResolver.Msg
    | ApplyMerged
    | Focused
    | Retry


init : Locale -> State
init l =
    { form = Form.init (form l)
    , target = Nothing
    , loaded = Remote.NotAsked
    , topics = Remote.NotAsked
    , conflict = Nothing
    , resolver = ConflictResolver.init "article-conflict"
    , key = Nothing
    , writes = 0
    }


isDirty : State -> Bool
isDirty state =
    Form.isDirty state.form


{-| Open the form. A dirty form for the same target is kept: after signing in again the draft
is still there. A new article starts in the category the person was looking at.
-}
open : Locale -> Target -> Maybe Int -> State -> ( State, Cmd Msg )
open l target category state =
    if state.target == Just target && isDirty state then
        ( state, fetchTopics l )

    else
        let
            fresh =
                init l

            base =
                { fresh | target = Just target, topics = Remote.Loading, writes = state.writes }
        in
        case target of
            New ->
                ( { base | form = Form.set (fields l).category category base.form |> Form.markClean }, fetchTopics l )

            Edit id ->
                ( { base | loaded = Remote.Loading }
                , Cmd.batch [ fetchTopics l, Api.get l ("/api/kb/articles/" ++ String.fromInt id) Kb.article (GotArticle id) ]
                )


fetchTopics : Locale -> Cmd Msg
fetchTopics l =
    Api.get l "/api/topics" Api.Tickets.topics GotTopics


update : Context -> Msg -> State -> ( State, Cmd Msg, Out )
update context msg state =
    let
        l =
            Context.locale context
    in
    case msg of
        FormMsg inner ->
            let
                ( next, cmd ) =
                    Form.update (form l) inner state.form
            in
            ( { state | form = next, key = Nothing }, Cmd.map FormMsg cmd, Stay )

        Save ->
            let
                attempt =
                    Form.submit l (form l) state.form
            in
            case attempt.request of
                Nothing ->
                    ( { state | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Stay )

                Just request ->
                    let
                        ( key, writes ) =
                            case state.key of
                                Just existing ->
                                    ( existing, state.writes )

                                Nothing ->
                                    ( context.keySeed ++ "-art-" ++ String.fromInt (state.writes + 1), state.writes + 1 )

                        version =
                            Remote.toMaybe state.loaded |> Maybe.map .version |> Maybe.withDefault 0

                        ( method, path ) =
                            case state.target of
                                Just (Edit id) ->
                                    ( "PUT", "/api/kb/articles/" ++ String.fromInt id )

                                _ ->
                                    ( "POST", "/api/kb/articles" )
                    in
                    ( { state | form = attempt.state, key = Just key, writes = writes }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Api.write l method key path (encode version request.values) Kb.article (Saved request.ticket)
                        ]
                    , Stay
                    )

        Saved ticket result ->
            let
                ( next, cmd ) =
                    Form.finish ticket (result |> Result.map (\_ -> Copy.p l "Artikkelen er lagret" "The article is saved") |> Result.mapError Api.toSubmission) (form l) state.form
            in
            case result of
                Ok article ->
                    ( { state | form = Form.markClean next, key = Nothing, conflict = Nothing }, Cmd.map FormMsg cmd, Done article.id )

                Err error ->
                    ( { state
                        | form = next
                        , conflict =
                            if error.status == 409 && error.code == "conflict" then
                                Remote.extension "current" Kb.article error.problem

                            else
                                state.conflict
                      }
                    , -- The question stands above the form: it has the focus.
                      if error.status == 409 then
                        Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "article-conflict" Focused ]

                      else
                        Cmd.map FormMsg cmd
                    , expired error
                    )

        GotArticle id result ->
            if state.target /= Just (Edit id) then
                ( state, Cmd.none, Stay )

            else
                case result of
                    Ok article ->
                        ( { state | loaded = Remote.settle state.loaded (Ok article), form = fillArticle l article state.form }, Cmd.none, Stay )

                    Err error ->
                        ( { state | loaded = Remote.settle state.loaded (Err error.problem) }, Cmd.none, expired error )

        GotTopics (Ok topics) ->
            ( { state | topics = Remote.settle state.topics (Ok topics) }, Cmd.none, Stay )

        GotTopics (Err error) ->
            ( { state | topics = Remote.settle state.topics (Err error.problem) }, Cmd.none, expired error )

        Focused ->
            ( state, Cmd.none, Stay )

        ConflictMsg inner ->
            let
                ( resolver, cmd ) =
                    ConflictResolver.update inner state.resolver
            in
            ( { state | resolver = resolver }, Cmd.map ConflictMsg cmd, Stay )

        ApplyMerged ->
            case ( Remote.toMaybe state.loaded, state.conflict ) of
                ( Just base, Just theirs ) ->
                    update context
                        Save
                        { state
                            | form = applyMerge l base theirs state
                            , loaded = Remote.Loaded theirs
                            , conflict = Nothing
                            , resolver = ConflictResolver.reset state.resolver
                            , key = Nothing
                        }

                _ ->
                    ( state, Cmd.none, Stay )

        Retry ->
            case state.target of
                Just target ->
                    let
                        ( next, cmd ) =
                            open l target Nothing { state | target = Nothing }
                    in
                    ( next, cmd, Stay )

                Nothing ->
                    ( state, Cmd.none, Stay )


expired : Api.Failure -> Out
expired error =
    if Api.expired error then
        Expired

    else
        Stay


encode : Int -> Values -> E.Value
encode version values =
    E.object
        [ ( "title", E.string values.title )
        , ( "categoryId", E.int values.category )
        , ( "topicId", Maybe.map E.int values.topic |> Maybe.withDefault E.null )
        , ( "locale", E.string values.locale )
        , ( "keywords", E.list E.string values.keywords )
        , ( "body", E.string values.body )
        , ( "note", E.string (Maybe.withDefault "" values.note) )
        , ( "version", E.int version )
        ]



-- CONFLICT


{-| The three versions of each field: what was loaded, the draft, and the article now.
-}
type alias Three a =
    { base : Maybe a, yours : Maybe a, theirs : Maybe a }


type alias Versions =
    { title : Three String, category : Three Int, topic : Three (Maybe Int), locale : Three String, keywords : Three (List String), body : Three String }


versions : Locale -> Kb.Article -> Kb.Article -> State -> Versions
versions l base theirs state =
    let
        f =
            fields l

        three get yours =
            { base = Just (get base), yours = Just yours, theirs = Just (get theirs) }
    in
    { title = three .title (Form.get f.title state.form)
    , category = { base = Just base.categoryId, yours = Form.get f.category state.form, theirs = Just theirs.categoryId }
    , topic = three .topicId (Form.get f.topic state.form)
    , locale = { base = Just base.locale, yours = Form.get f.locale state.form, theirs = Just theirs.locale }
    , keywords = three words (Form.get f.keywords state.form)
    , body = three .body (Form.get f.body state.form)
    }


categoryName : Locale -> List Kb.Category -> Int -> String
categoryName l categories id =
    List.filter (\c -> c.id == id) categories |> List.head |> Maybe.map (\c -> Copy.p l c.nameNb c.name) |> Maybe.withDefault (String.fromInt id)


topicName : Locale -> State -> Maybe Int -> String
topicName l state topic =
    case topic of
        Just id ->
            Remote.withDefault [] state.topics |> List.filter (\t -> t.id == id) |> List.head |> Maybe.map (\t -> Copy.p l t.nameNb t.name) |> Maybe.withDefault (String.fromInt id)

        Nothing ->
            Copy.p l "Ingen" "None"


conflictFields : Locale -> List Kb.Category -> Kb.Article -> Kb.Article -> State -> List (ConflictResolver.Field AField)
conflictFields l categories base theirs state =
    let
        v =
            versions l base theirs state
    in
    [ ConflictResolver.field ATitle (titleLabel l) v.title
    , ConflictResolver.fieldWith (categoryName l categories) ACategory (categoryLabel l) v.category
    , ConflictResolver.fieldWith (topicName l state) ATopic (topicLabel l) v.topic
    , ConflictResolver.fieldWith (localeName l) ALocale (localeLabel l) v.locale
    , ConflictResolver.fieldWith (String.join ", ") AKeywords (keywordsLabel l) v.keywords
    , ConflictResolver.field ABody (bodyLabel l) v.body
    ]


applyMerge : Locale -> Kb.Article -> Kb.Article -> State -> Form.State ()
applyMerge l base theirs state =
    let
        f =
            fields l

        v =
            versions l base theirs state

        merge toText id three set draft =
            case ConflictResolver.resolvedValue conflictIds toText id three state.resolver of
                Just (Just winner) ->
                    set winner draft

                _ ->
                    draft
    in
    state.form
        |> merge identity ATitle v.title (Form.set f.title)
        |> merge String.fromInt ACategory v.category (Just >> Form.set f.category)
        |> merge (topicName l state) ATopic v.topic (Form.set f.topic)
        |> merge (localeName l) ALocale v.locale (Just >> Form.set f.locale)
        |> merge (String.join ", ") AKeywords v.keywords (Form.set f.keywords)
        |> merge identity ABody v.body (Form.set f.body)



-- VIEW


view : Context -> Remote (List Kb.Category) -> State -> Html Msg
view context categories state =
    let
        l =
            Context.locale context

        ( title, back, backLabel ) =
            case state.target of
                Just (Edit id) ->
                    ( Copy.p l "Rediger artikkel" "Edit article", Route.KbArticle id, Copy.p l "Tilbake til artikkelen" "Back to the article" )

                _ ->
                    ( Copy.p l "Ny artikkel" "New article", Route.Kb Nothing, Copy.p l "Tilbake til kunnskapsbasen" "Back to the knowledge base" )
    in
    Layout.stack [ Layout.gap 4 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href back, label = backLabel }
            , PageHeader.subtitle (Copy.p l "Hver lagring blir en ny versjon i historikken." "Every save is a new version in the history.")
            ]
        , Layout.stack [ Layout.gap 4, Layout.id "article-form-body" ]
            (case state.target of
                Just (Edit _) ->
                    RemoteView.view
                        [ RemoteView.onRetry Retry, RemoteView.id "article-form-region", RemoteView.loadingLabel (Copy.p l "Henter artikkel" "Loading the article"), RemoteView.settings context.settings ]
                        state.loaded
                        (\_ -> [ card context categories title state ])

                _ ->
                    [ card context categories title state ]
            )
        ]


card : Context -> Remote (List Kb.Category) -> String -> State -> Html Msg
card context categories title state =
    let
        settings =
            context.settings

        l =
            Settings.locale settings

        f =
            fields l

        bound =
            Form.bind l FormMsg (form l) state.form

        busy =
            Submission.status (Form.submission state.form) == FormLayout.Submitting

        resolver =
            case ( Remote.toMaybe state.loaded, state.conflict ) of
                ( Just base, Just theirs ) ->
                    [ Alert.view [ Alert.tone Theme.Warning, Alert.title (Copy.p l "Noen andre har endret artikkelen" "Someone else changed this article"), Alert.settings settings ] (FormText.conflictBody l)
                    , ConflictResolver.view ConflictMsg
                        [ ConflictResolver.onApply (\_ -> ApplyMerged)
                        , ConflictResolver.saving busy
                        , ConflictResolver.settings settings
                        ]
                        { label = FormText.conflictLabel l, ids = conflictIds, fields = Remote.Loaded (conflictFields l (Remote.withDefault [] categories) base theirs state) }
                        state.resolver
                    ]

                _ ->
                    []
    in
    Layout.stack [ Layout.gap 4 ]
        (resolver
            ++ [ Card.view []
                    [ FormLayout.view [ FormLayout.id "article-form", FormLayout.onSubmit Save, FormLayout.settings settings, FormLayout.ariaLabel title ]
                        [ Form.summary bound
                        , Form.textInput bound f.title [ TextInput.autofocus, TextInput.settings settings ]
                        , Layout.grid [ Layout.columns 3, Layout.minColumn 240, Layout.gap 4 ]
                            [ Form.treeSelect bound f.category (Remote.map (categoryNodes l) categories) [ TreeSelect.searchPlaceholder (Copy.p l "Søk etter kategori" "Search for a category"), TreeSelect.settings settings ]
                            , Form.select bound f.topic (Options.topics l (Form.get f.topic state.form) state.topics) [ Select.clearable, Select.settings settings ]
                            , Form.select bound f.locale (Remote.Loaded (List.map (\code -> Select.option code (localeName l code)) [ "en", "nb" ])) [ Select.settings settings ]
                            ]
                        , Form.tagInput bound f.keywords [ TagInput.hint (Copy.p l "Ord en kunde ville søkt med. Trykk Enter etter hvert ord." "Words a customer would search for. Press Enter after each word."), TagInput.settings settings ]
                        , Form.markdownEditor bound f.body [ MarkdownEditor.rows 18, MarkdownEditor.maxLength 50000, MarkdownEditor.settings settings ]
                        , Form.textInput bound f.note [ TextInput.hint (Copy.p l "Vises i historikken." "Shown in the history."), TextInput.settings settings ]
                        , FormLayout.actions
                            [ Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission state.form)
                            , Layout.spacer
                            , Button.view [ Button.primary, Button.submit, Button.id "article-submit", Button.loading busy, Button.settings settings ]
                                (case state.target of
                                    Just (Edit _) ->
                                        Copy.p l "Lagre artikkel" "Save article"

                                    _ ->
                                        Copy.p l "Lagre utkast" "Save draft"
                                )
                            ]
                        ]
                    ]
               ]
        )


categoryNodes : Locale -> List Kb.Category -> List (Picking.Node Int)
categoryNodes l =
    Picking.fromFlat Ids.int
        { id = .id, parent = .parentId, label = \c -> Copy.p l c.nameNb c.name, decorate = \_ node -> node }
