module Page.ReviewForm exposing (Fields, Model, Msg, Values, conflictFields, fillForm, form, init, isDirty, update, view)

{-| One review form (screen 20): a rating from 1 to 5 and a comment for each competency
(`Spec.rows`), an overall rating, a Markdown summary and two text fields. Save keeps a
draft, Submit locks the form. From `shared` the employee sees the self form beside the
manager's in `Compare` and acknowledges the result.
-}

import Api
import Api.Goal as Goal exposing (Goal)
import Api.Review as Review exposing (Competency)
import Context exposing (Context, Out(..))
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.Compare as Compare
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.MarkdownEditor as MarkdownEditor
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.Goals as Goals
import Route
import Ui
import Ui.Conflict as Conflict
import Ui.Review as Texts



-- The declaration


type alias RowFields =
    { competency : Form.Field String
    , rating : Form.Field (Maybe Int)
    , comment : Form.Field String
    }


type alias RowValues =
    { competency : String
    , rating : Maybe Int
    , comment : Maybe String
    }


type alias Fields =
    { overall : Form.Field (Maybe Int)
    , summary : Form.Field String
    , strengths : Form.Field String
    , growth : Form.Field String
    , competencies : Form.Field (Form.Rows RowFields)
    }


type alias Values =
    { overall : Maybe Int
    , summary : Maybe String
    , strengths : Maybe String
    , growth : Maybe String
    , competencies : List RowValues
    }


words : String -> String -> Locale -> String
words nb en locale =
    Locale.pick locale { nb = nb, en = en }


row : Form.Form () RowFields RowValues
row =
    Spec.define "competency" RowFields RowValues
        |> Spec.with (Spec.text "Competency" |> Spec.required |> Spec.serverKey "competency")
        |> Spec.with (Spec.choice Ids.int "Rating" |> Spec.label (words "Vurdering" "Rating") |> Spec.serverKey "rating")
        |> Spec.with (Spec.text "Comment" |> Spec.label (words "Kommentar" "Comment") |> Spec.rules [ Validate.maxLength 1000 ] |> Spec.serverKey "comment")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "review" Fields Values
        |> Spec.with (Spec.choice Ids.int "Overall rating" |> Spec.label (words "Totalvurdering" "Overall rating") |> Spec.serverKey "overall")
        |> Spec.with (Spec.text "Summary" |> Spec.label (words "Oppsummering" "Summary") |> Spec.rules [ Validate.maxLength 4000 ] |> Spec.serverKey "summary")
        |> Spec.with (Spec.text "Strengths" |> Spec.label (words "Styrker" "Strengths") |> Spec.rules [ Validate.maxLength 1000 ] |> Spec.serverKey "strengths")
        |> Spec.with (Spec.text "Growth" |> Spec.label (words "Utviklingsområder" "Areas to grow") |> Spec.rules [ Validate.maxLength 1000 ] |> Spec.serverKey "growth")
        |> Spec.with (Spec.rows { label = "Competencies", item = words "Kompetanse" "Competency" } row |> Spec.label (words "Kompetanser" "Competencies") |> Spec.serverKey "competencies")
        |> Spec.build


fields : Fields
fields =
    Form.fields form


ratingOptions : List (Select.Option Int)
ratingOptions =
    List.map (\n -> Select.option n (String.fromInt n)) [ 1, 2, 3, 4, 5 ]


{-| The form's state from values: what a saved form shows again.
-}
fillForm : Values -> Form.State () -> Form.State ()
fillForm v state =
    state
        |> Form.set fields.overall v.overall
        |> Form.set fields.summary (Maybe.withDefault "" v.summary)
        |> Form.set fields.strengths (Maybe.withDefault "" v.strengths)
        |> Form.set fields.growth (Maybe.withDefault "" v.growth)
        |> Form.fillRows fields.competencies
            (\c r -> Form.set r.competency c.competency >> Form.set r.rating c.rating >> Form.set r.comment (Maybe.withDefault "" c.comment))
            v.competencies


fromServer : Review.Form -> Values
fromServer f =
    let
        rated n =
            if n > 0 then
                Just n

            else
                Nothing

        text s =
            if s == "" then
                Nothing

            else
                Just s
    in
    { overall = rated f.overall
    , summary = text f.summary
    , strengths = text f.strengths
    , growth = text f.growth
    , competencies = List.map (\c -> { competency = c.competency, rating = rated c.rating, comment = text c.comment }) f.competencies
    }


