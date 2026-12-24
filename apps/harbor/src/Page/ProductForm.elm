module Page.ProductForm exposing (Exit(..), Model, Msg, ReorderRow, Values, fill, form, init, isDirty, update, view)

{-| Screen 42, the product form (H28): `#/{org}/products/new` and `#/{org}/products/{id}/edit`,
after the customer form's pattern, but one command: `create` or `edit` carries the tags, the
substitutes and the reorder points with the fields, so a save is all or nothing. A 422 lands on
its field (`reorder.0.quantity` included); a 409 keeps what was typed and compares it with the
stored version. The currency is a field of its own: the two amounts are read in it.
-}

import Api exposing (Failure)
import Api.Catalog as Catalog exposing (Categories, Product)
import Api.Records exposing (Outcome)
import Context exposing (Context)
import Copy.Catalog as T
import Dict
import Html exposing (Html)
import Json.Encode as E
import Klar.Button as Button
import Klar.Card as Card
import Klar.ConflictResolver as ConflictResolver
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Money as Money exposing (Money)
import Klar.MultiSelect as MultiSelect
import Klar.PageHeader as PageHeader
import Klar.Picking as Picking
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.TagInput as TagInput
import Klar.Text as Text
import Klar.TreeSelect as TreeSelect
import Route


type alias ReorderFields =
    { warehouse : Form.Field (Maybe String)
    , point : Form.Field (Maybe Float)
    , quantity : Form.Field (Maybe Float)
    }


type alias ReorderRow =
    { warehouse : String, point : Float, quantity : Float }


type alias Fields =
    { title : Form.Field String
    , sku : Form.Field String
    , category : Form.Field (Maybe String)
    , ean : Form.Field (Maybe String)
    , tags : Form.Field (List String)
    , currency : Form.Field (Maybe String)
    , price : Form.Field (Maybe Money)
    , cost : Form.Field (Maybe Money)
    , vatBp : Form.Field (Maybe Int)
    , supplier : Form.Field (Maybe String)
    , unit : Form.Field (Maybe String)
    , packSize : Form.Field (Maybe Float)
    , substitutes : Form.Field (List String)
    , reorder : Form.Field (Form.Rows ReorderFields)
    }


type alias Values =
    { title : String
    , sku : String
    , category : String
    , ean : Maybe String
    , tags : List String
    , currency : String
    , price : Money
    , cost : Maybe Money
    , vatBp : Int
    , supplier : Maybe String
    , unit : String
    , packSize : Float
    , substitutes : List String
    , reorder : List ReorderRow
    }


reorderForm : Form.Form () ReorderFields ReorderRow
reorderForm =
    Spec.define "reorder" ReorderFields ReorderRow
        |> Spec.with (Spec.choice Ids.string "Warehouse" |> Spec.label T.warehouse |> Spec.serverKey "warehouse" |> Spec.required)
        |> Spec.with (Spec.number "Reorder point" |> Spec.label T.point |> Spec.serverKey "point" |> Spec.whole |> Spec.range 0 1000000 |> Spec.required)
        |> Spec.with (Spec.number "Order quantity" |> Spec.label T.orderQuantity |> Spec.serverKey "quantity" |> Spec.whole |> Spec.range 1 1000000 |> Spec.required)
        |> Spec.build


