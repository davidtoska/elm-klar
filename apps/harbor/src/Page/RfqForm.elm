module Page.RfqForm exposing (Exit(..), Model, Msg, init, isDirty, update, view)

{-| A new request for offers (screen 46, H30): `#/{org}/rfqs/new`. The address may carry what is known
already (`product`, `quantity`, `warehouse`, `needBy`, `order`): the replenishment list and an order that
is short link here with it. Under the form are the suppliers' last offers for the chosen product
(`P/products/{id}/offers`), which can be invited with one press.
-}

import Api exposing (Failure)
import Api.Catalog as Catalog exposing (Product)
import Api.Records exposing (Outcome)
import Api.Sourcing as Sourcing exposing (LastOffer)
import Context exposing (Context)
import Copy.Sourcing as T
import Date.Text
import Html exposing (Html)
import Klar.Alert as Alert
import Klar.Button as Button
import Klar.Card as Card
import Klar.Date as Date exposing (Date)
import Klar.EmptyState as EmptyState
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.MultiSelect as MultiSelect
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Narrowed
import Route


type alias Fields =
    { product : Form.Field (Maybe String)
    , quantity : Form.Field (Maybe Float)
    , warehouse : Form.Field (Maybe String)
    , due : Form.Field (Maybe Date)
    , needBy : Form.Field (Maybe Date)
    , suppliers : Form.Field (List String)
    , notes : Form.Field String
    }


type alias Values =
    { product : String, quantity : Float, warehouse : String, due : Date, needBy : Date, suppliers : List String, notes : Maybe String }