{-| What stands in the form now, as `fromServer` writes it.
-}
typed : Form.State () -> Values
typed state =
    let
        text control row_ =
            case Form.get control row_ of
                "" ->
                    Nothing

                written ->
                    Just written
    in
    { overall = Form.get fields.overall state
    , summary = text fields.summary state
    , strengths = text fields.strengths state
    , growth = text fields.growth state
    , competencies =
        Form.rowFields fields.competencies state
            |> List.map (\r -> { competency = Form.get r.competency state, rating = Form.get r.rating state, comment = text r.comment state })
    }


{-| The fields of a save that met a newer version of the form: `now` names the competencies.
-}
conflictFields : Locale -> (String -> String) -> Values -> List (Conflict.Field Values)
conflictFields locale competencyLabel now =
    let
        plain =
            Maybe.withDefault ""

        rated =
            Maybe.map String.fromInt >> plain

        of_ name get =
            .competencies >> List.filter (\c -> c.competency == name) >> List.head >> Maybe.andThen get

        put name change v =
            { v
                | competencies =
                    List.map
                        (\c ->
                            if c.competency == name then
                                change c

                            else
                                c
                        )
                        v.competencies
            }

        rowOf { competency } =
            [ Conflict.field (competencyLabel competency ++ words ", vurdering" ", rating" locale)
                { get = of_ competency .rating, set = \x -> put competency (\c -> { c | rating = x }), text = rated }
            , Conflict.field (competencyLabel competency ++ words ", kommentar" ", comment" locale)
                { get = of_ competency .comment, set = \x -> put competency (\c -> { c | comment = x }), text = plain }
            ]
    in
    List.concatMap rowOf now.competencies
        ++ [ Conflict.field (words "Totalvurdering" "Overall rating" locale) { get = .overall, set = \x v -> { v | overall = x }, text = rated }
           , Conflict.field (words "Oppsummering" "Summary" locale) { get = .summary, set = \x v -> { v | summary = x }, text = plain }
           , Conflict.field (words "Styrker" "Strengths" locale) { get = .strengths, set = \x v -> { v | strengths = x }, text = plain }
           , Conflict.field (words "Utviklingsområder" "Areas to grow" locale) { get = .growth, set = \x v -> { v | growth = x }, text = plain }
           ]


body : Int -> Values -> E.Value
body version v =
    let
        text =
            Maybe.withDefault "" >> E.string
    in
    E.object
        [ ( "overall", E.int (Maybe.withDefault 0 v.overall) )
        , ( "summary", text v.summary )
        , ( "strengths", text v.strengths )
        , ( "growth", text v.growth )
        , ( "competencies"
          , E.list
                (\c ->
                    E.object
                        [ ( "competency", E.string c.competency )
                        , ( "rating", E.int (Maybe.withDefault 0 c.rating) )
                        , ( "comment", text c.comment )
                        ]
                )
                v.competencies
          )
        , ( "version", E.int version )
        ]



-- The model


type alias Model =
    { id : Int
    , source : Remote Review.Form
    , form : Form.State ()
    , keys : KlarApi.Keys
    , notice : Maybe ( Theme.Tone, String )
    , conflict : Maybe (List Conflict.Change)
    , busy : Bool
    , goals : Remote (List Goal)
    }


type Msg
    = FormMsg Form.Msg
    | Got (Result Remote.Problem Review.Form)
    | Save
    | SubmitForm
    | Replied Submission.Ticket (KlarApi.Reply Review.Form)
    | Acknowledge
    | Acknowledged (KlarApi.Reply ())
    | NoOp
    | Reload
    | GotGoals (Result Remote.Problem (List Goal))


init : Context -> Int -> ( Model, Cmd Msg )
init ctx id =
    ( { id = id, source = Remote.Loading, form = Form.init form, keys = Context.keys ctx "review-form", notice = Nothing, conflict = Nothing, busy = False, goals = Remote.NotAsked }
    , load ctx id
    )


