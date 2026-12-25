module Page.CustomerForm exposing
    ( Mode(..)
    , Model
    , Msg
    , dirty
    , failure
    , init
    , saved
    , update
    , view
    )

{-| Create and edit a customer (plan screen 9): the fields, the repeating rows of site
addresses (`Spec.rows`), a masked organisation number and postal code, the save with its
Idempotency-Key, server messages on the field of the row that caused them, and a stale version:
the draft stays and the person takes in the latest version before saving again.
-}

import Api exposing (Failure)
import Api.Customers as Customers exposing (Detail)
import Context exposing (Context)
import Copy.Customers as Words
import Html exposing (Html)
import Html.Attributes
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.MaskedInput as MaskedInput
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Page.CustomerForm.Conflict as Conflict
import Page.CustomerForm.Declaration as Declaration exposing (SiteFields, fields, form)
import Ui
import Ui.FormFrame as FormFrame


type Mode
    = Create
    | Edit Int


type alias Model =
    { mode : Mode
    , form : Form.State ()
    , base : Remote Detail
    , depots : Remote (List Api.Depot)
    , latest : Remote Detail
    , conflict : ConflictResolver.State
    , merged : Bool
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    }


type Msg
    = FormMsg Form.Msg
    | GotDetail (Result Failure Detail)
    | RetryDetail
    | GotDepots (Result Failure (List Api.Depot))
    | RetryDepots
    | Save
    | Saved Submission.Ticket (Result Failure Detail)
    | GotLatest (Result Failure Detail)
    | RetryLatest
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( String, Maybe String ))
    | NoOp


init : String -> Mode -> ( Model, Cmd Msg )
init seed mode =
    ( { mode = mode
      , form = Form.markClean (Form.init form)
      , base =
            case mode of
                Create ->
                    Remote.NotAsked

                Edit _ ->
                    Remote.Loading
      , depots = Remote.Loading
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "customer-conflict"
      , merged = False
      , attempt = Nothing
      , seed = seed
      , counter = 0
      }
    , Cmd.batch
        [ loadDepots
        , case mode of
            Create ->
                Cmd.none

            Edit id ->
                loadDetail id GotDetail
        ]
    )


loadDepots : Cmd Msg
loadDepots =
    Api.get "/api/depots" Api.depotsDecoder GotDepots


loadDetail : Int -> (Result Failure Detail -> Msg) -> Cmd Msg
loadDetail id toMsg =
    Api.get ("/api/customers/" ++ String.fromInt id) Customers.detailDecoder toMsg


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


{-| Unsaved changes: Main hands this to the leave guard.
-}
dirty : Model -> Bool
dirty model =
    Form.isDirty model.form


{-| The customer a successful save answered with, for Main to open and announce.
-}
saved : Msg -> Maybe Detail
saved msg =
    case msg of
        Saved _ (Ok detail) ->
            Just detail

        _ ->
            Nothing


failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotDetail (Err f) ->
            Just f

        GotDepots (Err f) ->
            Just f

        Saved _ (Err f) ->
            Just f

        GotLatest (Err f) ->
            Just f

        _ ->
            Nothing


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        problem result =
            Result.mapError Api.failureProblem result
    in
    case msg of
        FormMsg inner ->
            Form.update form inner model.form
                |> Tuple.mapBoth (\state -> { model | form = state }) (Cmd.map FormMsg)

        GotDetail result ->
            case result of
                Ok detail ->
                    ( { model
                        | base = Remote.settle model.base (Ok detail)
                        , form = Form.init form |> Declaration.fill (Declaration.valuesOf detail) |> Form.markClean
                      }
                    , Cmd.none
                    )

                Err _ ->
                    ( { model | base = Remote.settle model.base (problem result) }, Cmd.none )

        RetryDetail ->
            case model.mode of
                Edit id ->
                    ( { model | base = Remote.refresh model.base }, loadDetail id GotDetail )

                Create ->
                    ( model, Cmd.none )

        GotDepots result ->
            ( { model | depots = Remote.settle model.depots (problem result) }, Cmd.none )

        RetryDepots ->
            ( { model | depots = Remote.refresh model.depots }, loadDepots )

        Save ->
            if submitting model then
                ( model, Cmd.none )

            else
                save ctx model

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\d -> Words.saved ctx.locale d.row.name) |> Result.mapError Api.submissionError)
                        form
                        model.form

                answered =
                    { model | form = state, attempt = Ui.attemptAnswered (Result.toMaybe (swap result)) model.attempt }
            in
            case result of
                Ok detail ->
                    ( { answered | form = Form.markClean state, base = Remote.Loaded detail, attempt = Nothing, latest = Remote.NotAsked, merged = False }, Cmd.map FormMsg cmd )

                Err f ->
                    case ( f.status == 409 && f.code == "conflict", model.mode ) of
                        ( True, Edit id ) ->
                            ( { answered | latest = Remote.refresh model.latest, merged = False }, Cmd.batch [ Cmd.map FormMsg cmd, loadDetail id GotLatest ] )

                        _ ->
                            ( answered, Cmd.map FormMsg cmd )

        GotLatest result ->
            case ( result, Remote.toMaybe model.base ) of
                ( Ok theirs, Just loaded ) ->
                    let
                        clashes =
                            Conflict.conflictFields ctx.locale loaded model.form theirs
                                |> List.filter (\f -> Result.toMaybe (ConflictResolver.resolved Conflict.ids [ f ] model.conflict) == Nothing)
                    in
                    if List.isEmpty clashes then
                        -- nothing clashes: take in what the other person changed and keep the draft's own changes
                        ( { model | form = Conflict.merge ctx.locale loaded theirs model.conflict model.form, base = Remote.Loaded theirs, latest = Remote.NotAsked, merged = True }, Klar.focus "customer-merged" NoOp )

                    else
                        ( { model | latest = Remote.settle model.latest (Ok theirs) }, Klar.focus "customer-conflict-alert" NoOp )

                _ ->
                    ( { model | latest = Remote.settle model.latest (problem result) }, Cmd.none )

        RetryLatest ->
            case model.mode of
                Edit id ->
                    ( { model | latest = Remote.refresh model.latest }, loadDetail id GotLatest )

                Create ->
                    ( model, Cmd.none )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict
                |> Tuple.mapBoth (\conflict -> { model | conflict = conflict }) (Cmd.map ConflictMsg)

        Merged _ ->
            case ( Remote.toMaybe model.latest, Remote.toMaybe model.base ) of
                ( Just theirs, Just loaded ) ->
                    ( { model
                        | form = Conflict.merge ctx.locale loaded theirs model.conflict model.form
                        , base = Remote.Loaded theirs
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                        , merged = True
                      }
                      -- the resolver goes away with the button that was pressed; the next step is to save
                    , Klar.focus "form-save" NoOp
                    )

                _ ->
                    ( model, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


swap : Result a b -> Result b a
swap result =
    case result of
        Ok a ->
            Err a

        Err b ->
            Ok b


save : Context -> Model -> ( Model, Cmd Msg )
save ctx model =
    let
        attempt =
            Form.submit ctx.locale form model.form

        next =
            { model | form = attempt.state, merged = False }
    in
    case attempt.request of
        Nothing ->
            ( next, Cmd.map FormMsg attempt.cmd )

        Just request ->
            let
                version =
                    case model.mode of
                        Edit _ ->
                            Remote.toMaybe model.base |> Maybe.map (\d -> d.row.version)

                        Create ->
                            Nothing

                body =
                    Declaration.encode version request.values

                ( key, remembered ) =
                    Ui.attemptKey (model.seed ++ "-customer-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)

                ( method, path ) =
                    case model.mode of
                        Edit id ->
                            ( "PUT", "/api/customers/" ++ String.fromInt id )

                        Create ->
                            ( "POST", "/api/customers" )
            in
            ( { next | attempt = remembered, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.send method path (Just key) (Just body) Customers.detailDecoder (Saved request.ticket)
                ]
            )


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        ( title, back ) =
            case model.mode of
                Create ->
                    ( Words.word locale "new", "/customers" )

                Edit id ->
                    ( Words.word locale "edit" ++ (Remote.toMaybe model.base |> Maybe.map (\d -> " " ++ d.row.number) |> Maybe.withDefault ""), "/customers/" ++ String.fromInt id )
    in
    FormFrame.frame { title = title, back = { href = back, label = Words.word locale "cancel" } }
        (case model.mode of
            Create ->
                [ formView ctx model back ]

            Edit _ ->
                RemoteView.view [ RemoteView.id "customer-form-load", RemoteView.onRetry RetryDetail, RemoteView.settings ctx.settings ]
                    model.base
                    (\_ -> [ formView ctx model back ])
        )


siteCard : Context -> Model -> Form.View Msg -> Int -> SiteFields -> Html Msg
siteCard ctx model bound i row =
    let
        s =
            ctx.settings

        locale =
            ctx.locale

        depots =
            Remote.map (List.map (\d -> Select.option d.id (d.name ++ " (" ++ d.city ++ ")"))) model.depots
    in
    Card.view [ Card.title (Words.word locale "address" ++ " " ++ String.fromInt (i + 1)), Card.headingLevel 3 ]
        [ Layout.stack [ Layout.gap 3 ]
            [ FormLayout.grid 2
                [ Form.textInput bound row.label [ TextInput.settings s ]
                , Form.textInput bound row.street [ TextInput.settings s ]
                , Form.maskedInput bound row.postalCode [ MaskedInput.settings s ]
                , Form.select bound row.depot depots [ Select.onRetry RetryDepots, Select.settings s ]
                , FormLayout.fullRow (Form.textInput bound row.accessNote [ TextInput.settings s ])
                ]
            , Form.removeRow bound fields.addresses i [ Button.danger, Button.small ]
            ]
        ]


conflictView : Context -> Model -> Html Msg
conflictView ctx model =
    let
        locale =
            ctx.locale

        s =
            ctx.settings

        draft =
            model.form
    in
    case ( model.latest, Remote.toMaybe model.base ) of
        ( Remote.NotAsked, _ ) ->
            Html.text ""

        ( latest, loaded ) ->
            Html.div [ Html.Attributes.id "customer-conflict-view" ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.id "customer-conflict-alert", Alert.title (Words.word locale "conflictTitle"), Alert.settings s ] (Words.word locale "conflictBody")
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry RetryLatest, ConflictResolver.settings s ]
                    { label = Words.word locale "conflictTitle"
                    , ids = Conflict.ids
                    , fields =
                        case loaded of
                            Just base ->
                                Remote.map (Conflict.conflictFields locale base draft) latest

                            Nothing ->
                                Remote.map (\_ -> []) latest
                    }
                    model.conflict
                ]


