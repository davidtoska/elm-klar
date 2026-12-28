module Page.PriceChange exposing (Config, Env, Model, Msg, Out(..), init, isDirty, leave, loaded, overlays, update, view)

{-| Screen 52, one price change (H37, signature H): the prices of a category in a `DataGrid`, "Adjust"
for a whole category or list (the server does it), and the review of every changed price by category.
Approving, sending back and withdrawing are the server's actions. Each category keeps its own sheet,
so typed prices stay while another category is looked at.
-}

import Api
import Api.Pricing as Pricing exposing (Line, PriceChange)
import Api.Records exposing (Action, Outcome)
import Api.Sourcing exposing (money)
import Command
import Context exposing (Context)
import Copy.Pricing as T
import Copy.Quotation
import Date.Text
import Dict exposing (Dict)
import Html exposing (Html)
import Json.Encode as E
import Klar
import Klar.Alert as Alert
import Klar.Api as KlarApi
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.DataGrid as Grid
import Klar.DescriptionList as DescriptionList
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale as Locale exposing (Locale)
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Stat as Stat
import Klar.Table as Table
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.AdjustForm as AdjustForm
import Page.Approval as Approval
import Page.Customer
import Route
import Ui
import Wish exposing (Wish)


type alias Row =
    { line : Line, next : Maybe Int }


type alias Sheet =
    { rows : Remote (List Row)
    , grid : Grid.State String
    , problems : List { field : String, message : String, product : String }
    , notice : Maybe String
    }


type alias Model =
    { change : String
    , tabs : Tabs.State String
    , sheets : Dict String Sheet
    , saving : Bool
    , wish : Wish
    , review : Remote (List Line)
    , reviewTable : Table.State String
    , modal : Modal.State
    , adjust : Form.State ()
    , pending : Maybe Submission.Ticket
    }


type Msg
    = TabsMsg (Tabs.Msg String)
    | GridMsg String Grid.Msg
    | PricesCame String (Result Remote.Problem (List Line))
    | ReviewCame (Result Remote.Problem (List Line))
    | ReviewMsg Table.Msg
    | Retry
    | Save
    | Saved String (List ( String, Int )) (Result Remote.Problem Outcome)
    | FocusCell String
    | OpenAdjust
    | AdjustMsg Form.Msg
    | ModalMsg Modal.Msg
    | CloseAdjust
    | Apply
    | Applied (Result Remote.Problem Outcome)
    | NoOp


type Out
    = Stay
    | Reload
    | SignedOut Remote.Problem


type alias Env =
    { scope : String -> String, keySeed : String }


type alias Config msg =
    { toMsg : Msg -> msg, command : Command.Msg -> msg, refresh : msg, editor : Html msg, blocked : Bool }


init : Model
init =
    { change = ""
    , tabs = Tabs.init "price-categories" ""
    , sheets = Dict.empty
    , saving = False
    , wish = Wish.first
    , review = Remote.NotAsked
    , reviewTable = Table.init "price-review-table"
    , modal = Modal.init "price-adjust"
    , adjust = Form.init AdjustForm.form
    , pending = Nothing
    }


{-| The page is left: as new, but the wish goes on, so no command id is used twice.
-}
leave : Model -> Model
leave model =
    { init | wish = Wish.next model.wish }


{-| The change of the page came, new or changed: its open category and its review are read again.
-}
loaded : Env -> PriceChange -> Model -> ( Model, Cmd Msg )
loaded env change old =
    let
        kept =
            if old.change == change.id then
                old

            else
                { init | wish = old.wish }

        model =
            { kept
                | change = change.id
                , tabs =
                    if List.any (\c -> c.id == Tabs.active kept.tabs) change.categories then
                        kept.tabs

                    else
                        Tabs.setActive (List.head change.categories |> Maybe.map .id |> Maybe.withDefault "") kept.tabs
                , review = Remote.refresh kept.review
            }

        ( next, cmd ) =
            if change.status == "draft" then
                ask env model

            else
                ( { model | sheets = Dict.empty }, Cmd.none )
    in
    ( next, Cmd.batch [ cmd, Pricing.changed env.scope change.id ReviewCame ] )