{-| The names of the rows follow the language, so the form is made for one.
KLAR GAP: `Spec.rows` takes its `item` as plain text, not as a `Locale -> String`.
-}
form : Locale -> Form.Form () Fields Values
form locale =
    Spec.define "product" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label T.name |> Spec.serverKey "title" |> Spec.required)
        |> Spec.with (Spec.text "SKU" |> Spec.label T.sku |> Spec.serverKey "sku" |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Category" |> Spec.label T.category |> Spec.serverKey "category" |> Spec.required)
        |> Spec.with (Spec.masked MaskedInput.ean13 "EAN-13" |> Spec.label T.ean |> Spec.serverKey "ean")
        |> Spec.with (Spec.tags "Tags" |> Spec.label T.tags |> Spec.serverKey "tags" |> Spec.atMost 10)
        |> Spec.with (Spec.choice Ids.string "Currency" |> Spec.label T.currency |> Spec.serverKey "currency" |> Spec.initial (Just "NOK") |> Spec.required)
        |> Spec.with (Spec.money Money.nok "Price" |> Spec.label T.price |> Spec.serverKey "price" |> Spec.required)
        |> Spec.with (Spec.money Money.nok "Unit cost" |> Spec.label T.cost |> Spec.serverKey "cost")
        |> Spec.with (Spec.choice Ids.int "VAT" |> Spec.label T.vat |> Spec.serverKey "vatBp" |> Spec.initial (Just 2500) |> Spec.required)
        |> Spec.with (Spec.choice Ids.string "Supplier" |> Spec.label T.supplier |> Spec.serverKey "supplier")
        |> Spec.with (Spec.choice Ids.string "Unit" |> Spec.label T.unit |> Spec.serverKey "unit" |> Spec.initial (Just "pcs") |> Spec.required)
        |> Spec.with (Spec.number "Pack size" |> Spec.label T.packSize |> Spec.serverKey "packSize" |> Spec.whole |> Spec.range 1 10000 |> Spec.initial (Just 1) |> Spec.required)
        |> Spec.with (Spec.choices Ids.string "Substitutes" |> Spec.label T.substitutes |> Spec.serverKey "substitutes" |> Spec.atMost 5)
        |> Spec.with (Spec.rows { label = "Reorder points", item = T.warehouse locale } reorderForm |> Spec.label T.reorder |> Spec.serverKey "reorder")
        |> Spec.build


fields : Fields
fields =
    Form.fields (form Locale.en)


{-| Loads values into a form state; `valuesOf` turns a stored product into them.
-}
fill : Values -> Form.State () -> Form.State ()
fill values state =
    state
        |> Form.set fields.title values.title
        |> Form.set fields.sku values.sku
        |> Form.set fields.category (Just values.category)
        |> Form.set fields.ean values.ean
        |> Form.set fields.tags values.tags
        |> Form.set fields.currency (Just values.currency)
        |> currencies
        |> Form.set fields.price (Just values.price)
        |> Form.set fields.cost values.cost
        |> Form.set fields.vatBp (Just values.vatBp)
        |> Form.set fields.supplier values.supplier
        |> Form.set fields.unit (Just values.unit)
        |> Form.set fields.packSize (Just values.packSize)
        |> Form.set fields.substitutes values.substitutes
        |> Form.fillRows fields.reorder fillReorder values.reorder


{-| Both amounts are typed in the chosen currency.
-}
currencies : Form.State () -> Form.State ()
currencies state =
    case Form.get fields.currency state |> Maybe.andThen Money.currency of
        Just currency ->
            state |> Form.setCurrency fields.price currency |> Form.setCurrency fields.cost currency

        Nothing ->
            state


fillReorder : ReorderRow -> ReorderFields -> Form.State () -> Form.State ()
fillReorder value row state =
    state
        |> Form.set row.warehouse (Just value.warehouse)
        |> Form.set row.point (Just value.point)
        |> Form.set row.quantity (Just value.quantity)


{-| The stored product in the form, with the names of what the two searching selects hold.
-}
fromProduct : Product -> Form.State ()
fromProduct product =
    let
        amount minor =
            Money.currency product.currency |> Maybe.andThen (\currency -> Money.fromMinor currency minor)

        text value =
            if value == "" then
                Nothing

            else
                Just value

        named =
            if product.supplier == "" then
                identity

            else
                Form.setOption fields.supplier (Select.option product.supplier product.supplierTitle)
    in
    fill
        { title = product.title
        , sku = product.sku
        , category = product.category.id
        , ean = text product.ean
        , tags = product.tags
        , currency = product.currency
        , price = amount product.price |> Maybe.withDefault (Money.zero Money.nok)
        , cost = Maybe.andThen amount product.cost
        , vatBp = product.vatBp
        , supplier = text product.supplier
        , unit = product.unit
        , packSize = toFloat product.packSize
        , substitutes = List.map .id product.substitutes
        , reorder = List.map (\r -> { warehouse = r.warehouse, point = toFloat r.point, quantity = toFloat r.quantity }) product.reorder
        }
        (Form.init (form Locale.en))
        |> named
        |> Form.setOptions fields.substitutes (List.map (\s -> Select.option s.id (s.number ++ " · " ++ s.title)) product.substitutes)
        |> Form.markClean


type alias Options =
    Remote (List (Select.Option String))


type alias Model =
    { id : String
    , form : Form.State ()
    , base : Remote Product
    , latest : Remote Product
    , conflict : ConflictResolver.State
    , categories : Remote Categories
    , warehouses : Options
    , suppliers : Options
    , products : Options
    , pending : Maybe { ticket : Submission.Ticket, values : Values }
    , key : String
    , sequence : Int
    , revision : Int
    }


type Msg
    = FormMsg Form.Msg
    | Loaded (Result Failure Product)
    | GotCategories (Result Failure Categories)
    | GotWarehouses (Result Failure (List (Select.Option String)))
    | GotSuppliers String (Result Failure (List (Select.Option String)))
    | GotProducts String (Result Failure (List (Select.Option String)))
    | Save
    | Saved (Result Failure Outcome)
    | GotLatest (Result Failure Product)
    | ConflictMsg ConflictResolver.Msg
    | Merged (List ( FieldId, Maybe String ))


{-| What the page tells its caller: the product was saved (go to its page), or the session ended.
-}
type Exit
    = SavedProduct String
    | Unauthenticated Failure


type FieldId
    = TitleField
    | SkuField
    | EanField
    | PriceField
    | CostField
    | VatField
    | UnitField
    | PackField


fieldIds : Ids.Ids FieldId
fieldIds =
    Ids.list fieldKey [ TitleField, SkuField, EanField, PriceField, CostField, VatField, UnitField, PackField ]


fieldKey : FieldId -> String
fieldKey id =
    case id of
        TitleField ->
            "title"

        SkuField ->
            "sku"

        EanField ->
            "ean"

        PriceField ->
            "price"

        CostField ->
            "cost"

        VatField ->
            "vatBp"

        UnitField ->
            "unit"

        PackField ->
            "packSize"


{-| `id` is "" for a new product. `key` starts the command ids and is new for every visit.
-}
init : (String -> String) -> String -> String -> ( Model, Cmd Msg )
init scope key id =
    ( { id = id
      , form = Form.init (form Locale.en)
      , base =
            if id == "" then
                Remote.NotAsked

            else
                Remote.Loading
      , latest = Remote.NotAsked
      , conflict = ConflictResolver.init "product-conflict"
      , categories = Remote.Loading
      , warehouses = Remote.Loading
      , suppliers = Remote.Loading
      , products = Remote.Loading
      , pending = Nothing
      , key = key
      , sequence = 0
      , revision = 0
      }
    , Cmd.batch
        [ if id == "" then
            Cmd.none

          else
            getProduct scope id Loaded
        , Api.get (scope "categories") Catalog.categoriesDecoder GotCategories
        , Catalog.lookup scope "warehouses" "" GotWarehouses
        , Catalog.lookup scope "suppliers" "" (GotSuppliers "")
        , Catalog.lookup scope "products" "" (GotProducts "")
        ]
    )


getProduct : (String -> String) -> String -> (Result Failure Product -> Msg) -> Cmd Msg
getProduct scope id toMsg =
    Api.get (scope ("products/" ++ id)) Catalog.productDecoder toMsg


isDirty : Model -> Bool
isDirty model =
    Form.isDirty model.form


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Maybe Exit )
update ctx scope msg model =
    let
        settle remote result =
            Remote.settle remote (Result.mapError Api.failureProblem result)
    in
    case msg of
        FormMsg inner ->
            formStep ctx scope inner model

        Loaded result ->
            case result of
                Ok product ->
                    ( { model | base = Remote.Loaded product, revision = product.revision, form = fromProduct product }, Cmd.none, Nothing )

                Err failure ->
                    ( { model | base = Remote.Failed (Api.failureProblem failure) }, Cmd.none, unauthenticated failure )

        GotCategories result ->
            ( { model | categories = settle model.categories result }, Cmd.none, Nothing )

        GotWarehouses result ->
            ( { model | warehouses = settle model.warehouses result }, Cmd.none, Nothing )

        GotSuppliers query result ->
            ( if query == Form.query fields.supplier model.form then
                { model | suppliers = settle model.suppliers result }

              else
                model
            , Cmd.none
            , Nothing
            )

        GotProducts query result ->
            ( if query == Form.query fields.substitutes model.form then
                { model | products = settle model.products result }

              else
                model
            , Cmd.none
            , Nothing
            )

        Save ->
            let
                attempt =
                    Form.submit ctx.locale (form ctx.locale) model.form
            in
            case attempt.request of
                Just request ->
                    ( { model | form = attempt.state, pending = Just request }
                    , Cmd.batch
                        [ Cmd.map FormMsg attempt.cmd
                        , Catalog.send scope
                            { key = String.join "-" [ model.key, model.id, String.fromInt model.sequence ]
                            , id = model.id
                            , revision = model.revision
                            , fields = commandFields request.values
                            }
                            Saved
                        ]
                    , Nothing
                    )

                Nothing ->
                    ( { model | form = attempt.state }, Cmd.map FormMsg attempt.cmd, Nothing )

        Saved result ->
            case model.pending of
                Just request ->
                    let
                        ( state, cmd ) =
                            Form.finish request.ticket (result |> Result.map (\_ -> T.saved ctx.locale) |> Result.mapError (Api.toSubmission ctx.locale)) (form ctx.locale) model.form

                        next =
                            { model | form = state, pending = Nothing }
                    in
                    case result of
                        Ok outcome ->
                            ( { next | form = Form.markClean state }, Cmd.map FormMsg cmd, Just (SavedProduct outcome.record) )

                        Err failure ->
                            if failure.status == 0 then
                                -- A lost answer keeps the command id, so Try again sends the same command.
                                ( next, Cmd.map FormMsg cmd, Nothing )

                            else if failure.status == 409 && model.id /= "" then
                                ( { next | sequence = model.sequence + 1, latest = Remote.Loading }, Cmd.batch [ Cmd.map FormMsg cmd, getProduct scope model.id GotLatest ], Nothing )

                            else
                                ( { next | sequence = model.sequence + 1 }, Cmd.map FormMsg cmd, unauthenticated failure )

                Nothing ->
                    ( model, Cmd.none, Nothing )

        GotLatest result ->
            ( { model | latest = settle model.latest result }, Cmd.none, Nothing )

        ConflictMsg inner ->
            ConflictResolver.update inner model.conflict |> (\( c, cmd ) -> ( { model | conflict = c }, Cmd.map ConflictMsg cmd, Nothing ))

        Merged choices ->
            case Remote.toMaybe model.latest of
                Just theirs ->
                    ( { model
                        | form = List.foldl (applyChoice ctx.locale model theirs) model.form choices
                        , base = Remote.Loaded theirs
                        , revision = theirs.revision
                        , latest = Remote.NotAsked
                        , conflict = ConflictResolver.reset model.conflict
                      }
                    , Cmd.none
                    , Nothing
                    )

                Nothing ->
                    ( model, Cmd.none, Nothing )


