module Page.Products exposing (Model, Msg, Values, enter, fill, form, init, isDirty, overlays, sample, update, view)

{-| The products an invoice line can be filled from (screen 42): a `ServerList` filtered by kind
and by active, and a `Drawer` with the form for whoever may change them (`product.manage`; the
others read). A save on a product someone else changed is refused, and the drawer offers their
version. While there is unsaved typing only Cancel and the close button close the drawer.
-}

import Api.Products exposing (Editor, Product)
import Context exposing (Context)
import Copy
import Copy.Customers as Words
import Copy.Lists as Lists
import Copy.Setup as S
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Button as Button
import Klar.Drawer as Drawer
import Klar.EmptyState as EmptyState
import Klar.FilterBar as FilterBar
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Icon as Icon
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.MoneyInput as MoneyInput
import Klar.Overlay exposing (Overlay)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.ServerList as ServerList
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.Table as Table
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.Validate as Validate
import Page.ListFilters as ListFilters
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Fields =
    { sku : Form.Field String
    , kind : Form.Field (Maybe String)
    , name : Form.Field String
    , nameNb : Form.Field String
    , unit : Form.Field String
    , price : Form.Field (Maybe Money)
    , account : Form.Field (Maybe Int)
    , vatCode : Form.Field (Maybe String)
    , active : Form.Field Bool
    }


type alias Values =
    { sku : String
    , kind : String
    , name : String
    , nameNb : Maybe String
    , unit : String
    , price : Money
    , account : Int
    , vatCode : String
    , active : Bool
    }


form : Form.Form () Fields Values
form =
    Spec.define "product" Fields Values
        |> Spec.with (Spec.text "Product number" |> Spec.required |> Spec.rules [ Validate.maxLength 30 ] |> Spec.serverKey "sku" |> Spec.label S.sku)
        |> Spec.with (Spec.choice Ids.string "Kind" |> Spec.required |> Spec.initial (Just "goods") |> Spec.label S.kind)
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.label S.nameEn)
        |> Spec.with (Spec.text "Name in Norwegian" |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "nameNb" |> Spec.label S.nameNb)
        |> Spec.with (Spec.text "Unit" |> Spec.required |> Spec.rules [ Validate.maxLength 12 ] |> Spec.label S.unit)
        |> Spec.with (Spec.money Money.nok "Unit price" |> Spec.required |> Spec.serverKey "unitPrice" |> Spec.label S.price)
        |> Spec.with (Spec.choice Ids.int "Revenue account" |> Spec.required |> Spec.serverKey "accountId" |> Spec.label S.account)
        |> Spec.with (Spec.choice Ids.string "VAT code" |> Spec.required |> Spec.serverKey "vatCode" |> Spec.initial (Just "3") |> Spec.label S.vatCode)
        |> Spec.with (Spec.toggle "Active" |> Spec.initial True |> Spec.label Words.activeLabel)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A record that loads into the form and reads back unchanged: a different value in every field.
-}
sample : Values
sample =
    { sku = "P-9000"
    , kind = "service"
    , name = "Mooring inspection"
    , nameNb = Just "Fortøyningskontroll"
    , unit = "hour"
    , price = nok 145050
    , account = 3110
    , vatCode = "31"
    , active = False
    }


nok : Int -> Money
nok minor =
    Money.fromMinor Money.nok minor |> Maybe.withDefault (Money.zero Money.nok)


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.sku v.sku
        |> Form.set fields.kind (Just v.kind)
        |> Form.set fields.name v.name
        |> Form.set fields.nameNb (Maybe.withDefault "" v.nameNb)
        |> Form.set fields.unit v.unit
        |> Form.set fields.price (Just v.price)
        |> Form.set fields.account (Just v.account)
        |> Form.set fields.vatCode (Just v.vatCode)
        |> Form.set fields.active v.active


formOf : Product -> Form.State ()
formOf p =
    fill
        { sku = p.sku
        , kind = p.kind
        , name = p.name
        , nameNb =
            if String.isEmpty p.nameNb then
                Nothing

            else
                Just p.nameNb
        , unit = p.unit
        , price = nok p.unitPrice
        , account = p.accountId
        , vatCode = p.vatCode
        , active = p.active
        }
        (Form.init form)
        |> Form.markClean


