module Page.Quotation exposing (Config, Model, Msg, Out(..), init, isDirty, load, save, update, view)

{-| Screen 7, Quotation workspace (H13, signature A): the header with the role's actions, the
line part (`Page.Lines`: grid, error summary, totals), the availability summary of the saved
lines. Copied from `Page.Order`: it asks for its own detail to read the typed `view` block.
-}

import Api exposing (Failure)
import Api.Records exposing (Action, Detail)
import Availability
import Command
import Context exposing (Context)
import Copy
import Copy.Approval as A
import Copy.Portal as P
import Copy.Quotation as Q
import Copy.Report
import Copy.Sales as T
import Copy.Status as Status
import Copy.Work as W
import Date.Text
import Html exposing (Html)
import Json.Decode as D exposing (Decoder)
import Klar.Alert as Alert
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Money as Money
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Tabs as Tabs
import Klar.Theme as Theme
import Klar.Tooltip as Tooltip
import Page.Approval as Approval exposing (Approval)
import Page.LineRow as LineRow
import Page.Lines as Lines
import Page.Portal exposing (andMap)
import Page.Revisions as Revisions
import Route
import Ui


type alias QuoteView =
    { lines : List Lines.Row
    , sites : List { id : String, name : String }
    , status : String
    , editable : Bool
    , currency : String
    , validUntil : String
    , availability : List Availability.Line
    , approval : Approval
    , changeRequest : Maybe { text : String, byName : String }
    , returned : Maybe Approval.Returned
    , declined : Maybe { code : String, reason : String, byName : String }
    }


type alias Model =
    { quote : Remote ( Detail, QuoteView )
    , lines : Lines.Model
    , review : Bool
    , tabs : Tabs.State String
    , revisions : Revisions.Model
    }


type Msg
    = Loaded (Result Failure ( Detail, QuoteView ))
    | LinesMsg Lines.Msg
    | TabsMsg (Tabs.Msg String)
    | RevisionsMsg Revisions.Msg
    | RetryRevisions


type Out
    = Stay
    | SignedOut Failure
    | Review Action


init : Model
init =
    { quote = Remote.NotAsked, lines = Lines.init "quotation-lines", review = False, tabs = Tabs.init "quotation-tabs" "lines", revisions = Revisions.init }


load : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
load scope id model =
    let
        ( revisions, revisionsCmd ) =
            Revisions.load scope id model.revisions
    in
    ( { model | quote = Remote.refresh model.quote, revisions = revisions }
    , Cmd.batch
        [ Api.get (scope ("quotations/" ++ id)) (D.map2 Tuple.pair Api.Records.detailDecoder (D.field "view" viewDecoder)) Loaded
        , Cmd.map RevisionsMsg revisionsCmd
        ]
    )


update : Context -> (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update ctx scope msg model =
    case msg of
        Loaded (Ok (( detail, quote ) as answer)) ->
            let
                sameRevision =
                    Remote.toMaybe model.quote |> Maybe.map (\( d, _ ) -> d.record.id == detail.record.id && d.record.revision == detail.record.revision) |> Maybe.withDefault False
            in
            -- After "Save and request review" the reloaded revision opens the server's `submit` form.
            -- The workspace timer asks again: what is typed in the grid stays (Lines.received).
            ( { model
                | quote = Remote.settle model.quote (Ok answer)
                , lines =
                    if quote.editable then
                        Lines.received ctx quote.sites (currencyOf quote) sameRevision quote.lines model.lines

                    else
                        Lines.setRows quote.lines model.lines
                , review = False
              }
            , Cmd.none
            , case ( model.review, List.filter (\a -> a.id == "submit") detail.actions ) of
                ( True, submit :: _ ) ->
                    Review submit

                _ ->
                    Stay
            )

        Loaded (Err failure) ->
            if failure.status == 401 then
                ( model, Cmd.none, SignedOut failure )

            else
                ( { model | quote = Remote.settle model.quote (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

        TabsMsg inner ->
            Tabs.update inner model.tabs |> (\( tabs, cmd ) -> ( { model | tabs = tabs }, Cmd.map TabsMsg cmd, Stay ))

        RevisionsMsg inner ->
            let
                ( revisions, cmd, failure ) =
                    Revisions.update inner model.revisions
            in
            ( { model | revisions = revisions }, Cmd.map RevisionsMsg cmd, failure |> Maybe.map SignedOut |> Maybe.withDefault Stay )

        RetryRevisions ->
            case Remote.toMaybe model.quote of
                Just ( detail, _ ) ->
                    Revisions.load scope detail.record.id model.revisions |> (\( revisions, cmd ) -> ( { model | revisions = revisions }, Cmd.map RevisionsMsg cmd, Stay ))

                Nothing ->
                    ( model, Cmd.none, Stay )

        LinesMsg inner ->
            case Remote.toMaybe model.quote of
                Just ( detail, quote ) ->
                    let
                        ( lines, cmd, out ) =
                            Lines.update ctx quote.sites (currencyOf quote) { scope = scope, keySeed = ctx.keySeed, path = "quotations/" ++ detail.record.id ++ "/commands", action = "set-lines", revision = detail.record.revision } inner model.lines
                    in
                    case out of
                        Lines.Saved ->
                            load scope detail.record.id { model | lines = lines } |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map LinesMsg cmd, c ], Stay ))

                        Lines.Stale ->
                            load scope detail.record.id { model | lines = lines } |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map LinesMsg cmd, c ], Stay ))

                        Lines.SavedForReview ->
                            load scope detail.record.id { model | lines = lines, review = True } |> (\( m, c ) -> ( m, Cmd.batch [ Cmd.map LinesMsg cmd, c ], Stay ))

                        Lines.Unauthorized failure ->
                            ( { model | lines = lines }, Cmd.map LinesMsg cmd, SignedOut failure )

                        Lines.Idle ->
                            ( { model | lines = lines }, Cmd.map LinesMsg cmd, Stay )

                Nothing ->
                    ( model, Cmd.none, Stay )