form : Form.Form () Fields Values
form =
    Spec.define "rfq" Fields Values
        |> Spec.with (Spec.choice Ids.string "Product" |> Spec.label T.product |> Spec.serverKey "product" |> Spec.required)
        |> Spec.with (Spec.number "Quantity" |> Spec.label T.quantity |> Spec.serverKey "quantity" |> Spec.whole |> Spec.range 1 1000000 |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Deliver to" |> Spec.label T.deliverTo |> Spec.serverKey "warehouse" |> Spec.required)
        |> Spec.with (Spec.date "Answer by" |> Spec.label T.answerBy |> Spec.serverKey "due" |> Spec.required)
        |> Spec.with (Spec.date "Needed by" |> Spec.label T.needBy |> Spec.serverKey "needBy" |> Spec.required)
        |> Spec.with (Spec.choices Ids.string "Suppliers" |> Spec.label T.invite |> Spec.serverKey "suppliers" |> Spec.rule (\ids -> List.length ids >= 2 && List.length ids <= 5) T.inviteCount)
        |> Spec.with (Spec.text "Notes" |> Spec.label T.notes |> Spec.serverKey "notes")
        |> Spec.checkFields
            (\locale f state ->
                case ( Form.get f.due state, Form.get f.needBy state ) of
                    ( Just due, Just needBy ) ->
                        if Date.compare needBy due == LT then
                            [ Form.problem f.needBy (T.needAfterAnswer locale) ]

                        else
                            []

                    _ ->
                        []
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Options =
    Remote (List (Select.Option String))


type alias Model =
    { form : Form.State ()
    , order : String
    , products : Options
    , warehouses : Options
    , suppliers : Options
    , last : Remote (List LastOffer)
    , pending : Maybe { ticket : Submission.Ticket, values : Values }
    , key : String
    , sequence : Int
    }


type Msg
    = FormMsg Form.Msg
    | GotProduct (Result Failure Product)
    | GotProducts String (Result Failure (List (Select.Option String)))
    | GotWarehouses (Result Failure (List (Select.Option String)))
    | GotSuppliers String (Result Failure (List (Select.Option String)))
    | GotLast String (Result Failure (List LastOffer))
    | InviteThese (List LastOffer)
    | Retry
    | TableMsg
    | Save
    | Saved (Result Failure Outcome)


type Exit
    = SavedRfq String
    | Unauthenticated Failure


init : Context -> (String -> String) -> String -> String -> ( Model, Cmd Msg )
init ctx scope key query =
    let
        given name =
            Narrowed.hidden query |> List.filter (\( n, v ) -> n == name && v /= "") |> List.head |> Maybe.map Tuple.second

        start =
            Form.init form
                |> Form.set fields.product (given "product")
                |> Form.set fields.quantity (given "quantity" |> Maybe.andThen String.toFloat)
                |> Form.set fields.warehouse (given "warehouse")
                |> Form.set fields.due (Settings.today ctx.settings |> Maybe.map (Date.addDays 5))
                |> Form.set fields.needBy (given "needBy" |> Maybe.andThen Date.fromIso)
                |> Form.markClean

        product =
            given "product" |> Maybe.withDefault ""
    in
    ( { form = start
      , order = given "order" |> Maybe.withDefault ""
      , products = Remote.Loading
      , warehouses = Remote.Loading
      , suppliers = Remote.Loading
      , last = lastOf product
      , pending = Nothing
      , key = key
      , sequence = 0
      }
    , Cmd.batch
        [ if product == "" then
            Cmd.none

          else
            Api.get (scope ("products/" ++ product)) Catalog.productDecoder GotProduct
        , getLast scope product
        , Catalog.lookup scope "products" "" (GotProducts "")
        , Catalog.lookup scope "warehouses" "" GotWarehouses
        , Catalog.lookup scope "suppliers" "" (GotSuppliers "")
        ]
    )


lastOf : String -> Remote a
lastOf product =
    if product == "" then
        Remote.NotAsked

    else
        Remote.Loading


getLast : (String -> String) -> String -> Cmd Msg
getLast scope product =
    if product == "" then
        Cmd.none

    else
        Api.get (scope ("products/" ++ product ++ "/offers")) Sourcing.lastOffersDecoder (GotLast product)


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


chosen : Model -> String
chosen model =
    Form.get fields.product model.form |> Maybe.withDefault ""


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Exit )
update ctx scope msg model =
    let
        stay next =
            ( next, Cmd.none, Nothing )

        settle remote result =
            Remote.settle remote (Result.mapError Api.failureProblem result)
    in
    case msg of
        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form

                next =
                    { model | form = state }

                search query before kind toMsg =
                    if query == before then
                        Cmd.none

                    else
                        Catalog.lookup scope kind query (toMsg query)
            in
            ( if chosen next == chosen model then
                next

              else
                { next | last = lastOf (chosen next) }
            , Cmd.batch
                [ Cmd.map FormMsg cmd
                , search (Form.query fields.product state) (Form.query fields.product model.form) "products" GotProducts
                , search (Form.query fields.suppliers state) (Form.query fields.suppliers model.form) "suppliers" GotSuppliers
                , if chosen next == chosen model then
                    Cmd.none

                  else
                    getLast scope (chosen next)
                ]
            , Nothing
            )

        GotProduct (Ok product) ->
            if chosen model == product.id then
                stay { model | form = keepClean model (Form.setOption fields.product (Select.option product.id (product.sku ++ " · " ++ product.title)) model.form) }

            else
                stay model

        GotProduct (Err failure) ->
            ( model, Cmd.none, unauthenticated failure )

        GotProducts query result ->
            if query == Form.query fields.product model.form then
                stay { model | products = settle model.products result }

            else
                stay model

        GotWarehouses result ->
            stay { model | warehouses = settle model.warehouses result }

        GotSuppliers query result ->
            if query == Form.query fields.suppliers model.form then
                stay { model | suppliers = settle model.suppliers result }

            else
                stay model

        GotLast product result ->
            if product == chosen model then
                stay { model | last = settle model.last result }

            else
                stay model

        InviteThese offers ->
            stay { model | form = Form.setOptions fields.suppliers (List.map (\o -> Select.option o.supplier o.supplierTitle) (List.take 5 offers)) model.form }

        Retry ->
            ( { model | last = lastOf (chosen model) }, getLast scope (chosen model), Nothing )

        TableMsg ->
            stay model

        Save ->
            let
                attempt =
                    Form.submit ctx.locale form model.form
            in
            case attempt.request of
                Just request ->
                    ( { model | form = attempt.state, pending = Just request }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Sourcing.send scope "rfqs" { key = model.key ++ "-" ++ String.fromInt model.sequence, id = "", revision = 0, fields = commandFields model.order request.values } Saved
                        ]
                    , Nothing
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Saved result ->
            case model.pending of
                Nothing ->
                    stay model

                Just request ->
                    let
                        ( state, cmd ) =
                            Form.finish request.ticket (result |> Result.map (\_ -> T.saved ctx.locale) |> Result.mapError (Api.toSubmission ctx.locale)) form model.form

                        next =
                            { model | form = state, pending = Nothing }
                    in
                    case result of
                        Ok outcome ->
                            ( { next | form = Form.markClean state }, Cmd.map FormMsg cmd, Just (SavedRfq outcome.record) )

                        Err failure ->
                            -- A lost answer keeps the command id, so Try again sends the same command.
                            ( if failure.status == 0 then
                                next

                              else
                                { next | sequence = model.sequence + 1 }
                            , Cmd.map FormMsg cmd
                            , unauthenticated failure
                            )


{-| The name of a product that came with the address is not a change by the person.
-}
keepClean : Model -> Form.State () -> Form.State ()
keepClean model state =
    if isDirty model then
        state

    else
        Form.markClean state


unauthenticated : Failure -> Maybe Exit
unauthenticated failure =
    if failure.status == 401 then
        Just (Unauthenticated failure)

    else
        Nothing


commandFields : String -> Values -> List ( String, String )
commandFields order values =
    [ ( "product", values.product )
    , ( "quantity", String.fromInt (round values.quantity) )
    , ( "warehouse", values.warehouse )
    , ( "due", Date.toIso values.due )
    , ( "needBy", Date.toIso values.needBy )
    , ( "suppliers", String.join "," values.suppliers )
    , ( "notes", Maybe.withDefault "" values.notes )
    , ( "order", order )
    ]


view : Context -> (Msg -> msg) -> Model -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        v =
            Form.bind locale (FormMsg >> toMsg) form model.form

        back =
            Route.href (Route.forKind ctx.user.actor.org "rfqs")
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (T.newRfq locale), PageHeader.backLink { href = back, label = T.rfqs locale } ]
        , if model.order == "" then
            Html.text ""

          else
            Alert.view [ Alert.tone Theme.Info, Alert.id "rfq-order", Alert.settings settings ] (T.forOrder locale)
        , FormLayout.view [ FormLayout.onSubmit (toMsg Save), FormLayout.settings settings ]
            [ Form.summary v
            , FormLayout.section (T.what locale)
                ""
                [ FormLayout.grid 2
                    [ Form.select v fields.product model.products [ Select.serverSearch ]
                    , Form.numberInput v fields.quantity []
                    , Form.select v fields.warehouse model.warehouses []
                    , Form.datePicker v fields.needBy []
                    ]
                ]
            , FormLayout.section (T.who locale)
                ""
                [ Form.multiSelect v fields.suppliers model.suppliers [ MultiSelect.serverSearch, MultiSelect.maxSelected 5, MultiSelect.hint (T.inviteHint locale) ]
                , FormLayout.grid 2 [ Form.datePicker v fields.due [] ]
                , Form.textArea v fields.notes [ TextArea.rows 3 ]
                ]
            , FormLayout.actions
                [ Submission.view [ FormLayout.onRetry (toMsg Save), FormLayout.settings settings ] (Form.submission model.form)
                , Button.view [ Button.primary, Button.id "rfq-save", Button.submit, Button.settings settings ] (T.send locale)
                , Button.view [ Button.secondary, Button.href (Link.internal back), Button.settings settings ] (T.cancel locale)
                ]
            ]
        , if model.last == Remote.NotAsked then
            Html.text ""

          else
            Card.view [ Card.title (T.lastOffers locale), Card.id "rfq-last-offers" ]
                (RemoteView.view [ RemoteView.id "rfq-last", RemoteView.onRetry (toMsg Retry), RemoteView.settings settings ] model.last (lastOffers ctx toMsg))
        ]