ask : Env -> Model -> ( Model, Cmd Msg )
ask env model =
    let
        category =
            Tabs.active model.tabs

        sheet =
            sheetOf category model
    in
    if category == "" then
        ( model, Cmd.none )

    else
        ( put category { sheet | rows = Remote.refresh sheet.rows } model
        , Pricing.pricesOf env.scope "price-changes" model.change category (PricesCame category)
        )


sheetOf : String -> Model -> Sheet
sheetOf category model =
    Dict.get category model.sheets
        |> Maybe.withDefault { rows = Remote.NotAsked, grid = Grid.init "price-grid", problems = [], notice = Nothing }


put : String -> Sheet -> Model -> Model
put category sheet model =
    { model | sheets = Dict.insert category sheet model.sheets }


{-| Typed prices that are not saved, in any category.
-}
isDirty : PriceChange -> Locale -> Model -> Bool
isDirty change locale model =
    Dict.values model.sheets |> List.any (typed change.currency locale)


typed : String -> Locale -> Sheet -> Bool
typed currency locale sheet =
    let
        attrs =
            attributes currency locale sheet
    in
    not (List.isEmpty (Grid.changes attrs sheet.grid)) || not (Grid.canSave attrs sheet.grid)


nextColumn : Grid.ColumnId
nextColumn =
    Grid.columnId "next"


attributes : String -> Locale -> Sheet -> List (Grid.Attribute String Row msg)
attributes code locale sheet =
    let
        currency =
            Money.currency code |> Maybe.withDefault Money.nok

        amount id header get =
            Grid.money currency (Grid.columnId id) { header = header ++ " (" ++ code ++ ")", get = get >> Money.fromMinor currency, set = \_ row -> row } |> Grid.readOnly
    in
    [ Grid.ariaLabel (T.grid locale)
    , Grid.rowId Ids.string (.line >> .product)
    , Grid.remote sheet.rows
    , Grid.columns
        [ Grid.computed (Grid.columnId "product") { header = T.product locale, get = \r -> r.line.sku ++ " · " ++ r.line.title } |> Grid.width 290 |> Grid.pinned
        , amount "cost" (T.cost locale) (.line >> .cost)
        , amount "price" (T.today locale) (.line >> .price)
        , Grid.money currency nextColumn { header = T.next locale ++ " (" ++ code ++ ")", get = .next >> Maybe.andThen (Money.fromMinor currency), set = \value row -> { row | next = Maybe.map Money.toMinor value } } |> Grid.required
        , Grid.computed (Grid.columnId "difference") { header = T.difference locale, get = \r -> r.next |> Maybe.map (difference locale r.line.price) |> Maybe.withDefault "" }
        , Grid.computed (Grid.columnId "margin") { header = T.margin locale, get = \r -> r.next |> Maybe.map (marginText locale r.line.cost) |> Maybe.withDefault "" }
        ]
    ]
        ++ (if List.length (Remote.toMaybe sheet.rows |> Maybe.withDefault []) > 100 then
                [ Grid.virtual ]

            else
                []
           )


{-| One decimal is enough to judge a price by.
-}
percent : Locale -> Int -> Int -> String
percent locale part whole =
    if whole == 0 then
        ""

    else
        Copy.Quotation.percent locale (toFloat (round (toFloat part * 1000 / toFloat whole)) / 10)


difference : Locale -> Int -> Int -> String
difference locale old new =
    if new > old then
        "+" ++ percent locale (new - old) old

    else if new < old then
        percent locale (new - old) old

    else
        ""


marginText : Locale -> Int -> Int -> String
marginText locale cost price =
    if price < cost then
        T.belowCost locale

    else
        percent locale (price - cost) price