{-| A step of the form: a new search text asks the server, and a new currency reaches the amounts.
-}
formStep : Context -> (String -> String) -> Form.Msg -> Model -> ( Model, Cmd Msg, Maybe Exit )
formStep ctx scope inner model =
    let
        ( state, cmd ) =
            Form.update (form ctx.locale) inner model.form

        search field kind toMsg =
            if Form.query field state == Form.query field model.form then
                Cmd.none

            else
                Catalog.lookup scope kind (Form.query field state) (toMsg (Form.query field state))
    in
    ( { model
        | form =
            if Form.get fields.currency state == Form.get fields.currency model.form then
                state

            else
                currencies state
      }
    , Cmd.batch [ Cmd.map FormMsg cmd, search fields.supplier "suppliers" GotSuppliers, search fields.substitutes "products" GotProducts ]
    , Nothing
    )


unauthenticated : Failure -> Maybe Exit
unauthenticated failure =
    if failure.status == 401 then
        Just (Unauthenticated failure)

    else
        Nothing


commandFields : Values -> List ( String, String )
commandFields values =
    [ ( "title", values.title )
    , ( "sku", values.sku )
    , ( "category", values.category )
    , ( "ean", Maybe.withDefault "" values.ean )
    , ( "tags", E.encode 0 (E.list E.string values.tags) )
    , ( "currency", values.currency )
    , ( "price", String.fromInt (Money.toMinor values.price) )
    , ( "cost", values.cost |> Maybe.map (Money.toMinor >> String.fromInt) |> Maybe.withDefault "" )
    , ( "vatBp", String.fromInt values.vatBp )
    , ( "supplier", Maybe.withDefault "" values.supplier )
    , ( "unit", values.unit )
    , ( "packSize", String.fromInt (round values.packSize) )
    , ( "substitutes", E.encode 0 (E.list E.string values.substitutes) )
    , ( "reorder", E.encode 0 (E.list encodeReorder values.reorder) )
    ]


