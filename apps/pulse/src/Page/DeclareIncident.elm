module Page.DeclareIncident exposing (Model, Msg, init, update, view)

{-| Screen 17, `/incidents/new`: declare an incident in three steps (recipe 5). What happened (title,
severity, service searched on the server), the impact, and a review that lists who level by level will be
paged right now (`/policies/:id/now` of the service's policy). One idempotency key per declaration and a
`sending` flag, so two fast presses declare one incident.
-}

import Api
import Api.Catalogue as Catalogue
import Api.Incidents as Incidents
import Context exposing (Context, Out(..))
import Copy.Incidents exposing (severityName)
import Dict
import Html exposing (Html)
import Json.Decode as D
import Json.Encode as E
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Stepper as Stepper
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Klar.Validate as Validate
import Route
import Url
import Url.Parser
import Url.Parser.Query


type Step
    = What
    | Impact
    | Review


type alias Fields =
    { title : Form.Field String
    , severity : Form.Field (Maybe String)
    , service : Form.Field (Maybe String)
    , customerImpact : Form.Field Bool
    , summary : Form.Field String
    }


type alias Values =
    { title : String, severity : String, service : String, customerImpact : Bool, summary : Maybe String }


form : Form.Form Step Fields Values
form =
    Spec.define "declare" Fields Values
        |> Spec.step What (named "What happened" "Hva skjedde")
        |> Spec.with (Spec.text "Title" |> Spec.label (named "Title" "Tittel") |> Spec.required |> Spec.rules [ Validate.minLength 5, Validate.maxLength 140 ] |> Spec.serverKey "title")
        |> Spec.with (Spec.choice Ids.string "Severity" |> Spec.label (named "Severity" "Alvorlighet") |> Spec.required |> Spec.serverKey "severity")
        |> Spec.with (Spec.choice Ids.string "Service" |> Spec.label (named "Service" "Tjeneste") |> Spec.required |> Spec.serverKey "serviceKey")
        |> Spec.step Impact (named "Impact" "Konsekvens")
        |> Spec.with (Spec.toggle "Customers are affected" |> Spec.label (named "Customers are affected" "Kunder er berørt") |> Spec.serverKey "customerImpact")
        |> Spec.with (Spec.text "Summary" |> Spec.label (named "Summary" "Sammendrag") |> Spec.rules [ Validate.maxLength 4000 ] |> Spec.serverKey "summary")
        |> Spec.step Review (named "Review" "Kontroll")
        |> Spec.build


named : String -> String -> Locale -> String
named en nb locale =
    Locale.pick locale { en = en, nb = nb }


pick : Locale -> String -> String -> String
pick l en nb =
    Locale.pick l { en = en, nb = nb }


fields : Fields
fields =
    Form.fields form


type alias Level =
    { position : Int, delay : Int, target : String, person : Maybe String, gap : Bool }


type alias Model =
    { form : Form.State Step
    , services : Remote (List (Select.Option String))
    , people : Remote (List Level)
    , chosen : Maybe String
    , sending : Bool
    , keys : KlarApi.Keys
    }


type Msg
    = FormMsg Form.Msg
    | GotServices String (Result Remote.Problem (List (Select.Option String)))
    | RetryServices
    | GotPolicy String (Result Remote.Problem (Maybe Int))
    | GotPeople String (Result Remote.Problem (List Level))
    | RetryPeople
    | Next
    | Previous
    | Declared (KlarApi.Reply Incidents.Detail)


{-| `?service=payments&title=...` (the alert inbox) fills the first step.
-}
init : Context -> String -> ( Model, Cmd Msg, List Out )
init ctx query =
    let
        l =
            Settings.locale ctx.settings

        asked name =
            Url.Parser.parse (Url.Parser.query (Url.Parser.Query.string name)) { protocol = Url.Https, host = "", port_ = Nothing, path = "", query = Just query, fragment = Nothing }
                |> Maybe.andThen identity

        service =
            asked "service"
    in
    ( { form =
            Form.init form
                |> Form.set fields.title (Maybe.withDefault "" (asked "title"))
                |> Form.set fields.service service
                |> Form.markClean
      , services = Remote.NotAsked
      , people =
            if service == Nothing then
                Remote.NotAsked

            else
                Remote.Loading
      , chosen = service
      , sending = False
      , keys = KlarApi.keys ctx.keySeed
      }
    , case service of
        Just key ->
            -- answered as the search for "": the field has no typed text yet
            Cmd.batch [ searchServices l "" key, loadPolicy l key ]

        Nothing ->
            Cmd.none
    , []
    )


{-| The first word is what the field says, which the answer is matched with; the second is what to look for.
-}
searchServices : Locale -> String -> String -> Cmd Msg
searchServices l typed q =
    Api.get l
        (Catalogue.pickerUrl q)
        (KlarApi.pageDecoder Catalogue.serviceRowDecoder |> D.map (.rows >> List.map (\r -> Select.option r.key (r.name ++ " (" ++ r.key ++ ")"))))
        (GotServices typed)


loadPolicy : Locale -> String -> Cmd Msg
loadPolicy l key =
    Api.get l ("/services/" ++ key) (D.field "policyId" (D.nullable D.int)) (GotPolicy key)


levelDecoder : D.Decoder Level
levelDecoder =
    D.map5 Level
        (D.field "position" D.int)
        (D.field "delayMinutes" D.int)
        (D.oneOf [ D.field "scheduleName" D.string |> D.andThen nonEmpty, D.field "userName" D.string ])
        (D.maybe (D.at [ "user", "name" ] D.string))
        (D.oneOf [ D.field "gap" D.bool, D.succeed False ])


nonEmpty : String -> D.Decoder String
nonEmpty s =
    if String.isEmpty s then
        D.fail "empty"

    else
        D.succeed s


failed : Remote.Problem -> List Out
failed failure =
    if KlarApi.sessionEnded failure then
        [ SessionEnded ]

    else
        []


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                text =
                    Form.query fields.service state

                chosen =
                    Form.get fields.service state

                ( searched, searchCmd ) =
                    if text == Form.query fields.service model.form then
                        ( model.services, Cmd.none )

                    else if String.length text < 1 then
                        ( Remote.NotAsked, Cmd.none )

                    else
                        ( Remote.refresh model.services, searchServices l text text )

                ( people, peopleCmd ) =
                    case ( chosen /= model.chosen, chosen ) of
                        ( True, Just key ) ->
                            ( Remote.Loading, loadPolicy l key )

                        ( True, Nothing ) ->
                            ( Remote.NotAsked, Cmd.none )

                        _ ->
                            ( model.people, Cmd.none )
            in
            ( { model | form = state, services = searched, chosen = chosen, people = people }, Cmd.batch [ Cmd.map FormMsg cmd, searchCmd, peopleCmd ], [] )

        GotServices q result ->
            if q /= Form.query fields.service model.form then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok options ->
                        ( { model | services = Remote.Loaded options }, Cmd.none, [] )

                    Err failure ->
                        ( { model | services = Remote.Failed failure }, Cmd.none, failed failure )

        RetryServices ->
            ( { model | services = Remote.refresh model.services }, searchServices l (Form.query fields.service model.form) (Form.query fields.service model.form), [] )

        GotPolicy key result ->
            if Just key /= model.chosen then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok (Just id) ->
                        ( model, Api.get l ("/policies/" ++ String.fromInt id ++ "/now") (D.field "levels" (D.list levelDecoder)) (GotPeople key), [] )

                    Ok Nothing ->
                        ( { model | people = Remote.Loaded [] }, Cmd.none, [] )

                    Err failure ->
                        ( { model | people = Remote.Failed failure }, Cmd.none, failed failure )

        GotPeople key result ->
            if Just key /= model.chosen then
                ( model, Cmd.none, [] )

            else
                case result of
                    Ok levels ->
                        ( { model | people = Remote.Loaded levels }, Cmd.none, [] )

                    Err failure ->
                        ( { model | people = Remote.Failed failure }, Cmd.none, failed failure )

        RetryPeople ->
            ( { model | people = Remote.Loading }, Maybe.map (loadPolicy l) model.chosen |> Maybe.withDefault Cmd.none, [] )

        Next ->
            if model.sending then
                ( model, Cmd.none, [] )

            else
                let
                    next =
                        Form.advance form model.form
                in
                case next.submit of
                    Just values ->
                        let
                            ( keys, cmd ) =
                                declare ctx model values
                        in
                        ( { model | form = next.state, sending = True, keys = keys }, Cmd.batch [ Cmd.map FormMsg next.cmd, cmd ], [] )

                    Nothing ->
                        ( { model | form = next.state }, Cmd.map FormMsg next.cmd, [] )

        Previous ->
            Form.back form model.form |> (\( state, cmd ) -> ( { model | form = state }, Cmd.map FormMsg cmd, [] ))

        Declared reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> declared l result { model | keys = keys })