update : Context -> Env -> PriceChange -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx env change msg model =
    let
        category =
            Tabs.active model.tabs

        sheet =
            sheetOf category model

        attrs =
            attributes change.currency ctx.locale sheet

        stay next =
            ( next, Cmd.none, Stay )

        send revision action fields toMsg =
            Pricing.send env.scope { key = String.join "-" [ env.keySeed, "price", Wish.number model.wish ], id = change.id, revision = revision, action = action, fields = fields } toMsg
    in
    case msg of
        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                next =
                    { model | tabs = tabs }
            in
            if Tabs.active tabs == category then
                ( next, Cmd.map TabsMsg cmd, Stay )

            else
                ask env next |> (\( asked, prices ) -> ( asked, Cmd.batch [ Cmd.map TabsMsg cmd, prices ], Stay ))

        GridMsg of_ inner ->
            let
                its =
                    sheetOf of_ model
            in
            Grid.update inner its.grid |> (\( grid, cmd ) -> ( put of_ { its | grid = grid } model, Cmd.map (GridMsg of_) cmd, Stay ))

        PricesCame of_ result ->
            let
                its =
                    sheetOf of_ model
            in
            case result of
                Ok lines ->
                    stay (put of_ { its | rows = Remote.Loaded (List.map rowOf lines) } model)

                Err failure ->
                    ( put of_ { its | rows = Remote.settle its.rows (Err failure) } model, Cmd.none, signedOut failure )

        ReviewCame result ->
            ( { model | review = Remote.settle model.review result }
            , Cmd.none
            , case result of
                Err failure ->
                    signedOut failure

                Ok _ ->
                    Stay
            )

        ReviewMsg inner ->
            Table.update inner model.reviewTable |> (\( table, cmd ) -> ( { model | reviewTable = table }, Cmd.map ReviewMsg cmd, Stay ))

        Retry ->
            ask env model |> (\( asked, cmd ) -> ( asked, cmd, Stay ))

        Save ->
            let
                sent =
                    Grid.changes attrs sheet.grid |> List.filterMap (\c -> c.after.next |> Maybe.map (Tuple.pair c.id))
            in
            if model.saving || List.isEmpty sent || not (Grid.canSave attrs sheet.grid) then
                stay model

            else
                ( put category { sheet | notice = Nothing, problems = [] } { model | saving = True }
                , send change.revision "set-prices" [ ( "lines", E.encode 0 (E.list (\( id, price ) -> E.object [ ( "product", E.string id ), ( "price", E.int price ) ]) sent) ) ] (Saved category sent)
                , Stay
                )

        Saved of_ sent (Ok _) ->
            let
                its =
                    sheetOf of_ model

                prices =
                    Dict.fromList sent

                written =
                    { its | rows = Remote.map (List.map (\r -> { r | next = Dict.get r.line.product prices |> Maybe.map Just |> Maybe.withDefault r.next })) its.rows, problems = [], notice = Nothing }
            in
            ( put of_ { written | grid = Grid.accept (attributes change.currency ctx.locale written) its.grid } { model | saving = False, wish = Wish.next model.wish }, Cmd.none, Reload )

        Saved of_ sent (Err failure) ->
            let
                its =
                    sheetOf of_ model

                its_ =
                    attributes change.currency ctx.locale its

                rows =
                    Remote.toMaybe its.rows |> Maybe.withDefault []

                found =
                    List.indexedMap (\i ( id, price ) -> ( id, price, List.filterMap (\name -> Dict.get ("lines." ++ String.fromInt (i + 1) ++ "." ++ name) (KlarApi.fields failure)) [ "price", "product" ] )) sent
                        |> List.filterMap
                            (\( id, price, messages ) ->
                                Maybe.map2 (\r message -> { row = { r | next = Just price }, column = nextColumn, problem = message })
                                    (List.filter (\r -> r.line.product == id) rows |> List.head)
                                    (List.head messages)
                            )

                grid =
                    Grid.rejected its_ found its.grid
            in
            ( put of_
                { its
                    | grid = grid
                    , notice = Just (Api.message ctx.locale failure)
                    , problems = List.map (\p -> { field = Grid.cellId Ids.string grid p.row.line.product nextColumn, product = p.row.line.product, message = T.lineProblem ctx.locale (p.row.line.sku ++ " " ++ p.row.line.title) p.problem }) found
                }
                { model | saving = False, wish = Wish.settle (Err failure) model.wish }
            , if List.isEmpty found then
                Cmd.none

              else
                FormLayout.focusSummary "price-problems" NoOp
            , signedOut failure
            )

        FocusCell id ->
            case List.filter (\p -> p.field == id) sheet.problems of
                p :: _ ->
                    Grid.focusCell attrs p.product nextColumn sheet.grid |> (\( grid, cmd ) -> ( put category { sheet | grid = grid } model, Cmd.map (GridMsg category) cmd, Stay ))

                [] ->
                    ( model, Klar.focus id NoOp, Stay )

        OpenAdjust ->
            Modal.open "price-adjust-open" model.modal |> (\( modal, cmd ) -> ( { model | modal = modal, adjust = Form.init AdjustForm.form, pending = Nothing, wish = Wish.next model.wish }, Cmd.map ModalMsg cmd, Stay ))

        ModalMsg inner ->
            Modal.update inner model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        CloseAdjust ->
            Modal.close model.modal |> (\( modal, cmd ) -> ( { model | modal = modal }, Cmd.map ModalMsg cmd, Stay ))

        AdjustMsg inner ->
            Form.update AdjustForm.form inner model.adjust |> (\( form, cmd ) -> ( { model | adjust = form }, Cmd.map AdjustMsg cmd, Stay ))

        Apply ->
            let
                attempt =
                    Form.submit ctx.locale AdjustForm.form model.adjust

                -- An adjustment on top of an adjustment is another price, so the revision of the first press counts.
                ( wish, press ) =
                    Wish.begin change.id change.revision model.wish
            in
            ( { model | adjust = attempt.state, wish = wish, pending = attempt.request |> Maybe.map .ticket |> Maybe.map Just |> Maybe.withDefault model.pending }
            , Cmd.batch
                [ Cmd.map AdjustMsg attempt.cmd
                , attempt.request |> Maybe.map (\r -> send press.revision "adjust" (AdjustForm.commandFields category r.values) Applied) |> Maybe.withDefault Cmd.none
                ]
            , Stay
            )

        Applied result ->
            case model.pending of
                Nothing ->
                    stay model

                Just ticket ->
                    let
                        ( form, cmd ) =
                            Form.finish ticket (result |> Result.map (\_ -> T.adjusted ctx.locale) |> Result.mapError (Api.toSubmission ctx.locale)) AdjustForm.form model.adjust
                    in
                    case result of
                        Ok _ ->
                            let
                                ( modal, closing ) =
                                    Modal.close model.modal
                            in
                            ( { model | adjust = form, pending = Nothing, modal = modal, wish = Wish.next model.wish }, Cmd.batch [ Cmd.map AdjustMsg cmd, Cmd.map ModalMsg closing ], Reload )

                        Err failure ->
                            ( { model | adjust = form, pending = Nothing, wish = Wish.settle (Err failure) model.wish }, Cmd.map AdjustMsg cmd, signedOut failure )

        NoOp ->
            stay model


