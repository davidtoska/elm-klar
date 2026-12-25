module Page.OrderForm exposing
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

{-| Create, edit and duplicate an order (plan screen 4). The declaration is in
`Page.OrderForm.Declaration`, the three-way comparison of a 409 in `Page.OrderForm.Conflict`;
this module is the page: loading, the customer search and what it fills in, the save and the layout.
A server-only rule lands on its field (422), a stale version shows the three-way conflict view
(409) and never drops the draft, and a retry of a write that got no answer reuses its key.
-}

import Api exposing (Failure)
import Api.Customers as Customers exposing (AddressRow, Hit)
import Api.Orders as Orders exposing (Detail)
import Context exposing (Context)
import Copy
import Copy.OrderForm as Words
import Copy.OrderPage as OrderWords
import Html exposing (Html)
import Html.Attributes
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.ConflictResolver as ConflictResolver
import Klar.Date as Date
import Klar.DatePicker as DatePicker
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Money as Money
import Klar.MoneyInput as MoneyInput
import Klar.NumberInput as NumberInput
import Klar.Radio as Radio
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Switch as Switch
import Klar.TextArea as TextArea
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimePicker as TimePicker
import Page.OrderForm.Conflict as Conflict
import Page.OrderForm.Declaration as Declaration exposing (fields, form)
import Ui
import Ui.FormFrame as FormFrame


type Mode
    = Create
    | Edit Int
    | Duplicate Int


type alias Model =
    { mode : Mode
    , form : Form.State ()
    , base : Remote Detail
    , latest : Remote Detail
    , conflict : ConflictResolver.State
    , merged : Merge
    , attempt : Ui.Attempt
    , seed : String
    , counter : Int
    , hits : Remote (List Hit)
    , addresses : Remote (List AddressRow)
    , addressesFor : Maybe Int
    , preselect : Maybe Hit
    , extraAddress : Maybe AddressRow
    }


{-| How their version came into the draft after a 409; it decides the notice above the form.
-}
type Merge
    = NotMerged
    | TakenIn
    | Chosen


type Msg
    = FormMsg Form.Msg
    | GotOrder (Result Failure Detail)
    | RetryOrder
    | GotHits String (Result Failure (List Hit))
    | RetryHits
    | GotAddresses Int (Result Failure (List AddressRow))
    | RetryAddresses
    | Save
    | Saved Submission.Ticket (Result Failure Detail)
    | GotLatest (Result Failure Detail)
    | RetryLatest
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( String, Maybe String ))
    | NoOp



-- INIT


init : String -> Mode -> ( Model, Cmd Msg )
init seed mode =
    ( { mode = mode
      , form = Form.markClean (Form.init form)
      , base =
            case mode of
                Create ->
                    Remote.NotAsked

                _ ->
                    Remote.Loading
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "order-conflict"
      , merged = NotMerged
      , attempt = Nothing
      , seed = seed
      , counter = 0
      , hits = Remote.Loading
      , addresses = Remote.NotAsked
      , addressesFor = Nothing
      , preselect = Nothing
      , extraAddress = Nothing
      }
    , Cmd.batch
        [ searchCustomers ""
        , case mode of
            Create ->
                Cmd.none

            Edit id ->
                loadOrder id GotOrder

            Duplicate id ->
                loadOrder id GotOrder
        ]
    )


searchCustomers : String -> Cmd Msg
searchCustomers text =
    Api.get (Customers.searchUrl text) Customers.hitsDecoder (GotHits text)


loadAddresses : Int -> Cmd Msg
loadAddresses customer =
    Api.get (Customers.addressesUrl customer) Customers.addressesDecoder (GotAddresses customer)


loadOrder : Int -> (Result Failure Detail -> Msg) -> Cmd Msg
loadOrder id toMsg =
    Api.get ("/api/orders/" ++ String.fromInt id) Orders.decoder toMsg


submitting : Model -> Bool
submitting model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


{-| Unsaved changes: Main hands this to the leave guard.
-}
dirty : Model -> Bool
dirty model =
    Form.isDirty model.form


{-| The order a successful save answered with, for Main to open and announce.
-}
saved : Msg -> Maybe Detail
saved msg =
    case msg of
        Saved _ (Ok detail) ->
            Just detail

        _ ->
            Nothing


{-| The failure of a reply, so that Main can end the session on a 401.
-}
failure : Msg -> Maybe Failure
failure msg =
    case msg of
        GotOrder (Err f) ->
            Just f

        GotHits _ (Err f) ->
            Just f

        GotAddresses _ (Err f) ->
            Just f

        Saved _ (Err f) ->
            Just f

        GotLatest (Err f) ->
            Just f

        _ ->
            Nothing