encodeReorder : ReorderRow -> E.Value
encodeReorder row =
    E.object [ ( "warehouse", E.string row.warehouse ), ( "point", E.int (round row.point) ), ( "quantity", E.int (round row.quantity) ) ]



-- The 409: base (what the form was loaded from), yours (the form), theirs (the server now).


{-| Every compared field as text; an amount carries its currency in the text.
-}
textOf : Locale -> FieldId -> Product -> String
textOf locale id product =
    let
        amount minor =
            Money.currency product.currency |> Maybe.andThen (\currency -> Money.fromMinor currency minor) |> Maybe.map (Money.toString locale) |> Maybe.withDefault ""
    in
    case id of
        TitleField ->
            product.title

        SkuField ->
            product.sku

        EanField ->
            product.ean

        PriceField ->
            amount product.price

        CostField ->
            Maybe.map amount product.cost |> Maybe.withDefault ""

        VatField ->
            T.vatRate product.vatBp

        UnitField ->
            T.unitName locale product.unit

        PackField ->
            String.fromInt product.packSize


mine : Locale -> FieldId -> Model -> String
mine locale id model =
    let
        get field =
            Form.get field model.form
    in
    case id of
        TitleField ->
            get fields.title

        SkuField ->
            get fields.sku

        EanField ->
            get fields.ean |> Maybe.withDefault ""

        PriceField ->
            get fields.price |> Maybe.map (Money.toString locale) |> Maybe.withDefault ""

        CostField ->
            get fields.cost |> Maybe.map (Money.toString locale) |> Maybe.withDefault ""

        VatField ->
            get fields.vatBp |> Maybe.map T.vatRate |> Maybe.withDefault ""

        UnitField ->
            get fields.unit |> Maybe.map (T.unitName locale) |> Maybe.withDefault ""

        PackField ->
            get fields.packSize |> Maybe.map (round >> String.fromInt) |> Maybe.withDefault ""