type alias Model =
    { list : ServerList.State Int Product
    , asked : Bool
    , editor : Remote Editor
    , drawer : Drawer.State
    , editing : Maybe Product
    , form : Form.State ()
    , theirs : Maybe Product
    , keys : KlarApi.Keys
    , openings : KlarApi.Keys
    }


type Msg
    = ListMsg (ServerList.Msg Product)
    | Answered ServerList.Request (Result Remote.Problem (ServerList.Answer Product))
    | GotEditor (Result Remote.Problem Editor)
    | ReloadEditor
    | New
    | Edit Product
    | Close
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | Save
    | Saved Submission.Ticket (KlarApi.Reply Product)
    | LoadTheirs Product


init : String -> Model
init seed =
    { list = (ServerList.init "products" []).state
    , asked = False
    , editor = Remote.NotAsked
    , drawer = Drawer.init "product-drawer"
    , editing = Nothing
    , form = Form.init form
    , theirs = Nothing
    , keys = KlarApi.keys (seed ++ "-products")
    , openings = KlarApi.keys (seed ++ "-products")
    }


isDirty : Model -> Bool
isDirty model =
    Drawer.isOpen model.drawer && Form.isDirty model.form


paramSpecs : List ListFilters.Param
paramSpecs =
    [ { name = "active", accepts = \v -> List.member v [ "true", "false" ] }
    , { name = "kind", accepts = \v -> List.member v [ "goods", "service" ] }
    ]


filterFields : Locale -> List (Rule.Field Product)
filterFields locale =
    [ Rule.choiceField "kind"
        (S.kind locale)
        [ { value = "goods", label = S.goods locale }, { value = "service", label = S.service locale } ]
        .kind
        |> Rule.withOperators [ Rule.Is ]
    , Rule.choiceField "active"
        (Words.activeFilter locale)
        [ { value = "true", label = Words.active locale }, { value = "false", label = Words.inactive locale } ]
        (\_ -> "")
        |> Rule.withOperators [ Rule.Is ]
    ]


{-| The page is opened, or its address changed: the list reads its query from it.
-}
enter : String -> Model -> ( Model, Cmd Msg, Effect )
enter query model =
    let
        step =
            ServerList.fromQueryString query model.list

        ( next, cmd, effect ) =
            follow model
                (if List.isEmpty step.requests && not model.asked then
                    ServerList.refresh step.state

                 else
                    step
                )
    in
    if Remote.isNotAsked model.editor then
        ( { next | editor = Remote.refresh model.editor }, Cmd.batch [ cmd, loadEditor ], effect )

    else
        ( next, cmd, effect )


loadEditor : Cmd Msg
loadEditor =
    Ui.get "/api/meta" Api.Products.editorDecoder GotEditor


follow : Model -> ServerList.Step Int Product -> ( Model, Cmd Msg, Effect )
follow model step =
    let
        ( state, cmd, effect ) =
            ListKit.followRule
                { path = "products"
                , route = Route.Products
                , params = ListFilters.paramsOf paramSpecs (ServerList.rule step.state)
                , decoder = Api.Products.productDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "sku", Encode.string v.sku )
        , ( "kind", Encode.string v.kind )
        , ( "name", Encode.string v.name )
        , ( "nameNb", Encode.string (Maybe.withDefault "" v.nameNb) )
        , ( "unit", Encode.string v.unit )
        , ( "unitPrice", Encode.int (Money.toMinor v.price) )
        , ( "accountId", Encode.int v.account )
        , ( "vatCode", Encode.string v.vatCode )
        , ( "active", Encode.bool v.active )
        , ( "version", Encode.int version )
        ]