declared : Locale -> Result Remote.Problem Incidents.Detail -> Model -> ( Model, Cmd Msg, List Out )
declared l result model =
    case result of
        Ok detail ->
            ( { model | sending = False, form = Form.markClean model.form }
            , Cmd.none
            , [ Notify Theme.Success (pick l "Declared INC-" "Erklærte INC-" ++ String.fromInt detail.row.number), Go (Route.Incident detail.row.number) ]
            )

        Err failure ->
            let
                problems =
                    Dict.toList (KlarApi.fields failure) |> List.map (problemOf l)

                ( state, cmd ) =
                    Form.rejected
                        (if List.isEmpty problems then
                            [ { field = "_", label = pick l "Declare" "Erklær", message = Api.explain l failure, step = Nothing } ]

                         else
                            problems
                        )
                        form
                        model.form
            in
            ( { model | sending = False, form = state }, Cmd.map FormMsg cmd, failed failure )


problemOf : Locale -> ( String, String ) -> Form.Problem Step
problemOf l ( key, message ) =
    case key of
        "title" ->
            Form.problem fields.title message |> onStep What

        "severity" ->
            Form.problem fields.severity message |> onStep What

        "serviceKey" ->
            Form.problem fields.service message |> onStep What

        "summary" ->
            Form.problem fields.summary message |> onStep Impact

        _ ->
            { field = key, label = pick l "Declare" "Erklær", message = message, step = Nothing }