load : Context -> Int -> Cmd Msg
load ctx id =
    Api.get (Ui.lang ctx) ("/api/review-forms/" ++ String.fromInt id) Review.formDecoder Got


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, [] )

        Got result ->
            case result of
                Ok f ->
                    ( { model | source = Remote.Loaded f, conflict = Nothing, form = Form.markClean (fillForm (fromServer f) model.form) }, Api.get (Ui.lang ctx) (Goal.path f.employeeId) Goal.listDecoder GotGoals, [] )

                Err failure ->
                    ( { model | source = Remote.Failed failure }, Cmd.none, expired result )

        GotGoals result ->
            ( { model | goals = Remote.settle model.goals result }, Cmd.none, expired result )

        Reload ->
            ( { model | source = Remote.Loading }, load ctx model.id, [] )

        Save ->
            send ctx "PUT" "" model

        SubmitForm ->
            send ctx "POST" "/submit" model

        Replied ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                outcome =
                    result |> Result.map (\_ -> Ui.pick ctx "Lagret." "Saved.") |> Result.mapError KlarApi.submissionError

                ( state, cmd ) =
                    Form.finish ticket outcome form model.form
            in
            case result of
                Ok f ->
                    ( { model
                        | source = Remote.Loaded f
                        , form = Form.markClean (fillForm (fromServer f) state)
                        , keys = keys
                        , conflict = Nothing
                        , busy = False
                        , notice =
                            Just
                                ( Theme.Success
                                , if f.status == "submitted" then
                                    Ui.pick ctx "Skjemaet er levert." "The form was submitted."

                                  else
                                    Ui.pick ctx "Utkastet er lagret." "The draft was saved."
                                )
                      }
                    , if f.status == "submitted" then
                        -- the form is locked, and its buttons are gone
                        Cmd.batch [ Cmd.map FormMsg cmd, Klar.focus "review-said" NoOp ]

                      else
                        Cmd.map FormMsg cmd
                    , []
                    )

                Err failure ->
                    case ( Remote.toMaybe model.source, Remote.extension "current" Review.formDecoder failure ) of
                        ( Just old, Just f ) ->
                            -- saved in another window first: go on from that version, with what was written here on top
                            let
                                found =
                                    Conflict.merge (conflictFields (Ui.lang ctx) (Texts.competencyLabel ctx) (fromServer f))
                                        { base = fromServer old, mine = typed state, theirs = fromServer f }
                            in
                            ( { model
                                | source = Remote.Loaded f
                                , form = state |> fillForm (fromServer f) |> Form.markClean |> fillForm found.merged
                                , conflict = Just found.changes
                                , keys = keys
                                , busy = False
                                , notice = Nothing
                              }
                            , Klar.focus "review-conflict" NoOp
                            , []
                            )

                        _ ->
                            ( { model | form = state, keys = keys, conflict = Nothing, busy = False, notice = Nothing }, Cmd.map FormMsg cmd, expired result )

        Acknowledge ->
            case Remote.toMaybe model.source of
                Just f ->
                    let
                        -- a result that is acknowledged stays so, however often it is said
                        ( keys, cmd ) =
                            Api.writeAnew (Ui.lang ctx)
                                { method = "POST"
                                , url = "/api/review-results/" ++ String.fromInt f.cycleId ++ "/" ++ String.fromInt f.employeeId ++ "/acknowledge"
                                , body = Just (E.object [])
                                }
                                (D.succeed ())
                                Acknowledged
                                model.keys
                    in
                    ( { model | keys = keys, busy = True }, cmd, [] )

                Nothing ->
                    ( model, Cmd.none, [] )

        Acknowledged reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys
            in
            case result of
                Ok () ->
                    ( { model | busy = False, keys = keys, notice = Just ( Theme.Success, Ui.pick ctx "Du har bekreftet resultatet." "You acknowledged the result." ) }
                    , Cmd.batch [ load ctx model.id, Klar.focus "review-said" NoOp ]
                    , []
                    )

                Err failure ->
                    ( { model | busy = False, keys = keys, notice = Just ( Theme.Danger, Ui.explain (Ui.lang ctx) failure ) }, Cmd.none, expired result )

        NoOp ->
            ( model, Cmd.none, [] )


expired : Result Remote.Problem a -> List Out
expired result =
    if Ui.expired result then
        [ SessionEnded ]

    else
        []


send : Context -> String -> String -> Model -> ( Model, Cmd Msg, List Out )
send ctx method suffix model =
    case Remote.toMaybe model.source of
        Nothing ->
            ( model, Cmd.none, [] )

        Just f ->
            if Submission.status (Form.submission model.form) == FormLayout.Submitting then
                ( model, Cmd.none, [] )

            else
                let
                    attempt =
                        Form.submit (Ui.lang ctx) form model.form
                in
                case attempt.request of
                    Just request ->
                        let
                            ( keys, cmd ) =
                                Api.write (Ui.lang ctx)
                                    { method = method, url = "/api/review-forms/" ++ String.fromInt model.id ++ suffix, body = Just (body f.version request.values) }
                                    Review.formDecoder
                                    (Replied request.ticket)
                                    model.keys
                        in
                        ( { model | form = attempt.state, keys = keys, busy = True, notice = Nothing }, Cmd.batch [ Cmd.map FormMsg attempt.cmd, cmd ], [] )

                    Nothing ->
                        ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, [] )



