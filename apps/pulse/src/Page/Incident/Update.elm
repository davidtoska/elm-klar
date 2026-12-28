module Page.Incident.Update exposing (Model, Msg, carryDraft, init, isDirty, load, update, view)

{-| The public update on screen 16 (plan 5.6): a `SegmentedControl` chooses between the internal note and
an update for the status page. A public update asks for the page's status, offers four templates through a
`Menu`, and shows what the public will read before it is posted. The first update also says the impact on customers:
nobody else decides what the public reads.
-}

import Api
import Api.Status as Status exposing (Post)
import Context exposing (Context, Out(..))
import Copy.Status as Copy
import Html exposing (Html)
import Klar
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.Menu as Menu
import Klar.Remote as Remote exposing (Remote)
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Theme as Theme


type Mode
    = Internal
    | Public


type alias Model =
    { mode : Mode
    , state : Select.State String
    , impact : Select.State String
    , body : MarkdownEditor.State
    , templates : Menu.State
    , post : Remote (Maybe Post)
    , posting : Bool
    , tried : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = ModeChanged Mode
    | StateMsg (Select.Msg String)
    | ImpactMsg (Select.Msg String)
    | BodyMsg MarkdownEditor.Msg
    | TemplatesMsg Menu.Msg
    | Template String
    | GotPost (Result Remote.Problem (Maybe Post))
    | PostIt
    | Posted (KlarApi.Reply Post)
    | NoOp


init : String -> Model
init seed =
    { mode = Internal
    , state = Select.init "public-state" |> Select.setValue (Just "investigating")
    , impact = Select.init "public-impact"
    , body = MarkdownEditor.init "public-body"
    , templates = Menu.init "public-templates"
    , post = Remote.Loading
    , posting = False
    , tried = False
    , keys = KlarApi.keys (seed ++ "-public")
    }


{-| A text that is written and not posted.
-}
isDirty : Model -> Bool
isDirty model =
    not (String.isEmpty (bodyOf model))


bodyOf : Model -> String
bodyOf model =
    String.trim (MarkdownEditor.value model.body)


carryDraft : Model -> Model -> Model
carryDraft old new =
    if isDirty old then
        { new | mode = old.mode, body = MarkdownEditor.setValue (MarkdownEditor.value old.body) new.body, impact = Select.setValue (Select.value old.impact) new.impact }

    else
        new


{-| The first update of an incident needs an impact; the ones after it follow the post.
-}
needsImpact : Model -> Bool
needsImpact model =
    Remote.toMaybe model.post == Just Nothing


impactMissing : Model -> Bool
impactMissing model =
    needsImpact model && Select.value model.impact == Nothing


load : Context -> Int -> Cmd Msg
load ctx number =
    Status.postForIncident (Settings.locale ctx.settings) number GotPost


{-| The model, what to run, what to tell Main, and whether the timeline has a new public event to fetch.
-}
update : Context -> Int -> Msg -> Model -> ( Model, Cmd Msg, { outs : List Out, fetch : Bool } )
update ctx number msg model =
    let
        l =
            Settings.locale ctx.settings

        quiet ( next, cmd ) =
            ( next, cmd, { outs = [], fetch = False } )
    in
    case msg of
        ModeChanged mode ->
            ( { model | mode = mode }, Cmd.none, { outs = [], fetch = False } )

        StateMsg inner ->
            Select.update inner model.state |> Tuple.mapBoth (\s -> { model | state = s }) (Cmd.map StateMsg) |> quiet

        ImpactMsg inner ->
            Select.update inner model.impact |> Tuple.mapBoth (\s -> { model | impact = s }) (Cmd.map ImpactMsg) |> quiet

        BodyMsg inner ->
            MarkdownEditor.update inner model.body |> Tuple.mapBoth (\s -> { model | body = s }) (Cmd.map BodyMsg) |> quiet

        TemplatesMsg inner ->
            Menu.update inner model.templates |> Tuple.mapBoth (\s -> { model | templates = s }) (Cmd.map TemplatesMsg) |> quiet

        Template name ->
            let
                ( state, text ) =
                    Copy.template l name
            in
            ( { model | state = Select.setValue (Just state) model.state, body = MarkdownEditor.setValue text model.body }, Cmd.none, { outs = [], fetch = False } )

        GotPost (Ok post) ->
            ( { model | post = Remote.Loaded post, state = Select.setValue (Just (nextState post)) model.state }, Cmd.none, { outs = [], fetch = False } )

        GotPost (Err failure) ->
            ( { model | post = Remote.Failed failure }, Cmd.none, { outs = endsOn failure, fetch = False } )

        NoOp ->
            ( model, Cmd.none, { outs = [], fetch = False } )

        PostIt ->
            case ( Select.value model.state, bodyOf model ) of
                ( Just state, text ) ->
                    if model.posting then
                        ( model, Cmd.none, { outs = [], fetch = False } )

                    else if impactMissing model then
                        ( { model | tried = True }, Klar.focus "public-impact" NoOp, { outs = [], fetch = False } )

                    else if String.isEmpty text then
                        ( { model | tried = True }, Cmd.map BodyMsg (MarkdownEditor.focus model.body), { outs = [], fetch = False } )

                    else
                        let
                            ( keys, cmd ) =
                                Status.postUpdate l number { state = state, body = text, impact = Select.value model.impact } Posted model.keys
                        in
                        ( { model | posting = True, tried = False, keys = keys }, cmd, { outs = [], fetch = False } )

                _ ->
                    ( model, Cmd.none, { outs = [], fetch = False } )

        Posted reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> posted l result { model | keys = keys })