update : Settings -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update settings msg model =
    let
        locale =
            Settings.locale settings
    in
    case msg of
        ListMsg inner ->
            follow model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )

        GotEditor result ->
            let
                ( editor, effect ) =
                    Ui.settle model.editor result
            in
            ( { model | editor = editor }, Cmd.none, effect )

        ReloadEditor ->
            ( { model | editor = Remote.refresh model.editor }, loadEditor, NoEffect )

        New ->
            open "product-new" Nothing (Form.init form) model

        Edit product ->
            open (nameId product) (Just product) (formOf product) model

        Close ->
            let
                ( drawer, cmd ) =
                    Drawer.close model.drawer
            in
            ( { model | drawer = drawer, form = Form.markClean model.form }, Cmd.map DrawerMsg cmd, NoEffect )

        DrawerMsg inner ->
            let
                ( drawer, cmd ) =
                    Drawer.update inner model.drawer
            in
            ( { model | drawer = drawer }, Cmd.map DrawerMsg cmd, NoEffect )

        FormMsg inner ->
            let
                ( state, cmd ) =
                    Form.update form inner model.form
            in
            ( { model | form = state }, Cmd.map FormMsg cmd, NoEffect )

        Save ->
            if saving model then
                ( model, Cmd.none, NoEffect )

            else
                let
                    attempt =
                        Form.submit locale form model.form

                    ( method, url, version ) =
                        case model.editing of
                            Just product ->
                                ( "PUT", "/api/products/" ++ String.fromInt product.id, product.revision )

                            Nothing ->
                                ( "POST", "/api/products", 0 )

                    send r =
                        Ui.write locale
                            { method = method, url = url, body = Just (encode version r.values) }
                            Api.Products.productDecoder
                            (Saved r.ticket)
                            model.keys

                    ( keys, sent ) =
                        Maybe.map send attempt.request |> Maybe.withDefault ( model.keys, Cmd.none )
                in
                ( { model | form = attempt.state, keys = keys, theirs = Nothing }
                , Cmd.batch [ Cmd.map FormMsg attempt.cmd, sent ]
                , NoEffect
                )

        Saved ticket reply ->
            let
                ( keys, result ) =
                    KlarApi.settle reply model.keys

                ( state, formCmd ) =
                    Form.finish ticket
                        (result |> Result.map (\_ -> S.saved locale) |> Result.mapError KlarApi.submissionError)
                        form
                        model.form

                next =
                    { model | form = state, keys = keys }
            in
            case result of
                Ok _ ->
                    let
                        ( drawer, drawerCmd ) =
                            Drawer.close model.drawer

                        ( listed, listCmd, effect ) =
                            follow { next | drawer = drawer, form = Form.markClean state } (ServerList.refresh model.list)
                    in
                    ( listed, Cmd.batch [ Cmd.map FormMsg formCmd, Cmd.map DrawerMsg drawerCmd, listCmd ], effect )

                Err failure ->
                    ( { next
                        | theirs =
                            if Remote.kind failure == Remote.conflict then
                                Remote.extension "current" Api.Products.productDecoder failure

                            else
                                Nothing
                      }
                    , Cmd.map FormMsg formCmd
                    , Ui.unauthorized failure
                    )

        LoadTheirs product ->
            ( { model | editing = Just product, form = formOf product, theirs = Nothing }, Cmd.none, NoEffect )


open : String -> Maybe Product -> Form.State () -> Model -> ( Model, Cmd Msg, Effect )
open opener editing state model =
    let
        ( openings, keys ) =
            KlarApi.newKeys model.openings

        ( drawer, cmd ) =
            Drawer.open opener model.drawer
    in
    ( { model | drawer = drawer, keys = keys, openings = openings, editing = editing, form = state, theirs = Nothing }, Cmd.map DrawerMsg cmd, NoEffect )


saving : Model -> Bool
saving model =
    Submission.status (Form.submission model.form) == FormLayout.Submitting


nameId : Product -> String
nameId product =
    "product-" ++ String.fromInt product.id



-- VIEW


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        nameOf product =
            Locale.pick locale { en = product.name, nb = nonEmpty product.nameNb product.name }

        may =
            Context.can context "product.manage"

        columns =
            [ Table.text (Table.columnId "sku") (S.sku locale) .sku [ Table.width 150 ]
            , Table.text (Table.columnId "name")
                (Lists.name locale)
                nameOf
                (Table.minWidth 220
                    :: (if may then
                            [ Table.cell
                                (\p -> Button.view [ Button.link, Button.id (nameId p), Button.onClick (Edit p), Button.settings settings ] (nameOf p))
                            ]

                        else
                            []
                       )
                )
            , Table.text (Table.columnId "kind")
                (S.kind locale)
                (\p ->
                    if p.kind == "goods" then
                        S.goods locale

                    else
                        S.service locale
                )
                [ Table.unsortable, Table.width 110 ]
            , Table.text (Table.columnId "unit") (S.unit locale) .unit [ Table.unsortable, Table.width 90 ]
            , Table.money (Table.columnId "unitPrice") (S.price locale) (.unitPrice >> nok) [ Table.width 150 ]
            , Table.text (Table.columnId "vatCode") (S.vatCode locale) .vatCode [ Table.unsortable, Table.width 110 ]
            , Table.badge (Table.columnId "active")
                (Lists.status locale)
                (\p ->
                    if p.active then
                        ( Theme.Success, Words.active locale )

                    else
                        ( Theme.Neutral, Words.inactive locale )
                )
                [ Table.unsortable, Table.width 120 ]
            ]
    in
    ListKit.frame context
        { title = S.products locale
        , intro = S.productsIntro locale
        , actions =
            if may then
                [ Button.view [ Button.primary, Button.icon Icon.plus, Button.id "product-new", Button.onClick New, Button.settings settings ] (S.newProduct locale) ]

            else
                []
        }
        (Layout.stack [ Layout.gap 3 ]
            [ ServerList.viewFilterBar ListMsg [ FilterBar.fields (filterFields locale), FilterBar.settings settings ] model.list
            , ServerList.viewTable ListMsg
                [ Table.ariaLabel (S.products locale)
                , Table.settings settings
                , Table.columns columns
                , Table.rowId Ids.int .id
                , Table.searchable
                , Table.searchPlaceholder (S.search locale)
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.noMatchState [ EmptyState.title (S.productsNone locale) ]
                ]
                model.list
            ]
        )