lastOffers : Context -> (Msg -> msg) -> List LastOffer -> List (Html msg)
lastOffers ctx toMsg offers =
    let
        locale =
            ctx.locale
    in
    [ if List.length offers < 2 then
        Html.text ""

      else
        Layout.row [] [ Button.view [ Button.secondary, Button.small, Button.id "rfq-invite-these", Button.onClick (toMsg (InviteThese offers)), Button.settings ctx.settings ] (T.inviteThese locale) ]
    , Table.view (\_ -> toMsg TableMsg)
        [ Table.ariaLabel (T.lastOffers locale)
        , Table.rowId Ids.string .supplier
        , Table.remote (Remote.Loaded offers)
        , Table.columns
            [ Table.text (Table.columnId "supplier") (T.supplier locale) .supplierTitle [ Table.minWidth 180 ]
            , Table.money (Table.columnId "price") (T.unitPrice locale) .price []
            , Table.int (Table.columnId "minimum") (T.minimum locale) .minimum [ Table.alignRight, Table.width 110 ]
            , Table.int (Table.columnId "leadDays") (T.leadDays locale) .leadDays [ Table.alignRight, Table.width 170 ]
            , Table.text (Table.columnId "due") (T.delivery locale) (.due >> Date.Text.short locale) [ Table.width 130 ]
            ]
        , Table.sortableColumns []
        , Table.unpaged
        , Table.emptyState [ EmptyState.title (T.noLastOffers locale) ]
        , Table.settings ctx.settings
        ]
        (Table.init "rfq-last-offers-table")
    ]