-- UPDATE


update : Context -> Msg -> Model -> ( Model, Cmd Msg )
update ctx msg model =
    let
        locale =
            ctx.locale

        problem result =
            Result.mapError Api.failureProblem result
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                ( next, extra ) =
                    react model { model | form = state }
            in
            ( next, Cmd.batch [ Cmd.map FormMsg cmd, extra ] )

        GotOrder result ->
            case result of
                Ok detail ->
                    ( loaded ctx detail model, loadAddresses detail.customerId )

                Err _ ->
                    ( { model | base = Remote.settle model.base (problem result) }, Cmd.none )

        RetryOrder ->
            case model.mode of
                Create ->
                    ( model, Cmd.none )

                Edit id ->
                    ( { model | base = Remote.refresh model.base }, loadOrder id GotOrder )

                Duplicate id ->
                    ( { model | base = Remote.refresh model.base }, loadOrder id GotOrder )

        GotHits text result ->
            if text /= "" && text /= Form.query fields.customer model.form then
                -- an answer to a text that is no longer in the box
                ( model, Cmd.none )

            else
                ( { model | hits = Remote.settle model.hits (problem result) }, Cmd.none )

        RetryHits ->
            ( { model | hits = Remote.refresh model.hits }, searchCustomers (Form.query fields.customer model.form) )

        GotAddresses customer result ->
            if model.addressesFor /= Just customer then
                ( model, Cmd.none )

            else
                gotAddresses result { model | addresses = Remote.settle model.addresses (problem result) }

        RetryAddresses ->
            case model.addressesFor of
                Just customer ->
                    ( { model | addresses = Remote.refresh model.addresses }, loadAddresses customer )

                Nothing ->
                    ( model, Cmd.none )

        Save ->
            if submitting model then
                ( model, Cmd.none )

            else
                save ctx model

        Saved ticket result ->
            let
                ( state, cmd ) =
                    Form.finish ticket
                        (result |> Result.map (\d -> Words.orderSaved locale d.number) |> Result.mapError Api.submissionError)
                        form
                        model.form

                answered =
                    { model | form = state, attempt = Ui.attemptAnswered (Ui.errorOf result) model.attempt }
            in
            case result of
                Ok detail ->
                    ( { answered | form = Form.markClean state, base = Remote.Loaded detail, attempt = Nothing }, Cmd.map FormMsg cmd )

                Err f ->
                    if f.status == 409 && f.code == "conflict" then
                        ( { answered | latest = Remote.refresh model.latest }, Cmd.batch [ Cmd.map FormMsg cmd, loadLatest model ] )

                    else
                        ( answered, Cmd.map FormMsg cmd )

        GotLatest result ->
            case ( result, Remote.toMaybe model.base ) of
                -- the notices stand above the form and the button that was pressed below it: the focus goes to what they say
                ( Ok theirs, Just base ) ->
                    if Conflict.isResolved (conflictInput locale model base theirs) model.conflict then
                        -- nothing of theirs clashes with the draft: take it in and ask for a new save
                        takeIn TakenIn locale base theirs model
                            |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Klar.focus "order-merged" NoOp ])

                    else
                        ( { model | latest = Remote.settle model.latest (Ok theirs) }, Klar.focus "order-conflict-alert" NoOp )

                _ ->
                    ( { model | latest = Remote.settle model.latest (problem result) }, Cmd.none )

        RetryLatest ->
            ( { model | latest = Remote.refresh model.latest }, loadLatest model )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict
                |> Tuple.mapBoth (\conflict -> { model | conflict = conflict }) (Cmd.map ConflictMsg)

        Merged _ ->
            case ( Remote.toMaybe model.latest, Remote.toMaybe model.base ) of
                ( Just theirs, Just base ) ->
                    -- the resolver goes away with the button that was pressed; the next step is to save
                    takeIn Chosen locale base theirs model
                        |> Tuple.mapSecond (\cmd -> Cmd.batch [ cmd, Klar.focus "form-save" NoOp ])

                _ ->
                    ( model, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


conflictInput : Locale -> Model -> Detail -> Detail -> Conflict.Input
conflictInput locale model base theirs =
    { locale = locale
    , base = base
    , draft = model.form
    , theirs = theirs
    , customers = Form.chosenOption fields.customer model.form |> Maybe.map (\o -> [ ( Select.optionValue o, Select.optionLabel o ) ]) |> Maybe.withDefault []
    , addresses =
        (Remote.toMaybe model.addresses |> Maybe.withDefault [])
            ++ (Maybe.map List.singleton model.extraAddress |> Maybe.withDefault [])
            |> List.map (\a -> ( a.id, Conflict.addressText a ))
    }


{-| Their order is the one the next save goes on top of, with the winning values in the draft. A
customer or an address of theirs also brings its name and the addresses to choose from.
-}
takeIn : Merge -> Locale -> Detail -> Detail -> Model -> ( Model, Cmd Msg )
takeIn how locale base theirs model =
    let
        merged =
            Conflict.merge (conflictInput locale model base theirs) model.conflict

        place state =
            ( Form.get fields.customer state, Form.get fields.address state )

        next =
            { model
                | form = merged
                , base = Remote.Loaded theirs
                , latest = Remote.NotAsked
                , conflict = ConflictResolver.reset model.conflict
                , merged = how
            }
    in
    if place merged == place model.form then
        ( next, Cmd.none )

    else
        ( { next
            | form = Form.setOption fields.customer (Select.option theirs.customerId theirs.customer) merged
            , addressesFor = Just theirs.customerId
            , addresses = Remote.Loading
            , preselect = Nothing
            , extraAddress = Conflict.ownAddress theirs
          }
        , loadAddresses theirs.customerId
        )


{-| The order has arrived: put it in the form. A duplicate takes the day after today.
-}
loaded : Context -> Detail -> Model -> Model
loaded ctx detail model =
    let
        today =
            Date.fromPosix (Settings.zone ctx.settings) ctx.now

        day =
            case model.mode of
                Duplicate _ ->
                    Date.addDays 1 today

                _ ->
                    Date.fromIso detail.dueOn |> Maybe.withDefault today
    in
    { model
        | base = Remote.settle model.base (Ok detail)
        , form =
            Form.init form
                |> Declaration.fill (Declaration.valuesOf detail day)
                |> Form.setOption fields.customer (Select.option detail.customerId detail.customer)
                |> Form.markClean
        , addressesFor = Just detail.customerId
        , addresses = Remote.Loading
        , extraAddress = Conflict.ownAddress detail
    }


{-| The addresses of the chosen customer have arrived: a customer chosen from the search gets
the address of the latest order (or the first site) at once.
-}
gotAddresses : Result Failure (List AddressRow) -> Model -> ( Model, Cmd Msg )
gotAddresses result model =
    case ( result, model.preselect ) of
        ( Ok rows, Just hit ) ->
            let
                chosen =
                    case hit.addressId of
                        Just id ->
                            Just id

                        Nothing ->
                            List.head rows |> Maybe.map .id

                extra =
                    case hit.addressId of
                        Just id ->
                            if List.any (\row -> row.id == id) rows then
                                Nothing

                            else
                                Just { id = id, kind = "recipient", label = "", street = hit.street, postalCode = hit.postalCode, city = hit.city }

                        Nothing ->
                            Nothing
            in
            ( { model | preselect = Nothing, extraAddress = extra, form = Form.set fields.address chosen model.form }, Cmd.none )

        _ ->
            ( model, Cmd.none )


save : Context -> Model -> ( Model, Cmd Msg )
save ctx model =
    let
        attempt =
            Form.submit ctx.locale form model.form

        next =
            { model | form = attempt.state, merged = NotMerged }
    in
    case attempt.request of
        Nothing ->
            ( next, Cmd.map FormMsg attempt.cmd )

        Just request ->
            let
                version =
                    case model.mode of
                        Edit _ ->
                            Remote.toMaybe model.base |> Maybe.map .version

                        _ ->
                            Nothing

                body =
                    Declaration.encode version request.values

                ( key, remembered ) =
                    Ui.attemptKey (model.seed ++ "-form-" ++ String.fromInt model.counter) model.attempt (E.encode 0 body)

                ( method, path ) =
                    case model.mode of
                        Edit id ->
                            ( "PUT", "/api/orders/" ++ String.fromInt id )

                        _ ->
                            ( "POST", "/api/orders" )
            in
            ( { next | attempt = remembered, counter = model.counter + 1 }
            , Cmd.batch
                [ Cmd.map FormMsg attempt.cmd
                , Api.send method path (Just key) (Just body) Orders.decoder (Saved request.ticket)
                ]
            )


loadLatest : Model -> Cmd Msg
loadLatest model =
    case model.mode of
        Edit id ->
            loadOrder id GotLatest

        _ ->
            Cmd.none


{-| What a change of the form sets going: a new customer asks for its addresses and preselects
the address and window of its latest order, a new search text asks for customers, and a cash
on delivery above zero switches the delivery code on (free to change back).
-}
react : Model -> Model -> ( Model, Cmd Msg )
react before after =
    -- Form.query is the "search text changed" hook: the page compares it before and after the update.
    let
        customerNow =
            Form.get fields.customer after.form

        queryNow =
            Form.query fields.customer after.form

        search =
            if queryNow /= Form.query fields.customer before.form then
                searchCustomers queryNow

            else
                Cmd.none

        cod model =
            Form.get fields.cod model.form |> Maybe.map Money.toMinor |> Maybe.withDefault 0

        withCode model =
            if cod before <= 0 && cod after > 0 && not (Form.get fields.codeRequired model.form) then
                { model | form = Form.set fields.codeRequired True model.form }

            else
                model
    in
    case ( customerNow /= Form.get fields.customer before.form, customerNow ) of
        ( True, Just id ) ->
            let
                fresh =
                    case after.mode of
                        Edit _ ->
                            Nothing

                        _ ->
                            Remote.toMaybe after.hits |> Maybe.andThen (List.filter (\h -> h.id == id) >> List.head)
            in
            ( withCode
                { after
                    | addressesFor = Just id
                    , addresses = Remote.Loading
                    , preselect = fresh
                    , extraAddress = Nothing
                    , form = Form.set fields.address Nothing after.form |> Declaration.suggest fresh
                }
            , Cmd.batch [ search, loadAddresses id ]
            )

        _ ->
            ( withCode after, search )



-- VIEW


view : Context -> Model -> Html Msg
view ctx model =
    let
        locale =
            ctx.locale

        number =
            Remote.toMaybe model.base |> Maybe.map .number |> Maybe.withDefault ""

        ( title, back ) =
            case model.mode of
                Create ->
                    ( Words.newTitle locale, "/orders" )

                Edit id ->
                    ( Words.editTitle locale number, "/orders/" ++ String.fromInt id )

                Duplicate id ->
                    ( Words.duplicateTitle locale number, "/orders/" ++ String.fromInt id )
    in
    FormFrame.frame { title = title, back = { href = back, label = Words.cancel locale } }
        (case model.mode of
            Create ->
                [ formView ctx model back ]

            _ ->
                RemoteView.view [ RemoteView.id "order-form-load", RemoteView.onRetry RetryOrder, RemoteView.settings ctx.settings ]
                    model.base
                    (\order ->
                        if not (Context.mayChange order.depotId ctx) then
                            [ Ui.otherDepot ctx order.depotName ]

                        else if List.member order.status [ "new", "on_hold", "planned" ] || model.mode /= Edit order.id then
                            [ formView ctx model back ]

                        else
                            [ Alert.view [ Alert.tone Theme.Warning, Alert.settings ctx.settings ] (Words.locked locale) ]
                    )
        )


addressOptions : Context -> Model -> Remote (List (Select.Option Int))
addressOptions ctx model =
    let
        row r =
            Select.option r.id
                ((if r.label == "" then
                    ""

                  else
                    r.label ++ ": "
                 )
                    ++ r.street
                    ++ ", "
                    ++ r.postalCode
                    ++ " "
                    ++ r.city
                )

        extra =
            Maybe.map List.singleton model.extraAddress |> Maybe.withDefault []

        withNew rows =
            List.map row (rows ++ List.filter (\e -> not (List.any (\r -> r.id == e.id) rows)) extra) ++ [ Select.option 0 (Words.newAddress ctx.locale) ]
    in
    case model.addresses of
        Remote.NotAsked ->
            Remote.Loaded (withNew [])

        other ->
            Remote.map withNew other


conflictView : Context -> Model -> Html Msg
conflictView ctx model =
    let
        locale =
            ctx.locale

        s =
            ctx.settings
    in
    case ( model.latest, Remote.toMaybe model.base ) of
        ( Remote.NotAsked, _ ) ->
            Html.text ""

        ( _, Nothing ) ->
            Html.text ""

        ( latest, Just base ) ->
            Html.div [ Html.Attributes.id "order-conflict-view" ]
                [ Alert.view [ Alert.tone Theme.Warning, Alert.polite, Alert.id "order-conflict-alert", Alert.title (Words.conflictTitle locale), Alert.settings s ] (Words.conflictBody locale)
                , ConflictResolver.view ConflictMsg
                    [ ConflictResolver.onApply Merged, ConflictResolver.onRetry RetryLatest, ConflictResolver.settings s ]
                    { label = Words.conflictTitle locale
                    , ids = Conflict.ids
                    , fields = Remote.map (conflictInput locale model base >> Conflict.conflictFields) latest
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

        customerOptions =
            Remote.map (List.map (\h -> Select.option h.id (h.name ++ " · " ++ h.number))) model.hits

        choice codes label =
            List.map (\code -> Select.option code (label locale code)) codes

        newAddressFields =
            if Form.get fields.address model.form == Just 0 then
                [ Form.textInput bound fields.street [ TextInput.settings s ]
                , Form.textInput bound fields.postalCode [ TextInput.settings s ]
                ]

            else
                []
    in
    Layout.stack [ Layout.gap 4 ]
        [ conflictView ctx model
        , if model.merged /= NotMerged then
            Alert.view [ Alert.tone Theme.Info, Alert.polite, Alert.id "order-merged", Alert.settings s ] (Words.mergedNotice locale (model.merged == Chosen))

          else
            Html.text ""
        , FormLayout.view [ FormLayout.id "order-form", FormLayout.settings s, FormLayout.onSubmit Save, FormLayout.saving busy ]
            [ Form.summary bound
            , FormLayout.section (Words.addressSection locale)
                ""
                [ FormLayout.grid 2
                    ([ Form.select bound
                        fields.customer
                        customerOptions
                        [ Select.serverSearch, Select.placeholder (Words.customerPlaceholder locale), Select.searchPlaceholder (Words.customerPlaceholder locale), Select.onRetry RetryHits, Select.settings s ]
                     , Form.select bound fields.address (addressOptions ctx model) [ Select.placeholder (Words.pickAddress locale), Select.onRetry RetryAddresses, Select.settings s ]
                     ]
                        ++ newAddressFields
                        ++ [ Form.textInput bound fields.recipientName [ TextInput.settings s ]
                           , Form.textInput bound fields.recipientPhone [ TextInput.settings s ]
                           , Form.select bound fields.language (Remote.Loaded (choice [ "nb", "en" ] Words.languageName)) [ Select.settings s ]
                           ]
                    )
                ]
            , FormLayout.section (Words.dateSection locale)
                ""
                [ FormLayout.grid 3
                    [ Form.datePicker bound fields.dueOn [ DatePicker.settings s ]
                    , Form.timePicker bound fields.windowFrom [ TimePicker.step 15, TimePicker.settings s ]
                    , Form.timePicker bound fields.windowTo [ TimePicker.step 15, TimePicker.settings s ]
                    ]
                ]
            , FormLayout.section (Words.goodsSection locale)
                ""
                [ FormLayout.grid 3
                    [ Form.radio bound fields.service (choice [ "delivery", "pickup" ] Words.serviceName) [ Radio.horizontal ]
                    , Form.select bound fields.priority (Remote.Loaded (choice [ "normal", "express", "critical" ] Copy.priority)) [ Select.settings s ]
                    , Form.numberInput bound fields.weight [ NumberInput.settings s ]
                    , Form.numberInput bound fields.volume [ NumberInput.settings s ]
                    , Form.numberInput bound fields.parcels [ NumberInput.settings s ]
                    ]
                ]
            , FormLayout.section (Words.moneySection locale)
                ""
                [ FormLayout.grid 2
                    [ Form.moneyInput bound fields.price [ MoneyInput.settings s ]
                    , Form.moneyInput bound fields.cod [ MoneyInput.settings s ]
                    ]
                ]
            , FormLayout.section (Words.requirementsSection locale)
                (Words.codeHint locale)
                [ FormLayout.grid 2
                    [ Form.switch bound fields.cooled [ Switch.settings s ]
                    , Form.switch bound fields.tailLift [ Switch.settings s ]
                    , Form.switch bound fields.pod [ Switch.settings s ]
                    , Form.switch bound fields.codeRequired [ Switch.settings s ]
                    ]
                ]
            , FormLayout.section (Words.notesSection locale)
                ""
                [ FormLayout.grid 2
                    [ Form.textInput bound fields.reference [ TextInput.settings s ]
                    , FormLayout.fullRow (Form.textArea bound fields.instructions [ TextArea.rows 3, TextArea.settings s ])
                    ]
                ]
            , FormLayout.unsavedFlag [ FormLayout.settings s ] (Form.isDirty model.form)
            , FormFrame.actions
                { settings = s
                , busy = busy
                , submission = Form.submission model.form
                , onRetry = Save
                , cancelHref = back
                , cancelLabel = Words.cancel locale
                , saveLabel =
                    case model.mode of
                        Edit _ ->
                            Words.save locale

                        _ ->
                            Words.create locale
                }
            ]
        ]