conflictFields : Locale -> Model -> Product -> List (ConflictResolver.Field FieldId)
conflictFields locale model theirs =
    List.map
        (\( id, label ) ->
            ConflictResolver.field id
                label
                { base = Remote.toMaybe model.base |> Maybe.map (textOf locale id), yours = Just (mine locale id model), theirs = Just (textOf locale id theirs) }
        )
        [ ( TitleField, T.name locale )
        , ( SkuField, T.sku locale )
        , ( EanField, T.ean locale )
        , ( PriceField, T.price locale )
        , ( CostField, T.cost locale )
        , ( VatField, T.vat locale )
        , ( UnitField, T.unit locale )
        , ( PackField, T.packSize locale )
        ]


{-| The chosen text is either what the form already holds or the stored value, which is then set.
-}
applyChoice : Locale -> Model -> Product -> ( FieldId, Maybe String ) -> Form.State () -> Form.State ()
applyChoice locale model theirs ( id, chosen ) state =
    let
        amount minor =
            Money.currency theirs.currency |> Maybe.andThen (\currency -> Money.fromMinor currency minor)
    in
    if Maybe.withDefault "" chosen == mine locale id model then
        state

    else
        case id of
            TitleField ->
                Form.set fields.title theirs.title state

            SkuField ->
                Form.set fields.sku theirs.sku state

            EanField ->
                Form.set fields.ean (Just theirs.ean) state

            PriceField ->
                state |> Form.set fields.currency (Just theirs.currency) |> currencies |> Form.set fields.price (amount theirs.price)

            CostField ->
                Form.set fields.cost (Maybe.andThen amount theirs.cost) state |> currencies

            VatField ->
                Form.set fields.vatBp (Just theirs.vatBp) state

            UnitField ->
                Form.set fields.unit (Just theirs.unit) state

            PackField ->
                Form.set fields.packSize (Just (toFloat theirs.packSize)) state



-- View


view : Context -> (Msg -> msg) -> Model -> Html msg
view ctx toMsg model =
    let
        locale =
            ctx.locale

        org =
            ctx.user.actor.org

        ( back, title ) =
            if model.id == "" then
                ( Route.forKind org "products", T.newProduct locale )

            else
                ( Route.forRecord org "products" model.id, T.editProduct locale )
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink
                { href = Route.href back
                , label =
                    if model.id == "" then
                        T.catalogue locale

                    else
                        Remote.toMaybe model.base |> Maybe.map .title |> Maybe.withDefault (T.loadProduct locale)
                }
            ]
        , if model.latest == Remote.NotAsked then
            Html.text ""

          else
            Card.view [ Card.title (T.changedMeanwhile locale), Card.id "product-conflict-card" ]
                [ Text.paragraph (T.theirsKept locale)
                , ConflictResolver.view (ConflictMsg >> toMsg)
                    [ ConflictResolver.onApply (Merged >> toMsg), ConflictResolver.settings ctx.settings ]
                    { label = T.changedMeanwhile locale, ids = fieldIds, fields = Remote.map (conflictFields locale model) model.latest }
                    model.conflict
                ]
        , if model.id == "" then
            formView ctx toMsg back model

          else
            Layout.stack [] (RemoteView.view [ RemoteView.id "product-form-load", RemoteView.settings ctx.settings ] model.base (\_ -> [ formView ctx toMsg back model ]))
        ]