formView : Context -> Model -> String -> Html Msg
formView ctx model back =
    let
        s =
            ctx.settings

        locale =
            ctx.locale

        bound =
            Form.bind locale FormMsg form model.form

        busy =
            submitting model

        segments =
            Remote.Loaded (List.map (\code -> Select.option code (Words.segmentName locale code)) [ "pharmacy", "building", "grocery", "retail", "webshop", "public" ])

        classes =
            Remote.Loaded (List.map (\code -> Select.option code (Words.word locale code)) [ "standard", "priority" ])
    in
    Layout.stack [ Layout.gap 4 ]
        [ conflictView ctx model
        , if model.merged then
            Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.id "customer-merged", Alert.settings s ] (Words.word locale "latestTaken")

          else
            Html.text ""
        , FormLayout.view [ FormLayout.id "customer-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving busy ]
            [ Form.summary bound
            , FormLayout.section (Words.word locale "detailsSection")
                ""
                [ FormLayout.grid 2
                    [ Form.textInput bound fields.name [ TextInput.settings s ]
                    , Form.maskedInput bound fields.orgNo [ MaskedInput.settings s ]
                    , Form.select bound fields.segment segments [ Select.settings s ]
                    , Form.select bound fields.serviceClass classes [ Select.settings s ]
                    ]
                ]
            , FormLayout.section (Words.word locale "contactSection")
                ""
                [ FormLayout.grid 2
                    [ Form.textInput bound fields.contact [ TextInput.settings s ]
                    , Form.textInput bound fields.phone [ TextInput.settings s ]
                    , Form.textInput bound fields.email [ TextInput.settings s ]
                    , Form.textInput bound fields.invoiceRef [ TextInput.settings s ]
                    , FormLayout.fullRow (Form.textArea bound fields.note [ TextArea.rows 3, TextArea.settings s ])
                    ]
                ]
            , FormLayout.section (Words.word locale "addressesSection")
                (Words.word locale "addressesHint")
                (List.indexedMap (siteCard ctx model bound) (Form.rowFields fields.addresses model.form)
                    ++ [ Form.addRow bound fields.addresses [ Button.secondary, Button.id "customer-add-address" ] (Words.word locale "addAddress") ]
                )
            , FormLayout.unsavedFlag [ FormLayout.settings s ] (Form.isDirty model.form)
            , FormFrame.actions
                { settings = s
                , busy = busy
                , submission = Form.submission model.form
                , onRetry = Save
                , cancelHref = back
                , cancelLabel = Words.word locale "cancel"
                , saveLabel =
                    case model.mode of
                        Edit _ ->
                            Words.word locale "save"

                        Create ->
                            Words.word locale "create"
                }
            ]
        ]