{-| Something is typed in the lines and not saved.
-}
isDirty : Context -> Model -> Bool
isDirty ctx model =
    case Remote.toMaybe model.quote of
        Just ( _, quote ) ->
            quote.editable && Lines.isDirty ctx quote.sites (currencyOf quote) model.lines

        Nothing ->
            False


{-| The `Mod+S` of the workspace: Save of the line part.
-}
save : Msg
save =
    LinesMsg Lines.save


viewDecoder : Decoder QuoteView
viewDecoder =
    D.succeed QuoteView
        |> andMap (D.field "lines" (D.list LineRow.rowDecoder))
        |> andMap (D.field "sites" (D.list (D.map2 (\i n -> { id = i, name = n }) (D.field "id" D.string) (D.field "name" D.string))))
        |> andMap (D.field "status" D.string)
        |> andMap (D.field "editable" D.bool)
        |> andMap (D.field "currency" D.string)
        |> andMap (D.field "validUntil" D.string)
        |> andMap (D.field "lines" (D.list (D.field "availability" Availability.decoder)))
        |> andMap (D.field "approval" Approval.decoder)
        |> andMap (D.oneOf [ D.field "changeRequest" (D.nullable (D.map2 (\t n -> { text = t, byName = n }) (D.field "text" D.string) (D.field "byName" D.string))), D.succeed Nothing ])
        |> andMap Approval.returnedDecoder
        |> andMap (D.oneOf [ D.field "declined" (D.nullable (D.map3 (\c r n -> { code = c, reason = r, byName = n }) (D.field "code" D.string) (D.field "reason" D.string) (D.field "byName" D.string))), D.succeed Nothing ])


type alias Config msg =
    { toMsg : Msg -> msg
    , command : Command.Msg -> msg
    , refresh : msg
    , editor : Html msg
    , blocked : Bool
    , discussion : { view : Html msg, count : Int }
    }


view : Context -> Config msg -> Model -> Html msg
view ctx config model =
    let
        org =
            ctx.user.actor.org

        title =
            Remote.toMaybe model.quote |> Maybe.map (Tuple.first >> .record >> .title) |> Maybe.withDefault (Copy.kind ctx.locale "quotations")

        -- An action works on the saved lines, so it waits for the ones that are typed.
        locked =
            config.blocked || isDirty ctx model
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view
            [ PageHeader.title title
            , PageHeader.backLink { href = Route.href (Route.forKind org "quotations"), label = Copy.kind ctx.locale "quotations" }
            , PageHeader.actions
                ((Remote.toMaybe model.quote |> Maybe.map (\( d, q ) -> d.actions |> List.filter (\a -> a.id /= "set-lines") |> List.map (actionButton ctx config locked q)) |> Maybe.withDefault [])
                    ++ [ Button.view [ Button.secondary, Button.id "quotation-print", Button.newTab, Button.href (Link.internal (Route.href { org = org, page = Route.Print "quotation" (Remote.toMaybe model.quote |> Maybe.map (\( d, _ ) -> d.record.id) |> Maybe.withDefault "") })), Button.settings ctx.settings ] (Q.printQuotation ctx.locale) ]
                )
            ]
        , config.editor
        , Layout.stack [] (RemoteView.view [ RemoteView.id "quotation-detail", RemoteView.onRetry config.refresh, RemoteView.settings ctx.settings ] model.quote (body ctx config model))
        ]