formView : Context -> (Msg -> msg) -> Route.Route -> Model -> Html msg
formView ctx toMsg back model =
    let
        locale =
            ctx.locale

        v =
            Form.bind locale (FormMsg >> toMsg) (form locale) model.form
    in
    FormLayout.view [ FormLayout.onSubmit (toMsg Save), FormLayout.settings ctx.settings ]
        [ Form.summary v
        , FormLayout.section (T.facts locale)
            ""
            [ FormLayout.grid 2
                [ Form.textInput v fields.title []
                , Form.textInput v fields.sku []
                , Form.treeSelect v fields.category (Remote.map (categoryNodes locale) model.categories) [ TreeSelect.leavesOnly ]
                , Form.maskedInput v fields.ean [ MaskedInput.hint (T.eanHint locale) ]
                ]
            , Form.tagInput v fields.tags [ TagInput.maxTags 10, TagInput.hint (T.tagsHint locale) ]
            ]
        , FormLayout.section (T.pricing locale)
            (T.priceHint locale)
            [ FormLayout.grid 2
                [ Form.moneyInput v fields.price []
                , Form.select v fields.currency (Remote.Loaded (List.map (\c -> Select.option c c) [ "NOK", "EUR" ])) []
                , Form.moneyInput v fields.cost []
                , Form.select v fields.vatBp (Remote.Loaded (List.map (\rate -> Select.option rate (T.vatRate rate)) [ 2500, 1500, 1200, 0 ])) []
                ]
            ]
        , FormLayout.section (T.supplying locale)
            ""
            [ FormLayout.grid 2
                [ Form.select v fields.supplier model.suppliers [ Select.serverSearch, Select.clearable ]
                , Form.select v fields.unit (Remote.Loaded (List.map (\u -> Select.option u (T.unitName locale u)) [ "pcs", "kit", "box" ])) []
                , Form.numberInput v fields.packSize []
                ]
            , Form.multiSelect v fields.substitutes model.products [ MultiSelect.serverSearch, MultiSelect.maxSelected 5, MultiSelect.hint (T.substitutesHint locale) ]
            ]
        , FormLayout.section (T.reorder locale)
            (T.reorderIntro locale)
            (List.indexedMap (reorderView v model) (Form.rowFields fields.reorder model.form)
                ++ [ Form.addRow v fields.reorder [] (T.addReorder locale) ]
            )
        , FormLayout.actions
            [ Submission.view [ FormLayout.onRetry (toMsg Save), FormLayout.settings ctx.settings ] (Form.submission model.form)
            , Button.view [ Button.primary, Button.id "product-save", Button.submit, Button.settings ctx.settings ] (T.save locale)
            , Button.view [ Button.secondary, Button.href (Link.internal (Route.href back)), Button.settings ctx.settings ] (T.cancel locale)
            ]
        ]


reorderView : Form.View msg -> Model -> Int -> ReorderFields -> Html msg
reorderView v model index row =
    Layout.stack [ Layout.gap 2 ]
        [ FormLayout.grid 3
            [ Form.select v row.warehouse model.warehouses []
            , Form.numberInput v row.point []
            , Form.numberInput v row.quantity []
            ]
        , Form.removeRow v fields.reorder index [ Button.secondary, Button.small ]
        ]


categoryNodes : Locale -> Categories -> List (Picking.Node String)
categoryNodes locale categories =
    let
        children =
            List.foldr (\c -> Dict.update c.parent (Maybe.withDefault [] >> (::) c >> Just)) Dict.empty categories.items

        node c =
            let
                name =
                    Locale.pick locale { en = c.nameEn, nb = c.nameNb }
            in
            case Dict.get c.id children of
                Just below ->
                    Picking.branch Ids.string c.id name (List.map node below)

                Nothing ->
                    Picking.leaf Ids.string c.id name
    in
    Dict.get "" children |> Maybe.withDefault [] |> List.map node