posted : Locale -> Result Remote.Problem Post -> Model -> ( Model, Cmd Msg, { outs : List Out, fetch : Bool } )
posted l result model =
    case result of
        Ok post ->
            ( { model
                | posting = False
                , post = Remote.Loaded (Just post)
                , body = MarkdownEditor.setValue "" model.body
                , state = Select.setValue (Just (nextState (Just post))) model.state
                , impact = Select.clear model.impact
              }
            , Cmd.none
            , { outs = [ Notify Theme.Success (Copy.postedNote l) ], fetch = True }
            )

        Err failure ->
            ( { model | posting = False }
            , Cmd.none
            , { outs =
                    if KlarApi.sessionEnded failure then
                        [ SessionEnded ]

                    else
                        [ Notify Theme.Danger (Api.explain l failure) ]
              , fetch = False
              }
            )


endsOn : Remote.Problem -> List Out
endsOn failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


{-| After a post, the state that usually comes next.
-}
nextState : Maybe Post -> String
nextState post =
    case Maybe.map .state post of
        Just "investigating" ->
            "identified"

        Just "identified" ->
            "monitoring"

        Just "monitoring" ->
            "resolved"

        _ ->
            "investigating"


tone : String -> Theme.Tone
tone state =
    case state of
        "resolved" ->
            Theme.Success

        "monitoring" ->
            Theme.Info

        _ ->
            Theme.Warning


impactTone : String -> Theme.Tone
impactTone impact =
    if impact == "major" then
        Theme.Danger

    else
        Theme.Warning


{-| The composer. `note` is the internal note card, shown while the mode is Internal.
-}
view : Context -> (Msg -> msg) -> Model -> Html msg -> Html msg
view ctx toMsg model note =
    let
        l =
            Settings.locale ctx.settings

        switch =
            SegmentedControl.view
                [ SegmentedControl.label (Copy.publicMode l)
                , SegmentedControl.id "update-mode"
                , SegmentedControl.options
                    [ SegmentedControl.option Internal (Copy.internalNote l)
                    , SegmentedControl.option Public (Copy.publicUpdate l)
                    ]
                , SegmentedControl.selected model.mode
                , SegmentedControl.onChange ModeChanged
                , SegmentedControl.settings ctx.settings
                ]
    in
    Layout.stack [ Layout.gap 3 ]
        [ Html.map toMsg switch
        , case model.mode of
            Internal ->
                note

            Public ->
                Html.map toMsg (publicCard ctx model)
        ]