rowOf : Line -> Row
rowOf line =
    { line = line
    , next =
        Just
            (if line.next == 0 then
                line.price

             else
                line.next
            )
    }


signedOut : Remote.Problem -> Out
signedOut failure =
    if Api.endsSession failure then
        SignedOut failure

    else
        Stay


overlays : Context -> Remote PriceChange -> Model -> List (Overlay.Overlay Msg)
overlays ctx remote model =
    case Remote.toMaybe remote of
        Nothing ->
            []

        Just change ->
            let
                button attributes_ =
                    Button.view (Button.settings ctx.settings :: attributes_)

                busy =
                    model.pending /= Nothing

                name =
                    List.filter (\c -> c.id == Tabs.active model.tabs) change.categories |> List.head |> Maybe.map (categoryName ctx.locale) |> Maybe.withDefault ""
            in
            [ Modal.view ModalMsg
                [ Modal.settings ctx.settings
                , Modal.busy busy
                , Modal.onRequestClose CloseAdjust
                , Modal.footer
                    [ button [ Button.secondary, Button.disabled busy, Button.onClick CloseAdjust ] (T.cancel ctx.locale)
                    , button [ Button.primary, Button.id "price-adjust-apply", Button.loading busy, Button.onClick Apply ] (T.apply ctx.locale)
                    ]
                ]
                model.modal
                (T.adjustTitle ctx.locale)
                [ FormLayout.view [ FormLayout.onSubmit Apply, FormLayout.ariaLabel (T.adjustTitle ctx.locale), FormLayout.settings ctx.settings ]
                    [ Html.map AdjustMsg (AdjustForm.view ctx.locale { category = name, currency = change.currency } model.adjust)
                    , Submission.view [ FormLayout.onRetry Apply, FormLayout.settings ctx.settings ] (Form.submission model.adjust)
                    ]
                ]
            ]