nonEmpty : String -> String -> String
nonEmpty text fallback =
    if String.isEmpty text then
        fallback

    else
        text


overlays : Settings -> Model -> List (Overlay Msg)
overlays settings model =
    let
        locale =
            Settings.locale settings

        title =
            if model.editing == Nothing then
                S.newProduct locale

            else
                S.editProduct locale
    in
    [ Drawer.view DrawerMsg
        ([ Drawer.medium
         , Drawer.onRequestClose Close
         , Drawer.busy (saving model)
         , Drawer.settings settings
         , Drawer.footer
            [ Button.view [ Button.secondary, Button.onClick Close, Button.settings settings ] (Copy.cancel locale)
            , Button.view [ Button.primary, Button.id "product-save", Button.loading (saving model), Button.onClick Save, Button.settings settings ] (Words.saveLabel locale)
            ]
         ]
            ++ (if isDirty model then
                    [ Drawer.static ]

                else
                    []
               )
        )
        model.drawer
        title
        [ viewForm settings model ]
    ]


viewForm : Settings -> Model -> Html Msg
viewForm settings model =
    let
        locale =
            Settings.locale settings

        bound =
            Form.bind locale FormMsg form model.form

        text field =
            Form.textInput bound field [ TextInput.settings settings ]

        named a =
            a.code ++ " " ++ Locale.pick locale { en = a.name, nb = a.nameNb }
    in
    Layout.stack [ Layout.gap 3 ]
        [ case model.theirs of
            Just theirs ->
                Alert.view
                    [ Alert.tone Theme.Warning
                    , Alert.id "product-conflict"
                    , Alert.title (S.productConflict locale)
                    , Alert.actions [ Button.view [ Button.secondary, Button.small, Button.onClick (LoadTheirs theirs), Button.settings settings ] (S.loadTheirs locale) ]
                    , Alert.settings settings
                    ]
                    (S.changedMark locale)

            Nothing ->
                Html.text ""
        , FormLayout.view [ FormLayout.id "product-form", FormLayout.onSubmit Save, FormLayout.saving (saving model), FormLayout.settings settings ]
            [ FormLayout.requiredNote [ FormLayout.settings settings ]
            , Form.summary bound
            , FormLayout.grid 2
                [ text fields.sku
                , Form.segmented bound fields.kind [ Select.option "goods" (S.goods locale), Select.option "service" (S.service locale) ] [ SegmentedControl.settings settings ]
                ]
            , text fields.name
            , text fields.nameNb
            , FormLayout.grid 2
                [ text fields.unit
                , Form.moneyInput bound fields.price [ MoneyInput.hint (S.priceHint locale), MoneyInput.settings settings ]
                ]
            , Form.select bound fields.account (Remote.map (.accounts >> List.map (\a -> Select.option a.id (named a))) model.editor) [ Select.onRetry ReloadEditor, Select.settings settings ]
            , Form.select bound fields.vatCode (Remote.map (.vatCodes >> List.map (\v -> Select.option v.code (named v))) model.editor) [ Select.onRetry ReloadEditor, Select.settings settings ]
            , Form.switch bound fields.active [ Switch.settings settings ]
            , Submission.view [ FormLayout.onRetry Save, FormLayout.settings settings ] (Form.submission model.form)
            ]
        ]