-- View


view : Context -> Model -> Html Msg
view ctx model =
    case model.source of
        Remote.Loaded f ->
            page ctx model f

        _ ->
            Layout.stack [ Layout.gap 4 ]
                (PageHeader.view [ PageHeader.title (Ui.pick ctx "Vurderingsskjema" "Review form") ]
                    :: Ui.block ctx Reload "review-form" model.source (\_ -> [])
                )


page : Context -> Model -> Review.Form -> Html Msg
page ctx model f =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 6 ]
        ([ PageHeader.view
            [ PageHeader.title (Texts.kindLabel ctx f.kind ++ ": " ++ f.employeeName)
            , PageHeader.subtitle (f.cycleName ++ " · " ++ t "Frist " "Due " ++ Ui.day ctx f.due)
            , PageHeader.backLink { href = Route.href Route.Reviews, label = t "Vurderinger" "Reviews" }
            , PageHeader.actions [ Badge.status (Texts.formTone f.status) (Texts.formStatus ctx f.status) ]
            ]
         , case model.notice of
            Just ( tone, text ) ->
                Ui.landing "review-said" [ Alert.view [ Alert.tone tone, Alert.polite, Alert.id "review-notice", Alert.settings ctx.settings ] text ]

            Nothing ->
                Html.text ""
         , Goals.summary ctx model.goals
         , if f.canEdit then
            editor ctx model f

           else if notOpenYet f then
            Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.id "review-not-open", Alert.settings ctx.settings ]
                (t "Du kan skrive denne når egenvurderingene er ferdige." "You can write this when the self reviews are done.")

           else
            readOnly ctx f
         ]
            ++ acknowledgement ctx model f
            ++ compare ctx f
        )


{-| A manager's review that waits for the self reviews: there is nothing to read in it either.
-}
notOpenYet : Review.Form -> Bool
notOpenYet f =
    f.kind == "manager" && f.cycleStatus == "self" && f.status /= "submitted"


editor : Context -> Model -> Review.Form -> Html Msg
editor ctx model f =
    let
        t =
            Ui.pick ctx

        v =
            Form.bind (Ui.lang ctx) FormMsg form model.form

        saving =
            Submission.status (Form.submission model.form) == FormLayout.Submitting
    in
    FormLayout.view [ FormLayout.id "review", FormLayout.onSubmit SubmitForm, FormLayout.saving saving, FormLayout.settings ctx.settings ]
        [ Conflict.view ctx "review-conflict" model.conflict
        , Form.summary v
        , FormLayout.section (t "Kompetanser" "Competencies")
            (t "Vurder hver kompetanse fra 1 til 5." "Rate each competency from 1 to 5.")
            (List.indexedMap
                (\i r ->
                    FormLayout.grid 2
                        [ Layout.stack [ Layout.gap 2 ]
                            [ Text.strong (Texts.competencyLabel ctx (Form.get r.competency model.form))
                            , Form.segmented v r.rating ratingOptions []
                            ]
                        , Form.textInput v r.comment [ TextInput.settings ctx.settings ]
                        ]
                )
                (Form.rowFields fields.competencies model.form)
            )
        , FormLayout.section (t "Totalvurdering" "Overall")
            ""
            [ Form.segmented v fields.overall ratingOptions []
            , Form.markdownEditor v fields.summary [ MarkdownEditor.rows 6, MarkdownEditor.maxLength 4000 ]
            , FormLayout.grid 2
                [ Form.textArea v fields.strengths [ TextArea.rows 3, TextArea.settings ctx.settings ]
                , Form.textArea v fields.growth [ TextArea.rows 3, TextArea.settings ctx.settings ]
                ]
            ]
        , FormLayout.unsavedFlag [ FormLayout.settings ctx.settings ] (Form.isDirty model.form)
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry SubmitForm, FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Layout.spacer
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href Route.Reviews)), Button.settings ctx.settings ] (t "Avbryt" "Cancel")
            , Button.view [ Button.secondary, Button.id "save-review", Button.onClick Save, Button.loading saving, Button.settings ctx.settings ] (t "Lagre utkast" "Save draft")
            , Button.view [ Button.primary, Button.submit, Button.icon Icon.check, Button.id "submit-review", Button.loading saving, Button.settings ctx.settings ] (t "Lever" "Submit")
            ]
        ]