categoryName : Locale -> { a | nameEn : String, nameNb : String } -> String
categoryName locale category =
    Locale.pick locale { en = category.nameEn, nb = category.nameNb }


view : Context -> Config msg -> Model -> Remote PriceChange -> Html msg
view ctx config model remote =
    let
        change =
            Remote.toMaybe remote
    in
    Layout.stack [ Layout.gap 5 ]
        [ PageHeader.view
            [ PageHeader.title (change |> Maybe.map .title |> Maybe.withDefault (T.loading ctx.locale))
            , PageHeader.backLink
                { href = Route.href (change |> Maybe.map (.list >> Route.forRecord ctx.user.actor.org "price-lists") |> Maybe.withDefault (Route.forKind ctx.user.actor.org "price-lists"))
                , label = change |> Maybe.map .listTitle |> Maybe.withDefault (T.lists ctx.locale)
                }
            , PageHeader.actions (change |> Maybe.map (\c -> c.actions |> List.filter (\a -> a.id /= "set-prices" && a.id /= "adjust") |> List.indexedMap (actionButton ctx config (isDirty c ctx.locale model) c)) |> Maybe.withDefault [])
            ]
        , config.editor
        , Layout.stack [ Layout.gap 5 ] (RemoteView.view [ RemoteView.id "price-change", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] remote (body ctx config model))
        ]


actionButton : Context -> Config msg -> Bool -> PriceChange -> Int -> Action -> Html msg
actionButton ctx config dirty change index action =
    Button.view
        [ if index == 0 then
            Button.primary

          else
            Button.secondary
        , Button.id ("action-" ++ action.id)
        , Button.disabled (config.blocked || (action.id == "request-approval" && (dirty || change.changed == 0)))
        , Button.onClick (config.command (Command.OpenAction action))
        , Button.settings ctx.settings
        ]
        action.label


body : Context -> Config msg -> Model -> PriceChange -> List (Html msg)
body ctx config model change =
    let
        locale =
            ctx.locale

        settings =
            ctx.settings

        writes =
            List.any (\a -> a.id == "set-prices") change.actions
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ] [ Badge.status (Ui.statusTone change.status) (T.stateName locale change.status) ]
    , if change.reviewReason /= "" && change.status == "draft" then
        Alert.view [ Alert.tone Theme.Warning, Alert.id "price-sent-back", Alert.settings settings ] (T.sentBack locale ++ change.reviewReason)

      else
        Html.text ""
    , Stat.row
        ([ Stat.view [ Stat.id "price-changed", Stat.label (T.changed locale), Stat.int change.changed, Stat.caption (T.upDown locale change.up change.down), Stat.settings settings ]
         ]
            ++ (if change.changed == 0 then
                    []

                else
                    [ Stat.view [ Stat.id "price-decrease", Stat.label (T.largestDecrease locale), Stat.value (Copy.Quotation.percent locale change.decrease), Stat.settings settings ]
                    , Stat.view [ Stat.id "price-margin", Stat.label (T.lowestMargin locale), Stat.value (Copy.Quotation.percent locale change.margin), Stat.settings settings ]
                    ]
               )
        )
    , DescriptionList.view [ DescriptionList.columns 2, DescriptionList.settings settings ]
        [ DescriptionList.text (T.validFrom locale) (Date.Text.short locale change.validFrom)
        , DescriptionList.text (T.by locale) change.by
        ]
    , Alert.view [ Alert.tone Theme.Info, Alert.id "price-snapshot", Alert.settings settings ] (T.snapshot locale)
    , if writes then
        Card.view [ Card.title (T.grid locale), Card.id "price-editor" ]
            [ Tabs.view (TabsMsg >> config.toMsg)
                [ Tabs.ariaLabel (T.categories locale)
                , Tabs.settings settings
                , Tabs.tabs (List.map (tab ctx config model change) change.categories)
                ]
                model.tabs
            ]

      else
        Html.text ""
    , reviewCard ctx config model change
    , change.approval |> Maybe.map (\approval -> Card.view [ Card.id "price-approval" ] [ Approval.view ctx approval ]) |> Maybe.withDefault (Html.text "")
    , if List.isEmpty change.history then
        Html.text ""

      else
        Card.view [ Card.title (T.history locale), Card.id "price-history" ] [ Page.Customer.historyPanel ctx (T.history locale) change.history ]
    ]