onStep : Step -> Form.Problem Step -> Form.Problem Step
onStep step p =
    { p | step = Just step }


declare : Context -> Model -> Values -> ( KlarApi.Keys, Cmd Msg )
declare ctx model v =
    Api.send (Settings.locale ctx.settings)
        "POST"
        "/incidents"
        (Just
            (E.object
                [ ( "title", E.string v.title )
                , ( "severity", E.string v.severity )
                , ( "serviceKey", E.string v.service )
                , ( "customerImpact", E.bool v.customerImpact )
                , ( "summary", E.string (Maybe.withDefault "" v.summary) )
                ]
            )
        )
        Incidents.detailDecoder
        Declared
        model.keys


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings

        v =
            Form.bind l FormMsg form model.form

        severities =
            List.map (\s -> Select.option s (severityName l s)) [ "sev1", "sev2", "sev3", "sev4" ]

        step =
            Form.currentStep form model.form
    in
    { header =
        PageHeader.view
            [ PageHeader.title (pick l "Declare incident" "Erklær hendelse")
            , PageHeader.backLink { href = Route.href Route.Incidents, label = pick l "Incidents" "Hendelser" }
            ]
    , body =
        FormLayout.view [ FormLayout.id "declare-form", FormLayout.onSubmit Next, FormLayout.saving model.sending ]
            [ Form.stepper v [ Stepper.ariaLabel (pick l "Steps" "Steg") ]
            , Form.summary v
            , Form.stepBody v
                (case step of
                    Just What ->
                        [ Form.textInput v fields.title []
                        , Form.radio v fields.severity severities []
                        , Form.select v fields.service model.services [ Select.serverSearch, Select.onRetry RetryServices ]
                        ]

                    Just Impact ->
                        [ Form.checkbox v fields.customerImpact []
                        , Form.textArea v fields.summary [ TextArea.rows 5 ]
                        ]

                    _ ->
                        reviewed ctx model
                            :: Text.paragraph (pick l "These people will be paged now, level by level, until somebody acknowledges." "Disse blir varslet nå, nivå for nivå, til noen kvitterer.")
                            :: RemoteView.view [ RemoteView.id "declare-people", RemoteView.onRetry RetryPeople, RemoteView.settings ctx.settings ]
                                model.people
                                (\levels ->
                                    if List.isEmpty levels then
                                        [ Text.paragraph (pick l "This service has no escalation policy: nobody will be paged." "Denne tjenesten har ingen eskaleringsregel: ingen blir varslet.") ]

                                    else
                                        [ Stepper.view [ Stepper.vertical, Stepper.ariaLabel (pick l "Who is paged" "Hvem som varsles"), Stepper.settings ctx.settings ] (List.map (levelStep l) levels) ]
                                )
                )
            , FormLayout.actions
                [ Button.view [ Button.id "declare-back", Button.onClick Previous, Button.disabled (step == Just What), Button.settings ctx.settings ] (pick l "Back" "Tilbake")
                , Layout.spacer
                , Button.view [ Button.primary, Button.submit, Button.id "declare-next", Button.loading model.sending, Button.settings ctx.settings ]
                    (if step == Just Review then
                        pick l "Declare and page" "Erklær og varsle"

                     else
                        pick l "Next" "Neste"
                    )
                ]
            ]
    , overlays = []
    }


{-| What is about to be declared, so that a wrong service is seen before people are paged.
-}
reviewed : Context -> Model -> Html Msg
reviewed ctx model =
    let
        l =
            Settings.locale ctx.settings

        summary =
            String.trim (Form.get fields.summary model.form)
    in
    DescriptionList.view [ DescriptionList.settings ctx.settings ]
        ([ DescriptionList.text (named "Title" "Tittel" l) (Form.get fields.title model.form)
         , DescriptionList.text (named "Severity" "Alvorlighet" l) (Form.get fields.severity model.form |> Maybe.map (severityName l) |> Maybe.withDefault "")
         , DescriptionList.text (named "Service" "Tjeneste" l) (Form.chosenOption fields.service model.form |> Maybe.map Select.optionLabel |> Maybe.withDefault (Maybe.withDefault "" model.chosen))
         , DescriptionList.text (named "Customers are affected" "Kunder er berørt" l)
            (if Form.get fields.customerImpact model.form then
                pick l "Yes" "Ja"

             else
                pick l "No" "Nei"
            )
         ]
            ++ (if String.isEmpty summary then
                    []

                else
                    [ DescriptionList.text (named "Summary" "Sammendrag" l) summary ]
               )
        )


levelStep : Locale -> Level -> Stepper.Step
levelStep l level =
    Stepper.step
        (pick l "Level " "Nivå "
            ++ String.fromInt level.position
            ++ ": "
            ++ (case ( level.person, level.gap ) of
                    ( Just name, _ ) ->
                        name ++ " (" ++ level.target ++ ")"

                    ( Nothing, True ) ->
                        level.target ++ pick l " (nobody on call)" " (ingen har vakt)"

                    _ ->
                        level.target
               )
        )