readOnly : Context -> Review.Form -> Html Msg
readOnly ctx f =
    let
        t =
            Ui.pick ctx

        rating n =
            if n > 0 then
                String.fromInt n ++ " / 5"

            else
                "-"
    in
    Card.view [ Card.title (t "Innhold" "Content"), Card.id "review-readonly" ]
        [ DescriptionList.view [ DescriptionList.settings ctx.settings ]
            (List.map
                (\c ->
                    DescriptionList.text (Texts.competencyLabel ctx c.competency)
                        (rating c.rating
                            ++ (if c.comment == "" then
                                    ""

                                else
                                    " · " ++ c.comment
                               )
                        )
                )
                f.competencies
                ++ [ DescriptionList.text (t "Totalvurdering" "Overall") (rating f.overall)
                   , DescriptionList.text (t "Styrker" "Strengths") (orDash f.strengths)
                   , DescriptionList.text (t "Utviklingsområder" "Areas to grow") (orDash f.growth)
                   ]
            )
        , Layout.stack [ Layout.gap 2 ]
            [ Text.strong (t "Oppsummering" "Summary")
            , if f.summary == "" then
                Text.muted "-"

              else
                Markdown.view [ Markdown.settings ctx.settings ] f.summary
            ]
        ]


orDash : String -> String
orDash s =
    if s == "" then
        "-"

    else
        s


acknowledgement : Context -> Model -> Review.Form -> List (Html Msg)
acknowledgement ctx model f =
    let
        t =
            Ui.pick ctx
    in
    if f.canAcknowledge then
        [ Card.view [ Card.title (t "Sluttresultat" "Final result"), Card.id "review-result" ]
            [ Text.paragraph (t "Din endelige vurdering er " "Your final rating is " ++ String.fromInt f.final ++ " / 5.")
            , Button.view [ Button.primary, Button.id "acknowledge-review", Button.loading model.busy, Button.onClick Acknowledge, Button.settings ctx.settings ] (t "Bekreft at jeg har lest" "Acknowledge")
            ]
        ]

    else if f.shared && f.final > 0 then
        [ Text.muted
            (t "Sluttvurdering: " "Final rating: "
                ++ String.fromInt f.final
                ++ " / 5"
                ++ (if f.acknowledged then
                        t " · bekreftet" " · acknowledged"

                    else
                        ""
                   )
            )
        ]

    else
        []


type alias Side =
    { key : String
    , heading : String
    , overall : Int
    , summary : String
    , strengths : String
    , growth : String
    , competencies : List Competency
    }


compare : Context -> Review.Form -> List (Html Msg)
compare ctx f =
    case f.counterpart of
        Nothing ->
            []

        Just c ->
            let
                t =
                    Ui.pick ctx

                mine =
                    { key = f.kind, heading = Texts.kindLabel ctx f.kind, overall = f.overall, summary = f.summary, strengths = f.strengths, growth = f.growth, competencies = f.competencies }

                other =
                    { key = c.kind, heading = Texts.kindLabel ctx c.kind ++ " (" ++ c.authorName ++ ")", overall = c.overall, summary = c.summary, strengths = c.strengths, growth = c.growth, competencies = c.competencies }

                ordered =
                    if f.kind == "self" then
                        [ mine, other ]

                    else
                        [ other, mine ]

                rating side name =
                    side.competencies
                        |> List.filter (\r -> r.competency == name)
                        |> List.head
                        |> Maybe.map (.rating >> String.fromInt)
                        |> Maybe.withDefault "-"
            in
            [ Card.view [ Card.title (t "Egen og leders vurdering" "Self beside manager"), Card.id "review-compare" ]
                [ Compare.view [ Compare.id "review-compare-table", Compare.settings ctx.settings ]
                    { ariaLabel = t "Egen og leders vurdering" "Self and manager review"
                    , ids = Ids.string
                    , id = .key
                    , header = \side -> Html.text side.heading
                    , fields =
                        List.map (\name -> Compare.text (Texts.competencyLabel ctx name) (\side -> rating side name)) Review.competencyIds
                            ++ [ Compare.text (t "Totalvurdering" "Overall") (.overall >> String.fromInt)
                               , Compare.longText (t "Oppsummering" "Summary") .summary
                               , Compare.longText (t "Styrker" "Strengths") .strengths
                               , Compare.longText (t "Utviklingsområder" "Areas to grow") .growth
                               ]
                    }
                    ordered
                ]
            ]