tab : Context -> Config msg -> Model -> PriceChange -> Pricing.Category -> Tabs.Tab String msg
tab ctx config model change category =
    Tabs.tab category.id
        (categoryName ctx.locale category
            ++ (if typed change.currency ctx.locale (sheetOf category.id model) then
                    " *"

                else
                    ""
               )
        )
        |> Tabs.withCount category.changed
        |> Tabs.withPanel (\_ -> sheetView ctx config model change category.id)


sheetView : Context -> Config msg -> Model -> PriceChange -> String -> Html msg
sheetView ctx config model change category =
    let
        locale =
            ctx.locale

        sheet =
            sheetOf category model

        attrs =
            attributes change.currency locale sheet

        dirty =
            typed change.currency locale sheet
    in
    Layout.stack [ Layout.gap 4 ]
        [ FormLayout.errorSummary [ FormLayout.id "price-problems", FormLayout.onFocusField (FocusCell >> config.toMsg), FormLayout.settings ctx.settings ] (List.map (\p -> { field = p.field, message = p.message }) sheet.problems)
        , case ( sheet.notice, sheet.problems ) of
            ( Just notice, [] ) ->
                Alert.view [ Alert.tone Theme.Danger, Alert.id "price-notice", Alert.settings ctx.settings ] notice

            _ ->
                Html.text ""
        , Layout.row [ Layout.gap 3, Layout.wrap ]
            [ Button.view
                [ Button.id "price-save"
                , Button.primary
                , Button.loading model.saving
                , -- Not `disabled`: a save that went well switches the button off, and it keeps the focus.
                  Button.ariaDisabled (config.blocked || not dirty || not (Grid.canSave attrs sheet.grid))
                , Button.onClick (config.toMsg Save)
                , Button.settings ctx.settings
                ]
                (T.save locale)
            , Button.view [ Button.id "price-adjust-open", Button.secondary, Button.disabled (config.blocked || model.saving || isDirty change locale model), Button.onClick (config.toMsg OpenAdjust), Button.settings ctx.settings ] (T.adjust locale)
            , if isDirty change locale model then
                Text.caption (T.unsaved locale)

              else
                Html.text ""
            ]
        , Grid.view (GridMsg category >> config.toMsg) (Grid.settings ctx.settings :: Grid.onRetry (config.toMsg Retry) :: attrs) sheet.grid
        ]


reviewCard : Context -> Config msg -> Model -> PriceChange -> Html msg
reviewCard ctx config model change =
    let
        locale =
            ctx.locale

        amount get =
            get >> money change.currency
    in
    Card.view [ Card.title (T.review locale), Card.id "price-review" ]
        [ if change.changed == 0 then
            Text.muted (T.nothingChanged locale)

          else
            Table.view (ReviewMsg >> config.toMsg)
                [ Table.ariaLabel (T.review locale)
                , Table.settings ctx.settings
                , Table.rowId Ids.string .product
                , Table.rowLabel .title
                , Table.remote model.review
                , Table.columns
                    [ Table.text (Table.columnId "category") (T.category locale) (categoryOf locale) []
                    , Table.link (Table.columnId "product") (T.product locale) { text = \l -> l.sku ++ " · " ++ l.title, target = \l -> Link.internal (Route.href (Route.forRecord ctx.user.actor.org "products" l.product)) } [ Table.minWidth 220 ]
                    , Table.money (Table.columnId "old") (T.before locale) (amount .old) [ Table.width 130 ]
                    , Table.money (Table.columnId "next") (T.next locale) (amount .next) [ Table.width 130 ]
                    , Table.text (Table.columnId "difference") (T.difference locale) (\l -> difference locale l.old l.next) [ Table.unsortable, Table.alignRight, Table.width 100 ]
                    , Table.text (Table.columnId "margin") (T.margin locale) (\l -> marginText locale l.cost l.next) [ Table.unsortable, Table.alignRight, Table.width 120 ]
                    ]
                , Table.groupBy (Table.columnId "category")
                , Table.pageSizes [ 25, 50, 100 ]
                , Table.onRetry (config.toMsg Retry)
                ]
                model.reviewTable
        ]


categoryOf : Locale -> Line -> String
categoryOf locale line =
    Locale.pick locale { en = line.categoryEn, nb = line.categoryNb }