{-| "Approve" is blocked, with the reason as a tooltip, for the preparer and for anyone who is no seat of the current step.
-}
actionButton : Context -> Config msg -> Bool -> QuoteView -> Action -> Html msg
actionButton ctx config locked quote action =
    let
        button extra =
            Button.view ([ Button.secondary, Button.id ("action-" ++ action.id), Button.onClick (config.command (Command.OpenAction action)), Button.settings ctx.settings ] ++ extra) action.label
    in
    case ( action.id, Approval.blockReason ctx quote.approval ) of
        ( "approve", Just reason ) ->
            Tooltip.wrap [ Tooltip.id "approve-blocked-tip", Tooltip.settings ctx.settings ]
                reason
                (\tip -> Button.view [ Button.secondary, Button.id "action-approve", Button.ariaDisabled True, Button.htmlAttrs tip, Button.settings ctx.settings ] action.label)

        _ ->
            button [ Button.disabled locked ]


body : Context -> Config msg -> Model -> ( Detail, QuoteView ) -> List (Html msg)
body ctx config model ( detail, quote ) =
    let
        locale =
            ctx.locale
    in
    [ Layout.row [ Layout.gap 3, Layout.wrap ]
        [ Badge.status (Ui.statusTone quote.status) (Copy.state locale ++ ": " ++ Status.name locale quote.status)
        , Html.text (Q.validUntil locale (Date.Text.short locale quote.validUntil))
        ]
    , case quote.changeRequest of
        Just request ->
            Alert.view [ Alert.tone Theme.Warning, Alert.id "quotation-change-request", Alert.title (P.changeRequestedBy locale request.byName), Alert.settings ctx.settings ] request.text

        Nothing ->
            Html.text ""
    , Approval.returnedAlert ctx quote.returned
    , case quote.declined of
        Just declined ->
            Alert.view [ Alert.tone Theme.Warning, Alert.id "quotation-declined", Alert.title (Q.declinedBy locale declined.byName (Copy.Report.lostReason locale declined.code)), Alert.settings ctx.settings ] declined.reason

        Nothing ->
            Html.text ""
    , if quote.editable && List.member quote.status [ "in review", "approved" ] then
        Alert.view [ Alert.tone Theme.Warning, Alert.id "quotation-returns-to-draft", Alert.title (Q.returnsToDraftTitle locale), Alert.settings ctx.settings ] (Q.returnsToDraft locale quote.status)

      else if not quote.editable && List.any (\a -> a.id == "new-revision") detail.actions then
        Alert.view [ Alert.tone Theme.Info, Alert.id "quotation-read-only", Alert.settings ctx.settings ] (Q.readOnly locale (Status.name locale quote.status))

      else
        Html.text ""
    , if List.isEmpty quote.availability || List.member quote.status [ "accepted", "declined", "expired", "superseded" ] then
        Html.text ""

      else
        Alert.view
            [ Alert.tone
                (if List.any (\a -> a.short > 0) quote.availability then
                    Theme.Warning

                 else
                    Theme.Success
                )
            , Alert.id "quotation-availability"
            , Alert.settings ctx.settings
            ]
            (Availability.summary locale quote.availability)
    , if List.isEmpty quote.approval.steps && quote.approval.problem == "" && quote.approval.approvedBy == "" then
        Html.text ""

      else
        Approval.view ctx quote.approval
    , Tabs.view (TabsMsg >> config.toMsg)
        [ Tabs.ariaLabel (A.title locale)
        , Tabs.settings ctx.settings
        , Tabs.tabs
            [ Tabs.tab "lines" (T.lines locale) |> Tabs.withPanel (\_ -> linesPart ctx config model ( detail, quote ))
            , Tabs.tab "discussion" (W.discussion locale) |> Tabs.withCount config.discussion.count |> Tabs.withPanel (\_ -> config.discussion.view)
            , Tabs.tab "revisions" (A.revisionsTab locale) |> Tabs.withPanel (\_ -> Revisions.view ctx { toMsg = RevisionsMsg >> config.toMsg, retry = config.toMsg RetryRevisions } model.revisions)
            ]
        ]
        model.tabs
    , Html.text (T.revision locale detail.record.revision)
    ]


linesPart : Context -> Config msg -> Model -> ( Detail, QuoteView ) -> Html msg
linesPart ctx config model ( detail, quote ) =
    let
        locale =
            ctx.locale
    in
    Lines.view ctx
        { toMsg = LinesMsg >> config.toMsg
        , sites = quote.sites
        , currency = currencyOf quote
        , editable = quote.editable && not config.blocked
        , canReview = List.any (\a -> a.id == "submit") detail.actions
        , saveLabel =
            if List.member quote.status [ "in review", "approved" ] then
                Q.saveAndReturn locale

            else
                Q.save locale
        }
        model.lines


currencyOf : QuoteView -> Money.Currency
currencyOf quote =
    Money.currency quote.currency |> Maybe.withDefault Money.nok