publicCard : Context -> Model -> Html Msg
publicCard ctx model =
    let
        l =
            Settings.locale ctx.settings

        existing =
            Remote.toMaybe model.post |> Maybe.andThen identity

        text =
            bodyOf model

        whenTried wrong message =
            if model.tried && wrong then
                Just message

            else
                Nothing

        states =
            List.map (\s -> Select.option s (Copy.stateName l s)) [ "investigating", "identified", "monitoring", "resolved" ]

        impacts =
            List.map (\s -> Select.option s (Copy.impactName l s)) [ "degraded", "partial", "major" ]
    in
    Card.view [ Card.title (Copy.postHeading l (existing /= Nothing)), Card.headingLevel 2, Card.id "public-update" ]
        [ Layout.stack [ Layout.gap 3 ]
            [ Html.small [] [ Html.text (Copy.publicModeHint l) ]
            , Layout.row [ Layout.gap 3, Layout.wrap, Layout.alignEnd ]
                ([ Select.view StateMsg [ Select.label (Copy.stateLabel l), Select.options states, Select.settings ctx.settings ] model.state ]
                    ++ (if needsImpact model then
                            [ Select.view ImpactMsg
                                [ Select.label (Copy.impactLabel l)
                                , Select.options impacts
                                , Select.placeholder (Copy.chosen l)
                                , Select.required
                                , Select.errorMaybe (whenTried (impactMissing model) (Copy.impactRequired l))
                                , Select.settings ctx.settings
                                ]
                                model.impact
                            ]

                        else
                            []
                       )
                    ++ [ Menu.view TemplatesMsg
                            [ Menu.label (Copy.templateMenu l)
                            , Menu.items (List.map (\name -> Menu.item (Copy.templateName l name) (Template name)) Copy.templateOptions)
                            , Menu.settings ctx.settings
                            ]
                            model.templates
                       ]
                )
            , MarkdownEditor.view BodyMsg
                [ MarkdownEditor.label (Copy.publicUpdate l)
                , MarkdownEditor.labelHidden
                , MarkdownEditor.placeholder (Copy.publicPlaceholder l)
                , MarkdownEditor.rows 4
                , MarkdownEditor.maxLength 2000
                , MarkdownEditor.errorMaybe (whenTried (String.isEmpty text) (Copy.bodyRequired l))
                , MarkdownEditor.settings ctx.settings
                ]
                model.body
            , preview ctx model text
            , Layout.row [ Layout.justifyEnd ]
                [ Button.view
                    [ Button.primary
                    , Button.id "public-post"
                    , Button.loading model.posting
                    , Button.onClick PostIt
                    , Button.settings ctx.settings
                    ]
                    (Copy.posting l)
                ]
            ]
        ]


preview : Context -> Model -> String -> Html Msg
preview ctx model text =
    let
        l =
            Settings.locale ctx.settings
    in
    Card.view [ Card.title (Copy.previewHeading l), Card.headingLevel 3, Card.id "public-preview" ]
        [ Layout.stack [ Layout.gap 2 ]
            [ Layout.row [ Layout.gap 2, Layout.alignCenter ]
                [ case Select.value model.state of
                    Just s ->
                        Badge.view [ Badge.tone (tone s), Badge.settings ctx.settings ] (Copy.stateName l s)

                    Nothing ->
                        Html.text ""
                , case ( needsImpact model, Select.value model.impact ) of
                    ( True, Just i ) ->
                        Badge.view [ Badge.tone (impactTone i), Badge.outline, Badge.settings ctx.settings ] (Copy.impactName l i)

                    _ ->
                        Html.text ""
                ]
            , if String.isEmpty text then
                Html.small [] [ Html.text (Copy.previewEmpty l) ]

              else
                Markdown.view [ Markdown.settings ctx.settings ] text
            ]
        ]
